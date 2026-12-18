import Logging
import Synchronization

// MARK: - EventHandler
/// the shape of every registered handler: it receives the typed event and answers the fragments this session should render.
public typealias EventHandler = @Sendable (EventData) async -> [FragmentUpdate]

// MARK: - EventRouter
/// the routing table a server holds: per render session it keeps the minted component ids and their handlers, and resolves an inbound event to the closure that answers it.
public final class EventRouter: Sendable {
    public let maxHandlers: Int
    /// the most render sessions the router holds before evicting the
    /// least-recently-used. bounds a long-lived server's routing state.
    public let maxSessions: Int
    /// what a cap refusal does at a registration. `strict` records the failure
    /// so ``raisePendingFailure(in:)`` can fail the render; `degrade` keeps the
    /// 1.x warning-only shape.
    public let policy: FailurePolicy
    private let state: State
    public let observers: ObserverList
    public let logger: Logger
    private final class State: Sendable {
        /// one render pass's worth of routing state: the handlers it registered
        /// and the two mint counters it drained.
        struct Session {
            var handlers: [ComponentID: OutcomeHandler] = [:]
            /// per-component fragments to render when that component's handler
            /// fails, so a broken interaction degrades instead of vanishing.
            var fallbacks: [ComponentID: FragmentHandler] = [:]
            var nextID: Int = 0
            var nextElementID: Int = 0
            /// the clock reading at this session's last use — the LRU key.
            var tick: UInt64 = 0
            /// the first refusal this pass hit — a registration that could not
            /// land, kept so the render owner can fail the pass instead of
            /// shipping a page whose control answers nothing.
            var failure: WebUIFailure?
        }
        private struct Values {
            var sessions: [RenderSessionID: Session] = [:]
            /// `(session, tick)` in append order. an entry whose tick no longer
            /// matches the stored session is stale (superseded by a later use)
            /// and is skipped when the list is walked for eviction.
            var lru: [(id: RenderSessionID, tick: UInt64)] = []
            var clock: UInt64 = 0
            /// sessions with at least one open socket. kept beside the session
            /// table rather than inside `Session` because `begin` RESETS a
            /// session (a re-render mints fresh state) while a re-render does
            /// not close anybody's socket — liveness must survive the reset.
            var live: Set<RenderSessionID> = []
            /// the HOST table: registrations made without a session — the
            /// hand-wired boot shape (`register(_:for:)`), which is what a host
            /// that wires its controls in `init` uses. ONE table for the whole
            /// router, never a copy per session: N host handlers cost N entries
            /// however many pages the server holds.
            var host: [ComponentID: OutcomeHandler] = [:]
            /// the host's per-component failure fragments. resolved after the
            /// session's own, so the two tables share one precedence rule.
            var hostFallbacks: [ComponentID: FragmentHandler] = [:]
            /// the localized environment each session's last page render adopted.
            /// a fragment re-render resumed in that session reads it back through
            /// ``RenderContext/resuming(_:session:)``. dropped with the session,
            /// never by `begin` — a re-render keeps the page's catalog.
            var localized: [RenderSessionID: LocalizedEnvironment] = [:]
            /// set once by ``EventRouter/sealHostRegistrations()``: the host's
            /// boot wiring is complete, so a later host registration is refused
            /// (and logged) rather than silently growing a table under a server
            /// that is already serving.
            var hostSealed = false
        }
        private let values = Mutex(Values())

        // MARK: session lifecycle

        /// start a render pass in `session`. an existing session is RESET, which
        /// is what makes a re-render idempotent: the mint counters restart, so the
        /// same views mint the same ids and every registration is a dictionary
        /// assignment onto a key that already exists.
        ///
        /// `preservingRegistrations` keeps the handlers and fallbacks already
        /// registered in the session and resets only the mint counters and the LRU
        /// clock. that is the right shape for an IN-PLACE re-render of a page that
        /// was never left — `WebUIServer.answerNavigate` re-renders a live page's
        /// own region — because registrations a host made *outside* a render pass
        /// (`WebUIServer.init(router:eventRouter:…)`, the hand-wired
        /// `register(_:for:)` shape) must survive it. the default (`false`) is the
        /// original reset.
        func begin(_ session: RenderSessionID, preservingRegistrations: Bool = false) {
            values.withLock { values in
                values.clock += 1
                var fresh = Session()
                if preservingRegistrations, let existing = values.sessions[session] {
                    // keep both tables; the counters stay fresh, so the render's
                    // own ids are reused rather than appended.
                    fresh.handlers = existing.handlers
                    fresh.fallbacks = existing.fallbacks
                }
                fresh.tick = values.clock
                values.sessions[session] = fresh
                values.lru.append((session, values.clock))
                Self.compact(&values)
            }
        }

        /// drop `session`, returning how many handlers went with it.
        @discardableResult
        func end(_ session: RenderSessionID) -> Int {
            values.withLock { values in
                values.live.remove(session)
                values.localized.removeValue(forKey: session)
                guard let gone = values.sessions.removeValue(forKey: session) else { return 0 }
                return gone.handlers.count
            }
        }

        /// mark `session`'s socket open: eviction must not reap a page that is
        /// still on screen.
        func markLive(_ session: RenderSessionID) {
            values.withLock { _ = $0.live.insert(session) }
        }

        /// mark `session`'s last socket closed, so it becomes reapable again.
        ///
        /// the session itself is NOT dropped here — ending it is a lifecycle
        /// decision (`end`), not a liveness one. this only takes the session out
        /// of the protected set.
        func markClosed(_ session: RenderSessionID) {
            values.withLock { _ = $0.live.remove(session) }
        }

        /// whether `session` holds at least one open socket.
        func isLive(_ session: RenderSessionID) -> Bool {
            values.withLock { $0.live.contains(session) }
        }

        var sessionCount: Int {
            values.withLock { $0.sessions.count }
        }

        /// whether `session` is live. lets a server distinguish "unknown token"
        /// (reject) from "known page with no controls" (nothing to route).
        func contains(_ session: RenderSessionID) -> Bool {
            values.withLock { $0.sessions[session] != nil }
        }

        /// reap least-recently-used NON-live sessions until `values` holds at
        /// most `limit`, returning the ids dropped.
        ///
        /// the one walk: `beginStrict`'s make-room step, so a live session is
        /// protected by one rule. `begin` never reaps — it resets only.
        private static func reap(_ values: inout Values, down limit: Int) -> [RenderSessionID] {
            guard values.sessions.count > limit else { return [] }
            var evicted: [RenderSessionID] = []
            var kept: [(id: RenderSessionID, tick: UInt64)] = []
            kept.reserveCapacity(values.lru.count)
            for head in values.lru {
                // stale entry: the session was used again after this
                // entry was appended, so the newer entry speaks for it.
                guard let session = values.sessions[head.id], session.tick == head.tick else { continue }
                if values.sessions.count <= limit || values.live.contains(head.id) {
                    kept.append(head)
                    continue
                }
                values.sessions.removeValue(forKey: head.id)
                evicted.append(head.id)
            }
            values.lru = kept
            return evicted
        }

        /// begin a render pass for `session`, refusing a newcomer outright when
        /// the table already holds `maxSessions` sessions and none of them can
        /// be reaped (every one of them is live).
        ///
        /// this is the strict door (§7.2 rule 3): a live incumbent is never the
        /// price of admitting a newcomer. the capacity check and the insert are
        /// one critical section, so two concurrent newcomers cannot both pass
        /// the check and overshoot the cap.
        ///
        /// a session already in the table is a RE-RENDER, not a newcomer: it
        /// costs no new row, so it is never refused (that is what keeps a page
        /// at the cap able to refresh itself).
        func beginStrict(
            _ session: RenderSessionID,
            preservingRegistrations: Bool,
            maxSessions: Int
        ) throws -> [RenderSessionID] {
            try values.withLock { values in
                var evicted: [RenderSessionID] = []
                if values.sessions[session] == nil {
                    evicted = Self.reap(&values, down: maxSessions - 1)
                }
                guard values.sessions[session] != nil || values.sessions.count < maxSessions else {
                    throw WebUIFailure.atCapacity(kind: .sessions, limit: maxSessions)
                }
                values.clock += 1
                var fresh = Session()
                if preservingRegistrations, let existing = values.sessions[session] {
                    // keep both tables; the counters stay fresh, so the render's
                    // own ids are reused rather than appended.
                    fresh.handlers = existing.handlers
                    fresh.fallbacks = existing.fallbacks
                }
                fresh.tick = values.clock
                values.sessions[session] = fresh
                values.lru.append((session, values.clock))
                Self.compact(&values)
                return evicted
            }
        }

        /// collapse superseded LRU entries once the list outgrows the live set.
        /// without this the list itself becomes the leak it exists to prevent:
        /// one entry is appended per registration, so a page with 25 controls
        /// rendered 10k times would hold 250k entries.
        private static func compact(_ values: inout Values) {
            guard values.lru.count > 64, values.lru.count > values.sessions.count * 4 else { return }
            var seen = Set<RenderSessionID>()
            var kept: [(id: RenderSessionID, tick: UInt64)] = []
            for entry in values.lru.reversed() {
                guard let live = values.sessions[entry.id], live.tick == entry.tick else { continue }
                guard seen.insert(entry.id).inserted else { continue }
                kept.append(entry)
            }
            values.lru = kept.reversed()
        }

        // MARK: handlers

        /// whether a registration landed or was refused by the handler cap.
        enum Registration: Sendable, Equatable {
            case registered
            case capReached
        }

        /// register `handler`, refusing a NEW component id once the session
        /// already holds `limit` handlers.
        ///
        /// re-registering an id the session already carries is an OVERWRITE: it
        /// does not grow the table, so the cap must not refuse it. that is what
        /// lets a page at the cap re-render itself — the previous code refused
        /// the overwrite too, which is why a saturated page stopped routing at
        /// all rather than merely stopping growing.
        func register(
            _ handler: @escaping OutcomeHandler,
            for componentID: ComponentID,
            in session: RenderSessionID,
            limit: Int
        ) -> Registration {
            values.withLock { values in
                if values.sessions[session] == nil {
                    values.clock += 1
                    var fresh = Session()
                    fresh.tick = values.clock
                    values.sessions[session] = fresh
                    values.lru.append((session, values.clock))
                }
                guard let existing = values.sessions[session] else { return .capReached }
                if existing.handlers[componentID] == nil, existing.handlers.count >= limit {
                    return .capReached
                }
                values.sessions[session]?.handlers[componentID] = handler
                return .registered
            }
        }

        /// record the first refusal this pass hit. first-wins: a page that lost
        /// three controls reports the first, which is the one that says why.
        func recordFailure(_ failure: WebUIFailure, in session: RenderSessionID) {
            values.withLock { values in
                guard values.sessions[session]?.failure == nil else { return }
                values.sessions[session]?.failure = failure
            }
        }

        func failure(in session: RenderSessionID) -> WebUIFailure? {
            values.withLock { $0.sessions[session]?.failure }
        }

        /// take the recorded failure, clearing it: a raised pass cannot be
        /// raised twice, and the next pass starts clean.
        func takeFailure(in session: RenderSessionID) -> WebUIFailure? {
            values.withLock { values in
                guard let failure = values.sessions[session]?.failure else { return nil }
                values.sessions[session]?.failure = nil
                return failure
            }
        }

        func handler(for componentID: ComponentID, in session: RenderSessionID) -> OutcomeHandler? {
            values.withLock { $0.sessions[session]?.handlers[componentID] }
        }

        /// whether `session`'s own table OR the host table holds a handler for
        /// `componentID` — the read side the unregistered-control audit asks.
        func hasHandler(for componentID: ComponentID, in session: RenderSessionID) -> Bool {
            values.withLock { values in
                values.sessions[session]?.handlers[componentID] != nil || values.host[componentID] != nil
            }
        }

        /// record the catalog `session`'s render used; a later fragment render
        /// resumed in the session reads it back through `localized(in:)`.
        func bindLocalized(_ environment: LocalizedEnvironment, in session: RenderSessionID) {
            values.withLock { $0.localized[session] = environment }
        }

        /// the catalog last bound for `session`, or the default english/ltr one.
        func localized(in session: RenderSessionID) -> LocalizedEnvironment {
            values.withLock { $0.localized[session] ?? WebUILocalization() }
        }

        func registerFallback(_ handler: @escaping FragmentHandler, for componentID: ComponentID, in session: RenderSessionID) {
            values.withLock { values in
                if values.sessions[session] == nil {
                    values.clock += 1
                    values.sessions[session] = Session(tick: values.clock)
                }
                values.sessions[session]?.fallbacks[componentID] = handler
            }
        }

        func fallback(for componentID: ComponentID, in session: RenderSessionID) -> FragmentHandler? {
            values.withLock { $0.sessions[session]?.fallbacks[componentID] }
        }

        /// handlers in one session — the number a soak test asserts on.
        func handlerCount(in session: RenderSessionID) -> Int {
            values.withLock { $0.sessions[session]?.handlers.count ?? 0 }
        }

        /// handlers across every session.
        var handlerCount: Int {
            values.withLock { values in
                values.sessions.values.reduce(0) { $0 + $1.handlers.count }
            }
        }

        // MARK: host table

        /// whether a host registration landed, was refused by the handler cap,
        /// or was refused because the table is sealed. `sealed` is not a cap: it
        /// means the table is closed for the rest of the router's life.
        enum HostRegistration: Sendable, Equatable {
            case registered
            case capReached
            case sealed
        }

        /// register `handler` in the HOST table, refusing a NEW component id
        /// once the table holds `limit` handlers and any registration at all
        /// once it is sealed.
        ///
        /// re-registering an id the host already carries is an OVERWRITE and is
        /// never refused for the cap — the same rule the session door follows,
        /// and what lets a boot routine that runs twice land the same shapes.
        func registerHost(
            _ handler: @escaping OutcomeHandler,
            for componentID: ComponentID,
            limit: Int
        ) -> HostRegistration {
            values.withLock { values in
                guard !values.hostSealed else { return .sealed }
                if values.host[componentID] == nil, values.host.count >= limit {
                    return .capReached
                }
                values.host[componentID] = handler
                return .registered
            }
        }

        /// register a host fallback. bounded by the host's own ids (a host wires
        /// a fixed set at boot), exactly as session fallbacks are bounded by the
        /// page's — the cap is on handlers, one table per scope.
        func registerHostFallback(
            _ handler: @escaping FragmentHandler,
            for componentID: ComponentID
        ) -> HostRegistration {
            values.withLock { values in
                guard !values.hostSealed else { return .sealed }
                values.hostFallbacks[componentID] = handler
                return .registered
            }
        }

        /// close the host table. returns whether THIS call closed it, so the
        /// router logs one seal line rather than one per caller.
        func sealHost() -> Bool {
            values.withLock { values in
                guard !values.hostSealed else { return false }
                values.hostSealed = true
                return true
            }
        }

        var hostSealed: Bool {
            values.withLock { $0.hostSealed }
        }

        func hostHandler(for componentID: ComponentID) -> OutcomeHandler? {
            values.withLock { $0.host[componentID] }
        }

        func hostFallback(for componentID: ComponentID) -> FragmentHandler? {
            values.withLock { $0.hostFallbacks[componentID] }
        }

        var hostHandlerCount: Int {
            values.withLock { $0.host.count }
        }

        var hostFallbackCount: Int {
            values.withLock { $0.hostFallbacks.count }
        }

        func nextComponentID(in session: RenderSessionID) -> ComponentID {
            values.withLock { values in
                var current = values.sessions[session] ?? Session()
                let id = ComponentID(IDToken(rawHash: UInt64(current.nextID)))
                current.nextID += 1
                values.sessions[session] = current
                return id
            }
        }

        func nextElementID(in session: RenderSessionID) -> ComponentID {
            values.withLock { values in
                var current = values.sessions[session] ?? Session()
                let id = ComponentID(IDToken(rawHash: UInt64(current.nextElementID)))
                current.nextElementID += 1
                values.sessions[session] = current
                return id
            }
        }

        func reset() {
            values.withLock { values in
                // the seal is lifecycle state, not a row: a router that has
                // served must not reopen its host table because somebody called
                // `reset()`. both tables are cleared; the door stays shut.
                let sealed = values.hostSealed
                values = Values()
                values.hostSealed = sealed
            }
        }
    }
    public init(
        logger: Logger = Logger(label: "webui.events"),
        observers: ObserverList? = nil,
        maxHandlers: Int = 10_000,
        maxSessions: Int = 1_024,
        policy: FailurePolicy = .strict
    ) {
        // the first door every rendering process passes through: a
        // `RenderContext` cannot exist without a router, so installing the
        // render environment here precedes every render — inside a pass or out.
        installRenderEnvironment()
        self.state = State()
        self.logger = logger
        self.observers = observers ?? ObserverList()
        self.maxHandlers = maxHandlers
        self.maxSessions = maxSessions
        self.policy = policy
    }

    // MARK: render sessions

    /// start a render pass in `session`, resetting it if it already exists.
    ///
    /// a server calls this once per page render with a session derived from the
    /// render's own identity (see `WebUIServer`). re-rendering the same page then
    /// mints the same component ids and every registration lands on a key that
    /// already exists — which is why the table stops growing.
    ///
    /// `preservingRegistrations` keeps the handlers and fallbacks the session
    /// already holds and resets only the mint counters and the LRU clock. that is
    /// the right shape for an IN-PLACE re-render of a page that was never left —
    /// `WebUIServer` uses it for the `navigate` answer, which re-renders a live
    /// page's own region — because registrations a host made *outside* a render
    /// pass must survive it. the default (`false`) is the original reset, which is
    /// what makes a re-render idempotent for render-time registrations.
    ///
    /// the honest cost of preserving: a re-render at a *different* route no longer
    /// drops the previous route's handlers. because the mint counters restart, the
    /// new render mints `c0…cn` and overwrites those keys; any leftover keys above
    /// `n` name components that are not in the DOM and can never be triggered,
    /// bounded by the previous render's control count. a host that truly leaves a
    /// page can still call ``end(_:)``.
    /// `begin` resets only and never evicts; ``beginStrict(_:preservingRegistrations:)``
    /// is the sole admission door and the one that reaps closed sessions.
    public func begin(_ session: RenderSessionID, preservingRegistrations: Bool = false) {
        state.begin(session, preservingRegistrations: preservingRegistrations)
    }

    /// start a render pass in `session`, refusing a NEWCOMER outright when the
    /// table is full of live sessions (§7.2 rule 3).
    ///
    /// the loud counterpart of ``begin(_:preservingRegistrations:)``, and the
    /// one a server's page route should call: at `maxSessions`, a newcomer
    /// throws ``WebUIFailure/atCapacity(kind:limit:)`` with `kind == .sessions`
    /// and the caller answers `503` — instead of the legacy door, which evicts
    /// the least-recently-used session and can therefore delete a page somebody
    /// is still looking at.
    ///
    /// a session already in the table is a RE-RENDER, never a newcomer: it is
    /// admitted whatever the table holds, because it costs no new row. that is
    /// what lets a page at the cap refresh itself.
    ///
    /// reaping is limited to sessions whose last socket closed. a live
    /// incumbent is never the price of a newcomer, so when every session at the
    /// cap is live the newcomer is refused rather than somebody's page broken.
    public func beginStrict(
        _ session: RenderSessionID,
        preservingRegistrations: Bool = false
    ) throws {
        let evicted = try state.beginStrict(
            session,
            preservingRegistrations: preservingRegistrations,
            maxSessions: maxSessions
        )
        if !evicted.isEmpty {
            logger.emit(
                ObservableEvent.debug(message: "EventRouter: reaped \(evicted.count) closed render session(s) to admit '\(session.rawValue)'"),
                observers: observers
            )
        }
    }

    /// drop `session`, returning how many handlers went with it. a host calls
    /// this when a page instance can no longer produce events (its socket closed
    /// and no re-render is coming).
    @discardableResult
    public func end(_ session: RenderSessionID) -> Int {
        let removed = state.end(session)
        if removed > 0 {
            logger.emit(
                ObservableEvent.debug(message: "EventRouter: ended render session '\(session.rawValue)' (\(removed) handler(s))"),
                observers: observers
            )
        }
        return removed
    }

    /// how many render sessions the router currently holds.
    public var sessionCount: Int { state.sessionCount }

    /// mark `session`'s socket open, so eviction never reaps it.
    ///
    /// a server calls this when a page's socket (or its render) becomes live and
    /// ``markClosed(_:)`` when that socket closes. liveness is not cleared by a
    /// re-render: `begin(_:preservingRegistrations:)` resets a session's
    /// handlers and counters, not whether somebody is looking at the page.
    public func markLive(_ session: RenderSessionID) {
        state.markLive(session)
    }

    /// mark `session`'s last socket closed: it becomes reapable again, and the
    /// next registration that pushes the table past `maxSessions` reaps it.
    ///
    /// ending the session outright is still ``end(_:)`` — this only clears the
    /// protection, because a closed page may still be re-rendered by a
    /// reconnect that reuses its token.
    public func markClosed(_ session: RenderSessionID) {
        state.markClosed(session)
    }

    /// whether `session` is currently marked live.
    public func isLive(_ session: RenderSessionID) -> Bool {
        state.isLive(session)
    }

    /// end `session` because its last socket closed.
    ///
    /// the lifecycle half of the reaper (§7.2 rule 6), and the reason rule 3 is
    /// affordable: the table shrinks because pages END, not because pressure
    /// arrives. one atomic transition — liveness cleared and the session's
    /// handlers dropped together — so a socket close can never leave a
    /// half-reaped session that is neither routable nor reapable.
    ///
    /// returns the handlers that went with it. a session that was never in the
    /// table (a socket that closed before its page rendered, or after the
    /// session was already ended) is a no-op.
    @discardableResult
    public func sessionClosed(_ session: RenderSessionID) -> Int {
        let removed = state.end(session)
        logger.emit(
            ObservableEvent.debug(message: "EventRouter: socket close ended render session '\(session.rawValue)' (\(removed) handler(s))"),
            observers: observers
        )
        return removed
    }

    /// the first refusal this render pass recorded, without consuming it.
    ///
    /// non-nil means the pass is a failed render: a control's handler is not in
    /// the table, so the page it is about to become would answer nothing.
    public func pendingFailure(in session: RenderSessionID) -> WebUIFailure? {
        state.failure(in: session)
    }

    /// throw the first refusal this render pass hit, and clear it.
    ///
    /// the one call a render owner makes after the pass and before it writes a
    /// byte: `try router.raisePendingFailure(in: session)`. a page whose
    /// controls could not register is a failed render (a `500`), never a page
    /// that ships and then ignores clicks.
    public func raisePendingFailure(in session: RenderSessionID) throws {
        guard let failure = state.takeFailure(in: session) else { return }
        throw failure
    }

    /// whether `session` is in the table — known to this router, live or not.
    /// lets a server distinguish "unknown token" (reject) from "known page with
    /// no controls" (nothing to route).
    public func contains(_ session: RenderSessionID) -> Bool {
        state.contains(session)
    }

    /// how many handlers `session` holds.
    ///
    /// session table only: the host table is stored once for the whole router
    /// and is reported by ``hostHandlerCount``, so a soak test can tell "this
    /// page's registrations are bounded" from "the boot wiring is bounded".
    public func handlerCount(in session: RenderSessionID) -> Int {
        state.handlerCount(in: session)
    }

    /// how many handlers the HOST table holds — registrations made without a
    /// session.
    ///
    /// constant in the number of render sessions by construction: the table is
    /// stored once, never copied per session, so ten boot-wired handlers read
    /// `10` whether the router holds one page or a thousand.
    public var hostHandlerCount: Int {
        state.hostHandlerCount
    }

    /// whether the host table is sealed (see ``sealHostRegistrations()``).
    public var hostRegistrationsSealed: Bool {
        state.hostSealed
    }

    /// close the host table: from here a registration made WITHOUT a session is
    /// refused and logged at `.error` — never silently dropped, never landed.
    ///
    /// a server calls this once, after the host's boot wiring and before its
    /// listener accepts a frame (``WebUIServer/start()`` does exactly that).
    /// the host table is boot-time configuration, so a registration arriving
    /// after serve is a bug the router reports rather than absorbs; and a table
    /// that cannot grow under a live server is a table whose `maxHandlers` bound
    /// is a fact rather than a hope.
    ///
    /// registrations WITH a session are unaffected: a render pass keeps
    /// registering its own controls for as long as the server runs.
    ///
    /// idempotent. ``reset()`` clears both tables but leaves the seal standing —
    /// sealing is a lifecycle fact, not a row.
    public func sealHostRegistrations() {
        guard state.sealHost() else { return }
        logger.emit(
            ObservableEvent.debug(
                message: "EventRouter: host registrations sealed (\(state.hostHandlerCount) handler(s), \(state.hostFallbackCount) fallback(s))"
            ),
            observers: observers
        )
    }

    // MARK: registration

    /// register a fragment-returning `handler` for `componentID` in `session`.
    ///
    /// the 1.x handler shape, adapted to ``HandlerOutcome``: a handler that only
    /// ever returns fragments keeps saying exactly that.
    public func register(
        _ handler: @escaping EventHandler,
        for componentID: ComponentID,
        in session: RenderSessionID
    ) {
        register(outcome: { event in .fragments(await handler(event)) }, for: componentID, in: session)
    }

    /// register a handler that can answer with a redirect, a client-state write,
    /// a reload or a failure — not only fragments.
    ///
    /// at `maxHandlers`, this does NOT lose the registration silently
    /// (§7.2 rule 2). in ``FailurePolicy/strict`` — the default — the refusal is
    /// logged at `.error` and recorded on the session, so the render owner's
    /// ``raisePendingFailure(in:)`` throws it and the page fails as a `500`
    /// instead of shipping with a control that answers nothing. in
    /// ``FailurePolicy/degrade`` it keeps the 1.x shape: one warning, no
    /// registration.
    ///
    /// re-registering a component id the session already carries is an
    /// overwrite, not growth, so it is never refused.
    public func register(
        outcome handler: @escaping OutcomeHandler,
        for componentID: ComponentID,
        in session: RenderSessionID
    ) {
        let registration = state.register(handler, for: componentID, in: session, limit: maxHandlers)
        guard registration == .capReached else { return }
        switch policy {
        case .strict:
            let refusal = WebUIFailure.handlerCapReached(session: session.rawValue, limit: maxHandlers)
            state.recordFailure(refusal, in: session)
            logger.error("EventRouter: handler cap reached (\(maxHandlers)) in session '\(session.rawValue)' — registration refused, the render fails. Call begin(_:) before each render, or increase maxHandlers.")
        case .degrade:
            logger.warning("EventRouter: handler cap reached (\(maxHandlers)) in session '\(session.rawValue)'. Call begin(_:) before each render, or increase maxHandlers.")
        }
    }

    /// register into the HOST table — the single-page host's path.
    ///
    /// this is the 1.x shape (`register(_:for:)` with no session) and it keeps
    /// its meaning: the handler is reachable from every dispatch in every
    /// session, because the host table answers a page whose own session did not
    /// register the id. it is no longer a write into `.default`: `.default`
    /// stays a real render session for tokenless pages, so a stale page's event
    /// can no longer reach another page's shape through it.
    ///
    /// returns whether the registration landed. `false` means it was refused —
    /// the table is sealed (``sealHostRegistrations()``) or at `maxHandlers` —
    /// and in both cases the refusal is logged rather than swallowed.
    @discardableResult
    public func register(_ handler: @escaping EventHandler, for componentID: ComponentID) -> Bool {
        register(outcome: { event in .fragments(await handler(event)) }, for: componentID)
    }

    /// register an outcome handler into the HOST table.
    ///
    /// returns whether the registration landed (see
    /// ``register(_:for:)-(EventHandler,ComponentID)``).
    ///
    /// at `maxHandlers` the refusal follows ``policy`` exactly as the session
    /// door's does — recorded nowhere, because there is no render pass to fail,
    /// but logged: `.error` in ``FailurePolicy/strict``, one warning in
    /// ``FailurePolicy/degrade``.
    @discardableResult
    public func register(outcome handler: @escaping OutcomeHandler, for componentID: ComponentID) -> Bool {
        switch state.registerHost(handler, for: componentID, limit: maxHandlers) {
        case .registered:
            return true
        case .sealed:
            logger.error(
                "EventRouter: host registrations are sealed — '\(componentID.value)' was refused. Register before the server starts (WebUIServer seals the host table in start()), or register inside a render pass with an explicit session."
            )
            return false
        case .capReached:
            switch policy {
            case .strict:
                logger.error(
                    "EventRouter: host handler cap reached (\(maxHandlers)) — '\(componentID.value)' was refused. A host wires a fixed set at boot; raise maxHandlers."
                )
            case .degrade:
                logger.warning(
                    "EventRouter: host handler cap reached (\(maxHandlers)) — '\(componentID.value)' was refused. A host wires a fixed set at boot; raise maxHandlers."
                )
            }
            return false
        }
    }

    /// register fragments to render when `componentID`'s handler fails.
    ///
    /// a fallback is what turns a dead control into a degraded one: the page is
    /// told the interaction failed and, in the same message, given something to
    /// show in the control's place.
    public func register(
        fallback handler: @escaping FragmentHandler,
        for componentID: ComponentID,
        in session: RenderSessionID
    ) {
        state.registerFallback(handler, for: componentID, in: session)
    }

    // MARK: typed identity registration

    // the doors below are the `ComponentID` ones with the id handed over as its
    // 8-byte token, so a component holding a `DOMTarget` or an `ElementID`
    // registers its control without deriving a string first. the table entry is
    // the same one: `ComponentID(token)` equals the id the rendered `i-…`
    // spelling produces, and two token ids compare hashes without spelling
    // either.

    /// register a fragment-returning `handler` for a token-native component id
    /// in `session`.
    public func register(
        _ handler: @escaping EventHandler,
        for token: IDToken,
        in session: RenderSessionID
    ) {
        register(handler, for: ComponentID(token), in: session)
    }

    /// register an outcome handler for a token-native component id in `session`.
    public func register(
        outcome handler: @escaping OutcomeHandler,
        for token: IDToken,
        in session: RenderSessionID
    ) {
        register(outcome: handler, for: ComponentID(token), in: session)
    }

    /// register the fragments to render when a token-named component's handler
    /// fails, in `session`.
    public func register(
        fallback handler: @escaping FragmentHandler,
        for token: IDToken,
        in session: RenderSessionID
    ) {
        register(fallback: handler, for: ComponentID(token), in: session)
    }

    /// register a fragment-returning `handler` for a token-native component id
    /// in the HOST table. returns whether the registration landed.
    @discardableResult
    public func register(_ handler: @escaping EventHandler, for token: IDToken) -> Bool {
        register(handler, for: ComponentID(token))
    }

    /// register an outcome handler for a token-native component id in the HOST
    /// table. returns whether the registration landed.
    @discardableResult
    public func register(outcome handler: @escaping OutcomeHandler, for token: IDToken) -> Bool {
        register(outcome: handler, for: ComponentID(token))
    }

    /// register a fallback for a token-native component id in the HOST table.
    /// returns whether the registration landed.
    @discardableResult
    public func register(fallback handler: @escaping FragmentHandler, for token: IDToken) -> Bool {
        register(fallback: handler, for: ComponentID(token))
    }

    /// register a fallback into the HOST table.
    ///
    /// returns whether the registration landed: `false` once the table is
    /// sealed, which is logged at `.error` like every other late host write.
    @discardableResult
    public func register(fallback handler: @escaping FragmentHandler, for componentID: ComponentID) -> Bool {
        switch state.registerHostFallback(handler, for: componentID) {
        case .registered:
            return true
        case .sealed:
            logger.error(
                "EventRouter: host registrations are sealed — fallback for '\(componentID.value)' was refused. Register before the server starts (WebUIServer seals the host table in start()), or register inside a render pass with an explicit session."
            )
            return false
        case .capReached:
            // a fallback has no cap of its own: the handler cap bounds ids, and
            // a fallback for an id the host already wired is an overwrite.
            return true
        }
    }

    /// mint the next component id in `session`.
    public func nextComponentID(in session: RenderSessionID) -> ComponentID {
        state.nextComponentID(in: session)
    }

    public func nextComponentID() -> ComponentID {
        state.nextComponentID(in: .default)
    }

    /// mint the next framework element id (`e0`, `e1`, ...) for an
    /// `ElementRef`. separate counter from component ids so a `data-component-id`
    /// never collides with a DOM element id.
    public func nextElementID(in session: RenderSessionID) -> ComponentID {
        state.nextElementID(in: session)
    }

    public func nextElementID() -> ComponentID {
        state.nextElementID(in: .default)
    }

    /// handlers across every session.
    public var handlerCount: Int {
        state.handlerCount
    }

    /// whether `session`'s own table or the host table holds a handler for
    /// `componentID` — the read side the unregistered-control audit asks.
    package func hasHandler(for componentID: ComponentID, in session: RenderSessionID) -> Bool {
        state.hasHandler(for: componentID, in: session)
    }

    /// record `environment` as the catalog `session` renders under, so a
    /// fragment render resumed in the session reads it back.
    package func bindLocalized(_ environment: LocalizedEnvironment, in session: RenderSessionID) {
        state.bindLocalized(environment, in: session)
    }

    /// the catalog last bound for `session`, or the default `WebUILocalization()`.
    package func localized(in session: RenderSessionID) -> LocalizedEnvironment {
        state.localized(in: session)
    }

    // MARK: dispatch

    /// route `event` within `session`, returning the full outcome.
    ///
    /// resolution order, exact before family and session before host:
    /// 1. the exact component id in the SESSION,
    /// 2. the exact component id in the HOST table,
    /// 3. the action family in the SESSION,
    /// 4. the action family in the HOST table,
    /// 5. the debug drop.
    ///
    /// a session registration SHADOWS a host id: a mixed page's render-time
    /// handler is the one that answers, and the boot-wired shape stays the
    /// fallback for everything the render did not wire itself. the host table
    /// is a second scope, not a second truth — there is exactly one host table,
    /// never a copy per session.
    public func dispatch(_ event: EventData, in session: RenderSessionID) async -> HandlerOutcome {
        logger.emit(ObservableEvent.eventReceived(component: event.component.value, event: event.event), observers: observers)

        if let handler = state.handler(for: event.component, in: session) {
            return await run(handler, for: event, fallback: fallback(for: event.component, in: session))
        }

        if let handler = state.hostHandler(for: event.component) {
            noteHostAnswer(for: event.component, in: session)
            return await run(handler, for: event, fallback: fallback(for: event.component, in: session))
        }

        // no exact id: the frame may be a self-routing action (D5-A option (i)):
        // the engine copies the wire element's own `data-action` into
        // `eventData.actionKey`, and the family is the text before the first
        // separator — an exact split, not a prefix scan. a malformed key still
        // names one here so the drop can say which component it dropped.
        if let actionKey = event.string("actionKey") {
            let segments = actionKey.split(
                separator: ActionKey.separator,
                maxSplits: 1,
                omittingEmptySubsequences: false
            )
            if let family = segments.first, !family.isEmpty {
                let key = Self.familyKey(String(family))
                if let familyHandler = state.handler(for: key, in: session) {
                    guard ActionKey(wireID: actionKey) != nil else {
                        // the family is registered but the slots do not split: a frame
                        // this server could not have minted (a stale page, a tampered
                        // attribute). dropped, never handed to a handler undecoded.
                        logger.emit(ObservableEvent.debug(message: "action payload for component '\(actionKey)' does not decode"), observers: observers)
                        return .fragments([])
                    }
                    return await run(familyHandler, for: event, fallback: fallback(for: event.component, in: session))
                }
                if let hostFamily = state.hostHandler(for: key) {
                    guard ActionKey(wireID: actionKey) != nil else {
                        logger.emit(ObservableEvent.debug(message: "action payload for component '\(actionKey)' does not decode"), observers: observers)
                        return .fragments([])
                    }
                    noteHostAnswer(for: event.component, in: session)
                    return await run(hostFamily, for: event, fallback: fallback(for: event.component, in: session))
                }
            }
        }

        // route through `logger.emit` so the observer fan-out stays on the
        // single funnel every other emission uses (log line + notify).
        logger.emit(ObservableEvent.debug(message: "no handler registered for component '\(event.component.value)'"), observers: observers)
        return .fragments([])
    }

    /// the failure fragments for `componentID`: the session's own first, the
    /// host's second — the same precedence the handlers follow, so a render can
    /// override a boot-wired fallback without unregistering it.
    private func fallback(for componentID: ComponentID, in session: RenderSessionID) -> FragmentHandler? {
        state.fallback(for: componentID, in: session) ?? state.hostFallback(for: componentID)
    }

    /// one diagnostic for the exact arc failure this slice exists to name: a
    /// TOKEN-BOUND dispatch missed the page's own session and the host table
    /// answered instead.
    ///
    /// the answer is unchanged — that is the point of the host table — but a
    /// mixed page that does not publish its render token is a page whose
    /// render-time controls are being routed by the boot wiring, and that is
    /// worth one line at debug rather than a silent success. a tokenless page
    /// (`.default`) is not a mixed page: it has no session of its own to miss.
    private func noteHostAnswer(for componentID: ComponentID, in session: RenderSessionID) {
        guard session != .default else { return }
        logger.emit(
            ObservableEvent.debug(
                message: "EventRouter: '\(componentID.value)' missed render session '\(session.rawValue)' and the HOST table answered — mixed page (host-wired plus render-time handlers). Publish the render token so the page's own session is bound."
            ),
            observers: observers
        )
    }

    /// call `handler`, turning a throw into an answer: observers hear the
    /// failure, and the page gets the component's fallback fragments.
    ///
    /// one body for every dispatch path, so an exact-id route, a family route,
    /// and a host answer cannot drift in what a throw, a fallback or an emission
    /// means. `fallback` is resolved by the caller with the session-then-host
    /// precedence, so this body never needs to know which table answered.
    private func run(
        _ handler: OutcomeHandler,
        for event: EventData,
        fallback: FragmentHandler?
    ) async -> HandlerOutcome {
        let outcome: HandlerOutcome
        do {
            outcome = try await handler(event)
        } catch {
            // a handler used to be unable to fail at all — the type said so — and
            // the server's own comment admitted the gap. now a throw is an
            // answer: it reaches observers, and the page when the host's policy
            // says so.
            let message = String(describing: error)
            logger.emit(ObservableEvent.error(message: "handler for '\(event.component.value)' threw: \(message)"), observers: observers)
            let fragments: [FragmentUpdate]
            if let fallback {
                fragments = await fallback(event)
            } else {
                fragments = []
            }
            return .fail(code: "handler", message: message, fallback: fragments)
        }

        logger.emit(ObservableEvent.eventHandled(component: event.component.value, event: event.event, fragmentCount: outcome.fragments.count), observers: observers)
        return outcome
    }

    /// route within the shared default session.
    public func dispatch(_ event: EventData) async -> HandlerOutcome {
        await dispatch(event, in: .default)
    }

    // MARK: - typed action registration

    /// the session key an action family's one registration lands under.
    ///
    /// `U+0001` cannot appear in a `data-component-id` a page spells, so no
    /// emitted control can reach this entry by exact id — the only way in is
    /// ``dispatch(_:in:)``'s family path.
    private static func familyKey(_ family: String) -> ComponentID {
        ComponentID(seed: "\u{1}action:" + family)
    }

    /// register one typed handler for the whole `A` family, in `session`.
    ///
    /// the registration lands in the session's ordinary handler table under a
    /// reserved key — a `U+0001`-bearing id a page cannot produce — so it
    /// inherits `maxHandlers`, the `FailurePolicy` behaviour and session
    /// eviction for free rather than growing a second table beside them.
    ///
    /// the decode runs before the handler: a frame that does not split, names
    /// another family, or that `A` declines never reaches `handler`.
    public func on<A: Action>(
        _ type: A.Type,
        in session: RenderSessionID,
        _ handler: @escaping @Sendable (A, EventData) async -> [FragmentUpdate]
    ) {
        register(outcome: Self.familyOutcome(A.self, handler), for: Self.familyKey(A.family), in: session)
    }

    /// the outcome one typed action registration answers with: the decode runs
    /// before the handler, so a frame that does not split, names another family,
    /// or that `A` declines never reaches `handler`.
    ///
    /// one body for both doors (session and host), so the two cannot drift in
    /// what "the family answered" means.
    private static func familyOutcome<A: Action>(
        _ type: A.Type,
        _ handler: @escaping @Sendable (A, EventData) async -> [FragmentUpdate]
    ) -> OutcomeHandler {
        { event in
            // a self-routing action frame carries its wire id in `eventData.actionKey`
            // (D5-A option (i)); `event.component.value` is the minted wire id.
            let wireID = event.string("actionKey") ?? event.component.value
            guard let key = ActionKey(wireID: wireID),
                  key.family == A.family,
                  let action = A(key: key, event: event)
            else { return .fragments([]) }
            return .fragments(await handler(action, event))
        }
    }

    /// register one typed handler for the whole `A` family, in the HOST table.
    ///
    /// returns whether the registration landed (`false` once the table is
    /// sealed). the family key is the same reserved id either way, so the
    /// dispatch precedence is the ordinary one: a session's family handler
    /// shadows the host's.
    @discardableResult
    public func on<A: Action>(
        _ type: A.Type,
        _ handler: @escaping @Sendable (A, EventData) async -> [FragmentUpdate]
    ) -> Bool {
        register(outcome: Self.familyOutcome(A.self, handler), for: Self.familyKey(A.family))
    }

    /// route `event` within `session`, returning its fragments.
    ///
    /// the fragment-only view of ``dispatch(_:in:)``, kept because every 1.x
    /// call site reads fragments. an outcome that carries none — a redirect, a
    /// state write, a reload — reports `[]`.
    public func handle(_ event: EventData, in session: RenderSessionID) async -> [FragmentUpdate] {
        await dispatch(event, in: session).fragments
    }

    /// route within the shared default session.
    public func handle(_ event: EventData) async -> [FragmentUpdate] {
        await handle(event, in: .default)
    }

    /// discard every session, every handler, and the host table.
    ///
    /// the host SEAL survives: sealing is a lifecycle fact, so a router that has
    /// served reopens nothing. a test that wants a fresh door builds a fresh
    /// router.
    public func reset() {
        state.reset()
    }
}

// MARK: - RenderContext
/// the environment one render pass runs under — the router it registers into, the session whose ids it mints, the boundary it sits inside, and the locale its components read.
public struct RenderContext: Sendable {
    public var router: EventRouter
    /// the render session this pass mints ids and registers handlers in. a host
    /// that renders one page with one router can leave this at `.default`; a
    /// server that serves many page instances passes one per render.
    public var session: RenderSessionID
    /// the innermost error boundary this render pass sits inside, or nil
    /// outside one (W4.2). a boundary installs a context value carrying its
    /// record while its content renders, so every id the subtree registers
    /// lands in that record and the boundary can answer those ids' failures.
    var boundary: ErrorBoundaryRecord?

    /// the localized environment this pass renders under (w4.5). a host that
    /// renders one locale can leave this at the default (english/en/ltr);
    /// a server serving many locales sets it per render. components read the
    /// catalog's strings from here, so a page sets the locale once.
    public var localized: LocalizedEnvironment = WebUILocalization()

    public init(router: EventRouter, session: RenderSessionID = .default) {
        installRenderEnvironment()
        self.router = router
        self.session = session
    }

    /// a render context under a specific localized environment.
    public init(
        router: EventRouter,
        session: RenderSessionID = .default,
        localized: LocalizedEnvironment
    ) {
        installRenderEnvironment()
        self.router = router
        self.session = session
        self.localized = localized
    }

    /// the context an event dispatch or fragment render runs under: the router's
    /// stored catalog for `session` rides along, so a component re-rendered from
    /// a handler speaks the locale the page rendered in.
    public static func resuming(_ router: EventRouter, session: RenderSessionID) -> RenderContext {
        var context = RenderContext(router: router, session: session)
        context.localized = router.localized(in: session)
        return context
    }

    /// record `environment` as this session's catalog through the router store,
    /// so a later fragment render in this session reads it back.
    package func adopt(_ environment: LocalizedEnvironment) {
        router.bindLocalized(environment, in: session)
    }

    public mutating func nextComponentID() -> ComponentID {
        let id = router.nextComponentID(in: session)
        boundary?.record(id)
        return id
    }

    public mutating func nextElementID() -> ComponentID {
        router.nextElementID(in: session)
    }
    public mutating func register(handler: @escaping EventHandler, for componentID: ComponentID) {
        boundary?.record(componentID)
        router.register(handler, for: componentID, in: session)
    }

    /// register a handler that can answer with more than fragments.
    public mutating func register(
        outcome handler: @escaping OutcomeHandler,
        for componentID: ComponentID
    ) {
        boundary?.record(componentID)
        router.register(outcome: handler, for: componentID, in: session)
    }

    /// register fragments to render when `componentID`'s handler fails.
    public mutating func register(
        fallback handler: @escaping FragmentHandler,
        for componentID: ComponentID
    ) {
        router.register(fallback: handler, for: componentID, in: session)
    }
    @TaskLocal public static var current: RenderContext?
}

// MARK: - Localized accessors (w4.5)

extension RenderContext: LocalizedEnvironment {
    public var strings: WebUIStrings { localized.strings }
    public var locale: String { localized.locale }
    public var direction: Directionality { localized.direction }

    /// the catalog in force for this render pass, or english outside one.
    /// components call this instead of touching the literal, so a reworded
    /// english default lands in exactly one file (Localization.swift).
    public static var currentStrings: WebUIStrings {
        documentLocalized?.strings ?? current?.strings ?? .english
    }
}

// MARK: - Stable-ID Control Wiring

/// wrap a fragment-returning handler as an outcome handler for the wave-2
/// shim doors: `.fragments(await handler(event))`.
private func outcomeShim(_ handler: EventHandler?) -> OutcomeHandler? {
    guard let handler else { return nil }
    return { event in .fragments(await handler(event)) }
}

/// the 5.0 in-package door: ``controlAttributes(id:event:handler:)``'s exact
/// body, kept as a wave-2 shim forwarding to the outcome door. `package`, not
/// `public` — the public replacement is the typed control surface, not another
/// string function.
package func wiredControlAttributes(
    id: String,
    event: HTMLEvent = .click,
    handler: EventHandler?
) -> String {
    wiredControlAttributes(id: id, event: event, outcome: outcomeShim(handler))
}

/// the typed twin of ``wiredControlAttributes(id:event:handler:)``, kept as a
/// wave-2 shim forwarding to the outcome door.
package func wiredControlAttributeList(
    id: String,
    event: HTMLEvent = .click,
    handler: EventHandler?
) -> [ElementAttribute] {
    wiredControlAttributeList(id: id, event: event, outcome: outcomeShim(handler))
}

/// the token-native twin of ``wiredControlAttributeList(id:event:handler:)``,
/// kept as a wave-2 shim forwarding to the outcome door.
package func wiredControlAttributeList(
    token: IDToken,
    event: HTMLEvent = .click,
    handler: EventHandler?
) -> [ElementAttribute] {
    wiredControlAttributeList(token: token, event: event, outcome: outcomeShim(handler))
}

/// the 5.0 in-package door: emits the routing pair for `id` and registers its
/// outcome handler when a render context is active. outside one the pair still
/// ships — an explicit id is a property of the control — and the missing handler
/// is named once through ``warnUnregisteredControl(_:element:)``.
package func wiredControlAttributes(
    id: String,
    event: HTMLEvent = .click,
    outcome handler: OutcomeHandler?
) -> String {
    guard let handler else { return "" }
    let component = ComponentID(seed: id)
    if var context = RenderContext.current {
        context.register(outcome: handler, for: component)
    } else {
        warnUnregisteredControl(component, element: "control")
    }
    return Wire(component, on: event).attributeText
}

/// the typed twin of ``wiredControlAttributes(id:event:outcome:)``: the same
/// registration and the same routing attributes, as a bag an
/// ``WebUIWire/Element`` takes.
///
/// a component whose body is arena nodes uses this door; the string spelling
/// stays for a component that renders through the buffer directly. the pair is
/// the typed ``Wire`` entry, so the two attribute names are the same
/// declaration the routing pair everywhere else reads. no handler, no
/// attributes: a non-interactive control emits nothing.
package func wiredControlAttributeList(
    id: String,
    event: HTMLEvent,
    outcome handler: OutcomeHandler?
) -> [ElementAttribute] {
    wiredControlAttributeList(id: id, events: [event], outcome: handler)
}

/// the token-native twin of ``wiredControlAttributeList(id:event:outcome:)``:
/// the registration key and the emitted pair both derive from the 8-byte
/// token, so a component holding a `DOMTarget` or an `ElementID` wires its
/// control without ever naming a string.
package func wiredControlAttributeList(
    token: IDToken,
    event: HTMLEvent,
    outcome handler: OutcomeHandler?
) -> [ElementAttribute] {
    wiredControlAttributeList(token: token, events: [event], outcome: handler)
}

/// the multi-event twin of ``wiredControlAttributeList(id:event:outcome:)``:
/// more than one event emits `data-events` through ``WebUIWire/Wire``.
package func wiredControlAttributeList(
    id: String,
    events: [HTMLEvent],
    outcome handler: OutcomeHandler?
) -> [ElementAttribute] {
    guard let handler else { return [] }
    let component = ComponentID(seed: id)
    if var context = RenderContext.current {
        context.register(outcome: handler, for: component)
    } else {
        warnUnregisteredControl(component, element: "control")
    }
    return [.wire(Wire(component, on: events))]
}

/// the multi-event twin of ``wiredControlAttributeList(token:event:outcome:)``.
package func wiredControlAttributeList(
    token: IDToken,
    events: [HTMLEvent],
    outcome handler: OutcomeHandler?
) -> [ElementAttribute] {
    guard let handler else { return [] }
    let component = ComponentID(token)
    if var context = RenderContext.current {
        context.register(outcome: handler, for: component)
    } else {
        warnUnregisteredControl(component, element: "control")
    }
    return [.wire(Wire(component, on: events))]
}

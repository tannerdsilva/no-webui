
// the interaction a view carries into the arena.
//
// a `ControlBinding` is data: the component a client event names (or `nil` for
// an auto-minted id), the events it listens for, and the handler that answers.
// it is deliberately not wiring — the arena records bindings so a later slice
// can mint ids, emit `data-component-id`/`data-event`, and register the
// handler in one pass over the same node that already renders the element.
//
// two doors for one thing: `outcome:` takes an `OutcomeHandler` as-is, and
// `perform:` takes the body an author usually writes and wraps it in the
// `.refresh` answer that body implies. a closure that never throws satisfies
// the first unchanged, so neither door forces a `try`.

/// one handler attached to one or more events on one element.
public struct ControlBinding: Sendable {
	/// the component id the event reports, or `nil` when the arena should mint
	/// one at render time.
	public let id: ComponentID?
	/// never empty; duplicates removed first-occurrence (order-preserving).
	public let events: [HTMLEvent]
	/// `events[0]`; the value `data-event` spells.
	public var event: HTMLEvent { events.first ?? .click }
	/// the handler the router calls when the event arrives.
	public let handler: OutcomeHandler

	/// bind a handler that answers with its own outcome.
	public init(
		id: ComponentID? = nil,
		event: HTMLEvent = .click,
		outcome handler: @escaping OutcomeHandler
	) {
		self.id = id
		self.events = [event]
		self.handler = handler
	}

	/// bind a handler to several events at once.
	///
	/// the event list is deduped in first-occurrence order; it is never empty.
	public init(
		id: ComponentID? = nil,
		events: [HTMLEvent],
		outcome handler: @escaping OutcomeHandler
	) {
		precondition(!events.isEmpty, "a control binding needs at least one event")
		self.id = id
		self.events = dedupedEvents(events)
		self.handler = handler
	}

	/// bind an action: run it, then re-render the page it ran on.
	///
	/// `.refresh` is the only answer that can mean "i changed state, ship what
	/// changed" without naming a fragment set, so it is the right default for
	/// a body that returns nothing.
	public init(
		id: ComponentID? = nil,
		event: HTMLEvent = .click,
		perform action: @escaping @Sendable () async throws -> Void
	) {
		self.init(id: id, event: event) { _ in
			try await action()
			return .refresh
		}
	}

	// MARK: the typed doors

	// the id a client reports is the rendered `data-component-id`, so these
	// doors convert a typed identity once, here, instead of at every call site
	// that would otherwise spell a string.

	/// bind a handler to a component named by its 8-byte token.
	public init(
		id: IDToken,
		event: HTMLEvent = .click,
		outcome handler: @escaping OutcomeHandler
	) {
		self.init(id: ComponentID(id), event: event, outcome: handler)
	}

	/// bind a handler to several events on a component named by its 8-byte
	/// token.
	public init(
		id: IDToken,
		events: [HTMLEvent],
		outcome handler: @escaping OutcomeHandler
	) {
		self.init(id: ComponentID(id), events: events, outcome: handler)
	}

	/// bind an action to a component named by its 8-byte token.
	public init(
		id: IDToken,
		event: HTMLEvent = .click,
		perform action: @escaping @Sendable () async throws -> Void
	) {
		self.init(id: ComponentID(id), event: event, perform: action)
	}

	/// bind a handler to the component id a typed dom target renders as.
	public init(
		target: some DOMTarget,
		event: HTMLEvent = .click,
		outcome handler: @escaping OutcomeHandler
	) {
		self.init(id: ComponentID(target), event: event, outcome: handler)
	}

	/// bind a handler to several events on the component id a typed dom target
	/// renders as.
	public init(
		target: some DOMTarget,
		events: [HTMLEvent],
		outcome handler: @escaping OutcomeHandler
	) {
		self.init(id: ComponentID(target), events: events, outcome: handler)
	}

	/// bind an action to the component id a typed dom target renders as.
	public init(
		target: some DOMTarget,
		event: HTMLEvent = .click,
		perform action: @escaping @Sendable () async throws -> Void
	) {
		self.init(id: ComponentID(target), event: event, perform: action)
	}
}

/// remove duplicate events, keeping the first occurrence of each in order.
func dedupedEvents(_ events: [HTMLEvent]) -> [HTMLEvent] {
	// a linear scan over the small event list: an event binding carries one or
	// two events, so a `Set<HTMLEvent>` heap allocation buys nothing and pulls
	// set storage specializations into every island that renders a control.
	var unique: [HTMLEvent] = []
	for event in events where !unique.contains(event) {
		unique.append(event)
	}
	return unique
}

// MARK: - the inline action

/// the body an interactive control runs when it fires: nothing in, the page
/// re-renders out.
///
/// it lives beside ``ControlBinding`` because that is the shape it settles
/// into — ``ControlBinding/init(id:event:perform:)`` wraps it in the `.refresh`
/// outcome — and it is a closure type, not a router type, so the leaf holds it.
public typealias RefreshAction = @Sendable () async throws -> Void

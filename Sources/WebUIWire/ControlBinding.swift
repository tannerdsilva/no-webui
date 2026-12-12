
// the interaction a view carries into the arena.
//
// a `ControlBinding` is data: the component a client event names (or `nil` for
// an auto-minted id), the event it listens for, and the handler that answers.
// it is deliberately not wiring — the arena records bindings so a later slice
// can mint ids, emit `data-component-id`/`data-event`, and register the
// handler in one pass over the same node that already renders the element.
//
// two doors for one thing: `outcome:` takes an `OutcomeHandler` as-is, and
// `perform:` takes the body an author usually writes and wraps it in the
// `.refresh` answer that body implies. a closure that never throws satisfies
// the first unchanged, so neither door forces a `try`.

/// one handler attached to one event on one element.
public struct ControlBinding: Sendable {
	/// the component id the event reports, or `nil` when the arena should mint
	/// one at render time.
	public let id: ComponentID?
	/// the client event that dispatches to `handler`.
	public let event: HTMLEvent
	/// the handler the router calls when the event arrives.
	public let handler: OutcomeHandler

	/// bind a handler that answers with its own outcome.
	public init(
		id: ComponentID? = nil,
		event: HTMLEvent = .click,
		outcome handler: @escaping OutcomeHandler
	) {
		self.id = id
		self.event = event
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

	/// bind an action to the component id a typed dom target renders as.
	public init(
		target: some DOMTarget,
		event: HTMLEvent = .click,
		perform action: @escaping @Sendable () async throws -> Void
	) {
		self.init(id: ComponentID(target), event: event, perform: action)
	}
}

// MARK: - the inline action

/// the body an interactive control runs when it fires: nothing in, the page
/// re-renders out.
///
/// it lives beside ``ControlBinding`` because that is the shape it settles
/// into — ``ControlBinding/init(id:event:perform:)`` wraps it in the `.refresh`
/// outcome — and it is a closure type, not a router type, so the leaf holds it.
public typealias RefreshAction = @Sendable () async throws -> Void

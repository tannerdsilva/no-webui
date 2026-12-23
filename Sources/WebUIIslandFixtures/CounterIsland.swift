// MARK: - counter capability island
//
// the reference interactive island: per-region client state, a reducer, and a
// control tagged with `data-island-action`. clicking it reduces the region
// inside the artifact and re-paints it — no websocket frame, no server round
// trip. the same `body` renders the page's server-side fallback, so the first
// paint and the mounted region agree by construction.
//
// the state is the count itself (per region, seeded from the mount input), and
// the action is one payload-free verb: `counter~increment`. that is the whole
// wire — `IslandEntry.run` installs the reducer and the dispatch export, and
// the engine hands the frame to it.

import WebUIWire

/// an island whose regions hold a count the visitor can step locally.
public enum CounterIsland: InteractiveIsland {
	/// the mount input is the decimal starting count; anything else starts at 0.
	public typealias Input = String
	public typealias State = Int
	public typealias Action = CounterIslandAction

	/// the region renders the shipped sheet's frame (`island`) plus its own
	/// marker (`island--counter`), so it declares no ``Style`` of its own and
	/// the host document ships no `@layer host` rule for it.
	public typealias Styles = EmptyStyleScope

	/// the capability grant: the engine fetches `/__assets/webui-counter.<sha8>.wasm`
	/// only for a page that declares this name.
	public static let name = "counter"

	/// the region's identity as a value: the grant, the engine's lazy-fetch url
	/// for it, and the two flags. a page mounts from the handle, so the name the
	/// engine grants and the name the fixture declares are one declaration.
	public static let handle = IslandHandle(name: name)

	/// the region starts at the input's count, or 0 when it is not a number.
	public static func initialState(from input: String) -> Int {
		Int(input) ?? 0
	}

	/// the one transition: one increment per click.
	public static func reduce(_ state: inout Int, action: CounterIslandAction) {
		switch action {
		case .increment:
			state += 1
		}
	}

	/// the region: the current count and the control that steps it.
	///
	/// the button carries `data-island-action` and nothing else — no
	/// `data-component-id`, so mounting it cannot move the smoke page's
	/// interactive-component pin.
	public static func body(_ state: Int, width: Int?) -> ViewNode {
		Div(class: "island island--counter") {
			Span(id: AnchorTarget("island-counter-msg"), class: "island__msg") {
				Text("count \(state)")
			}
			Button("+1", class: "button", type: .button)
				.islandAction(CounterIslandAction.increment)
		}.viewNode
	}
}

/// the counter's one action: a payload-free `+1` verb.
///
/// the family names the control kind and the single slot names the verb, so the
/// emitted attribute is `counter~increment` and `ActionKey` splits the same
/// frame back into the case the reducer steps.
public enum CounterIslandAction: DecodableAction {
	public static let family = "counter"

	case increment

	/// the encoder half: what `.islandAction` writes into the attribute.
	public var parts: [ActionPart] {
		[ActionPart("increment")]
	}

	/// the decoder half: any other frame in this family is not modelled, and a
	/// frame that does not decode leaves the region's bytes alone.
	public init?(parts: [ActionPart]) {
		guard parts.count == 1, parts[0].decoded == "increment" else { return nil }
		self = .increment
	}
}

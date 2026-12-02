// MARK: - the host-side island test harness
//
// an island's body is a pure function of its input (and, for a resizable one,
// of the measured width), and an interactive island's reducer is a pure
// function of its state. both run on the host exactly as they run inside the
// artifact, so a test can assert the bytes the engine would patch and the
// state transition a click would cause without building or instantiating wasm.
//
// this lives in `WebUICore` rather than a test target on purpose: it is the
// public parity door a consumer's own test suite uses for its islands (the
// artifact can only run in a browser, but the logic under it is ordinary
// Swift), and the framework's fixtures dogfood it. it imports only
// `WebUIIslandWire`, so it costs a host build nothing and an island nothing at
// all (an island target never links `WebUICore`).

import WebUIIslandWire

/// in-process access to an island's body and reducer — no wasm, no engine.
public enum IslandTestHarness {
	/// the first-paint markup a static island produces for `input`.
	///
	/// this is the same `body` the artifact's `webui_render_region` export
	/// calls, and the same bytes `IslandView` embeds as a region's fallback,
	/// so a selector asserted here holds for both.
	public static func markup<I: Island>(_ type: I.Type, input: I.Input, width: Int? = nil) -> String {
		I.body(input, width: width).markup.html
	}

	/// the markup an interactive island renders from the state its mount input
	/// seeds — the region's bytes before anyone clicks.
	public static func markup<I: InteractiveIsland>(_ type: I.Type, input: I.Input, width: Int? = nil) -> String {
		I.body(I.initialState(from: input), width: width).markup.html
	}

	/// step `state` by one action, in place: the same call the artifact's
	/// `webui_dispatch_event` makes for one frame.
	public static func step<I: InteractiveIsland>(_ type: I.Type, state: inout I.State, _ action: I.Action) {
		I.reduce(&state, action: action)
	}

	/// seed the state from `input`, apply `actions` in order, and return the
	/// state plus the markup `body` produces for it.
	///
	/// this is the whole client loop a click drives — `initialState` → `reduce`
	/// × n → `body` — with no engine in the middle, which is what makes a
	/// transition assertable in-process.
	public static func reduce<I: InteractiveIsland>(
		_ type: I.Type,
		input: I.Input,
		_ actions: I.Action...,
		width: Int? = nil
	) -> (state: I.State, markup: String) {
		var state = I.initialState(from: input)
		for action in actions {
			I.reduce(&state, action: action)
		}
		return (state, I.body(state, width: width).markup.html)
	}
}

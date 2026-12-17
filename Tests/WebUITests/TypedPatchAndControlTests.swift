import Foundation
import Testing
import WebUI
import WebUIWire

// MARK: - U09: the typed patch and control surface
//
// five promises, pinned here:
//
// 1. `ComponentID` and `RegionID` carry either an 8-byte `IDToken` or the
//    legacy string, and both storages are ONE identity: `==` and `hash(into:)`
//    normalize over the rendered id, so a handler registered under a token
//    fires for the engine's string frame.
// 2. both types still fit the 24-byte ceiling the plan sets.
// 3. `ComponentID` encodes as the bare string the wire has always carried,
//    whichever storage it holds.
// 4. `FragmentPatch` and `FragmentUpdate` grow token factories and a typed
//    `before:`, beside the string doors they keep.
// 5. `ControlBinding` grows `init(id: IDToken, …)` and
//    `init(target: some DOMTarget, …)` on both outcome and perform doors.

// MARK: - fixtures

/// a typed dom-id scope of the shape a page declares.
@IDScope
private enum FixturePanel {
	case panel
	case rows
}

/// an id whose raw value is spelled verbatim, so a "readable sibling" case has
/// an id that is not `i-<base36>`.
private let readableSibling = AnchorTarget("row-2")

// MARK: - ComponentID

@Suite("TypedPatchAndControl")
struct TypedPatchAndControlTests {
	@Test("a token-backed component id equals its rendered string")
	func componentIDTokenEqualsSpelling() throws {
		let token = MintedDOMTarget("u09-component").token
		let typed = ComponentID(token)
		let spelled = try #require(ComponentID(domID: token.domID))

		#expect(typed == spelled)
		#expect(typed.value == token.domID)
		#expect(typed.hashValue == spelled.hashValue)
		// a readable id and an over-range base36 spelling are not minted ids.
		#expect(ComponentID(domID: "c0") == nil)
		#expect(ComponentID(domID: "i-zzzzzzzz") == nil)
	}

	@Test("a token-backed component id hashes into its string's slot")
	func componentIDSetMembership() throws {
		let token = MintedDOMTarget("u09-set").token
		let set: Set<ComponentID> = [ComponentID(token)]

		#expect(set.contains(try #require(ComponentID(domID: token.domID))))
		#expect(Set([ComponentID(token), try #require(ComponentID(domID: token.domID))]).count == 1)
		#expect(Set([ComponentID(token), ComponentID(seed: "u09-other")]).count == 2)
	}

	@Test("a component id from a target carries the target's token")
	func componentIDFromTarget() {
		let target = FixturePanel.panel
		#expect(ComponentID(target) == ComponentID(target.token))
		#expect(ComponentID(target).value == target.token.domID)

		// an anchor's readable slug is not a component id: the target door
		// stores the token, so the spelling is the minted `i-…` form.
		let anchor = AnchorTarget("panel")
		#expect(ComponentID(anchor) == ComponentID(anchor.token))
		#expect(ComponentID(anchor).value == anchor.token.domID)
		#expect(ComponentID(domID: "panel") == nil)
	}

	@Test("both evolved ids stay inside the 24-byte ceiling")
	func identityLayout() {
		#expect(MemoryLayout<ComponentID>.size <= 24)
		#expect(MemoryLayout<RegionID>.size <= 24)
	}

	@Test("a token-backed component id encodes as the bare wire string")
	func componentIDCodable() throws {
		let token = MintedDOMTarget("u09-codable").token
		let encoded = try JSONEncoder().encode(ComponentID(token))
		#expect(String(decoding: encoded, as: UTF8.self) == "\"\(token.domID)\"")

		let decoded = try JSONDecoder().decode(ComponentID.self, from: encoded)
		#expect(decoded == ComponentID(token))
		#expect(decoded == ComponentID(domID: token.domID))
	}

	// MARK: - RegionID

	@Test("a token-backed region id equals its rendered string")
	func regionIDTokenEqualsSpelling() throws {
		let token = MintedDOMTarget("u09-region").token
		let typed = RegionID(token)
		let spelled = try #require(RegionID(domID: token.domID))

		#expect(typed == spelled)
		#expect(typed.rawValue == token.domID)
		#expect(typed.hashValue == spelled.hashValue)
	}

	@Test("a token-backed region id hashes into its string's slot")
	func regionIDSetMembership() throws {
		let token = MintedDOMTarget("u09-region-set").token
		let set: Set<RegionID> = [RegionID(token)]

		#expect(set.contains(try #require(RegionID(domID: token.domID))))
		#expect(Set([RegionID(token), try #require(RegionID(domID: token.domID))]).count == 1)
	}

	@Test("a region id from a target spells the target's rendered id")
	func regionIDFromTarget() throws {
		let target = FixturePanel.rows
		#expect(RegionID(target) == (try #require(RegionID(domID: target.idToken))))
		#expect(RegionID(target).rawValue == target.idToken)

		// a readable id is not a region: the seed folds and the readable spelling does not decode.
		#expect(RegionID(seed: "live-turn-text").rawValue == ComponentID(seed: "live-turn-text").value)
		#expect(RegionID(domID: "live-turn-text") == nil)
	}

	// MARK: - FragmentPatch

	@Test("fragment patches construct from a token and carry its spelling")
	func fragmentPatchTokenDoors() {
		let token = MintedDOMTarget("u09-patch").token
		let empty = ViewNode.empty

		let replace = FragmentPatch.replace(token) { empty }
		let morph = FragmentPatch.morph(token, transition: true) { empty }
		let append = FragmentPatch.append(token, before: "row-2") { empty }
		let text = FragmentPatch.text(token, "done")
		let remove = FragmentPatch.remove(token)

		for patch in [replace, morph, append, text, remove] {
			#expect(patch.targetToken == token.domID)
		}

		if case .morph(let carried, _, let transition) = morph {
			#expect(carried == token.domID)
			#expect(transition == true)
		} else {
			Issue.record("morph did not carry its token")
		}

		if case .append(let carried, _, let before, _) = append {
			#expect(carried == token.domID)
			#expect(before == "row-2")
		} else {
			Issue.record("append did not carry its token")
		}

		if case .text(let carried, let value, _) = text {
			#expect(carried == token.domID)
			#expect(value == "done")
		} else {
			Issue.record("text did not carry its token")
		}
	}

	@Test("a fragment patch appends before a typed sibling target")
	func fragmentPatchTypedBefore() {
		let target = FixturePanel.panel
		let patch = FragmentPatch.append(target, before: readableSibling) {
			ViewNode.empty
		}

		if case .append(let carried, _, let before, _) = patch {
			#expect(carried == target.idToken)
			#expect(before == "row-2")
		} else {
			Issue.record("the typed before: door did not make an append patch")
		}

		let token = MintedDOMTarget("u09-patch-before").token
		let byToken = FragmentPatch.append(token, before: readableSibling) { ViewNode.empty }
		if case .append(let carried, _, let before, _) = byToken {
			#expect(carried == token.domID)
			#expect(before == "row-2")
		} else {
			Issue.record("the token + typed before door did not make an append patch")
		}
	}

	// MARK: - ControlBinding

	@Test("a control binding takes a token id")
	func controlBindingTokenDoor() {
		let token = MintedDOMTarget("u09-control").token
		let binding = ControlBinding(id: token) { _ in .fragments([]) }

		#expect(binding.id == ComponentID(token))
		#expect(binding.id?.value == token.domID)
		#expect(binding.event == .click)
	}

	@Test("a control binding takes a typed dom target")
	func controlBindingTargetDoor() {
		let target = FixturePanel.panel
		let binding = ControlBinding(target: target, event: .submit) { _ in .fragments([]) }

		#expect(binding.id == ComponentID(target.token))
		#expect(binding.event == .submit)
	}

	@Test("both typed control doors answer a performed action with refresh")
	func controlBindingPerformDoors() async throws {
		let token = MintedDOMTarget("u09-perform").token
		let byToken = ControlBinding(id: token, perform: {})
		let byTarget = ControlBinding(target: FixturePanel.rows, perform: {})

		let event = EventData(component: ComponentID(domID: token.domID)!, event: .click)
		if case .refresh = try await byToken.handler(event) {
			// the perform door wraps its body in the `.refresh` answer.
		} else {
			Issue.record("the token perform door did not answer .refresh")
		}

		if case .refresh = try await byTarget.handler(event) {
			// same answer through the target door.
		} else {
			Issue.record("the target perform door did not answer .refresh")
		}
	}

	// MARK: - FragmentUpdate

	@Test("fragment updates construct from a token and carry its spelling")
	func fragmentUpdateTokenDoors() {
		let token = MintedDOMTarget("u09-update").token

		let append = FragmentUpdate.append(token, html: "<li>x</li>", before: "row-2")
		let text = FragmentUpdate.text(token, value: "done")
		let morph = FragmentUpdate.morph(token, html: "<p>y</p>")
		let remove = FragmentUpdate.remove(token)

		#expect(append.id == token.domID)
		#expect(append.op == .append)
		#expect(append.before == "row-2")
		#expect(append.html == "<li>x</li>")

		#expect(text.id == token.domID)
		#expect(text.op == .text)
		#expect(text.text == "done")

		#expect(morph.id == token.domID)
		#expect(morph.op == .morph)

		#expect(remove.id == token.domID)
		#expect(remove.op == .remove)
	}

	@Test("a fragment update appends before a typed sibling target")
	func fragmentUpdateTypedBefore() {
		let target = FixturePanel.rows
		let update = FragmentUpdate.append(target, html: "", before: readableSibling)
		#expect(update.id == target.idToken)
		#expect(update.before == "row-2")

		let token = MintedDOMTarget("u09-update-before").token
		let byToken = FragmentUpdate.append(token, html: "", before: readableSibling)
		#expect(byToken.id == token.domID)
		#expect(byToken.before == "row-2")
	}

	@Test("a token-built update spells the frame the string factory spells")
	func fragmentUpdateMatchesStringFrame() {
		let token = MintedDOMTarget("u09-frame").token
		let typed = FragmentUpdate.append(token, html: "<li>x</li>", before: "row-2")
		let spelled = FragmentUpdate.append(id: token.domID, html: "<li>x</li>", before: "row-2")

		#expect(typed.id == spelled.id)
		#expect(typed.html == spelled.html)
		#expect(typed.op == spelled.op)
		#expect(typed.before == spelled.before)

		let json = WSOutgoing.update(fragments: [typed]).jsonText
		#expect(json.contains("\"id\":\"\(token.domID)\""))
		#expect(json.contains("\"before\":\"row-2\""))
	}

	// MARK: - the router seam

	@Test("a handler registered under a token fires for the engine's string frame")
	func tokenRegistrationAnswersStringFrame() async {
		let router = EventRouter()
		let token = MintedDOMTarget("u09-router").token

		router.register(
			outcome: { _ in .fragments([FragmentUpdate(id: "ack", html: "ok")]) },
			for: ComponentID(token)
		)

		// the wire only carries bytes: the frame names the rendered id.
		let outcome = await router.dispatch(
			EventData(component: ComponentID(domID: token.domID)!, event: .click)
		)
		#expect(outcome.fragments.map(\.id) == ["ack"])
	}
}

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
	func componentIDTokenEqualsSpelling() {
		let token = MintedDOMTarget("u09-component").token
		let typed = ComponentID(token)
		let spelled = ComponentID(token.domID)
		let literal: ComponentID = ComponentID(stringLiteral: token.domID)

		#expect(typed == spelled)
		#expect(typed.value == token.domID)
		#expect(typed.hashValue == spelled.hashValue)
		#expect(literal == typed)
	}

	@Test("a token-backed component id hashes into its string's slot")
	func componentIDSetMembership() {
		let token = MintedDOMTarget("u09-set").token
		let set: Set<ComponentID> = [ComponentID(token)]

		#expect(set.contains(ComponentID(token.domID)))
		#expect(set.contains(ComponentID(stringLiteral: token.domID))) // the literal door lands in the same slot
		#expect(Set([ComponentID(token), ComponentID(token.domID)]).count == 1)
		#expect(Set([ComponentID(token), ComponentID("u09-other")]).count == 2)
	}

	@Test("a component id from a target spells the target's rendered id")
	func componentIDFromTarget() {
		let target = FixturePanel.panel
		#expect(ComponentID(target) == ComponentID(target.idToken))
		#expect(ComponentID(target).value == target.idToken)

		// an anchor renders its slug, so the target door must follow the
		// rendered id rather than the token's opaque spelling.
		#expect(ComponentID(AnchorTarget("panel")) == ComponentID("panel"))
		#expect(ComponentID(AnchorTarget("panel")).value == "panel")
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
		#expect(decoded == ComponentID(token.domID))
	}

	// MARK: - RegionID

	@Test("a token-backed region id equals its rendered string")
	@available(*, deprecated, message: "literal-door parity probe: token, rawValue and literal spellings agree")
	func regionIDTokenEqualsSpelling() {
		let token = MintedDOMTarget("u09-region").token
		let typed = RegionID(token)
		let spelled = RegionID(rawValue: token.domID)
		let literal = RegionID(stringLiteral: token.domID)

		#expect(typed == spelled)
		#expect(typed.rawValue == token.domID)
		#expect(typed.hashValue == spelled.hashValue)
		#expect(literal == typed)
	}

	@Test("a token-backed region id hashes into its string's slot")
	@available(*, deprecated, message: "literal-door parity probe: the literal hashes into the same slot")
	func regionIDSetMembership() {
		let token = MintedDOMTarget("u09-region-set").token
		let set: Set<RegionID> = [RegionID(token)]

		#expect(set.contains(RegionID(rawValue: token.domID)))
		#expect(set.contains(RegionID(stringLiteral: token.domID)))
		#expect(Set([RegionID(token), RegionID(rawValue: token.domID)]).count == 1)
	}

	@Test("a region id from a target spells the target's rendered id")
	@available(*, deprecated, message: "literal-door parity probe: the legacy literal keeps its spelling")
	func regionIDFromTarget() {
		let target = FixturePanel.rows
		#expect(RegionID(target) == RegionID(rawValue: target.idToken))
		#expect(RegionID(target).rawValue == target.idToken)

		// the legacy literal keeps its spelling, unabridged.
		#expect(RegionID("live-turn-text").rawValue == "live-turn-text")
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

		#expect(binding.id == ComponentID(target.idToken))
		#expect(binding.event == .submit)
	}

	@Test("both typed control doors answer a performed action with refresh")
	func controlBindingPerformDoors() async throws {
		let token = MintedDOMTarget("u09-perform").token
		let byToken = ControlBinding(id: token, perform: {})
		let byTarget = ControlBinding(target: FixturePanel.rows, perform: {})

		let event = EventData(component: ComponentID(token.domID), event: .click)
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
			EventData(component: ComponentID(token.domID), event: .click)
		)
		#expect(outcome.fragments.map(\.id) == ["ack"])
	}
}

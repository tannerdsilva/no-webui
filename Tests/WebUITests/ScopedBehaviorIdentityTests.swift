import Testing
import WebUI
import WebUIWire

// `U13b` — a behaviour reference is an identity, and an identity is scoped.
//
// the five behaviour doors that take an `ElementID` (`focusReturn`,
// `focusInto`, `drawerToggle`, `skipTarget`, `scrollTo`) name *another
// declaration in the same component*. they used to spell that declaration's id
// as a `String` at the modifier's call site, so the arena never saw an identity
// to fold and a component rendered twice pointed both instances at the one
// declaration-site id — an id neither instance renders. the doors now carry the
// attribute name plus the `ElementID` (`.scopedBehavior`), and the arena's
// scoped pass resolves it exactly as it resolves `.scopedID`/`.scopedFor`.
//
// four promises, pinned here:
//
// 1. two instances of one component under two scopes ship two different
//    `data-focus-return` / `data-focus-into` / `data-drawer-toggle` /
//    `data-skip-to` / `data-scroll-to` values, and each names its own element.
// 2. every resolved value is the declaration folded into that instance's scope
//    path — the same fold `id=` takes, so a reference and the element it names
//    cannot disagree.
// 3. a root render still spells the declaration itself, so a page's existing
//    bytes do not move because a scope became expressible.
// 4. the string door, the `some DOMTarget` door, and a bag read outside the
//    arena are untouched.

// MARK: - fixtures

/// one small component: a panel named by a declaration-site id.
private func panel(_ local: ElementID) -> some View {
	Element(.div, [.scopedID(local)]) { Text("panel") }
}

/// a raw-value dom target, the absolute identity a scope must not fold.
private enum PanelTarget: String, DOMTarget {
	case rows
}

/// one behaviour door, as the attribute it ships and the modifier that ships it.
private struct Door {
	let attribute: String
	let decorate: (ElementID) -> ViewNode
}

/// the five doors this slice rescopes, in the order the register lists them.
///
/// computed rather than stored: a global `let` of a non-`Sendable` closure is
/// not concurrency-safe, and the table is a spelling, not state.
private var doors: [Door] {
	[
		Door(attribute: "data-focus-return", decorate: { panel($0).focusReturn($0) }),
		Door(attribute: "data-focus-into", decorate: { panel($0).focusInto($0) }),
		Door(attribute: "data-drawer-toggle", decorate: { panel($0).drawerToggle($0) }),
		Door(attribute: "data-skip-to", decorate: { panel($0).skipTarget($0) }),
		Door(attribute: "data-scroll-to", decorate: { panel($0).scrollTo($0) }),
	]
}

// MARK: - helpers

/// one view's served html, through the arena the server uses.
private func render(_ node: ViewNode) -> String {
	var buffer = HTMLBuffer()
	node.render(into: &buffer)
	return String(decoding: buffer.bytes, as: UTF8.self)
}

/// the value one attribute carries in `html`, or `nil` when it is absent.
private func attributeValue(_ name: String, in html: String) -> String? {
	let marker = name + "=\""
	guard let start = html.range(of: marker) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

@Suite("scoped behaviour identity")
struct ScopedBehaviorIdentityTests {

	// MARK: - two instances, two identities

	@Test("two instances of one component return focus to their own element")
	func focusReturnResolvesAgainstTheScope() {
		let local = ElementID()
		let first = render(panel(local).focusReturn(local).idScope(7))
		let second = render(panel(local).focusReturn(local).idScope(8))

		let firstTarget = attributeValue("data-focus-return", in: first)
		let secondTarget = attributeValue("data-focus-return", in: second)
		#expect(firstTarget != nil, "no data-focus-return in: \(first)")
		#expect(secondTarget != nil, "no data-focus-return in: \(second)")
		#expect(
			firstTarget != secondTarget,
			"two instances shared one data-focus-return — `.scopedBehavior` did not fold: \(first) / \(second)"
		)

		// each reference names the element its own instance rendered.
		#expect(firstTarget == attributeValue("id", in: first), "the reference did not name its own element: \(first)")
		#expect(secondTarget == attributeValue("id", in: second), "the reference did not name its own element: \(second)")

		// and that element is the declaration folded into the instance's scope,
		// not a spelling of its own.
		#expect(
			firstTarget == IDToken.root.child(7).scoped(local).domID,
			"the reference is not the scoped fold: \(first)"
		)
		#expect(
			secondTarget == IDToken.root.child(8).scoped(local).domID,
			"the reference is not the scoped fold: \(second)"
		)

		// four ids across the two instances: two declared, two rendered, no
		// collision between them.
		let ids = [attributeValue("id", in: first), attributeValue("id", in: second)].compactMap { $0 }
		#expect(ids.count == 2)
		#expect(Set(ids).count == 2, "two instances of one component collided: \(ids)")
	}

	@Test("every other behaviour door folds the same way")
	func theRemainingDoorsResolveAgainstTheScope() {
		let local = ElementID()
		for door in doors {
			let first = render(door.decorate(local).idScope(11))
			let second = render(door.decorate(local).idScope(12))
			let firstTarget = attributeValue(door.attribute, in: first)
			let secondTarget = attributeValue(door.attribute, in: second)

			#expect(firstTarget != nil, "no \(door.attribute) in: \(first)")
			#expect(secondTarget != nil, "no \(door.attribute) in: \(second)")
			#expect(
				firstTarget != secondTarget,
				"two instances shared one \(door.attribute) — `.scopedBehavior` did not fold: \(first) / \(second)"
			)
			#expect(
				firstTarget == attributeValue("id", in: first),
				"\(door.attribute) did not name its own element: \(first)"
			)
			#expect(
				secondTarget == attributeValue("id", in: second),
				"\(door.attribute) did not name its own element: \(second)"
			)
		}
	}

	// MARK: - the root keeps its bytes

	@Test("a root render still spells the declaration-site id")
	func rootRendersTheDeclaration() {
		let local = ElementID()
		for door in doors {
			let html = render(door.decorate(local))
			#expect(
				attributeValue(door.attribute, in: html) == local.domID,
				"a root render moved \(door.attribute): \(html)"
			)
			#expect(attributeValue("id", in: html) == local.domID, "a root render moved the id: \(html)")
		}
	}

	@Test("the typed door ships the string door's bytes at the root")
	func rootBytesAreUnchanged() {
		let local = ElementID()
		#expect(render(panel(local).focusReturn(local)) == render(panel(local).focusReturn(local.domID)))
		#expect(render(panel(local).focusInto(local)) == render(panel(local).focusInto(local.domID)))
		#expect(render(panel(local).drawerToggle(local)) == render(panel(local).drawerToggle(local.domID)))
		#expect(render(panel(local).skipTarget(local)) == render(panel(local).skipTarget(local.domID)))
		#expect(render(panel(local).scrollTo(local)) == render(panel(local).scrollTo(local.domID)))
	}

	// MARK: - absolute identities stay absolute

	@Test("a scope does not fold a dom target or a literal spelling")
	func absoluteIdentitiesDoNotFold() {
		let local = ElementID()
		let target = PanelTarget.rows

		let byTarget = render(panel(local).focusReturn(target).idScope(13))
		#expect(attributeValue("data-focus-return", in: byTarget) == target.idToken, "a scope moved a target: \(byTarget)")

		// a `some DOMTarget` and the same token's string form agree, inside a
		// scope as outside one: only the `ElementID` door is scope-resolved.
		#expect(
			attributeValue("data-focus-return", in: byTarget)
				== attributeValue("data-focus-return", in: render(panel(local).focusReturn(target.idToken).idScope(13)))
		)

		let byLiteral = render(panel(local).scrollTo("legacy").idScope(13))
		#expect(attributeValue("data-scroll-to", in: byLiteral) == "legacy", "a scope rewrote a literal: \(byLiteral)")
	}

	// MARK: - the case outside the arena

	@Test("the unresolved case spells the declaration id")
	func plainPairIsTheDeclaration() {
		let local = ElementID()
		let attribute = ElementAttribute.scopedBehavior(name: "data-scroll-to", local: local)

		let pair = attribute.plainPair()
		#expect(pair?.key == "data-scroll-to")
		#expect(pair?.value == local.domID, "a bag read outside the arena is not the declaration id")

		// byte-identical to the `.behavior` door it replaced, for the same id.
		#expect(attribute.parsed().map(serializeAttr).joined() == " data-scroll-to=\"\(local.domID)\"")
		#expect(
			attribute.parsed().map(serializeAttr).joined()
				== ElementAttribute.behavior(ScrollTo(id: local)).parsed().map(serializeAttr).joined()
		)
	}
}

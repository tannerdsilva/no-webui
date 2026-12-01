// the flat, `ViewNode`-returning sugar for the behavior vocabulary.
//
// a behavior is already a value (`BehaviorPrimitives.swift`); this file is the
// one-verb door that settles it onto a view's own element. each modifier is a
// typed `ElementAttribute` in the root's bag, so the markup is the same bytes
// the explicit `Element(.div, [.behavior(...)])` spelling emits — there is no
// string concatenation and no wrapper node on the way out.
//
// the presence behaviors take a `Bool` because a false branch must be a real
// no-op: a caller that threads `if isActive` through a modifier chain keeps the
// undecorated view rather than a tag carrying a marker it did not ask for.
// `scrollFollow` takes the mode instead, because `.off` is a state a region must
// be able to state — skipping it would silently keep a previous policy.

extension View {
	// MARK: - dismiss

	/// mark this element as a dismissible layer, optionally returning focus to
	/// the control that opened it.
	///
	/// the layer marker is unconditional: a dismissible element that names no
	/// layer is the plain marker, not a different consequence. the focus return
	/// travels in the same `adding` call as the marker, so both settle on one
	/// tag — a non-nil empty id is the bare `data-focus-return`, which is the
	/// element itself.
	public func dismissible(layer: String = "", focusReturn openerID: String? = nil) -> ViewNode {
		var attributes: [ElementAttribute] = [.behavior(DismissStack(layer: layer))]
		if let openerID {
			attributes.append(.behavior(FocusReturn(id: openerID)))
		}
		return viewNode.adding(attributes: attributes)
	}

	// MARK: - focus

	/// return focus to `id` after the next patch; `nil` is a no-op.
	///
	/// the optional is the point: a caller with no opener id keeps the view
	/// unmarked rather than emitting a bare attribute that would claim the
	/// element itself as the target.
	public func focusReturn(_ id: String?) -> ViewNode {
		guard let id else { return viewNode }
		return viewNode.adding(attributes: [.behavior(FocusReturn(id: id))])
	}

	/// focus `id` inside a region a patch inserted or replaced; `nil` is a no-op.
	public func focusInto(_ id: String?) -> ViewNode {
		guard let id else { return viewNode }
		return viewNode.adding(attributes: [.behavior(FocusInto(id: id))])
	}

	/// take focus when this element appears; `false` is a no-op.
	public func focusOnAppear(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		return viewNode.adding(attributes: [.behavior(FocusOnAppear())])
	}

	// MARK: - navigation

	/// copy `text` on activation; an empty text copies the element's own text.
	public func clipboard(_ text: String) -> ViewNode {
		viewNode.adding(attributes: [.behavior(Clipboard(text: text))])
	}

	/// open and close the drawer rooted at `targetID`.
	public func drawerToggle(_ targetID: String) -> ViewNode {
		viewNode.adding(attributes: [.behavior(DrawerToggle(drawerID: targetID))])
	}

	/// keep exactly one tab stop for this group; `false` is a no-op.
	public func roving(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		return viewNode.adding(attributes: [.behavior(Roving())])
	}

	/// the id a skip link moves focus to.
	public func skipTarget(_ id: String) -> ViewNode {
		viewNode.adding(attributes: [.behavior(SkipTarget(id: id))])
	}

	// MARK: - scroll

	/// state this region's follow policy; the default is `.bottom`.
	///
	/// `.off` is a real value on the wire (`data-follow="off"`), not an absence:
	/// a region that must not follow says so instead of inheriting a default.
	public func scrollFollow(_ mode: ScrollFollowMode = .bottom) -> ViewNode {
		viewNode.adding(attributes: [.behavior(ScrollFollow(mode: mode))])
	}

	/// remember this region's scroll offset under `key` across patches.
	public func scrollKey(_ key: String) -> ViewNode {
		viewNode.adding(attributes: [.behavior(ScrollKey(key: key))])
	}

	/// scroll `id` into view, with the engine's flash contract.
	public func scrollTo(_ id: String) -> ViewNode {
		viewNode.adding(attributes: [.behavior(ScrollTo(id: id))])
	}
}

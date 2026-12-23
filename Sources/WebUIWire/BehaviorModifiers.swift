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
	public consuming func dismissible(layer: String = "", focusReturn openerID: String? = nil) -> ViewNode {
		var attributes: [ElementAttribute] = [.behavior(DismissStack(layer: layer))]
		if let openerID {
			attributes.append(.behavior(FocusReturn(id: openerID)))
		}
		let node = viewNode
		_ = consume self
		return node.adding(attributes: attributes)
	}

	// MARK: - focus

	/// return focus to `id` after the next patch; `nil` is a no-op.
	///
	/// the optional is the point: a caller with no opener id keeps the view
	/// unmarked rather than emitting a bare attribute that would claim the
	/// element itself as the target.
	public consuming func focusReturn(_ id: String?) -> ViewNode {
		guard let id else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(FocusReturn(id: id))])
	}

	/// focus `id` inside a region a patch inserted or replaced; `nil` is a no-op.
	public consuming func focusInto(_ id: String?) -> ViewNode {
		guard let id else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(FocusInto(id: id))])
	}

	/// take focus when this element appears; `false` is a no-op.
	public consuming func focusOnAppear(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(FocusOnAppear())])
	}

	// MARK: - navigation

	/// copy `text` on activation; an empty text copies the element's own text.
	///
	/// `rich` adds a second representation to the clipboard (`text/html` by
	/// default, or the mime `richType` names) through one `ClipboardItem`, so a
	/// paste target that understands the richer type receives it and one that
	/// does not still receives `text/plain`.
	public consuming func clipboard(_ text: String, rich: String? = nil, richType: String = "text/html") -> ViewNode {
		var attributes: [ElementAttribute] = [.behavior(Clipboard(text: text))]
		if let rich {
			attributes.append(.behavior(ClipboardRich(payload: rich, mime: richType)))
		}
		let node = viewNode
		_ = consume self
		return node.adding(attributes: attributes)
	}

	/// open and close the drawer rooted at `targetID`.
	public consuming func drawerToggle(_ targetID: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(DrawerToggle(drawerID: targetID))])
	}

	/// keep exactly one tab stop for this group; `false` is a no-op.
	public consuming func roving(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(Roving())])
	}

	/// the id a skip link moves focus to.
	public consuming func skipTarget(_ id: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(SkipTarget(id: id))])
	}

	// MARK: - scroll

	/// state this region's follow policy; the default is `.bottom`.
	///
	/// `.off` is a real value on the wire (`data-follow="off"`), not an absence:
	/// a region that must not follow says so instead of inheriting a default.
	public consuming func scrollFollow(_ mode: ScrollFollowMode = .bottom) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ScrollFollow(mode: mode))])
	}

	/// remember this region's scroll offset under `key` across patches.
	public consuming func scrollKey(_ key: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ScrollKey(key: key))])
	}

	/// scroll `id` into view, with the engine's flash contract.
	public consuming func scrollTo(_ id: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ScrollTo(id: id))])
	}

	// MARK: - form

	/// let a textarea grow with its content; `false` is a no-op.
	public consuming func autogrow(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(Autogrow())])
	}

	/// remember this control's unsubmitted value under `key`, starting from
	/// `seed` when the server rendered one.
	///
	/// **retired (WA-13):** the draft store and the `webui-draft:` key are
	/// deleted and the shipped kernel reads neither attribute, so the emitted
	/// `data-draft-id`/`data-draft-value` are inert. the clean morph owns
	/// form-state preservation across a patch (focused keeps / dirty+server-
	/// changed adopts / dirty+server-same keeps / clean adopts); `.noRestore()`
	/// is the opt-out for a field the server must not touch. the modifier stays
	/// for source compatibility and still serializes (the vocabulary is frozen).
	public consuming func draft(id key: String, seed: String = "") -> ViewNode {
		var attributes: [ElementAttribute] = [.behavior(DraftIdentity(key: key))]
		if !seed.isEmpty {
			attributes.append(.behavior(DraftSeed(text: seed)))
		}
		let node = viewNode
		_ = consume self
		return node.adding(attributes: attributes)
	}

	/// declare this control's submit gesture; the default is `.plain`.
	///
	/// `.legacy` is the bare marker — the rule every existing page already
	/// has — while `.plain` and `.meta` are opt-ins that must carry a value.
	public consuming func submitOnEnter(_ mode: SubmitOnEnterMode = .plain) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(SubmitOnEnter(mode: mode))])
	}

	/// clear this control on a successful submit; `false` is a no-op.
	///
	/// a failed submit keeps the text: that is the one thing the reader cannot
	/// retype from memory.
	public consuming func clearOnSubmit(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ClearOnSubmit())])
	}

	/// clamp a number control to `min...max`, serialized as `min,max`.
	public consuming func numberClamp(min: Int, max: Int) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(NumberClamp(min: min, max: max))])
	}

	/// keep the reader's state out of the restore pass; `false` is a no-op.
	public consuming func noRestore(_ active: Bool = true) -> ViewNode {
		guard active else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(NoRestore())])
	}

	// MARK: - upload

	/// make this element an upload zone: where the file lands, the route that
	/// receives it, and optionally the filename template the route resolves.
	///
	/// the three attributes travel in one `adding` call and in the order
	/// `WebUIExtrasForm`'s dropzone has always emitted them — destination,
	/// template when present, route — so the fluent door and the hand-built
	/// component are byte-identical.
	public consuming func uploadZone(
		into destination: UploadDestination,
		to route: String,
		nameTemplate: UploadNameTemplate? = nil
	) -> ViewNode {
		var attributes: [ElementAttribute] = [.attribute(destination)]
		if let nameTemplate {
			attributes.append(.attribute(nameTemplate))
		}
		attributes.append(.data(name: "upload-to", value: route))
		let node = viewNode
		_ = consume self
		return node.adding(attributes: attributes)
	}

	// MARK: - selection

	/// raise a floating quote pill over a text selection inside this element.
	///
	/// the pill is the engine's: it appears while a non-collapsed selection is
	/// wholly inside the region, and activating it sends the selected text to
	/// `component` as `{payload: <text>}`. the host decides what that payload
	/// means there — a quoted-context chip, a prefilled composer.
	public consuming func selectionQuote(
		_ component: ComponentID,
		label: String = "Reply with Section"
	) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(SelectionQuote(component: component, label: label))])
	}

	// MARK: - client signal bindings

	/// bind this element's text to `path` in the client state store.
	public consuming func bindText(_ path: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(BindText(path: path))])
	}

	/// bind one attribute (`attribute`) to `path` in the client state store.
	public consuming func bindAttr(_ attribute: String, _ path: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(BindAttr(attribute: attribute, path: path))])
	}

	/// bind one inline-style property (`property`) to `path` in the client state store.
	public consuming func bindStyle(_ property: String, _ path: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(BindStyle(property: property, path: path))])
	}

	/// bind one class (`className`) to `path` in the client state store.
	public consuming func bindClass(_ className: String, _ path: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(BindClass(className: className, path: path))])
	}

	// MARK: - typed identity doors
	//
	// each string door above keeps its bytes; these take the typed identity and
	// spell it once, here. a `some DOMTarget` contributes its rendered id (an
	// anchor target's slug included), an `ElementID` its declaration-site id,
	// and a `some StorageKey` the minted client-facing key — so a call site that
	// already holds the identity never re-spells it.

	/// return focus to a dom target's rendered id after the next patch.
	public consuming func focusReturn(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(FocusReturn(id: target.idToken))])
	}

	/// return focus to a declaration-site element id after the next patch.
	///
	/// the reference is the declaration, not its spelling: the arena folds it
	/// into the render scope, so two instances of a component return focus to
	/// their own elements instead of to one declaration-site id both instances
	/// would have shipped.
	public consuming func focusReturn(_ local: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.scopedBehavior(name: FocusReturn.Attribute.name, local: local)])
	}

	/// focus a dom target's rendered id inside a region a patch replaced.
	public consuming func focusInto(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(FocusInto(id: target.idToken))])
	}

	/// focus a declaration-site element id inside a region a patch replaced.
	///
	/// the reference folds into the render scope, like `focusReturn`'s.
	public consuming func focusInto(_ local: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.scopedBehavior(name: FocusInto.Attribute.name, local: local)])
	}

	/// open and close the drawer rooted at a dom target's rendered id.
	public consuming func drawerToggle(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(DrawerToggle(drawerID: target.idToken))])
	}

	/// open and close the drawer rooted at a declaration-site element id.
	///
	/// the drawer root folds into the render scope, so two instances of a
	/// drawer flip two drawers.
	public consuming func drawerToggle(_ local: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.scopedBehavior(name: DrawerToggle.Attribute.name, local: local)])
	}

	/// the dom target a skip link moves focus to.
	public consuming func skipTarget(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(SkipTarget(id: target.idToken))])
	}

	/// the declaration-site element id a skip link moves focus to.
	///
	/// the target folds into the render scope, so a skip link names the
	/// instance's own landing element.
	public consuming func skipTarget(_ local: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.scopedBehavior(name: SkipTarget.Attribute.name, local: local)])
	}

	/// scroll a dom target's rendered id into view, with the engine's flash contract.
	public consuming func scrollTo(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ScrollTo(id: target.idToken))])
	}

	/// scroll a declaration-site element id into view.
	///
	/// the target folds into the render scope, so a scroll names this
	/// instance's element and not the declaration's.
	public consuming func scrollTo(_ local: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.scopedBehavior(name: ScrollTo.Attribute.name, local: local)])
	}

	/// remember this region's scroll offset under a typed storage key.
	public consuming func scrollKey(_ key: some StorageKey) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(ScrollKey(key: key))])
	}

	/// remember this control's unsubmitted value under a typed storage key,
	/// starting from `seed` when the server rendered one.
	///
	/// **retired (WA-13):** the draft store is deleted and the emitted
	/// `data-draft-id`/`data-draft-value` are inert in the shipped bytes; the
	/// clean morph owns form-state preservation and `.noRestore()` is the opt-out.
	public consuming func draft(id key: some StorageKey, seed: String = "") -> ViewNode {
		var attributes: [ElementAttribute] = [.behavior(DraftIdentity(key: key))]
		if !seed.isEmpty {
			attributes.append(.behavior(DraftSeed(text: seed)))
		}
		let node = viewNode
		_ = consume self
		return node.adding(attributes: attributes)
	}
}

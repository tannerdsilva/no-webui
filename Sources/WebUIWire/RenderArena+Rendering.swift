import Synchronization

extension ViewNode {

	// MARK: rendering

	/// one frame of the walk: a sibling chain to continue, an element to close,
	/// or a control-role context to restore.
	enum Frame {
		case chain([ArenaNode], Int32)
		case close
		/// restore the outer control-role context once a `.styleContext`
		/// subtree has rendered. pushed only by `.styleContext`, so a body with
		/// no contexts never pays for it beyond the enum's tag.
		case popStyleContext
		/// restore the outer identity scope — and its control ordinal — once an
		/// `.idScope` subtree has rendered. pushed only by `.idScope`, so a body
		/// with no scopes never pays for it beyond the enum's tag.
		case popScope(IDToken, UInt64)
	}

	/// the walk. one explicit frame stack — never a call per level, so depth is
	/// bounded by memory rather than by the thread's stack.
	public func render(into buffer: inout HTMLBuffer) {
		guard let chunk else { return }
#if !hasFeature(Embedded)
		var manifest: DocumentManifest? = nil
		Self.renderChunk(chunk, into: &buffer, harvesting: &manifest)
#else
		Self.renderChunk(chunk, into: &buffer)
#endif
	}

#if !hasFeature(Embedded)
	/// the walk, recording what it renders into `manifest`.
	///
	/// one pass writes the bytes and harvests the document facts
	/// (``DocumentManifest``) a page's assembly needs: the style catalogs it
	/// passed through, the islands it mounted, and whether it emitted framework
	/// markup. `nil` is the wasm path and the plain ``render(into:)`` door: no
	/// manifest, no harvest, and the bytes are exactly the ones a render with
	/// an empty manifest writes.
	///
	/// a `.styleContext` pushes an `InheritedStyleContext` frame, so the
	/// context a node renders under is an O(1) stack pop away — and
	/// `.styleScope`/`.styleContext`/`.islandMount` are all transparent: they
	/// write no bytes of their own and their children render in order.
	public func render(into buffer: inout HTMLBuffer, harvesting manifest: inout DocumentManifest?) {
		guard let chunk else { return }
		Self.renderChunk(chunk, into: &buffer, harvesting: &manifest)
	}
#endif

	/// the walk, seeded at `seedScope`.
	///
	/// a fragment re-rendered inside a scope must resolve its declaration-site
	/// ids against the scope the page rendered it under, or the ids the patch
	/// addresses would be the ones a root render would have minted. the seed is
	/// the scope the fragment's subtree sat at — `.root` is a whole page.
	public func render(into buffer: inout HTMLBuffer, seedScope: IDToken) {
		guard let chunk else { return }
#if !hasFeature(Embedded)
		var manifest: DocumentManifest? = nil
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope, harvesting: &manifest)
#else
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope)
#endif
	}

#if !hasFeature(Embedded)
	/// the walk, seeded at `seedScope`, recording what it renders into `manifest`.
	public func render(
		into buffer: inout HTMLBuffer,
		seedScope: IDToken,
		harvesting manifest: inout DocumentManifest?
	) {
		guard let chunk else { return }
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope, harvesting: &manifest)
	}

	static func renderChunk(_ chunk: ArenaChunk, into buffer: inout HTMLBuffer) {
		var manifest: DocumentManifest? = nil
		renderChunk(chunk, into: &buffer, harvesting: &manifest)
	}

	static func renderChunk(
		_ chunk: ArenaChunk,
		into buffer: inout HTMLBuffer,
		seedScope: IDToken = .root,
		harvesting manifest: inout DocumentManifest?
	) {
		let payload = chunk.snapshot()
		guard payload.rootFirst >= 0 else { return }
		var stack: [Frame] = []
		stack.reserveCapacity(32)
		stack.append(.chain(payload.nodes, payload.rootFirst))
		// the identity scope this node renders under, and how many unnamed
		// control bindings this scope has minted so far. both ride the walk's
		// own stack, so a scope at depth one is the one a node 200,000 levels
		// down reads, and no second TaskLocal is involved.
		var scope = seedScope
		var controlOrdinal: UInt64 = 0
		// every component identity this pass emits, so a repeat is reported
		// once through the environment. an island holds no storage and reports
		// nothing.
		var seenComponentIDs = ComponentIDSightings()
		// the inherited control-role contexts, innermost last: pushed on a
		// `.styleContext` entry, popped when its subtree closes. one array, so
		// 2,000 nested contexts cost 2,000 values and no recursion.
		var contexts: [InheritedStyleContext] = []
#if !hasFeature(Embedded)
		// styled-class tokens a non-harvesting raw-render site wrote that the
		// manifest had not recorded yet when it rendered: a catalog may record the
		// same style later in the pass, so the verdict waits for the walk's end.
		var lostStyledTokens: [UInt64] = []
#endif
		while let frame = stack.popLast() {
			switch frame {
			case .close:
				buffer.endElement()
			case .popStyleContext:
				contexts.removeLast()
			case .popScope(let previous, let ordinal):
				scope = previous
				controlOrdinal = ordinal
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .text(let text, let next):
					buffer.appendEscaped(text)
					push(&stack, nodes, next)
				case .trustedMarkup(let markup, _, let next):
					buffer.append(markup)
					push(&stack, nodes, next)
				case .payload(_, let next):
					// a payload contributes no bytes; it is read by `payloads(_:)`.
					push(&stack, nodes, next)
				case .rawRender(let attrs, let controls, let site, let next):
#if !hasFeature(Embedded)
					// a raw-render node's bag carries the classes its closure
					// will fold into the first tag it writes, so the walk
					// harvests it exactly as it harvests an element's bag, and
					// the site's own marks are the facts its bytes claim but no
					// bag states.
					if manifest != nil {
						Self.harvestClasses(attrs, into: &manifest)
						if site.marks.contains(.icons) {
							// an icon class is the framework's own component
							// class, so the one claim sets the pair
							// `harvestClasses` sets for a `class="icon"` token.
							manifest?.markUsesIcons()
							manifest?.markUsesDesignSystem()
						}
					}
#endif
					renderRaw(
						attrs,
						controls,
						site,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						harvesting: &manifest,
						sightings: &seenComponentIDs,
						lostStyled: &lostStyledTokens
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					push(&stack, nodes, next)
				case .element(let tag, let isVoid, let attrs, let controls, let firstChild, _, let next):
#if !hasFeature(Embedded)
					if manifest != nil { Self.harvestClasses(attrs, into: &manifest) }
#endif
					openElement(
						tag: tag,
						isVoid: isVoid,
						attributes: attrs,
						controls: controls,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					if isVoid {
						push(&stack, nodes, next)
					} else {
						// pop order: children, then the close, then the sibling
						push(&stack, nodes, next)
						stack.append(.close)
						push(&stack, nodes, firstChild)
					}
				case .subArena(let sub, let next):
					push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(let styles, let firstChild, _, let next):
					// transparent: the catalog emits no bytes, its children do.
#if !hasFeature(Embedded)
					manifest?.record(styles: styles)
#else
					_ = styles
#endif
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
				case .styleContext(let inherited, let firstChild, _, let next):
					// transparent: enter the context, render the children, and
					// restore the outer one — the pop rides the same stack, so
					// nesting costs no call.
					push(&stack, nodes, next)
					stack.append(.popStyleContext)
					contexts.append(inherited)
					push(&stack, nodes, firstChild)
				case .idScope(let salt, let firstChild, _, let next):
					// transparent: enter the scope, render the children, and
					// restore the outer one. the ordinals restart inside a scope
					// because a scope's controls are numbered within it — that is
					// what makes the same subtree mint the same ids on every
					// render, and two instances mint different ones.
					push(&stack, nodes, next)
					stack.append(.popScope(scope, controlOrdinal))
					scope = scope.child(salt)
					controlOrdinal = 0
					push(&stack, nodes, firstChild)
#if !hasFeature(Embedded)
				case .islandMount(let island, _, let resize, let firstChild, _, let next):
					// transparent: the children are the server-rendered
					// fallback the region paints before the artifact mounts.
					manifest?.record(island: island, resizes: resize)
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
#endif
				}
			}
		}
#if !hasFeature(Embedded)
		// one compile per walk, not one per scope: the sheet is built from every
		// style the walk recorded, deduplicated by token.
		manifest?.compileStyles()
		// the walk is over: a token a site left unrecorded reports only when the
		// final manifest still declares no rule for it.
		if !lostStyledTokens.isEmpty, let environment = RenderEnvironment.current {
			var lost = false
			if let manifest {
				let declared = Set(manifest.styles.map { $0.token.hash & styledTokenMask })
				if lostStyledTokens.contains(where: { !declared.contains($0) }) { lost = true }
			} else {
				lost = true
			}
			if lost { environment.lostStyledClassInRawRender("raw-render") }
		}
#endif
	}
#else
	static func renderChunk(
		_ chunk: ArenaChunk,
		into buffer: inout HTMLBuffer,
		seedScope: IDToken = .root
	) {
		let payload = chunk.snapshot()
		guard payload.rootFirst >= 0 else { return }
		var stack: [Frame] = []
		stack.reserveCapacity(32)
		stack.append(.chain(payload.nodes, payload.rootFirst))
		var scope = seedScope
		var controlOrdinal: UInt64 = 0
		var seenComponentIDs = ComponentIDSightings()
		var contexts: [InheritedStyleContext] = []
		while let frame = stack.popLast() {
			switch frame {
			case .close:
				buffer.endElement()
			case .popStyleContext:
				contexts.removeLast()
			case .popScope(let previous, let ordinal):
				scope = previous
				controlOrdinal = ordinal
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .text(let text, let next):
					buffer.appendEscaped(text)
					push(&stack, nodes, next)
				case .trustedMarkup(let markup, _, let next):
					buffer.append(markup)
					push(&stack, nodes, next)
				case .payload(_, let next):
					push(&stack, nodes, next)
				case .rawRender(let attrs, let controls, let site, let next):
					renderRaw(
						attrs,
						controls,
						site,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					push(&stack, nodes, next)
				case .element(let tag, let isVoid, let attrs, let controls, let firstChild, _, let next):
					openElement(
						tag: tag,
						isVoid: isVoid,
						attributes: attrs,
						controls: controls,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					if isVoid {
						push(&stack, nodes, next)
					} else {
						push(&stack, nodes, next)
						stack.append(.close)
						push(&stack, nodes, firstChild)
					}
				case .subArena(let sub, let next):
					push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(_, let firstChild, _, let next):
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
				case .styleContext(let inherited, let firstChild, _, let next):
					push(&stack, nodes, next)
					stack.append(.popStyleContext)
					contexts.append(inherited)
					push(&stack, nodes, firstChild)
				case .idScope(let salt, let firstChild, _, let next):
					push(&stack, nodes, next)
					stack.append(.popScope(scope, controlOrdinal))
					scope = scope.child(salt)
					controlOrdinal = 0
					push(&stack, nodes, firstChild)
				}
			}
		}
	}
#endif

	/// record every component identity `attributes` wires into `seen`, reporting
	/// a repeat through the environment's `duplicateControlID` (host-only: the
	/// walk's identity storage is an island's to skip).
	#if !hasFeature(Embedded)
	static func noteComponentIDs(_ attributes: [ElementAttribute], into seen: inout Set<UInt64>) {
		let environment = RenderEnvironment.current
		for attribute in attributes {
			guard case .wire(let wire) = attribute else { continue }
			let identity = wire.component.token.domIdentity
			if !seen.insert(identity).inserted {
				environment?.duplicateControlID(wire.component.value)
			}
		}
	}
	#endif

#if !hasFeature(Embedded)
	/// record the framework markup one element's attribute bag carries.
	///
	/// this is the typed replacement for scanning the rendered body for
	/// `class="icon"`: the walk knows the class tokens it is about to write, so
	/// it reads them off the bag instead of off the bytes. only the class bag is
	/// inspected — a `data-` value that happens to contain `icon` never counts.
	private static func harvestClasses(_ attributes: [ElementAttribute], into manifest: inout DocumentManifest?) {
		for attribute in attributes {
			switch attribute {
			case .class(let name):
				for token in name.value.split(whereSeparator: isClassTokenSeparator) {
					if token == "icon" { manifest?.markUsesIcons() }
					if isDesignSystemClassToken(token) { manifest?.markUsesDesignSystem() }
				}
			case .sheetClass(let selector):
				// the typed door stores a resolved sheet selector, so the flag is
				// the door's own meaning — no token census needed. it was invisible
				// here while the switch matched only `.class`, which meant the
				// *preferred* typed door silently dropped the flag its string twin
				// set; three wave-3 workers hit that independently.
				for token in selector.split(whereSeparator: isClassTokenSeparator) where token == "icon" {
					manifest?.markUsesIcons()
				}
				manifest?.markUsesDesignSystem()
			case .styled(let style):
				// the attribute door names a `w-…` token whose rule only exists if
				// this walk records the style. it did not, so `.styled(Style)` as an
				// attribute shipped a class with no rule behind it — the same defect
				// class as `.sheetClass` above, in the other typed door.
				manifest?.record(style: style)
			case .styleToken:
				// a bare token names a class whose rule a catalog carries: there
				// are no declarations here to record, and nothing to flag — the
				// token's spelling is not a control class the census knows.
				continue
			case .staticClass(let bytes):
				// a compile-time class list: the same token census `class=` runs,
				// read off the literal's bytes so no `String` is built for it.
				let facts = Self.staticClassFacts(bytes)
				if facts.icon { manifest?.markUsesIcons() }
				if facts.designSystem { manifest?.markUsesDesignSystem() }
			case .staticSheetClass(let bytes):
				// the `.sheetClass` twin: a class the sheet declares is a
				// design-system fact by construction, and the icon marker is the
				// same token scan.
				let facts = Self.staticClassFacts(bytes)
				if facts.icon { manifest?.markUsesIcons() }
				manifest?.markUsesDesignSystem()
			case .behavior(let name, _), .scopedBehavior(let name, _),
			     .custom(let name, _), .unsafeCustom(let name, _):
				manifest?.record(feature: ClientFeatureTable.feature(forAttributeName: name))
			case .data(let name, _):
				manifest?.record(feature: ClientFeatureTable.feature(forAttributeName: "data-" + name))
			default:
				continue
			}
		}
	}

	/// the framework facts a compile-time class list carries: whether it names
	/// the `icon` marker, and whether it names a ``ControlClass`` the sheet
	/// declares.
	///
	/// the literal's bytes are split on the class separator in place, so the
	/// census `.class` runs over a `String` costs no allocation here.
	private static func staticClassFacts(_ literal: StaticString) -> (icon: Bool, designSystem: Bool) {
		var icon = false
		var designSystem = false
		literal.withUTF8Buffer { bytes in
			var start = 0
			var index = 0
			while index <= bytes.count {
				if index == bytes.count || isClassSeparatorByte(bytes[index]) {
					if index > start {
						let token = bytes[start..<index]
						if token.elementsEqual("icon".utf8) { icon = true }
						if isDesignSystemClassBytes(token) { designSystem = true }
					}
					start = index + 1
				}
				index += 1
			}
		}
		return (icon, designSystem)
	}

	/// the bytes a `class` attribute separates its tokens with: space (0x20),
	/// tab (0x09), newline (0x0a) and carriage return (0x0d).
	///
	/// spelled as codes rather than character escapes so the comparison reads as
	/// the byte test it is.
	private static func isClassSeparatorByte(_ byte: UInt8) -> Bool {
		byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d
	}

	/// ``isDesignSystemClassToken(_:)``'s byte door — the same closed vocabulary,
	/// compared against the literal instead of a `Substring`.
	private static func isDesignSystemClassBytes(_ token: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
		for controlClass in ControlClass.allCases where controlClass.rawValue.utf8.elementsEqual(token) {
			return true
		}
		return false
	}

	/// the whitespace a `class` attribute separates its tokens with.
	private static func isClassTokenSeparator(_ character: Character) -> Bool {
		character.isWhitespace
	}

	/// whether a class token is one the design-system sheet declares.
	///
	/// the wire leaf cannot see the generated `SheetClass` catalog (it lives in
	/// `WebUIDesignSystem`, above this leaf), so the closed vocabulary it can
	/// check is ``ControlClass`` — the 17 measured control selectors — plus the
	/// `icon` marker, which is the framework's own component class. a host's own
	/// class names are never counted, so the flag means "framework markup",
	/// which is what the missing-stylesheet diagnostic asks.
	private static func isDesignSystemClassToken(_ token: Substring) -> Bool {
		for controlClass in ControlClass.allCases where controlClass.cssClass == token {
			return true
		}
		return token == "icon"
	}
#endif

	/// how many control bindings this element leaves to the scope to name.
	///
	/// an explicit id is absolute and consumes no ordinal, so a scope's
	/// ordinals count exactly the controls the walk derives an identity for.
	private static func unnamedControlCount(_ controls: [ControlBinding]) -> UInt64 {
		var count: UInt64 = 0
		for control in controls where control.id == nil { count += 1 }
		return count
	}

	private static func push(_ stack: inout [Frame], _ nodes: [ArenaNode], _ index: Int32) {
		guard index >= 0 else { return }
		stack.append(.chain(nodes, index))
	}

	/// write one element's open tag by the cheapest door its bag allows.
	///
	/// a bag with nothing in it writes the tag and no attribute text at all; a
	/// bag with one plain attribute appends that attribute's bytes straight into
	/// the buffer (`ElementAttribute.writeSingleDirect`, which declines `.aria`,
	/// `.wire` and a rejected url). everything else — a control to wire, two
	/// attributes, a multi-pair case — merges: the routing pair folds in as
	/// `incoming`, so a control's id replaces a caller-supplied duplicate rather
	/// than doubling it, and the merged list is written straight into the tag
	/// by ``HTMLBuffer/beginElementMerged(_:_:)`` instead of being serialized
	/// into one attribute `String` first.
	///
	/// every door writes the bytes `serializeAttr` would have produced, so the
	/// paths cannot drift into different html.
	private static func openElement(
		tag: Tag,
		isVoid: Bool,
		attributes: [ElementAttribute],
		controls: [ControlBinding],
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		sightings: inout ComponentIDSightings
	) {
		if controls.isEmpty {
			if attributes.isEmpty {
				if isVoid {
					buffer.voidElement(tag.rawValue)
				} else {
					buffer.beginElement(tag.rawValue)
					buffer.endOpenTag()
				}
				return
			}
			// the direct door writes one plain pair, and a scoped pair inside a
			// scope is not plain: its value is the declaration-site id folded
			// into the scope path, so it takes the resolving path below. outside
			// a scope the pair is the one the bag already spells.
			if attributes.count == 1, !(attributes[0].isScopeResolved && scope != .root),
				attributes[0].writeSingleDirect(tag: tag.rawValue, isVoid: isVoid, into: &buffer) {
				return
			}
			// the distinct-key door: one `UInt64` pass proves no key repeats, so
			// the tag is the element's own pairs in caller order and nothing is
			// folded, merged or re-ordered. `0` is "the vocabulary cannot prove
			// this key" — a caller-supplied name, a multi-pair case — and a
			// collision is a duplicate key; both fall through to the merge.
			if Self.hasDistinctFastKeys(attributes) {
				let pairs = parsedBag(attributes, scope: scope)
				if isVoid {
					if buffer.voidElementMerged(tag.rawValue, pairs) { return }
				} else if buffer.beginElementMerged(tag.rawValue, pairs) {
					return
				}
			}
		}
		let wired = wireControls(controls, on: tag.rawValue, scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		let folded = foldedBag(
			attributes,
			incoming: wired,
			scope: scope
		)
		if isVoid {
			if buffer.voidElementMerged(tag.rawValue, folded) { return }
#if hasFeature(Embedded)
			buffer.voidElement(tag.rawValue, serializedAttributeText(folded))
#else
			buffer.voidElement(tag.rawValue, folded.map(serializeAttr).joined())
#endif
		} else {
			if buffer.beginElementMerged(tag.rawValue, folded) { return }
#if hasFeature(Embedded)
			buffer.beginElement(tag.rawValue, serializedAttributeText(folded))
#else
			buffer.beginElement(tag.rawValue, folded.map(serializeAttr).joined())
#endif
			buffer.endOpenTag()
		}
	}

	/// whether every attribute in `bag` names a standard key exactly once.
	///
	/// one pass over one `UInt64`: ``ElementAttribute/fastKeyMask`` is `0` for a
	/// case whose key the vocabulary cannot prove, and two attributes that
	/// answer the same bit would spell one key twice — the very collision
	/// `mergeAttributes` exists to fold. either answer sends the element down
	/// the merge path, which writes the same bytes for a bag that needed no
	/// folding and the folded bytes for one that did.
	private static func hasDistinctFastKeys(_ bag: [ElementAttribute]) -> Bool {
		var seen: UInt64 = 0
		for attribute in bag {
			let bit = attribute.fastKeyMask
			guard bit != 0, seen & bit == 0 else { return false }
			seen |= bit
		}
		return !bag.isEmpty
	}

	/// one bag's pairs, in order, resolved against `scope`.
	private static func parsedBag(_ attributes: [ElementAttribute], scope: IDToken) -> [ParsedAttr] {
		var bag: [ParsedAttr] = []
		bag.reserveCapacity(attributes.count)
		for attribute in attributes { attribute.appendParsed(into: &bag, scope: scope) }
		return bag
	}

	/// the merged attribute list for one element: the element's own bag as
	/// `base`, then the routing pairs `wireControls` contributes as `incoming`,
	/// so a control's id replaces a caller-supplied duplicate rather than
	/// doubling it.
	///
	/// one array per side, appended in place — `appendParsed` costs no array of
	/// its own per attribute, and `mergeAttributes` consumes `base`, so the
	/// fold moves it instead of copying it.
	private static func foldedBag(
		_ attributes: [ElementAttribute],
		incoming: [ElementAttribute],
		scope: IDToken
	) -> [ParsedAttr] {
		let base = parsedBag(attributes, scope: scope)
		var incomingBag: [ParsedAttr] = []
		for attribute in incoming { attribute.appendParsed(into: &incomingBag) }
		return mergeAttributes(base: base, incoming: incomingBag)
	}

	/// every payload of type `T` in this subtree, in render order.
	///
	/// the same walk ``render(into:)`` takes — siblings through `next`,
	/// children through `firstChild`, linked chunks through `.subArena` — with
	/// collection in place of bytes. a payload inside a `.rawRender` closure is
	/// invisible here: the arena does not know what the closure holds.
	public func payloads<T: Sendable>(_ type: T.Type) -> [T] {
		guard let chunk else { return [] }
		var found: [T] = []
		let root = chunk.snapshot()
		guard root.rootFirst >= 0 else { return [] }
		var stack: [Frame] = [.chain(root.nodes, root.rootFirst)]
		while let frame = stack.popLast() {
			switch frame {
			case .close, .popStyleContext, .popScope:
				continue
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .payload(let value, let next):
					if let typed = value as? T { found.append(typed) }
					Self.push(&stack, nodes, next)
				case .element(_, _, _, _, let firstChild, _, let next):
					// children render before the next sibling, so they pop first
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
				case .subArena(let sub, let next):
					Self.push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(_, let firstChild, _, let next), .styleContext(_, let firstChild, _, let next),
					.idScope(_, let firstChild, _, let next):
					// transparent, exactly as at render: no bytes, so no node —
					// the children are visited before the next sibling.
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
#if !hasFeature(Embedded)
				case .islandMount(_, _, _, let firstChild, _, let next):
					// the children are the server-rendered fallback, so a
					// payload inside one is still in this subtree.
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
#endif
				case .text(_, let next), .trustedMarkup(_, _, let next), .rawRender(_, _, _, let next):
					Self.push(&stack, nodes, next)
				}
			}
		}
		return found
	}

	/// run a legacy view's closure with its settled attributes contributed.
	///
	/// `addAttribute` prepends, so the bag is contributed in reverse to read
	/// back in the caller's order; the settle call is what folds them into the
	/// first tag the closure writes (or wraps the text it wrote). the leading
	/// space `serializeAttr` emits is stripped: `addAttribute` is the door that
	/// owns separators, and the pre-arena modifiers contributed bare
	/// `key="value"` text — a leading space survives the unparseable-tag
	/// fallback and would double it.
	///
	/// controls mint and register AFTER the content rendered, the same post-order
	/// `EventHandlerModifier` keeps: a wrapped control must not renumber the ids
	/// its own content minted. their pairs go in reversed for the same reason
	/// the bag does — `addAttribute` prepends, so the last one added reads first.
	///
	/// the manifest is threaded into the closure, not held back: a site that
	/// renders arena content harvests into the pass already in flight, which is
	/// what keeps a catalog behind the settle wrapper visible to the sheet.
#if !hasFeature(Embedded)
	private static func renderRaw(
		_ attrs: [ElementAttribute],
		_ controls: [ControlBinding],
		_ site: RawRenderSite,
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		harvesting manifest: inout DocumentManifest?,
		sightings: inout ComponentIDSightings,
		lostStyled: inout [UInt64]
	) {
		let mark = buffer.mark
		guard !attrs.isEmpty || !controls.isEmpty else {
			site.body(&buffer, &manifest)
			reportLostStyledClass(in: buffer, after: mark, attrs: attrs, manifest: manifest, site: site, lost: &lostStyled)
			return
		}
		for parsed in parsedBag(attrs, scope: scope).reversed() {
			buffer.addAttribute(String(serializeAttr(parsed).dropFirst()))
		}
		site.body(&buffer, &manifest)
		let wired = wireControls(controls, on: "a raw-render node", scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		for wire in wired.reversed() {
			buffer.addAttribute(routingAttributeText([wire]))
		}
		buffer.settlePendingAttributes(from: mark)
		reportLostStyledClass(in: buffer, after: mark, attrs: attrs, manifest: manifest, site: site, lost: &lostStyled)
	}
#else
	private static func renderRaw(
		_ attrs: [ElementAttribute],
		_ controls: [ControlBinding],
		_ site: RawRenderSite,
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		sightings: inout ComponentIDSightings
	) {
		let mark = buffer.mark
		guard !attrs.isEmpty || !controls.isEmpty else {
			site.body(&buffer)
			return
		}
		for parsed in parsedBag(attrs, scope: scope).reversed() {
			var piece: [UInt8] = []
			appendSerializedAttr(parsed, into: &piece)
			if !piece.isEmpty { piece.removeFirst() }
			buffer.addAttribute(String(decoding: piece, as: UTF8.self))
		}
		site.body(&buffer)
		let wired = wireControls(controls, on: "a raw-render node", scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		for wire in wired.reversed() {
			buffer.addAttribute(routingAttributeText([wire]))
		}
		buffer.settlePendingAttributes(from: mark)
	}
#endif

#if !hasFeature(Embedded)
	/// the low 41 bits a ``StyleToken/cssClass`` spells in its eight base36 digits.
	private static let styledTokenMask: UInt64 = 0x0000_01ff_ffff_ffff

	/// the 41-bit value a `w-<8 base36>` class name encodes, or `nil` for a
	/// spelling that is not one.
	private static func styledTokenValue(_ token: String) -> UInt64? {
		var value: UInt64 = 0
		var digits = 0
		for byte in token.utf8 {
			guard digits >= 2 else { digits += 1; continue }
			let digit: UInt64
			switch byte {
			case 0x30...0x39: digit = UInt64(byte - 0x30)
			case 0x61...0x7a: digit = UInt64(byte - 0x61) + 10
			default: return nil
			}
			value = value &* 36 &+ digit
			digits += 1
			if digits > 10 { return nil }
		}
		return digits == 10 ? value : nil
	}

	/// report a non-harvesting raw-render site whose bytes name a `w-…` class
	/// token no rule in flight declares. host-only: an island has no environment
	/// and no sheet to miss a rule from.
	///
	/// the scan reads whole class-attribute tokens of exactly the styled shape
	/// (``HTMLBuffer/styledClassTokens(after:)``): a longer class name, or a
	/// run of text that happens to contain `w-`, is not a missing rule, so the
	/// false positives the over-approximating byte scan produced are gone.
	///
	/// the walk harvests the site's own attribute bag before rendering it, so
	/// the classes that bag contributes (a `Text`'s `.styled`/`.padding(…)`)
	/// are recorded in `manifest` and answered by the served sheet — they are
	/// not lost rules. only a token absent from the manifest's harvested styles
	/// has no rule to serve. a plain `render(into:)` pass carries no manifest;
	/// its site bag is the only declaration in flight, so its tokens are the
	/// declared set.
	private static func reportLostStyledClass(
		in buffer: HTMLBuffer,
		after mark: Int,
		attrs: [ElementAttribute],
		manifest: DocumentManifest?,
		site: RawRenderSite,
		lost: inout [UInt64]
	) {
		guard !site.harvests, let environment = RenderEnvironment.current else { return }
		let tokens = buffer.styledClassTokens(after: mark)
		guard !tokens.isEmpty else { return }
		var declared: Set<UInt64> = []
		if let manifest {
			declared.reserveCapacity(manifest.styles.count)
			for style in manifest.styles {
				declared.insert(style.token.hash & styledTokenMask)
			}
		} else {
			for attribute in attrs {
				switch attribute {
				case .styled(let style):
					declared.insert(style.token.hash & styledTokenMask)
				case .styleToken(let token):
					declared.insert(token.hash & styledTokenMask)
				default:
					continue
				}
			}
		}
		for token in tokens {
			guard let hash = styledTokenValue(token), !declared.contains(hash) else { continue }
			if manifest == nil {
				// no walk is harvesting: the site bag was the only declaration in
				// flight, so this token has no rule anywhere in the pass.
				environment.lostStyledClassInRawRender("raw-render")
				return
			}
			// a catalog later in the same walk may still record this rule; the
			// verdict is deferred until the manifest is complete.
			lost.append(hash)
		}
	}
#endif
}

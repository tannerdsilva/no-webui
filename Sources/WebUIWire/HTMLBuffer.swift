// MARK: - HTML Buffer
//
// one growable buffer for a whole render. the framework's `View.render()`
// builds one `String` per node, and the profile in
// `.hermes/plans/2026-09-28_123131-render-buffer-v2.md` shows that per-node
// allocation plus its ARC traffic is the entire cost of a page render
// (~5.7 µs per node, no symbol above 4.5%), with a second pass re-parsing the
// finished html to inject attributes. this type replaces both: elements write
// into one buffer, and attribute-contributing layers merge at open-tag time
// through the shared attribute model in `Attributes.swift`.
//
// it lives in the zero-dep leaf and imports nothing, so the wasm islands can
// render through it too.

// MARK: - Regions

/// a subtree that can be patched by id.
///
/// a region is declared by the view that renders it (`beginRegion` /
/// `endRegion` around the subtree); the buffer records only its hash, never its
/// bytes, so a session's diff state is 8 bytes per region rather than a page.
///
/// one storage, one identity, on the same rule as ``ComponentID``: the 8-byte
/// ``IDToken``, with equality and hashing over the 41 bits ``rawValue``
/// spells — a region declared by token is the same region the finished html
/// names. a readable id is not a region.
public struct RegionID: Hashable, Sendable {
	/// the one storage: the 8-byte identity.
	public let token: IDToken

	/// the id the page knows the region by: `token.domID`.
	public var rawValue: String { token.domID }

	/// a region from its 8-byte token: no heap allocation until the id renders.
	public init(_ token: IDToken) {
		self.token = token
	}

	/// a region from a runtime string seed: the seed is folded, never rendered.
	public init(seed: String) {
		self.token = IDToken(seed: seed)
	}

	/// a region from a typed dom target, spelled as that target's token renders.
	public init(_ target: some DOMTarget) {
		self.token = target.token
	}

	/// the decoded region spelling from a rendered id; `nil` for a readable id,
	/// which is not a region.
	public init?(domID: String) {
		guard let token = IDToken(domID: domID) else { return nil }
		self.token = token
	}

	// equality and hashing are over the rendered identity, never the storage case.
	public static func == (lhs: RegionID, rhs: RegionID) -> Bool {
		lhs.token.domIdentity == rhs.token.domIdentity
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(token.domIdentity)
	}
}

/// per-region hashes of a finished render: 8 bytes per region, not the html.
///
/// a differ compares two digests and asks the live buffer for the bytes of the
/// regions that changed — which is why the previous render's html is never
/// stored.
public struct RenderDigest: Sendable {
	/// region id → hash of the bytes that region rendered.
	public let regions: [RegionID: UInt64]

	public init(regions: [RegionID: UInt64]) {
		self.regions = regions
	}
}

/// fnv-1a, 64-bit, over a region's bytes.
///
/// it lives here rather than in a crypto module for three reasons: the recorder
/// must not import Foundation (the wasm islands render through this type), the
/// hash needs no secrecy (it detects change, it does not authenticate), and one
/// dependency-free function is cheaper than pulling `CryptoKit`'s
/// platform-split facade into the leaf target.
#if !hasFeature(Embedded)
@inline(__always)
private func regionHash(_ bytes: ArraySlice<UInt8>) -> UInt64 {
	var hash: UInt64 = 0xcbf2_9ce4_8422_2325
	for byte in bytes {
		hash ^= UInt64(byte)
		hash = hash &* 0x0000_0100_0000_01b3
	}
	return hash
}
#endif

/// a growable utf-8 html buffer with element framing and a pending-attribute
/// slot.
///
/// the three operations an element performs:
///
/// ```swift
/// buffer.beginElement("div", "class=\"card\"")
/// buffer.endOpenTag()                 // writes <div class="card">
/// buffer.appendEscaped(title)
/// buffer.endElement()                 // writes </div>
/// ```
///
/// and the one a modifier performs: `addAttribute(_:)`, which contributes
/// attribute text to the element that is about to open.
///
/// the buffer is the consumer-facing render target: a `View` writes into it,
/// and a `ViewModifier` observes and adjusts what its content wrote.
///
/// the modifier protocol is the marked pair: ``mark`` records a byte offset,
/// ``addAttribute(_:)`` / ``addAttributeValue(_:_:)`` contribute to the element
/// about to open, and ``settlePendingAttributes(from:)`` folds anything no
/// element drained onto the bytes since that mark — wrapping bare text in a
/// `<span>` when the content opened none.
///
/// the region door is the other pair: ``beginRegion(_:)`` /
/// ``endRegion(_:from:)`` record a hash of the bytes a subtree rendered, and
/// ``renderDigest`` hands the hashes to a differ. `RegionID` and `RenderDigest`
/// were already public, so their producers are too: a published type with no
/// reachable producer is a type nobody can use.
public struct HTMLBuffer {
	/// an open element, from `beginElement` to `endElement`.
	private struct Frame {
		let tag: String
		/// the element's own attributes, as declared at `beginElement`.
		let base: String
		/// attributes contributed by the layers wrapping this element.
		var incoming: String = ""
		var openTagWritten: Bool = false
		/// where `<tag` begins — the anchor a span fallback wraps from.
		let startOffset: Int
	}

	private var storage: [UInt8]
	/// attributes contributed before any element opened: the next
	/// `beginElement` drains them.
	private var pending: String = ""
	private var frames: [Frame] = []
#if !hasFeature(Embedded)
	/// region id → hash of the bytes that region's subtree rendered.
	///
	/// host-only: an embedded island records no regions (no island calls
	/// `beginRegion`/`endRegion`/`renderDigest`), so the dictionary storage
	/// stays out of the island artifacts.
	private var regions: [RegionID: UInt64] = [:]
#endif

	/// create an empty buffer.
	///
	/// `capacity` is a starting-size hint, not a limit: the buffer grows as views
	/// write into it.
	public init(capacity: Int = 256) {
		storage = []
		storage.reserveCapacity(capacity)
	}

	// MARK: writing

	/// raw bytes — no escaping. callers that echo data use `appendEscaped`.
	public mutating func append(_ text: String) {
		storage.append(contentsOf: text.utf8)
	}

	/// a compile-time string's bytes — the spelling for markup vocabulary the
	/// compiler already holds (a tag name, `="`, a closing `>`).
	///
	/// `StaticString` carries its bytes in the binary, so this writes them with
	/// no `String` on the path. a string literal still resolves to the `String`
	/// door above (a literal's default type is `String`), which is what makes
	/// this overload additive rather than a change of meaning at a call site.
	public mutating func append(_ text: StaticString) {
		text.withUTF8Buffer { storage.append(contentsOf: $0) }
	}

	/// `htmlEscape`d text: the safe way to write a value into content.
	public mutating func appendEscaped(_ text: String) {
		storage.append(contentsOf: htmlEscape(text).utf8)
	}

	/// `htmlEscape`'s five rewrites, applied byte-wise: the ampersand, the two
	/// angle brackets, the double quote and the apostrophe become their
	/// entities and every other byte is copied through.
	///
	/// no `String` is built on any path, so a value that needs escaping pays
	/// only for the bytes it rewrites — the gap ``appendEscapedFast(_:)`` had
	/// while its escaping branch fell back to ``appendEscaped(_:)``.
	///
	/// the escape set and the entity spellings are
	/// `writeEscapedAttributeBytes`'s, the sink every attribute value already
	/// renders through, so this door and the string door emit the same bytes.
	public mutating func appendEscapedBytes(_ bytes: some Sequence<UInt8>) {
		writeEscapedAttributeBytes(bytes, into: &storage)
	}

	/// `htmlEscape`d text, copied as one run when the text needs no escaping —
	/// the common case for an attribute value (`padding`, `card__body`,
	/// `flex-start`) — and rewritten byte-wise when it does.
	///
	/// the five characters `htmlEscape` rewrites are all ASCII, and their utf-8
	/// bytes cannot appear inside a multi-byte scalar (every continuation byte
	/// is >= 0x80), so a byte scan sees exactly what a scalar scan sees.
	///
	/// neither branch builds a `String`: the escaping branch goes through
	/// ``appendEscapedBytes(_:)`` rather than ``appendEscaped(_:)``, which is
	/// what makes this door allocation-free for a value that needs rewriting.
	package mutating func appendEscapedFast(_ text: String) {
		if text.utf8.allSatisfy({ byte in
			byte != UInt8(ascii: "&") && byte != UInt8(ascii: "<") && byte != UInt8(ascii: ">")
				&& byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "'")
		}) {
			storage.append(contentsOf: text.utf8)
		} else {
			appendEscapedBytes(text.utf8)
		}
	}

	/// append bytes verbatim (already-encoded utf-8, or genuinely binary content).
	public mutating func appendBytes(_ bytes: some Sequence<UInt8>) {
		storage.append(contentsOf: bytes)
	}

	// MARK: the byte-sink doors

	/// append a css value's bytes: the buffer as the sheet target.
	///
	/// the value owns its own spelling (``CSSWritable``), so nothing sits
	/// between it and `storage`.
	package mutating func appendWritable(_ writable: some CSSWritable) {
		writable.writeCSS(into: &storage)
	}

	/// append an html attribute's bytes: the buffer as the attribute sink.
	///
	/// the value owns its own escaping (``HTMLAttributeWritable``), so a
	/// `data-*` or `aria-*` pair reaches the tag with no intermediate `String`.
	package mutating func appendAttribute(_ writable: some HTMLAttributeWritable) {
		writable.writeAttribute(into: &storage)
	}

	// MARK: element framing

	/// open an element. `attributes` is the element's own attribute text (the
	/// same spelling the string path emits, minus the tag name); anything the
	/// wrapping layers contributed is merged in at `endOpenTag`.
	public mutating func beginElement(_ tag: String, _ attributes: String = "") {
		frames.append(Frame(tag: tag, base: attributes, startOffset: storage.count))
		// the first element to open drains the pending slot
		if !pending.isEmpty {
			frames[frames.count - 1].incoming = pending
			pending = ""
		}
	}

	/// write the opening tag: `<tag` + the merged attribute list + `>`.
	///
	/// with nothing contributed, the element's own attribute text re-emits
	/// verbatim — which is exactly what the string path wrote after the tag
	/// name, and it skips the parse/merge/serialize round trip that otherwise
	/// runs per element (measured on the reference box: that round trip cost
	/// ~25% of a page render while no contributions existed to merge, and the
	/// verbatim path is closer to the old bytes, not further from them).
	public mutating func endOpenTag() {
		precondition(!frames.isEmpty, "endOpenTag with no open element")
		precondition(!frames[frames.count - 1].openTagWritten, "endOpenTag called twice")
		let frame = frames[frames.count - 1]
		writeOpenTag(frame.tag, base: frame.base, incoming: frame.incoming)
		frames[frames.count - 1].openTagWritten = true
	}

	/// write an element that has no closing tag — `img`, `input` — as the open
	/// tag and nothing else. it drains the pending slot exactly like a framed
	/// element, and it leaves no frame behind: there is no content to close.
	public mutating func voidElement(_ tag: String, _ attributes: String = "") {
		writeOpenTag(tag, base: attributes, incoming: takePendingAttributes())
	}

	/// open an element whose single attribute is written straight into the tag.
	///
	/// the one-attribute fast path: the bytes are `serializeAttr`'s plain pair —
	/// a space, the key, `="`, the escaped value, `"` — appended without
	/// building an intermediate `String` or `[ParsedAttr]`.
	///
	/// returns `false`, writing nothing, when a contribution is already waiting:
	/// that text has to merge with the element's own attributes, which is
	/// `beginElement`/`endOpenTag`'s job.
	package mutating func beginElementDirect(_ tag: String, _ attribute: DirectAttribute) -> Bool {
		guard pending.isEmpty else { return false }
		frames.append(Frame(tag: tag, base: "", startOffset: storage.count))
		storage.append(UInt8(ascii: "<"))
		storage.append(contentsOf: tag.utf8)
		appendDirectAttribute(attribute)
		storage.append(UInt8(ascii: ">"))
		frames[frames.count - 1].openTagWritten = true
		return true
	}

	/// `voidElement`'s one-attribute fast path — no frame to pop, no attribute
	/// string, the same bytes.
	package mutating func voidElementDirect(_ tag: String, _ attribute: DirectAttribute) -> Bool {
		guard pending.isEmpty else { return false }
		storage.append(UInt8(ascii: "<"))
		storage.append(contentsOf: tag.utf8)
		appendDirectAttribute(attribute)
		storage.append(UInt8(ascii: ">"))
		return true
	}

	/// open an element whose already-merged attribute list is written straight
	/// into the tag.
	///
	/// the many-attribute door: `attributes` has been through `mergeAttributes`
	/// already, so this appends each attribute's bytes and the closing `>`
	/// rather than building the tag's whole attribute text as one `String`.
	/// `appendSerializedAttr` is what makes the bytes identical to
	/// `serializeAttr`'s, one attribute at a time.
	///
	/// returns `false`, writing nothing, when a contribution is waiting: that
	/// text has to merge with these attributes, which is
	/// ``beginElement(_:_:)`` / ``endOpenTag()``'s job.
	package mutating func beginElementMerged(_ tag: String, _ attributes: [ParsedAttr]) -> Bool {
		guard pending.isEmpty else { return false }
		frames.append(Frame(tag: tag, base: "", startOffset: storage.count))
		storage.append(UInt8(ascii: "<"))
		storage.append(contentsOf: tag.utf8)
		for attribute in attributes {
			appendSerializedAttr(attribute, into: &storage)
		}
		storage.append(UInt8(ascii: ">"))
		frames[frames.count - 1].openTagWritten = true
		return true
	}

	/// `voidElement`'s merged-attribute door — no frame to pop, the same bytes.
	package mutating func voidElementMerged(_ tag: String, _ attributes: [ParsedAttr]) -> Bool {
		guard pending.isEmpty else { return false }
		storage.append(UInt8(ascii: "<"))
		storage.append(contentsOf: tag.utf8)
		for attribute in attributes {
			appendSerializedAttr(attribute, into: &storage)
		}
		storage.append(UInt8(ascii: ">"))
		return true
	}

	/// `serializeAttr`'s plain pair as bytes: ` key="value"`, or ` key` for the
	/// bare form. the value is escaped here, at this door.
	private mutating func appendDirectAttribute(_ attribute: DirectAttribute) {
		storage.append(UInt8(ascii: " "))
		storage.append(contentsOf: attribute.key.utf8)
		guard let value = attribute.value else { return }
		storage.append(UInt8(ascii: "="))
		storage.append(UInt8(ascii: "\""))
		appendEscapedFast(value)
		storage.append(UInt8(ascii: "\""))
	}

	/// the one place an opening tag is assembled, so a framed element and a
	/// void element cannot drift.
	///
	/// it writes bytes: the tag name, its attributes and the closing `>` are
	/// appended straight into `storage`, so framing an element allocates no
	/// intermediate `String`. the two shapes are exactly the string path's:
	/// with no contribution the element's own attribute text re-emits verbatim
	/// (one separator space unless it already leads with one), and with a
	/// contribution both lists merge through the shared attribute model.
	private mutating func writeOpenTag(_ tag: String, base: String, incoming: String) {
		storage.append(UInt8(ascii: "<"))
		storage.append(contentsOf: tag.utf8)
		if incoming.isEmpty {
			if !base.isEmpty {
				if !base.hasPrefix(" ") { storage.append(UInt8(ascii: " ")) }
				storage.append(contentsOf: base.utf8)
			}
		} else {
#if hasFeature(Embedded)
			// the compact embedded fold: scan both texts byte-wise, fold through
			// the kept `mergeAttributes`, and append the bytes — the same bytes
			// `writeMergedAttributes` writes on host.
			let merged = mergeAttributes(
				base: scanAttributeBytes(base),
				incoming: scanAttributeBytes(incoming)
			)
			for attribute in merged {
				appendSerializedAttr(attribute, into: &storage)
			}
#else
			writeMergedAttributes(base: base, incoming: incoming)
#endif
		}
		storage.append(UInt8(ascii: ">"))
	}

#if !hasFeature(Embedded)
	/// append `mergeAttributes`'s output one attribute at a time.
	///
	/// `serializeAttr` already owns the quote and escape rules, so this appends
	/// its text rather than re-implementing them — the win over
	/// `mergedAttributeText` is that no whole-tag `String` is built and the
	/// pieces go straight into the buffer.
	private mutating func writeMergedAttributes(base: String, incoming: String) {
		let merged = mergeAttributes(
			base: parseAttributeString(base),
			incoming: parseAttributeString(incoming)
		)
		for attribute in merged {
			storage.append(contentsOf: serializeAttr(attribute).utf8)
		}
	}
#endif

	/// write the closing tag and pop the element.
	public mutating func endElement() {
		precondition(!frames.isEmpty, "endElement with no open element")
		let frame = frames.removeLast()
		precondition(frame.openTagWritten, "endElement before endOpenTag")
		storage.append(UInt8(ascii: "<"))
		storage.append(UInt8(ascii: "/"))
		storage.append(contentsOf: frame.tag.utf8)
		storage.append(UInt8(ascii: ">"))
	}

	// MARK: regions

	/// mark the start of `id`'s region and return the mark to hand back to
	/// `endRegion`.
	///
	/// nesting is free: an outer region's mark precedes its children's, so its
	/// hash covers every byte they wrote, including their own hashes' inputs.
	/// the recorder never writes to `storage` — rendered bytes are identical
	/// with and without regions, which is what keeps a region a pure
	/// observation.
	public mutating func beginRegion(_ id: RegionID) -> Int {
		storage.count
	}

	/// close `id`'s region, hashing everything written since `mark`.
	public mutating func endRegion(_ id: RegionID, from mark: Int) {
		precondition(mark >= 0 && mark <= storage.count, "endRegion mark out of range")
#if hasFeature(Embedded)
		// embedded records no regions: no island reads a digest, and the
		// dictionary storage would pull dictionary specializations in for
		// nothing. the mark check above is the door's only observable effect.
#else
		regions[id] = regionHash(storage[mark...])
#endif
	}

	/// the hashes recorded so far — what a differ compares against the previous
	/// render.
	public var renderDigest: RenderDigest {
#if hasFeature(Embedded)
		RenderDigest(regions: [:])
#else
		RenderDigest(regions: regions)
#endif
	}

	/// contribute attribute text.
	///
	/// it PREPENDS: a layer wrapping an element runs *before* the element
	/// renders, so the first contribution is the outermost layer — and the
	/// string path applies the outermost layer *last*, which puts its attributes
	/// last in the tag. prepending reproduces that order exactly, which is what
	/// keeps a chained `style` reading `padding:…; color:…` rather than the
	/// reverse.
	///
	/// with an element open but its tag unwritten, the text joins that element;
	/// otherwise it waits for the next element (and is still pending if the
	/// content turns out to open none — see `hasPendingAttributes`).
	public mutating func addAttribute(_ text: String) {
		if let last = frames.indices.last, !frames[last].openTagWritten {
			frames[last].incoming = frames[last].incoming.isEmpty ? text : text + " " + frames[last].incoming
		} else {
			// the separator matters: without it two valueless attributes
			// (`disabled` + `required`) would parse as one bogus key.
			pending = pending.isEmpty ? text : text + " " + pending
		}
	}

	/// contribute `name="value"`, escaping both halves. the escape happens here
	/// rather than at the call site so a contributed value cannot reach the
	/// wire unescaped.
	public mutating func addAttributeValue(_ name: String, _ value: String) {
		addAttribute("\(htmlEscape(name))=\"\(htmlEscape(value))\"")
	}

	// MARK: inspect + conclude

	/// the current byte count — the offset a modifier records before rendering
	/// content whose contributions it means to settle
	/// (`settlePendingAttributes(from:)`).
	public var mark: Int { storage.count }

	/// how many bytes have been written so far.
	public var byteCount: Int { storage.count }

	/// true when contributions are still waiting: the content that was
	/// supposed to carry them opened no element.
	public var hasPendingAttributes: Bool { !pending.isEmpty }

	/// take the undrained contributions (clearing the slot) so a caller can
	/// decide what to do with them — the string path wraps such content in a
	/// `<span>`, or drops the attributes when the content opens with `<!--`,
	/// doctype, or closing tag.
	package mutating func takePendingAttributes() -> String {
		let taken = pending
		pending = ""
		return taken
	}

	/// wrap everything written since `mark` in `<span attributes>…</span>`.
	///
	/// `attributes` is attribute text; a single separating space is inserted
	/// unless it already starts with one — the same allowance `endOpenTag`
	/// makes, so a merged attribute list (which always leads with a space) can
	/// be passed through unchanged.
	///
	/// this is the fallback for content with no element to attach attributes
	/// to. it moves the content once (`storage.insert`); that cost is bounded
	/// by the wrapped content, and the case is rare — the string path re-parses
	/// the whole document for every modifier, which is what this replaces.
	package mutating func wrapSpan(from mark: Int, attributes: String) {
		precondition(mark >= 0 && mark <= storage.count, "wrapSpan mark out of range")
		let separator = attributes.isEmpty || attributes.hasPrefix(" ") ? "" : " "
		storage.insert(contentsOf: ("<span" + separator + attributes + ">").utf8, at: mark)
		append("</span>")
	}

	/// the attribute text a bare `<span>` wrap contributes: the host's
	/// `mergedAttributeText(base: "", incoming:)`, or the embedded byte-level
	/// `mergedAttributeTextBytes` — the two are byte-identical.
	private func wrapSpanAttributes(_ attributes: String) -> String {
#if hasFeature(Embedded)
		mergedAttributeTextBytes(base: "", incoming: attributes)
#else
		mergedAttributeText(base: "", incoming: attributes)
#endif
	}

	/// the rendered bytes.
	public var bytes: [UInt8] { storage }

	// MARK: the string-path fallback

	/// apply contributions that no element drained to the bytes written since
	/// `mark`, in place — the buffer-side twin of `injectAttributes(into:_:)`,
	/// byte-for-byte:
	///
	/// - content with no `<` is wrapped as `<span attributes>…</span>`, the
	///   contributions folded exactly as sequential applications would have
	///   folded them (two styles become one declaration list, not two
	///   attributes);
	/// - content whose first tag is a closing tag, a declaration (`<!` — markup
	///   notes and doctypes), or a processing instruction (`<?`) keeps its bytes
	///   and the contributions are dropped;
	/// - otherwise the contributions merge into the first opening tag with the
	///   same `mergeAttributes` rules the string path used.
	///
	/// no content string is built and the rewrite moves only the bytes after the
	/// insertion point. a contribution reaches this fallback when the content it
	/// wrapped opened no element — because that content renders through the
	/// string path.
	///
	/// it reproduces `injectAttributes` down to its known wart: content that
	/// starts with two or more characters of text before its first tag reads the
	/// preamble as a tag name (`hi<div>…` → `<i <div …>`). that is
	/// bug-compatibility on purpose — this migration's contract is byte-identity,
	/// and the wart is pinned by tests; fixing it is its own decision.
	public mutating func settlePendingAttributes(from mark: Int) {
		precondition(mark >= 0 && mark <= storage.count, "settle mark out of range")
		let attributes = takePendingAttributes()
		guard !attributes.isEmpty else { return }

		guard let firstLessThan = storage[mark...].firstIndex(of: UInt8(ascii: "<")) else {
			wrapSpan(from: mark, attributes: wrapSpanAttributes(attributes))
			return
		}
		let afterLT = firstLessThan + 1
		guard afterLT < storage.count else {
			wrapSpan(from: mark, attributes: wrapSpanAttributes(attributes))
			return
		}
		let peek = storage[afterLT]
		guard peek != UInt8(ascii: "/"), peek != UInt8(ascii: "!"), peek != UInt8(ascii: "?") else {
			return
		}

		// quote-aware scan for the end of the opening tag
		var inQuote = false
		var quoteChar = UInt8(ascii: "\"")
		var tagEnd: Int?
		var i = afterLT
		while i < storage.count {
			let c = storage[i]
			if inQuote {
				if c == quoteChar { inQuote = false }
			} else if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
				inQuote = true
				quoteChar = c
			} else if c == UInt8(ascii: ">") {
				tagEnd = i
				break
			}
			i += 1
		}
		guard let end = tagEnd else {
			wrapSpan(from: mark, attributes: wrapSpanAttributes(attributes))
			return
		}

		// the tag runs from `mark` to `>` (or to the `/` of `/>`) — preamble
		// included, which is what the string path sliced
		let beforeEnd = end - 1
		let tagRangeEnd = storage[beforeEnd] == UInt8(ascii: "/") ? beforeEnd : end
#if hasFeature(Embedded)
		guard let parsed = scanOpeningTagBytes(Array(storage[mark..<tagRangeEnd])) else {
			// unparseable tag — the legacy append, byte-for-byte
			storage.insert(contentsOf: (" " + attributes).utf8, at: tagRangeEnd)
			return
		}

		let merged = mergeAttributes(base: parsed.attrs, incoming: scanAttributeBytes(attributes))
		var out: [UInt8] = []
		out.append(UInt8(ascii: "<"))
		out.append(contentsOf: parsed.name)
		for a in merged { appendSerializedAttr(a, into: &out) }
		storage.replaceSubrange(mark..<tagRangeEnd, with: out)
#else
		let tag = String(decoding: storage[mark..<tagRangeEnd], as: UTF8.self)

		guard let parsed = parseOpeningTag(tag) else {
			// unparseable tag — the legacy append, byte-for-byte
			storage.insert(contentsOf: (" " + attributes).utf8, at: tagRangeEnd)
			return
		}

		let merged = mergeAttributes(base: parsed.attrs, incoming: parseAttributeString(attributes))
		var out = "<" + parsed.name
		for a in merged { out += serializeAttr(a) }
		storage.replaceSubrange(mark..<tagRangeEnd, with: out.utf8)
#endif
	}

	/// the rendered html.
	public func finish() -> String {
		String(decoding: storage, as: UTF8.self)
	}

	/// the styled class tokens (`w-` + 8 base36) the bytes after `mark` name in
	/// a `class` attribute, in first-seen order.
	///
	package func styledClassTokens(after mark: Int) -> [String] {
		guard mark >= 0, mark <= storage.count else { return [] }
		var found: [String] = []
		var index = mark
		let end = storage.count
		while index < end {
			// match `class=` at `index`
			guard Self.matches(storage, at: index, ascii: Self.classAttribute) else {
				index += 1
				continue
			}
			var cursor = index + Self.classAttribute.count
			// the attribute may carry spaces around the `=`; only `=` matters here
			while cursor < end, storage[cursor] == 0x20 { cursor += 1 }
			guard cursor < end, storage[cursor] == 0x22 || storage[cursor] == 0x27 else {
				index += 1
				continue
			}
			let quote = storage[cursor]
			cursor += 1
			let valueStart = cursor
			while cursor < end, storage[cursor] != quote { cursor += 1 }
			let valueEnd = cursor
			// walk the value's whitespace-separated tokens
			var tokenStart = valueStart
			var position = valueStart
			while position <= valueEnd {
				if position == valueEnd || storage[position] == 0x20 || storage[position] == 0x09
					|| storage[position] == 0x0a || storage[position] == 0x0d
				{
					if Self.isStyledToken(storage, from: tokenStart, to: position) {
						found.append(String(decoding: storage[tokenStart..<position], as: UTF8.self))
					}
					tokenStart = position + 1
				}
				position += 1
			}
			index = cursor < end ? cursor + 1 : end
		}
		return found
	}

	private static let classAttribute: [UInt8] = [0x63, 0x6c, 0x61, 0x73, 0x73, 0x3d] // "class="

	private static func matches(_ bytes: [UInt8], at index: Int, ascii needle: [UInt8]) -> Bool {
		guard index + needle.count <= bytes.count else { return false }
		for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
			return false
		}
		return true
	}

	/// whether `bytes[start..<end]` is exactly `w-` followed by eight `[0-9a-z]`.
	private static func isStyledToken(_ bytes: [UInt8], from start: Int, to end: Int) -> Bool {
		guard end - start == 10, bytes[start] == 0x77, bytes[start + 1] == 0x2d else { return false }
		for offset in 2..<10 {
			let byte = bytes[start + offset]
			let isDigit = byte >= 0x30 && byte <= 0x39
			let isLetter = byte >= 0x61 && byte <= 0x7a
			if !isDigit && !isLetter { return false }
		}
		return true
	}
}

// MARK: - decimal digits

/// append `value`'s decimal digits, most significant first — the bytes
/// `String(value)` produces, with no `String` and no scratch array.
///
/// the digits leave the loop least significant first and each one is inserted
/// ahead of the last, so the buffer itself is the only storage. a `UInt64` is
/// at most twenty digits, so no insert moves more than nineteen bytes.
func writeDecimal(_ value: UInt64, into buffer: inout [UInt8]) {
	let start = buffer.count
	var remainder = value
	repeat {
		buffer.insert(UInt8(ascii: "0") + UInt8(remainder % 10), at: start)
		remainder /= 10
	} while remainder != 0
}

/// append a signed integer's decimal spelling: `-`, then the magnitude's digits.
///
/// the magnitude is read before the sign so `Int.min` needs no negation (which
/// would overflow), and the two agree with `String(value)` at both ends of the
/// range.
func writeDecimal(_ value: Int, into buffer: inout [UInt8]) {
	if value < 0 { buffer.append(UInt8(ascii: "-")) }
	writeDecimal(UInt64(value.magnitude), into: &buffer)
}
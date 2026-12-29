import Testing
import Foundation
import WebUI
@testable import WebUIWire

// `ElementAttribute` admits behaviors and attribute-representable values, not
// just the closed primitive vocabulary: a behavior's attribute is typed data
// in the bag, so the one `parsed()` → `mergeAttributes` → `serializeAttr`
// path emits it.
//
// the rules are the ones `AttributeRepresentable.attributeText` already
// fixed — an empty value is the bare form (`data-dismiss`, never
// `data-dismiss=""`), a non-empty value is quoted and escaped exactly once —
// now spelled as an attribute instead of a leading-space string.
//
// prove-it-fails: dropping the empty-value arm from `parsed()` turns the bare
// tests red with `data-dismiss=""`; escaping in `parsed()`'s caller turns the
// escaping test red with a raw `"` inside the value.

/// a caller-supplied value, for the escaping and duplicate-key rules.
private struct FixtureAttribute: AttributeRepresentable {
	static let name = "data-fixture"
	static let clientFeature: ClientFeatures = .core
	let value: String
}

private struct FixtureBehavior: Behavior {
	let value: String
	func attribute() -> FixtureAttribute { FixtureAttribute(value: value) }
}

// MARK: - the §2.4 conformer census

/// one row of the frozen C2 §2.4 table: the type, the token it owns and the
/// feature bit the contract assigns it. the actual values are read off the
/// compiled conformer, so a mismatch fails against the declared contract.
private struct ConformerRow {
	let type: String
	let name: String
	let expectedName: String
	let feature: ClientFeatures
	let expectedFeature: ClientFeatures
	let expectedFeatureName: String
}

private func conformerRow<T: AttributeRepresentable>(
	_ type: T.Type,
	_ name: String,
	_ feature: ClientFeatures,
	_ featureName: String
) -> ConformerRow {
	ConformerRow(
		type: String(describing: T.self),
		name: T.name,
		expectedName: name,
		feature: T.clientFeature,
		expectedFeature: feature,
		expectedFeatureName: featureName
	)
}

/// one conformer as the three leaf source files spell it.
private struct SourceConformer: Hashable {
	let type: String
	let name: String
	let feature: String
}

/// the pre-`features` stored layout, in declaration order: the mirror pins the
/// +2 B `ClientFeatures` field `DocumentManifest` gained in W1-I02.
private struct ManifestWithoutFeatures {
	var styles: [Style] = []
	private var compiledStyleBytes: [UInt8] = []
	private var compiledStyleRuleCount = 0
	var islands: [IslandDescriptor] = []
	var usesIcons: Bool = false
	var usesDesignSystem: Bool = false
	private var seenStyleTokens: Set<StyleToken> = []
}

@Suite("element behavior attributes")
struct ElementBehaviorAttributeTests {

	/// the authoritative C2 §2.4 table: 46 conformers with the exact bit each
	/// owns. core 21 · upload 2 · anchor 4 · dnd 2 · filter 4 · selection 2 ·
	/// table 1 · forms 4 · a11yExt 6 = 46 (the S-B08 kernel hooks moved
	/// data-submit-on-enter and data-focus-on-appear to the core bit; S-B09
	/// moved the kanban-reorder dnd subset — data-reorder, data-drag-source,
	/// data-drop-target, data-drop-input — to core).
	private static let conformerCensus: [ConformerRow] = [
		conformerRow(ScrollFollow.self, "data-follow", .core, "core"),
		conformerRow(ScrollKey.self, "data-scroll-key", .core, "core"),
		conformerRow(ScrollTo.self, "data-scroll-to", .core, "core"),
		conformerRow(DraftIdentity.self, "data-draft-id", .core, "core"),
		conformerRow(DraftSeed.self, "data-draft-value", .core, "core"),
		conformerRow(FocusReturn.self, "data-focus-return", .core, "core"),
		conformerRow(FocusInto.self, "data-focus-into", .a11yExt, "a11yExt"),
		conformerRow(FocusOnAppear.self, "data-focus-on-appear", .core, "core"),
		conformerRow(DismissStack.self, "data-dismiss", .core, "core"),
		conformerRow(DrawerToggle.self, "data-drawer-toggle", .forms, "forms"),
		conformerRow(Reorder.self, "data-reorder", .core, "core"),
		conformerRow(Clipboard.self, "data-copy", .dnd, "dnd"),
		conformerRow(ClipboardRich.self, "data-copy-rich", .dnd, "dnd"),
		conformerRow(TableEnhance.self, "data-table-enhance", .table, "table"),
		conformerRow(SkipTarget.self, "data-skip-to", .a11yExt, "a11yExt"),
		conformerRow(TickingLabel.self, "data-reltime", .a11yExt, "a11yExt"),
		conformerRow(ElapsedClock.self, "data-started", .a11yExt, "a11yExt"),
		conformerRow(Disclosure.self, "data-preserve-open", .core, "core"),
		conformerRow(InlineEdit.self, "data-inline-edit", .forms, "forms"),
		conformerRow(Roving.self, "data-roving", .a11yExt, "a11yExt"),
		conformerRow(Scrollspy.self, "data-scrollspy", .a11yExt, "a11yExt"),
		conformerRow(ThemeChoice.self, "data-theme-choice", .core, "core"),
		conformerRow(Autogrow.self, "data-autogrow", .forms, "forms"),
		conformerRow(SubmitOnEnter.self, "data-submit-on-enter", .core, "core"),
		conformerRow(ClearOnSubmit.self, "data-clear-on-submit", .forms, "forms"),
		conformerRow(NoRestore.self, "data-no-restore", .core, "core"),
		conformerRow(NumberClamp.self, "data-clamp", .selection, "selection"),
		conformerRow(FilterList.self, "data-filter-list", .filter, "filter"),
		conformerRow(FilterInsert.self, "data-filter-insert", .filter, "filter"),
		conformerRow(FilterTemplate.self, "data-filter-template", .filter, "filter"),
		conformerRow(FilterClear.self, "data-filter-clear", .filter, "filter"),
		conformerRow(UploadDestination.self, "data-upload-into", .upload, "upload"),
		conformerRow(UploadNameTemplate.self, "data-upload-name-template", .upload, "upload"),
		conformerRow(ReadingKeys.self, "data-reading-keys", .core, "core"),
		conformerRow(SelectionQuote.self, "data-selection-quote", .selection, "selection"),
		conformerRow(BindText.self, "data-bind-text", .core, "core"),
		conformerRow(BindAttr.self, "data-bind-attr", .core, "core"),
		conformerRow(BindStyle.self, "data-bind-style", .core, "core"),
		conformerRow(BindClass.self, "data-bind-class", .core, "core"),
		conformerRow(DragSourceAttribute.self, "data-drag-source", .core, "core"),
		conformerRow(DropTargetAttribute.self, "data-drop-target", .core, "core"),
		conformerRow(DropOrderInputAttribute.self, "data-drop-input", .core, "core"),
		conformerRow(AnchorPlacementAttribute.self, "data-anchor", .anchor, "anchor"),
		conformerRow(OverlayTriggerAttribute.self, "data-overlay-trigger", .anchor, "anchor"),
		conformerRow(OverlayHoverAttribute.self, "data-overlay-hover", .anchor, "anchor"),
		conformerRow(OverlayContextAttribute.self, "data-overlay-context", .anchor, "anchor"),
	]

	private static let conformerSourceFiles = [
		"Sources/WebUIWire/BehaviorPrimitives+FocusDismiss.swift",
		"Sources/WebUIWire/BehaviorPrimitives+Interactive.swift",
		"Sources/WebUIWire/BehaviorPrimitives.swift",
		"Sources/WebUIWire/DragDrop.swift",
		"Sources/WebUIWire/AnchorPlacement.swift",
	]

	/// every `public struct`/`enum` conforming to `AttributeRepresentable` in
	/// the three leaf files, parsed as its declaration spells it.
	private static func sourceConformers() throws -> [SourceConformer] {
		var conformers: [SourceConformer] = []
		for relative in conformerSourceFiles {
			let url = FrozenSurface.packageRoot().appendingPathComponent(relative)
			let source = try String(contentsOf: url, encoding: .utf8)
			let lines = source.components(separatedBy: "\n")
			for (index, line) in lines.enumerated() {
				let keyword: String
				if line.hasPrefix("public struct ") {
					keyword = "public struct "
				} else if line.hasPrefix("public enum ") {
					keyword = "public enum "
				} else {
					continue
				}
				guard line.contains("AttributeRepresentable") else { continue }
				let rest = line.dropFirst(keyword.count)
				let typeName = String(rest.prefix { $0 != ":" && $0 != " " && $0 != "{" })
				var name = ""
				var feature = ""
				var cursor = index + 1
				while cursor < lines.count {
					let body = lines[cursor]
					if body.hasPrefix("public struct ") || body.hasPrefix("public enum ")
						|| body.hasPrefix("extension ") || body.hasPrefix("public extension ") {
						break
					}
					if body.contains("static let name = \""), let open = body.firstIndex(of: "\"") {
						let tail = body[body.index(after: open)...]
						if let close = tail.firstIndex(of: "\"") { name = String(tail[..<close]) }
					}
					if body.contains("static let clientFeature: ClientFeatures = ."),
						let dot = body.range(of: "= .") {
						feature = String(body[dot.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
					}
					cursor += 1
				}
				conformers.append(SourceConformer(type: typeName, name: name, feature: feature))
			}
		}
		return conformers
	}

	/// the manifest one render walk of `node` produced.
	private static func harvested(_ node: ViewNode) -> DocumentManifest? {
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		node.render(into: &buffer, harvesting: &manifest)
		return manifest
	}

	/// the manifest one render walk of an element carrying `attributes` produced.
	private static func harvested(_ attributes: [ElementAttribute]) -> DocumentManifest? {
		harvested(ViewNode.element(tag: .div, attributes: attributes, children: .text("x")))
	}

	// MARK: - presence

	@Test("a behavior with an empty value is the bare attribute in the bag")
	func barePresenceInTheBag() {
		let html = Element(.div, [.id("x"), .behavior(DismissStack())]) { Text("ok") }.markup.html
		#expect(html.contains("id=\"x\" data-dismiss"), "the bare marker did not follow the id: \(html)")
		#expect(!html.contains("data-dismiss=\"\""), "an empty value must not be spelled `=\"\"`: \(html)")
	}

	@Test("an attribute-representable value with an empty value is bare too")
	func bareAttributeValueInTheBag() {
		let html = Element(.div, [.attribute(Disclosure())]) { Text("ok") }.markup.html
		#expect(html.contains(" data-preserve-open"), "the bare marker is missing: \(html)")
		#expect(!html.contains("data-preserve-open=\"\""), "an empty value must not be spelled `=\"\"`: \(html)")
	}

	// MARK: - values

	@Test("a behavior with a value is a quoted attribute")
	func behaviorValueInTheBag() {
		let html = Element(.div, [.behavior(FocusReturn(id: "btn"))]) { Text("ok") }.markup.html
		#expect(html.contains("data-focus-return=\"btn\""), "the value is missing: \(html)")
	}

	@Test("an attribute-representable value is a quoted attribute")
	func attributeRepresentableValueInTheBag() {
		let html = Element(.div, [.attribute(UploadDestination.attachments)]) { Text("ok") }.markup.html
		#expect(html.contains("data-upload-into=\"attachments\""), "the value is missing: \(html)")
	}

	@Test("a behavior value is escaped exactly once")
	func behaviorValueIsEscapedOnce() {
		let html = Element(.div, [.behavior(FixtureBehavior(value: "a\"b&c"))]) { Text("ok") }.markup.html
		#expect(html.contains("data-fixture=\"a&quot;b&amp;c\""), "the value was not escaped: \(html)")
		#expect(!html.contains("a\"b&c"), "the value escaped its quotes: \(html)")
	}

	// MARK: - the bag's own rules

	@Test("the behavior case is Hashable, so two identical entries are one")
	func behaviorCaseIsHashable() {
		let a: ElementAttribute = .behavior(name: "data-x", value: "")
		let b: ElementAttribute = .behavior(name: "data-x", value: "")
		#expect(a == b)
		#expect(Set([a, b]).count == 1)
		// a value difference is a different attribute, not a duplicate.
		#expect(Set([a, .behavior(name: "data-x", value: "v")]).count == 2)
	}

	@Test("a duplicate key keeps its first value, behavior before custom")
	func duplicateKeyKeepsTheFirstValue() {
		let html = Element(.div, [
			.behavior(DismissStack(layer: "first")),
			.custom(name: "data-dismiss", value: "later"),
		]) { Text("ok") }.markup.html
		#expect(html.contains("data-dismiss=\"first\""), "the first value did not survive: \(html)")
		#expect(!html.contains("data-dismiss=\"later\""), "a duplicate key replaced the first value: \(html)")
		#expect(html.components(separatedBy: "data-dismiss").count == 2, "the key was emitted twice: \(html)")
	}

	// MARK: - the fluent door

	@Test("View.behavior settles as the element's own attribute, byte for byte")
	func fluentBehaviorMatchesTheAttributeBag() {
		let fluent = Element(.div) { Text("x") }.behavior(DismissStack()).markup.html
		#expect(fluent == "<div data-dismiss>x</div>", "the fluent door moved the bytes: \(fluent)")

		let bag = Element(.div, [.behavior(DismissStack())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("a chained fluent behavior appends to the same element")
	func chainedFluentBehaviorsAppend() {
		let html = Element(.div) { Text("x") }
			.behavior(FocusReturn(id: "btn"))
			.behavior(DismissStack())
			.markup
			.html
		#expect(html == "<div data-focus-return=\"btn\" data-dismiss>x</div>", "chained behaviors did not settle on one tag: \(html)")
	}

	// MARK: - the client feature projection

	@Test("a behavior's client feature is its attribute's, and matches the table")
	func clientFeatureProjectsThroughBehavior() {
		#expect(FixtureAttribute.clientFeature == .core)
		#expect(FixtureBehavior.clientFeature == FixtureAttribute.clientFeature)
		#expect(NoRestore.clientFeature == ClientFeatureTable.feature(forAttributeName: NoRestore.name))
		#expect(NoRestore.clientFeature == .core)
		#expect(Reorder.clientFeature == ClientFeatureTable.feature(forAttributeName: Reorder.name))
		#expect(Reorder.clientFeature == .core)
		#expect(AnchorPlacement.clientFeature == AnchorPlacementAttribute.clientFeature)
		#expect(AnchorPlacement.clientFeature == .anchor)
		#expect(FocusInto.clientFeature == ClientFeatureTable.feature(forAttributeName: FocusInto.name))
		#expect(FocusInto.clientFeature == .a11yExt)
		#expect(DrawerToggle.clientFeature == ClientFeatureTable.feature(forAttributeName: DrawerToggle.name))
		#expect(DrawerToggle.clientFeature == .forms)
		#expect(ClientFeatureTable.feature(forAttributeName: "data-reorder") == .core)
	}

	// MARK: - the self-conforming surface

	/// the generic reader every `BehaviorModifier` is: only `Behavior` is in
	/// scope, so the feature comes from `Behavior.clientFeature`'s
	/// `Attribute.clientFeature` projection.
	private static func genericClientFeature<B: Behavior>(_ behavior: B) -> ClientFeatures {
		B.clientFeature
	}

	/// the same door for the serialized attribute — the spelling a view
	/// modifier takes.
	private static func genericSerializedAttribute<B: Behavior>(_ behavior: B) -> String {
		behavior.serializedAttribute
	}

	@Test("a self-conforming behavior's attribute() is the value itself")
	func selfConformingAttributeIsIdentity() {
		let follow = ScrollFollow(mode: .off)
		let attribute: ScrollFollow = follow.attribute()
		#expect(attribute.mode == .off)
		#expect(ScrollFollow.name == "data-follow")
		#expect(ScrollFollow.clientFeature == .core)
		#expect(attribute.value == "off")
		#expect(attribute.serializedAttribute == " data-follow=\"off\"")
		#expect(Self.genericSerializedAttribute(follow) == " data-follow=\"off\"")
		#expect(Self.genericSerializedAttribute(DismissStack()) == " data-dismiss")
		#expect(Self.genericSerializedAttribute(SubmitOnEnter(mode: .plain)) == " data-submit-on-enter=\"plain\"")
	}

	@Test("a generic Behavior reader reaches the concrete clientFeature without recursing")
	func genericClientFeatureDoesNotRecurse() {
		#expect(Self.genericClientFeature(ScrollFollow(mode: .bottom)) == .core)
		#expect(Self.genericClientFeature(FocusInto(id: "x")) == .a11yExt)
		#expect(Self.genericClientFeature(DrawerToggle(drawerID: "d")) == .forms)
		#expect(Self.genericClientFeature(SubmitOnEnter()) == .core)
		#expect(Self.genericClientFeature(ClipboardRich(payload: "hi", mime: "text/html")) == .dnd)
		// a behavior that keeps a separate attribute type still projects through it.
		#expect(Self.genericClientFeature(AnchorPlacement()) == .anchor)
	}

	// MARK: - the §2.4 conformer census

	@Test("all 46 AttributeRepresentable conformers carry the exact §2.4 feature bit")
	func conformerCensusMatchesTheContract() {
		let rows = Self.conformerCensus
		#expect(rows.count == 46)
		#expect(Set(rows.map { $0.type }).count == 46, "a conformer type repeats in the census")
		#expect(Set(rows.map { $0.expectedName }).count == 46, "a token repeats in the census")
		for row in rows {
			#expect(row.name == row.expectedName, "\(row.type).name is \(row.name), expected \(row.expectedName)")
			#expect(
				row.feature == row.expectedFeature,
				"\(row.type).clientFeature is \(row.feature.rawValue), expected .\(row.expectedFeatureName) (\(row.expectedFeature.rawValue))"
			)
			#expect(
				ClientFeatureTable.feature(forAttributeName: row.expectedName) == row.expectedFeature,
				"ClientFeatureTable[\(row.expectedName)] is \(ClientFeatureTable.feature(forAttributeName: row.expectedName).rawValue), expected .\(row.expectedFeatureName)"
			)
		}
		let counts = Dictionary(grouping: rows, by: \.expectedFeatureName).mapValues(\.count)
		let expectedCounts: [String: Int] = [
			"core": 21, "upload": 2, "anchor": 4, "dnd": 2, "filter": 4,
			"selection": 2, "table": 1, "forms": 4, "a11yExt": 6,
		]
		#expect(counts == expectedCounts)
		#expect(counts.values.reduce(0, +) == 46)
		#expect(rows.reduce(0) { $0 | Int($1.expectedFeature.rawValue) } != 0)
	}

	@Test("the three leaf files declare exactly the 46 §2.4 conformers")
	func sourceConformersMatchTheContract() throws {
		let parsed = try Self.sourceConformers()
		let actual = Set(parsed)
		let expected = Set(Self.conformerCensus.map {
			SourceConformer(type: $0.type, name: $0.expectedName, feature: $0.expectedFeatureName)
		})
		#expect(parsed.count == 46, "parsed \(parsed.count) AttributeRepresentable declarations, expected 46")
		#expect(actual.count == parsed.count, "a conformer parsed twice")
		#expect(
			actual == expected,
			"missing: \(expected.subtracting(actual).map { "\($0.type)/\($0.name)/.\($0.feature)" }.sorted().joined(separator: ", ")); extra: \(actual.subtracting(expected).map { "\($0.type)/\($0.name)/.\($0.feature)" }.sorted().joined(separator: ", "))"
		)
	}

	// MARK: - ClientFeatures (§2.1)

	@Test("ClientFeatures is a 2-byte OptionSet with twelve distinct named bits")
	func clientFeaturesIsATwoByteOptionSet() {
		#expect(MemoryLayout<ClientFeatures>.size == 2)
		#expect(MemoryLayout<ClientFeatures>.alignment == 2)
		#expect(MemoryLayout<ClientFeatures>.stride == 2)

		let named: [(String, ClientFeatures, UInt16)] = [
			("core", .core, 1 << 0),
			("islands", .islands, 1 << 1),
			("extensions", .extensions, 1 << 2),
			("upload", .upload, 1 << 3),
			("anchor", .anchor, 1 << 4),
			("dnd", .dnd, 1 << 5),
			("split", .split, 1 << 6),
			("filter", .filter, 1 << 7),
			("selection", .selection, 1 << 8),
			("table", .table, 1 << 9),
			("forms", .forms, 1 << 10),
			("a11yExt", .a11yExt, 1 << 11),
		]
		for (name, feature, raw) in named {
			#expect(feature.rawValue == raw, "\(name) rawValue is \(feature.rawValue), expected \(raw)")
			#expect(feature.rawValue.nonzeroBitCount == 1, "\(name) is not one bit")
		}
		#expect(Set(named.map { $0.1.rawValue }).count == 12, "two named features share a bit")

		// `all` is the union of the declared bits, not `UInt16.max`: unused bits stay unset.
		var union: ClientFeatures = []
		for (_, feature, _) in named { union.formUnion(feature) }
		#expect(ClientFeatures.all == union)
		#expect(ClientFeatures.all.rawValue == 0x0FFF)
		#expect(ClientFeatures.all.rawValue != UInt16.max)
		#expect(!ClientFeatures.all.contains(ClientFeatures(rawValue: 1 << 15)))

		// OptionSet bits-only semantics: `[]` is empty, union and contains answer per bit.
		var set: ClientFeatures = []
		#expect(set.isEmpty)
		#expect(!set.contains(.core))
		set.formUnion(.upload)
		set.formUnion([.dnd, .filter])
		#expect(set.contains(.upload))
		#expect(set.contains([.dnd, .filter]))
		#expect(!set.contains([.upload, .anchor]))
		#expect(set.intersection([.dnd, .table]) == .dnd)
		#expect(set.subtracting([.upload, .dnd]) == .filter)
		#expect(set.union(.core) == [.core, .upload, .dnd, .filter])
	}

	@Test("a ClientAttribute names its token and feature, and equals the generated static")
	func clientAttributeMatchesTheTable() {
		#expect(ClientAttribute.anchor.name.description == "data-anchor")
		#expect(ClientAttribute.anchor.feature == .anchor)
		#expect(ClientAttribute.anchor == ClientAttribute(name: "data-anchor", feature: .anchor))
		#expect(ClientAttribute.anchor != ClientAttribute.dismiss)
		#expect(ClientAttribute.anchor.feature == ClientFeatureTable.feature(forAttributeName: "data-anchor"))
	}

	// MARK: - DocumentManifest.features (§2.7)

	@Test("DocumentManifest.features defaults empty and record(feature:) unions")
	func manifestFeaturesRecordAndUnion() {
		var manifest = DocumentManifest()
		#expect(manifest.features == [])
		#expect(manifest.features.isEmpty)

		// an empty feature set is ignored: it never changes the recorded union.
		manifest.record(feature: [])
		#expect(manifest.features == [], "recording an empty set must leave the manifest empty")

		manifest.record(feature: .upload)
		#expect(manifest.features == .upload)
		manifest.record(feature: .upload)
		#expect(manifest.features == .upload, "recording the same feature twice is idempotent")
		manifest.record(feature: .dnd)
		#expect(manifest.features == [.upload, .dnd])
		manifest.record(feature: [])
		#expect(manifest.features == [.upload, .dnd], "recording an empty set must not clear the union")
		manifest.record(feature: [.anchor, .forms])
		#expect(manifest.features == [.upload, .dnd, .anchor, .forms])
	}

	@Test("DocumentManifest grew by exactly two bytes for features")
	func manifestSizeDeltaIsTwoBytes() {
		let delta = MemoryLayout<DocumentManifest>.size - MemoryLayout<ManifestWithoutFeatures>.size
		#expect(
			delta == 2,
			"DocumentManifest is \(MemoryLayout<DocumentManifest>.size) B against a \(MemoryLayout<ManifestWithoutFeatures>.size) B pre-features layout (delta \(delta), expected 2)"
		)
	}

	// MARK: - RenderArena harvest (§2.8)

	@Test("harvest records the client feature behind all five attribute doors")
	func harvestRecordsEveryAttributeDoor() throws {
		let doors: [(String, ElementAttribute, ClientFeatures)] = [
			(".behavior data-reorder", .behavior(name: "data-reorder", value: ""), .core),
			(".scopedBehavior data-focus-into", .scopedBehavior(name: "data-focus-into", local: ElementID()), .a11yExt),
			(".custom data-anchor", .custom(name: "data-anchor", value: ""), .anchor),
			(".unsafeCustom data-copy-rich", .unsafeCustom(name: "data-copy-rich", value: ""), .dnd),
			(".data anchor", .data(name: "anchor", value: ""), .anchor),
		]
		for (label, attribute, feature) in doors {
			let manifest = try #require(Self.harvested([attribute]), "\(label) produced no manifest")
			#expect(
				manifest.features == feature,
				"\(label) harvested \(manifest.features.rawValue), expected .\((feature.rawValue)) (\(feature.rawValue))"
			)
		}
	}

	@Test("an unknown attribute name harvests core through every door")
	func unknownAttributeHarvestsCore() throws {
		let attributes: [ElementAttribute] = [
			.behavior(name: "data-not-a-token", value: ""),
			.scopedBehavior(name: "data-not-a-token", local: ElementID()),
			.custom(name: "data-not-a-token", value: "v"),
			.unsafeCustom(name: "data-not-a-token", value: "v"),
			.data(name: "not-a-token", value: "v"),
		]
		#expect(ClientFeatureTable.feature(forAttributeName: "data-not-a-token") == .core)
		for attribute in attributes {
			let manifest = try #require(Self.harvested([attribute]))
			#expect(manifest.features == .core, "\(attribute) harvested \(manifest.features.rawValue), expected .core")
		}
	}

	@Test("a nil manifest harvest is a no-op")
	func nilManifestHarvestIsSafe() {
		let node = ViewNode.element(
			tag: .div,
			attributes: [
				.behavior(name: "data-reorder", value: "row"),
				.data(name: "anchor", value: ""),
				.custom(name: "data-split-pane", value: "1"),
			],
			children: .text("x")
		)
		var manifest: DocumentManifest? = nil
		var buffer = HTMLBuffer()
		node.render(into: &buffer, harvesting: &manifest)
		#expect(manifest == nil)
		#expect(!buffer.finish().isEmpty)
	}

	@Test("a rendered sample page's manifest.features equals the union of its emitted attributes")
	func renderedPageFeaturesEqualsEmittedUnion() throws {
		let attributes: [ElementAttribute] = [
			.behavior(name: "data-reorder", value: "row"),       // core (S-B09)
			.attribute(UploadDestination.attachments),            // upload
			.behavior(AnchorPlacement()),                         // anchor
			.behavior(ThemeChoice(mode: .dark)),                  // core
			.behavior(name: "data-table-enhance", value: "sort"), // table
			.behavior(name: "data-filter-list", value: ""),       // filter
			.behavior(name: "data-selection-quote", value: ""),   // selection
			.behavior(DrawerToggle(drawerID: "drawer")),          // forms
			.behavior(name: "data-scrollspy", value: ""),         // a11yExt
			.custom(name: "data-split-pane", value: "1"),         // split
		]
		let node = ViewNode.element(tag: .div, attributes: attributes, children: .text("x"))
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		node.render(into: &buffer, harvesting: &manifest)
		let harvested = try #require(manifest)
		let html = buffer.finish()

		// the union of the feature table's answer for every `data-*` token the
		// page actually emitted.
		let tokens = Set(html.matches(of: /data-[a-z][a-z0-9-]*/).map { String($0.output) })
		#expect(tokens.contains("data-reorder"))
		#expect(tokens.contains("data-anchor"))
		var emitted: ClientFeatures = []
		for token in tokens { emitted.formUnion(ClientFeatureTable.feature(forAttributeName: token)) }
		#expect(harvested.features == emitted, "manifest \(harvested.features.rawValue) != emitted union \(emitted.rawValue)")

		let expected: ClientFeatures = [
			.core, .upload, .anchor, .split, .filter, .selection, .table, .forms, .a11yExt,
		]
		#expect(harvested.features == expected, "manifest \(harvested.features.rawValue), expected \(expected.rawValue)")
	}
}

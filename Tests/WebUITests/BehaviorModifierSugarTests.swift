import Testing
import WebUICore

// the flat behavior modifiers are a second spelling, not a second behavior:
// each one settles the same typed attribute the explicit
// `Element(.div, [.behavior(...)])` bag settles, at depth one.
//
// so every parity test compares the two doors byte for byte, and the no-op
// tests compare against the undecorated view — an absent marker, not an empty
// one. prove-it-fails: dropping the `guard` from a presence modifier turns its
// no-op test red with a bare attribute on the tag; routing a modifier through
// `rawRender` turns the depth-one test red with a second opening tag.

@Suite("behavior modifier sugar")
struct BehaviorModifierSugarTests {

	// MARK: - dismiss

	@Test("dismissible matches the attribute bag, layer and all")
	func dismissibleMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }
			.dismissible(layer: "sheet")
			.markup
			.html
		let bag = Element(.div, [.behavior(DismissStack(layer: "sheet"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("dismissible with no layer is the bare marker")
	func dismissibleWithoutLayerIsBare() {
		let html = Element(.div) { Text("x") }.dismissible().markup.html
		#expect(html == "<div data-dismiss>x</div>", "the bare marker moved: \(html)")
		#expect(!html.contains("data-dismiss=\"\""), "an empty layer must not be spelled `=\"\"`: \(html)")
	}

	@Test("dismissible carries the layer marker and the focus return on one tag")
	func dismissibleCarriesBothOnOneTag() {
		let html = Element(.div) { Text("x") }
			.dismissible(focusReturn: "btn")
			.markup
			.html
		#expect(html.contains(" data-dismiss"), "the layer marker is missing: \(html)")
		#expect(html.contains("data-focus-return=\"btn\""), "the focus return is missing: \(html)")
		#expect(html.components(separatedBy: "<div").count == 2, "both attributes did not settle on one tag: \(html)")

		let bag = Element(.div, [.behavior(DismissStack()), .behavior(FocusReturn(id: "btn"))]) { Text("x") }.markup.html
		#expect(html == bag, "the two doors disagree: \(html) vs \(bag)")
	}

	@Test("dismissible with an empty focus return emits the bare attribute")
	func dismissibleWithEmptyFocusReturnIsBare() {
		let html = Element(.div) { Text("x") }
			.dismissible(focusReturn: "")
			.markup
			.html
		#expect(html == "<div data-dismiss data-focus-return>x</div>", "the bare focus return moved: \(html)")
	}

	// MARK: - focus

	@Test("focusReturn matches the attribute bag")
	func focusReturnMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.focusReturn("btn").markup.html
		let bag = Element(.div, [.behavior(FocusReturn(id: "btn"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-focus-return=\"btn\">x</div>", "the value moved: \(fluent)")
	}

	@Test("focusReturn(nil) is a no-op")
	func focusReturnNilIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.focusReturn(nil).markup.html
		#expect(guarded == plain, "nil decorated the view: \(guarded) vs \(plain)")
		#expect(guarded == "<div>x</div>", "the undecorated view moved: \(guarded)")
	}

	@Test("focusReturn(\"\") emits the bare attribute")
	func focusReturnEmptyIsBare() {
		let html = Element(.div) { Text("x") }.focusReturn("").markup.html
		#expect(html == "<div data-focus-return>x</div>", "the bare attribute moved: \(html)")
	}

	@Test("focusInto matches the attribute bag")
	func focusIntoMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.focusInto("field").markup.html
		let bag = Element(.div, [.behavior(FocusInto(id: "field"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("focusInto(nil) is a no-op")
	func focusIntoNilIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.focusInto(nil).markup.html
		#expect(guarded == plain, "nil decorated the view: \(guarded) vs \(plain)")
	}

	@Test("focusInto(\"\") emits the bare attribute")
	func focusIntoEmptyIsBare() {
		let html = Element(.div) { Text("x") }.focusInto("").markup.html
		#expect(html == "<div data-focus-into>x</div>", "the bare attribute moved: \(html)")
	}

	@Test("focusOnAppear matches the attribute bag")
	func focusOnAppearMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.focusOnAppear().markup.html
		let bag = Element(.div, [.behavior(FocusOnAppear())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-focus-on-appear>x</div>", "the bare attribute moved: \(fluent)")
	}

	@Test("focusOnAppear(false) is a no-op")
	func focusOnAppearFalseIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.focusOnAppear(false).markup.html
		#expect(guarded == plain, "false decorated the view: \(guarded) vs \(plain)")
	}

	// MARK: - navigation

	@Test("clipboard matches the attribute bag")
	func clipboardMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.clipboard("copied").markup.html
		let bag = Element(.div, [.behavior(Clipboard(text: "copied"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("clipboard(\"\") is the bare attribute, not a no-op")
	func clipboardEmptyIsBare() {
		let html = Element(.div) { Text("x") }.clipboard("").markup.html
		#expect(html == "<div data-copy>x</div>", "the bare copy marker moved: \(html)")
	}

	@Test("drawerToggle maps the target to the drawer id")
	func drawerToggleMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.drawerToggle("nav-drawer").markup.html
		let bag = Element(.div, [.behavior(DrawerToggle(drawerID: "nav-drawer"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-drawer-toggle=\"nav-drawer\">x</div>", "the id moved: \(fluent)")
	}

	@Test("roving matches the attribute bag")
	func rovingMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.roving().markup.html
		let bag = Element(.div, [.behavior(Roving())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-roving>x</div>", "the bare attribute moved: \(fluent)")
	}

	@Test("roving(false) is a no-op")
	func rovingFalseIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.roving(false).markup.html
		#expect(guarded == plain, "false decorated the view: \(guarded) vs \(plain)")
	}

	@Test("skipTarget matches the attribute bag")
	func skipTargetMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.skipTarget("main").markup.html
		let bag = Element(.div, [.behavior(SkipTarget(id: "main"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	// MARK: - scroll

	@Test("scrollFollow defaults to bottom and matches the attribute bag")
	func scrollFollowDefaultsToBottom() {
		let fluent = Element(.div) { Text("x") }.scrollFollow().markup.html
		let bag = Element(.div, [.behavior(ScrollFollow(mode: .bottom))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-follow=\"bottom\">x</div>", "the default mode moved: \(fluent)")
	}

	@Test("scrollFollow(.off) emits the off value, not an absence")
	func scrollFollowOffIsAValue() {
		let html = Element(.div) { Text("x") }.scrollFollow(.off).markup.html
		#expect(html == "<div data-follow=\"off\">x</div>", ".off did not reach the wire: \(html)")
	}

	@Test("scrollKey matches the attribute bag")
	func scrollKeyMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.scrollKey("feed").markup.html
		let bag = Element(.div, [.behavior(ScrollKey(key: "feed"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("scrollTo matches the attribute bag")
	func scrollToMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.scrollTo("tail").markup.html
		let bag = Element(.div, [.behavior(ScrollTo(id: "tail"))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	// MARK: - depth and chaining

	@Test("a modifier renders exactly one opening tag")
	func settlesAtDepthOne() {
		let html = Element(.div) { Text("x") }.dismissible(layer: "sheet").markup.html
		#expect(html.components(separatedBy: "<div").count == 2, "the modifier added a wrapper: \(html)")
		#expect(html == "<div data-dismiss=\"sheet\">x</div>", "the bytes moved: \(html)")
	}

	@Test("chained modifiers accumulate on the same tag")
	func chainedModifiersAccumulate() {
		let fluent = Element(.div) { Text("x") }
			.scrollKey("feed")
			.scrollFollow()
			.roving()
			.markup
			.html
		let bag = Element(.div, [
			.behavior(ScrollKey(key: "feed")),
			.behavior(ScrollFollow(mode: .bottom)),
			.behavior(Roving()),
		]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-scroll-key=\"feed\" data-follow=\"bottom\" data-roving>x</div>", "chained modifiers did not settle on one tag: \(fluent)")
		#expect(fluent.components(separatedBy: "<div").count == 2, "a chain added a wrapper: \(fluent)")
	}

	// MARK: - form

	@Test("autogrow matches the attribute bag")
	func autogrowMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.autogrow().markup.html
		let bag = Element(.div, [.behavior(Autogrow())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-autogrow>x</div>", "the bare attribute moved: \(fluent)")
	}

	@Test("autogrow(false) is a no-op")
	func autogrowFalseIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.autogrow(false).markup.html
		#expect(guarded == plain, "false decorated the view: \(guarded) vs \(plain)")
		#expect(guarded == "<div>x</div>", "the undecorated view moved: \(guarded)")
	}

	@Test("draft matches the identity and seed bag")
	func draftMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.draft(id: "s1", seed: "hello").markup.html
		let bag = Element(.div, [
			.behavior(DraftIdentity(key: "s1")),
			.behavior(DraftSeed(text: "hello")),
		]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-draft-id=\"s1\" data-draft-value=\"hello\">x</div>", "the bytes moved: \(fluent)")
	}

	@Test("draft with an empty seed omits the seed attribute")
	func draftEmptySeedOmitsTheValue() {
		let html = Element(.div) { Text("x") }.draft(id: "s1").markup.html
		#expect(html == "<div data-draft-id=\"s1\">x</div>", "an empty seed shipped a value: \(html)")
		#expect(!html.contains("data-draft-value"), "an empty seed shipped the seed attribute: \(html)")
	}

	@Test("submitOnEnter defaults to plain and matches the attribute bag")
	func submitOnEnterDefaultsToPlain() {
		let fluent = Element(.div) { Text("x") }.submitOnEnter().markup.html
		let bag = Element(.div, [.behavior(SubmitOnEnter(mode: .plain))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-submit-on-enter=\"plain\">x</div>", "the default mode moved: \(fluent)")
	}

	@Test("submitOnEnter(.legacy) keeps the attribute bare")
	func submitOnEnterLegacyIsBare() {
		let fluent = Element(.div) { Text("x") }.submitOnEnter(.legacy).markup.html
		let bag = Element(.div, [.behavior(SubmitOnEnter())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-submit-on-enter>x</div>", "the legacy form grew a value: \(fluent)")
	}

	@Test("submitOnEnter(.meta) carries the value")
	func submitOnEnterMetaIsValued() {
		let html = Element(.div) { Text("x") }.submitOnEnter(.meta).markup.html
		#expect(html == "<div data-submit-on-enter=\"meta\">x</div>", "the meta mode moved: \(html)")
	}

	@Test("clearOnSubmit matches the attribute bag")
	func clearOnSubmitMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.clearOnSubmit().markup.html
		let bag = Element(.div, [.behavior(ClearOnSubmit())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-clear-on-submit>x</div>", "the bare attribute moved: \(fluent)")
	}

	@Test("clearOnSubmit(false) is a no-op")
	func clearOnSubmitFalseIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.clearOnSubmit(false).markup.html
		#expect(guarded == plain, "false decorated the view: \(guarded) vs \(plain)")
	}

	@Test("numberClamp serializes the range as min,max")
	func numberClampMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.numberClamp(min: 0, max: 10).markup.html
		let bag = Element(.div, [.behavior(NumberClamp(min: 0, max: 10))]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-clamp=\"0,10\">x</div>", "the range moved: \(fluent)")
	}

	@Test("noRestore matches the attribute bag")
	func noRestoreMatchesTheBag() {
		let fluent = Element(.div) { Text("x") }.noRestore().markup.html
		let bag = Element(.div, [.behavior(NoRestore())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent == "<div data-no-restore>x</div>", "the bare attribute moved: \(fluent)")
	}

	@Test("noRestore(false) is a no-op")
	func noRestoreFalseIsANoOp() {
		let plain = Element(.div) { Text("x") }.markup.html
		let guarded = Element(.div) { Text("x") }.noRestore(false).markup.html
		#expect(guarded == plain, "false decorated the view: \(guarded) vs \(plain)")
	}

	// MARK: - upload

	@Test("uploadZone emits the destination, template, and route in order on one tag")
	func uploadZoneMatchesTheBag() {
		let template = UploadNameTemplate(template: "{name}-{seq}.{ext}")
		let fluent = Element(.div) { Text("x") }
			.uploadZone(into: .attachments, to: "/upload", nameTemplate: template)
			.markup
			.html
		let bag = Element(.div, [
			.attribute(UploadDestination.attachments),
			.attribute(template),
			.data(name: "upload-to", value: "/upload"),
		]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(
			fluent == "<div data-upload-into=\"attachments\" data-upload-name-template=\"{name}-{seq}.{ext}\" data-upload-to=\"/upload\">x</div>",
			"the documented order moved: \(fluent)"
		)
		#expect(fluent.components(separatedBy: "<div").count == 2, "the modifiers added a wrapper: \(fluent)")
	}

	@Test("uploadZone without a template omits the template attribute")
	func uploadZoneWithoutTemplate() {
		let html = Element(.div) { Text("x") }.uploadZone(into: .folder(path: "docs"), to: "/upload").markup.html
		#expect(html == "<div data-upload-into=\"docs\" data-upload-to=\"/upload\">x</div>", "the folder spelling moved: \(html)")
	}

	// MARK: - composite

	@Test("the ComposerText set accumulates on one tag with zero wrappers")
	func composerTextSetAccumulatesOnOneTag() {
		let fluent = Element(.div) { Text("x") }
			.autogrow()
			.draft(id: "s1", seed: "draft")
			.submitOnEnter(.plain)
			.clearOnSubmit()
			.focusOnAppear()
			.markup
			.html
		let bag = Element(.div, [
			.behavior(Autogrow()),
			.behavior(DraftIdentity(key: "s1")),
			.behavior(DraftSeed(text: "draft")),
			.behavior(SubmitOnEnter(mode: .plain)),
			.behavior(ClearOnSubmit()),
			.behavior(FocusOnAppear()),
		]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
		#expect(fluent.components(separatedBy: "<div").count == 2, "the chain added a wrapper: \(fluent)")
		for marker in [
			"data-autogrow",
			"data-draft-id=\"s1\"",
			"data-draft-value=\"draft\"",
			"data-submit-on-enter=\"plain\"",
			"data-clear-on-submit",
			"data-focus-on-appear",
		] {
			#expect(fluent.contains(marker), "\(marker) is missing: \(fluent)")
		}
	}

	@Test("the UploadZone set keeps its attributes on one tag")
	func uploadZoneSetStaysFlat() {
		let template = UploadNameTemplate(template: "{name}.{ext}")
		let html = Element(.div) { Text("x") }
			.numberClamp(min: 1, max: 5)
			.uploadZone(into: .folder(path: "docs"), to: "/upload", nameTemplate: template)
			.markup
			.html
		#expect(html.components(separatedBy: "<div").count == 2, "the chain added a wrapper: \(html)")
		#expect(
			html.hasPrefix("<div data-clamp=\"1,5\" data-upload-into=\"docs\" data-upload-name-template=\"{name}.{ext}\" data-upload-to=\"/upload\">"),
			"the attribute set moved: \(html)"
		)
	}
}

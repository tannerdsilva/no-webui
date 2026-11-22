import Testing
import WebUI
import WebUIDesignSystem

// the five-component sweep (E10): the simple outer-frame components render
// through the public element layer. these pins are the bytes the string path
// produced before the migration — they are the parity contract, so a change
// here is a byte change. `WebUIAvatar`'s unsafe-src case is the one declared
// delta: `.src` sanitizes, so a rejected url drops the attribute.

@Suite("design-system sweep")
struct DesignSystemSweepTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	// MARK: - chip

	@Test("chip: default tone")
	func chipDefault() {
		let html = markup(WebUIChip("Tag"))
		#expect(html == "<span class=\"chip chip--neutral\"><span class=\"chip__label\">Tag</span></span>", "got: \(html)")
	}

	@Test("chip: tone variants")
	func chipTones() {
		let html = markup(WebUIChip("Tag", tone: .primary))
		#expect(html == "<span class=\"chip chip--primary\"><span class=\"chip__label\">Tag</span></span>", "got: \(html)")
		let danger = markup(WebUIChip("Tag", tone: .danger))
		#expect(danger == "<span class=\"chip chip--danger\"><span class=\"chip__label\">Tag</span></span>", "got: \(danger)")
	}

	@Test("chip: removable emits the static dismissal button")
	func chipRemovable() {
		let html = markup(WebUIChip("Tag", removable: true))
		#expect(html == "<span class=\"chip chip--neutral\"><span class=\"chip__label\">Tag</span><button class=\"chip__remove\" data-remove aria-label=\"Remove\">&times;</button></span>", "got: \(html)")
	}

	@Test("chip: id rides the root element")
	func chipID() {
		let html = markup(WebUIChip("Tag", id: "tag-1"))
		#expect(html == "<span class=\"chip chip--neutral\" id=\"tag-1\"><span class=\"chip__label\">Tag</span></span>", "got: \(html)")
	}

	@Test("chip: removable with an id")
	func chipRemovableID() {
		let html = markup(WebUIChip("Tag", tone: .info, removable: true, id: "tag-2"))
		#expect(html == "<span class=\"chip chip--info\" id=\"tag-2\"><span class=\"chip__label\">Tag</span><button class=\"chip__remove\" data-remove aria-label=\"Remove\">&times;</button></span>", "got: \(html)")
	}

	@Test("chip: text is escaped")
	func chipEscaping() {
		let html = markup(WebUIChip("A&B <c> \"d\" 'e'"))
		#expect(html == "<span class=\"chip chip--neutral\"><span class=\"chip__label\">A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;</span></span>", "got: \(html)")
	}

	// MARK: - spinner

	@Test("spinner: no label")
	func spinnerNoLabel() {
		let html = markup(WebUISpinner())
		#expect(html == "<div class=\"spinner spinner--md\" role=\"status\"><div class=\"spinner__ring\"></div></div>", "got: \(html)")
	}

	@Test("spinner: label rides role and aria-label")
	func spinnerLabel() {
		let html = markup(WebUISpinner(label: "Loading"))
		#expect(html == "<div class=\"spinner spinner--md\" role=\"status\" aria-label=\"Loading\"><div class=\"spinner__ring\"></div><span class=\"spinner__label\">Loading</span></div>", "got: \(html)")
	}

	@Test("spinner: size variants")
	func spinnerSizes() {
		let sm = markup(WebUISpinner(size: .sm))
		#expect(sm == "<div class=\"spinner spinner--sm\" role=\"status\"><div class=\"spinner__ring\"></div></div>", "got: \(sm)")
		let lg = markup(WebUISpinner(size: .lg))
		#expect(lg == "<div class=\"spinner spinner--lg\" role=\"status\"><div class=\"spinner__ring\"></div></div>", "got: \(lg)")
		let xl = markup(WebUISpinner(size: .xl))
		#expect(xl == "<div class=\"spinner spinner--xl\" role=\"status\"><div class=\"spinner__ring\"></div></div>", "got: \(xl)")
	}

	@Test("spinner: label is escaped")
	func spinnerEscaping() {
		let html = markup(WebUISpinner(label: "A&B <c> \"d\" 'e'"))
		#expect(html == "<div class=\"spinner spinner--md\" role=\"status\" aria-label=\"A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;\"><div class=\"spinner__ring\"></div><span class=\"spinner__label\">A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;</span></div>", "got: \(html)")
	}

	// MARK: - description list

	@Test("description list: empty")
	func descriptionListEmpty() {
		let html = markup(WebUIDescriptionList([]))
		#expect(html == "<dl class=\"list--desc\"></dl>", "got: \(html)")
	}

	@Test("description list: one item")
	func descriptionListOne() {
		let html = markup(WebUIDescriptionList([("Status", "Active")]))
		#expect(html == "<dl class=\"list--desc\"><dt>Status</dt><dd>Active</dd></dl>", "got: \(html)")
	}

	@Test("description list: several items")
	func descriptionListSeveral() {
		let html = markup(WebUIDescriptionList([
			("Region", "us-east-1"),
			("Owner", "platform"),
			("Tier", "standard"),
		]))
		#expect(html == "<dl class=\"list--desc\"><dt>Region</dt><dd>us-east-1</dd><dt>Owner</dt><dd>platform</dd><dt>Tier</dt><dd>standard</dd></dl>", "got: \(html)")
	}

	@Test("description list: term and detail are escaped")
	func descriptionListEscaping() {
		let html = markup(WebUIDescriptionList([("A&B <c>", "\"d\" 'e'")]))
		#expect(html == "<dl class=\"list--desc\"><dt>A&amp;B &lt;c&gt;</dt><dd>&quot;d&quot; &#39;e&#39;</dd></dl>", "got: \(html)")
	}

	// MARK: - avatar

	@Test("avatar: initials only")
	func avatarInitials() {
		let html = markup(WebUIAvatar(initials: "AB"))
		#expect(html == "<div class=\"avatar avatar--md\"><span class=\"avatar__initials\">AB</span></div>", "got: \(html)")
	}

	@Test("avatar: src renders the image")
	func avatarSrc() {
		let html = markup(WebUIAvatar(initials: "AB", src: "https://example.com/a.png"))
		#expect(html == "<div class=\"avatar avatar--md\"><img class=\"avatar__img\" src=\"https://example.com/a.png\" alt=\"AB\"></div>", "got: \(html)")
	}

	@Test("avatar: status adds the data attribute and dot span")
	func avatarStatus() {
		let html = markup(WebUIAvatar(initials: "AB", status: .online))
		#expect(html == "<div class=\"avatar avatar--md\" data-status=\"online\"><span class=\"avatar__initials\">AB</span><span class=\"avatar__status\"></span></div>", "got: \(html)")
	}

	@Test("avatar: size variants")
	func avatarSizes() {
		let sm = markup(WebUIAvatar(initials: "AB", size: .sm))
		#expect(sm == "<div class=\"avatar avatar--sm\"><span class=\"avatar__initials\">AB</span></div>", "got: \(sm)")
		let lg = markup(WebUIAvatar(initials: "AB", size: .lg))
		#expect(lg == "<div class=\"avatar avatar--lg\"><span class=\"avatar__initials\">AB</span></div>", "got: \(lg)")
		let xl = markup(WebUIAvatar(initials: "AB", size: .xl))
		#expect(xl == "<div class=\"avatar avatar--xl\"><span class=\"avatar__initials\">AB</span></div>", "got: \(xl)")
	}

	@Test("avatar: initials and src are escaped")
	func avatarEscaping() {
		let html = markup(WebUIAvatar(initials: "A&B <c> \"d\" 'e'"))
		#expect(html == "<div class=\"avatar avatar--md\"><span class=\"avatar__initials\">A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;</span></div>", "got: \(html)")
		let sourced = markup(WebUIAvatar(initials: "A&B <c> \"d\" 'e'", src: "/a?x=1&y=2"))
		#expect(sourced == "<div class=\"avatar avatar--md\"><img class=\"avatar__img\" src=\"/a?x=1&amp;y=2\" alt=\"A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;\"></div>", "got: \(sourced)")
	}

	// the declared delta: `.src` sanitizes, so an unsafe scheme contributes no
	// src attribute at all. pinned to the string path's bytes now; the avatar
	// commit flips this one golden and documents the delta.
	@Test("avatar: an unsafe src drops the attribute")
	func avatarUnsafeSrc() {
		let html = markup(WebUIAvatar(initials: "AB", src: "javascript:alert(1)"))
		#expect(html == "<div class=\"avatar avatar--md\"><img class=\"avatar__img\" src=\"javascript:alert(1)\" alt=\"AB\"></div>", "got: \(html)")
	}

	// MARK: - aspect ratio

	@Test("aspect ratio: default has no label")
	func aspectRatioDefault() {
		let html = markup(WebUIAspectRatio())
		#expect(html == "<div class=\"aspect aspect--16-9\"></div>", "got: \(html)")
	}

	@Test("aspect ratio: all ratio classes")
	func aspectRatioAll() {
		let wide = markup(WebUIAspectRatio(.wide))
		#expect(wide == "<div class=\"aspect aspect--21-9\"></div>", "got: \(wide)")
		let standard = markup(WebUIAspectRatio(.standard))
		#expect(standard == "<div class=\"aspect aspect--16-9\"></div>", "got: \(standard)")
		let photo = markup(WebUIAspectRatio(.photo))
		#expect(photo == "<div class=\"aspect aspect--4-3\"></div>", "got: \(photo)")
		let square = markup(WebUIAspectRatio(.square))
		#expect(square == "<div class=\"aspect aspect--1-1\"></div>", "got: \(square)")
		let portrait = markup(WebUIAspectRatio(.portrait))
		#expect(portrait == "<div class=\"aspect aspect--3x4\"></div>", "got: \(portrait)")
		let tall = markup(WebUIAspectRatio(.tall))
		#expect(tall == "<div class=\"aspect aspect--9x16\"></div>", "got: \(tall)")
	}

	@Test("aspect ratio: label")
	func aspectRatioLabel() {
		let html = markup(WebUIAspectRatio(.standard, label: "16 / 9"))
		#expect(html == "<div class=\"aspect aspect--16-9\"><span class=\"aspect__label\">16 / 9</span></div>", "got: \(html)")
	}

	@Test("aspect ratio: label is escaped")
	func aspectRatioEscaping() {
		let html = markup(WebUIAspectRatio(.photo, label: "A&B <c> \"d\" 'e'"))
		#expect(html == "<div class=\"aspect aspect--4-3\"><span class=\"aspect__label\">A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;</span></div>", "got: \(html)")
	}
}

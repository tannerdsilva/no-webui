import Foundation
import Testing
import WebUI
import WebUIWire
@testable import WebUIServer

// C3 §2.1/§2.4/§3.3: document attributes are parsed from the render's `<html>`
// tag, carried on the snapshot and baseline (empty for a fragment), and the
// document frame encodes as the compact key-sorted json the engine reads.

private func minted(_ seed: String) -> String { ComponentID(seed: seed).value }

@Suite("document attributes — snapshot, baseline, document frame")
struct DocumentAttributesDiffTests {
	@Test("derived reads lang and dir from the first html tag")
	func derivedReadsLangAndDir() {
		let attrs = DocumentAttributes.derived(
			fromMarkup: #"<!DOCTYPE html><html lang="en" dir="rtl"><head></head><body></body></html>"#)
		#expect(attrs.lang == "en")
		#expect(attrs.dir == "rtl")
		#expect(DocumentAttributes.derived(fromMarkup: "<div>x</div>") == DocumentAttributes())
		#expect(DocumentAttributes.derived(fromMarkup: #"<html><body></body></html>"#) == DocumentAttributes())
		#expect(DocumentAttributes.derived(fromMarkup: #"<html lang="en"></html>"#).dir == nil)
	}

	@Test("derived html-unescapes the five entities in one pass")
	func derivedUnescapesEntities() {
		let attrs = DocumentAttributes.derived(
			fromMarkup: #"<html lang="a&quot;b&#39;c&amp;d&lt;e&gt;f"><body></body></html>"#)
		#expect(attrs.lang == "a\"b'c&d<e>f")
		let doubled = DocumentAttributes.derived(
			fromMarkup: #"<html lang="&amp;lt;"><body></body></html>"#)
		#expect(doubled.lang == "&lt;", "single pass: a decoded entity is not decoded again")
	}

	@Test("snapshot and baseline carry the document attributes; a fragment carries none")
	func snapshotAndBaselineCarryAttributes() {
		let html = #"<!DOCTYPE html><html lang="en" dir="ltr"><head><meta charset="utf-8"></head><body><div id="\#(minted("panel"))">x</div></body></html>"#
		let snapshot = RenderSnapshot.derived(fromMarkup: html)
		#expect(snapshot.documentAttributes == DocumentAttributes(lang: "en", dir: "ltr"))
		#expect(snapshot.baseline.documentAttributes == DocumentAttributes(lang: "en", dir: "ltr"))
		#expect(snapshot.baseline.spans.count == 1)

		let fragment = RenderSnapshot.derived(fromMarkup: #"<div id="\#(minted("panel"))">x</div>"#)
		#expect(fragment.documentAttributes == DocumentAttributes())
		#expect(fragment.baseline.documentAttributes == DocumentAttributes())
		#expect(fragment.baseline.spans.count == 1)
	}

	@Test("a document-attribute change is visible on the snapshot and baseline")
	func attributeChangeIsVisibleOnSnapshotAndBaseline() {
		func page(_ lang: String) -> String {
			#"<!DOCTYPE html><html lang="\#(lang)"><head></head><body><div id="\#(minted("panel"))">x</div></body></html>"#
		}
		let before = RenderSnapshot.derived(fromMarkup: page("en"))
		let unchanged = RenderSnapshot.derived(fromMarkup: page("en"))
		let after = RenderSnapshot.derived(fromMarkup: page("fr"))
		#expect(before.documentAttributes == unchanged.documentAttributes)
		#expect(before.documentAttributes != after.documentAttributes)
		#expect(before.documentAttributes.lang == "en")
		#expect(after.documentAttributes.lang == "fr")
		#expect(after.baseline.documentAttributes.lang == "fr")
		// the html tag is outside the body diff root, so the diff itself is empty
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(patch.isEmpty)
	}

	@Test("WSOutgoing.document encodes as the compact key-sorted frame with nil keys omitted")
	func documentFrameEncoding() {
		#expect(WSOutgoing.document(lang: "en", dir: nil).jsonBytes
			== Array(#"{"lang":"en","type":"document"}"#.utf8))
		#expect(WSOutgoing.document(lang: nil, dir: nil).jsonBytes
			== Array(#"{"type":"document"}"#.utf8))
		#expect(WSOutgoing.document(lang: "ar", dir: "rtl").jsonBytes
			== Array(#"{"dir":"rtl","lang":"ar","type":"document"}"#.utf8))
		#expect(WSOutgoing.document(lang: nil, dir: "rtl").jsonBytes
			== Array(#"{"dir":"rtl","type":"document"}"#.utf8))
	}

	@Test("the Encodable door encodes the same document frame with nil keys omitted")
	func documentFrameCodable() throws {
		let data = try JSONEncoder().encode(WSOutgoing.document(lang: "en", dir: nil))
		let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(object["type"] as? String == "document")
		#expect(object["lang"] as? String == "en")
		#expect(object["dir"] == nil)
	}

	@Test("a full-page diff carries no fragments")
	func fullPageDiffCarriesNoFragments() throws {
		struct DocumentPage: StatefulPage {
			struct State: Sendable { var heading = "a" }
			func initialState() -> State { State() }
			func body(_ state: State) -> some View {
				VStack { Text(state.heading) }
			}
		}
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("doc-attrs-full"))
		let loop = StatefulPageSession(DocumentPage())
		_ = try #require(loop.patch(in: context))
		try loop.store.mutate { $0.heading = "b" }
		let patch = try #require(loop.patch(in: context))
		#expect(patch.isFullPage)
		#expect(patch.fragments.isEmpty)
	}
}

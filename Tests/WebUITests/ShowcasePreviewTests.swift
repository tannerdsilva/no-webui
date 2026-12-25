import Foundation
import Testing
import WebUI

// MARK: - the committed showcase preview artifact
//
// `designer/previews/showcase.html` is the generated reference page (the
// `showcase` plugin verb / `swift run WebUIShowcase`). two things must hold for
// a preview captured from it to be honest:
//
// 1. the sheet it links at the content-addressed `/__assets/css.<sha>` route is
//    a sheet this build emits — the sha256 of one `WebUIAssets.cssShards` entry
//    — so a browser loading the page gets the bytes the server answers for that
//    tag. this is the same sha match `designer/capture-previews.mjs` enforces
//    before it injects the served sheet, and it catches a stale artifact: one
//    regenerated before a sheet change links an address nothing serves.
// 2. its inline css carries the demo-scope overflow guard (D-C7: the
//    `.demo-card-body` scroll container that keeps wide demos reachable below
//    375 px) and no css comments (the first law: shipped bytes are prose-free).
//
// the probe that measures the page in a browser is
// `.hermes/hardening-runs/.../scratch/D-C7/showcase-375-probe.mjs`; this suite
// pins the artifact bytes those probes read.

@Suite("showcase preview artifact", .serialized)
struct ShowcasePreviewTests {
	static var root: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // ShowcasePreviewTests.swift
			.deletingLastPathComponent() // WebUITests
			.deletingLastPathComponent() // Tests
	}

	static var artifact: String {
		get throws {
			try String(contentsOf: root.appendingPathComponent("designer/previews/showcase.html"), encoding: .utf8)
		}
	}

	@Test("the artifact links a build-emitted page shard by its content address")
	func artifactLinksABuildEmittedShard() throws {
		let html = try Self.artifact
		let link = try #require(
			html.range(of: #"/__assets/css\.[0-9a-f]{64}"#, options: .regularExpression),
			"showcase.html carries no content-addressed sheet link"
		)
		let tag = String(html[link].dropFirst("/__assets/css.".count))
		let shard = WebUIAssets.cssShards.first { SHA256.hex(Array($0.css.utf8)) == tag }
		#expect(
			shard != nil,
			"showcase.html links css.\(tag), which no build-emitted shard hashes to — rebuild and regenerate the artifact (swift package plugin showcase) so the preview links the served sheet"
		)
		#expect(shard?.name == "showcase", "the artifact links the \(shard?.name ?? "?") shard, not the page's own scope")
	}

	@Test("the inline css carries the demo-scope overflow guard and no prose")
	func inlineCSSGuardsOverflowAndIsProseFree() throws {
		let html = try Self.artifact
		let open = try #require(html.range(of: "<style>"))
		let close = try #require(html.range(of: "</style>", range: open.upperBound..<html.endIndex))
		let css = String(html[open.upperBound..<close.lowerBound])
		#expect(css.contains(".showcase-content .demo-card-body"))
		#expect(css.contains("overflow-x: auto"))
		let findings = ProseGuard.findings(in: css, language: .css)
		#expect(findings.isEmpty, "showcase.html inline css carries prose: \(findings.prefix(3).map(\.description))")
	}

	@Test("both showcase documents attach the demo-scope overflow guard")
	func bothDocumentsAttachTheOverflowGuard() throws {
		// the artifact (ShowcaseGenerate) is pinned above; the live server's twin
		// (ShowcaseServer) cannot be rendered from a unit test, so its attach site
		// is pinned at the source — the two must not drift.
		for name in ["ShowcaseGenerate.swift", "ShowcaseServer.swift"] {
			let source = try String(contentsOf: Self.root.appendingPathComponent("Sources/WebUIShowcase/\(name)"), encoding: .utf8)
			#expect(
				source.contains("rawStyles: [ShowcaseStyles.narrowCSS, ShowcaseOverflowStyles.rawCSS]"),
				"\(name) no longer attaches ShowcaseOverflowStyles.rawCSS beside ShowcaseStyles.narrowCSS"
			)
		}
	}
}

import Foundation
import Logging
import WebUI
import WebUIDesignSystem
import WebUIBlocks

// MARK: - Page Rendering

/// the static artifact is a compiled snapshot of the live page: it renders
/// under a throwaway RenderContext (wiring attributes byte-identical to the
/// live page) and `includeRuntime: false` suppresses the client boot
/// entirely — no script tag, no config meta — so a bare file host 404s
/// nothing. for real interactivity run `WebUIShowcase --serve`.
func renderShowcase() -> String {
	RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
		WebUIDocument(
			title: "WebUI Showcase",
			body: { ShowcasePage(state: ShowcaseState()) },
			includeRuntime: false,
			rawStyles: [ShowcaseStyles.narrowCSS, ShowcaseOverflowStyles.rawCSS],
			styleSheets: [ShowcaseStyles.sheet],
			// the showcase declares its page scope: it links the pruned shard the
			// build produced for exactly the classes this page renders (D19), not the
			// full 332 KB sheet.
			stylesheetURL: ShowcaseSheetScope.stylesheetURL
		).markup.html
	}
}

// MARK: - Artifact emission

/// render the snapshot and write it to `path`, creating the parent directory as
/// needed — the one-shot mode `--generate <path>` and the bare invocation share.
func writeShowcase(to path: String) throws {
	let logger = Logger(label: "webui.showcase")
	let pageHTML = renderShowcase()
	let outputURL = URL(fileURLWithPath: path)
	try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
	try pageHTML.write(to: outputURL, atomically: true, encoding: .utf8)
	logger.info("showcase page written to \(path) (\(pageHTML.utf8.count) bytes)")
}

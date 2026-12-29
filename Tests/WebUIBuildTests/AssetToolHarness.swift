import Foundation
import Testing

// MARK: - the asset tool's CLI harness
//
// the tool is a build product, so `swift test` without `swift build` legitimately leaves it
// absent; every CLI suite carries `assetToolAvailable` as an `.enabled(if:)` trait, so a
// missing tool is a skip and never a Foundation trap inside `Process`. file-scope internal:
// the CLI suites share one locator, one runner and one scratch factory.
//
// strict mode: `WEBUI_STRICT_TESTS=1` turns every availability guard into "run the test".
// a missing tool or artifact then fails the guarded test loudly — the body's `#require` or
// throwing file read names what is absent — instead of silently skipping the suite. manual
// opt-in gates (e.g. `WEBUI_DOC_SNIPPET_GATE`) are not availability guards and stay opt-in.

/// whether this run forbids availability skips: the release gate sets `WEBUI_STRICT_TESTS=1`
/// so an absent tool or wasm artifact is a failure, not a silent green.
var strictTestsEnabled: Bool { ProcessInfo.processInfo.environment["WEBUI_STRICT_TESTS"] == "1" }

/// the strict-mode-aware availability guard: strict mode runs the guarded test unconditionally
/// (and its body fails on the missing tool/artifact), otherwise the availability predicate decides.
func strictTestGuard(_ available: @autoclosure () -> Bool) -> Bool {
	strictTestsEnabled || available()
}

/// the note a suite reports when its guard's subject is absent; strict mode names the mode
/// that forbade the skip.
func strictGuardNote(_ note: String) -> Comment {
	if strictTestsEnabled {
		return "\(note) — WEBUI_STRICT_TESTS=1 forbids skipping this test"
	}
	return "\(note)"
}

var assetToolAvailable: Bool { strictTestGuard(assetToolURL() != nil) }

var assetToolUnavailableNote: Comment { strictGuardNote("WebUITool not built — run `swift build` first") }

func assetToolURL() -> URL? {
	// scanned, not hard-coded: the product directory carries a platform suffix off
	// darwin, and a nil `Process.executableURL` aborts the runner.
	let root = ".build/out/Products"
	if let entries = try? FileManager.default.contentsOfDirectory(atPath: root) {
		for dir in entries.sorted() {
			let candidate = root + "/" + dir + "/WebUITool"
			if FileManager.default.isExecutableFile(atPath: candidate) {
				return URL(fileURLWithPath: candidate)
			}
		}
	}
	for legacy in [".build/debug/WebUITool", ".build/release/WebUITool"] {
		if FileManager.default.isExecutableFile(atPath: legacy) {
			return URL(fileURLWithPath: legacy)
		}
	}
	return nil
}

func runAssetTool(_ args: [String]) throws -> (status: Int32, out: String) {
	let url = try #require(assetToolURL(), "\(assetToolUnavailableNote)")
	let process = Process()
	process.executableURL = url
	// the merged tool dispatches on its first argument: every asset CLI
	// invocation here is the `assets` subcommand.
	process.arguments = ["assets"] + args
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = pipe
	try process.run()
	let data = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// a scratch directory the test removes when it ends.
func assetToolScratch(prefix: String) throws -> String {
	let dir = FileManager.default.temporaryDirectory
		.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
	try FileManager.default.createDirectory(atPath: dir.path, withIntermediateDirectories: true)
	return dir.path
}

func writeAssetToolInput(_ text: String, to path: String) throws {
	try text.write(toFile: path, atomically: true, encoding: .utf8)
}
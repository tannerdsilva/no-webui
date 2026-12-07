import Foundation

// MARK: - build-time brotli

// the same contract as `gzip`: compression happens at BUILD time, on the build
// host, because the runtime links no compressor (no dependency) and a Pi 5 must
// not spend a request's budget on one.
//
// brotli beats gzip on css and js by 20-25% at q11 — the number a constrained
// link actually feels. the stream is self-contained (no filename, no mtime), so
// identical input yields identical bytes and a content-addressed url stays
// reproducible; `designer/browser-smoke.mjs` and `RulePruningTests` both decode
// the served variant and compare it to the source.

/// brotli-compress `data` at maximum quality, or `nil` when the build host has
/// no `brotli` binary — in which case the caller ships the gzip (or raw) bytes
/// rather than failing the build.
///
/// the payload round-trips through a temporary file for the same reason gzip's
/// does: a stdin/stdout two-pipe dance deadlocks once the output outgrows the
/// pipe buffer.
public func brotli(_ data: Data) -> Data? {
	let tmp = FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-brotli-\(UUID().uuidString)")
	guard (try? data.write(to: tmp, options: .atomic)) != nil else { return nil }
	defer { try? FileManager.default.removeItem(at: tmp) }
	return brotliFile(at: tmp.path)
}

/// brotli-compress a utf-8 string — the minified sheet has no file on disk.
public func brotli(_ text: String) -> Data? {
	brotli(Data(text.utf8))
}

/// the compressed size without keeping the bytes — what a budget row needs when
/// it measures a working file rather than a manifest.
public func brotliSize(of url: URL) -> Int? {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
	process.arguments = ["brotli", "-q", "11", "-c", url.path]
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = Pipe()
	do {
		try process.run()
	} catch {
		return nil
	}
	let data = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	guard process.terminationStatus == 0, !data.isEmpty else { return nil }
	return data.count
}

/// the process boundary: one `brotli -q 11` invocation, output captured whole.
private func brotliFile(at path: String) -> Data? {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
	process.arguments = ["brotli", "-q", "11", "-c", path]
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = Pipe()
	do {
		try process.run()
	} catch {
		return nil
	}
	let data = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	guard process.terminationStatus == 0, !data.isEmpty else { return nil }
	return data
}

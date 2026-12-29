import Foundation
import Testing

// the dev reload door's wire names live in two places that cannot import each
// other: `WebUIServer.DevReloadDoor` (a library) and `WebUIDevPlugin`'s private
// mirror (a command plugin, which a plugin target may only depend on
// executables for). this suite reads both sources and pins the mirror.
//
// the server side reads every `Sources/WebUIServer/WebUIServer*.swift` file
// concatenated (sorted by name), so a future split of `WebUIServer.swift` into
// fragments keeps the pin honest instead of going blind.

@Suite("dev reload door mirror pin")
struct DevReloadMirrorPinTests {

	@Test("the dev plugin's DevReloadPath / DevReloadHeader mirror DevReloadDoor")
	func pluginMirrorsDoor() throws {
		let plugin = try Self.source(Self.pluginPath)
		let server = try Self.serverSource()

		let pluginPath = try Self.literal(after: "private let DevReloadPath = \"", in: plugin)
		let pluginHeader = try Self.literal(after: "private let DevReloadHeader = \"", in: plugin)
		let doorPath = try Self.literal(after: "package static let path = \"", in: server)
		let doorHeader = try Self.literal(after: "package static let header = \"", in: server)

		#expect(pluginPath == doorPath, "the dev plugin posts to \(pluginPath), the door serves \(doorPath)")
		#expect(pluginHeader == doorHeader, "the dev plugin proves \(pluginHeader), the door requires \(doorHeader)")
	}

	@Test("the server's frame names the door's path segment")
	func frameNamesTheDoor() throws {
		let server = try Self.serverSource()
		let doorPath = try Self.literal(after: "package static let path = \"", in: server)
		let frame = try Self.literal(after: "package static let frame = \"", in: server)
		let segment = try #require(doorPath.split(separator: "/").last.map(String.init))
		#expect(frame.contains(segment), "the broadcast frame \(frame) does not name the door segment \(segment)")
	}

	@Test("the dev plugin posts to DevReloadPath with the DevReloadHeader header")
	func pluginPostsThroughTheDoor() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("URL(string: \"http://127.0.0.1:\\(port)\\(DevReloadPath)\")"))
		#expect(plugin.contains("request.setValue(\"1\", forHTTPHeaderField: DevReloadHeader)"))
	}

	// MARK: - AuthDemo secure cookies wiring

	@Test("AuthDemo threads --secure-cookies through to both cookie doors")
	func authDemoThreadsSecureCookies() throws {
		let source = try Self.source("Sources/WebUIExample/AuthDemo.swift")
		#expect(source.contains("let secureCookies: Bool"))
		#expect(source.contains("secureCookies: Bool = false"))
		#expect(source.contains("boolFlag(\"--secure-cookies\", fallback: false)"))
		#expect(source.contains("secureCookies: secureCookies,"))
		#expect(source.contains("CookieSessionResolver.sessionCookie(token: token, secure: secureCookies, maxAge: 8 * 3600)"))
		#expect(source.contains("if !secureCookies, !isLoopbackHost(bindHost) {"))
	}

	// MARK: - source access

	private static let pluginPath = "Plugins/WebUIDevPlugin/WebUIDevPlugin.swift"

	/// every `Sources/WebUIServer/WebUIServer*.swift` file, concatenated in name
	/// order: the door may move between fragments without breaking the pin.
	private static func serverSource() throws -> String {
		let directory = packageRoot.appendingPathComponent("Sources/WebUIServer")
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasPrefix("WebUIServer") && $0.hasSuffix(".swift") }
			.sorted()
		try #require(!names.isEmpty, "no Sources/WebUIServer/WebUIServer*.swift files found")
		return try names.map { name in
			try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
		}.joined(separator: "\n")
	}

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
	}

	/// the decoded value of the single string literal following `prefix` in
	/// `source`. the prefix must occur exactly once and the literal must be
	/// non-empty, so a renamed or misspelled declaration fails the test rather
	/// than silently comparing `"" == ""`.
	private static func literal(after prefix: String, in source: String) throws -> String {
		let count = source.components(separatedBy: prefix).count - 1
		try #require(count == 1, "expected exactly one `\(prefix)` in the source, found \(count)")
		let start = try #require(source.range(of: prefix)).upperBound
		var value = ""
		var escaped = false
		for character in source[start...] {
			if escaped {
				value.append(character)
				escaped = false
			} else if character == "\\" {
				escaped = true
			} else if character == "\"" {
				try #require(!value.isEmpty, "`\(prefix)` carries an empty literal")
				return value
			} else {
				value.append(character)
			}
		}
		Issue.record("unterminated literal after `\(prefix)`")
		return ""
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}
}

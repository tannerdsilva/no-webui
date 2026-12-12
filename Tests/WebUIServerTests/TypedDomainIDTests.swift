import Foundation
import Logging
import Testing
@testable import WebUIServer

// MARK: - U06: typed domain identities
//
// three raw `String` id surfaces — a resumable upload session, an extension
// manifest, a server-sent event — each gained a dedicated value type. the
// claims are:
//
// * the typed value is a `Sendable`, `Hashable` carrier whose textual form is
//   the wire string, so a log line and a rendered attribute still agree;
// * every typed door reaches the state the legacy `String` door reaches: the
//   overload is a door, not a second implementation;
// * the typed door refuses exactly what the legacy door refuses (an invalid
//   slug is still nil, an unknown session is still unknown), and an event id
//   still cannot manufacture framing.

// MARK: - fixtures

/// a compile-time proof that `T` is `Sendable`: the call does not build when
/// it is not, so the constraint is the assertion.
private func requireSendable<T: Sendable>(_: T.Type) {}

private func temporaryUploadDirectory(_ label: String) -> URL {
	FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-u06-\(label)-\(UUID().uuidString)", isDirectory: true)
}

private func makeUploadStore(directory: URL, chunkBytes: Int = 4) -> ChunkedUploadStore {
	ChunkedUploadStore(
		config: ChunkedUploadConfig(chunkBytes: chunkBytes, directory: directory),
		logger: Logger(label: "u06.test") { _ in SwiftLogNoOpLogHandler() }
	)
}

// MARK: - root

@Suite("typed domain ids")
struct TypedDomainIDTests {}

// MARK: - upload session

extension TypedDomainIDTests {
	@Suite("typed upload session id")
	struct TypedUploadSessionIDTests {
		@Test("an upload session id is a hashable sendable carrier of its wire string")
		func carrier() {
			requireSendable(UploadSessionID.self)
			let value = "0123456789abcdef0123456789abcdef"
			let id = UploadSessionID(value)
			#expect(id.value == value)
			#expect(id.description == value)
			#expect(Set([id, UploadSessionID(value)]).count == 1)
		}

		@Test("the typed doors reach the session the string door opened")
		func doors() async throws {
			let directory = temporaryUploadDirectory("doors")
			defer { try? FileManager.default.removeItem(at: directory) }
			let store = makeUploadStore(directory: directory)
			let opening = try await store.open(name: "a.bin", total: 4, digest: nil)
			let id = UploadSessionID(opening.session.id)

			#expect(opening.session.sessionID == id)
			#expect(await store.status(id)?.id == opening.session.id)
			#expect(await store.status(id: opening.session.id)?.sessionID == id)

			let appended = try await store.append(id, offset: 0, chunk: Array("abcd".utf8))
			#expect(appended.received == 4)
			#expect(appended.sessionID == id)
			#expect(await store.stats().sessions == 1)

			let outcome = try await store.complete(id)
			#expect(outcome.bytes == 4)
			#expect(await store.status(id) == nil)
			#expect(await store.stats().sessions == 0)
		}

		@Test("the typed discard door forgets the session")
		func discard() async throws {
			let directory = temporaryUploadDirectory("discard")
			defer { try? FileManager.default.removeItem(at: directory) }
			let store = makeUploadStore(directory: directory)
			let opening = try await store.open(name: "a.bin", total: 4, digest: nil)
			let id = UploadSessionID(opening.session.id)
			await store.discard(id)
			#expect(await store.status(id) == nil)
			#expect(await store.stats().sessions == 0)
		}

		@Test("an unknown typed id is refused like an unknown string id")
		func unknown() async throws {
			let directory = temporaryUploadDirectory("unknown")
			defer { try? FileManager.default.removeItem(at: directory) }
			let store = makeUploadStore(directory: directory)
			let missing = UploadSessionID("no-such-session")
			#expect(await store.status(missing) == nil)
			#expect(await store.status(id: missing.value) == nil)
			await #expect(throws: ChunkedUploadError.unknownSession) {
				_ = try await store.append(missing, offset: 0, chunk: [0x01])
			}
		}
	}
}

// MARK: - extension

extension TypedDomainIDTests {
	@Suite("typed extension id")
	struct TypedExtensionIDTests {
		@Test("an extension id is a hashable sendable carrier of its slug")
		func carrier() {
			requireSendable(ExtensionID.self)
			let id = ExtensionID("com.acme.panel")
			#expect(id.value == "com.acme.panel")
			#expect(id.description == "com.acme.panel")
			#expect(Set([id, ExtensionID("com.acme.panel")]).count == 1)
		}

		@Test("the typed manifest door builds the manifest the string door builds")
		@available(*, deprecated, message: "string-door interop probe: both manifest doors build one value")
		func door() throws {
			let typed = try #require(ExtensionManifest(
				extensionID: ExtensionID("com.acme.panel"),
				title: "acme panel",
				source: "https://apps.example.com/panel.html",
				capabilities: [.readDocument, .notify]
			))
			let legacy = try #require(ExtensionManifest(
				id: "com.acme.panel",
				title: "acme panel",
				source: "https://apps.example.com/panel.html",
				capabilities: [.readDocument, .notify]
			))
			#expect(typed == legacy)
			#expect(typed.extensionID == ExtensionID("com.acme.panel"))
			#expect(typed.origin == "https://apps.example.com")
		}

		@Test("the typed manifest door refuses what the string door refuses")
		func refusals() {
			#expect(ExtensionManifest(
				extensionID: ExtensionID("Com.Acme"),
				title: "acme panel",
				source: "https://apps.example.com/panel.html",
				capabilities: []
			) == nil)
			#expect(ExtensionManifest(
				extensionID: ExtensionID("com.acme.panel"),
				title: "",
				source: "https://apps.example.com/panel.html",
				capabilities: []
			) == nil)
			#expect(ExtensionManifest(
				extensionID: ExtensionID("com.acme.panel"),
				title: "acme panel",
				source: "javascript:alert(1)",
				capabilities: []
			) == nil)
		}
	}
}

// MARK: - server-sent events

extension TypedDomainIDTests {
	@Suite("typed sse event id")
	struct TypedSSEEventIDTests {
		@Test("an sse event id is a hashable sendable carrier of its wire string")
		func carrier() {
			requireSendable(SSEEventID.self)
			let id = SSEEventID("evt-7")
			#expect(id.value == "evt-7")
			#expect(id.description == "evt-7")
			#expect(Set([id, SSEEventID("evt-7")]).count == 1)
		}

		@Test("the typed event door frames the bytes the string door frames")
		func door() {
			let typed = SSEEvent(event: "update", data: "a\nb", eventID: SSEEventID("evt-7"), retryMs: 2_500)
			let legacy = SSEEvent(event: "update", data: "a\nb", id: "evt-7", retryMs: 2_500)
			#expect(typed.encoded() == legacy.encoded())
			#expect(typed.id == "evt-7")
			#expect(typed.eventID == SSEEventID("evt-7"))
		}

		@Test("an absent typed id frames no id line")
		func absent() {
			let event = SSEEvent(event: "update", data: "x", eventID: nil)
			#expect(event.eventID == nil)
			#expect(event.id == nil)
			#expect(!event.encoded().contains("id:"))
		}

		@Test("a hostile typed id stays a data line for the id field")
		func hostile() {
			let event = SSEEvent(data: "payload", eventID: SSEEventID("x\nevent: forged"))
			let lines = event.encoded().split(separator: "\n").map(String.init)
			#expect(lines.contains("id: x"))
			#expect(lines.contains("id: event: forged"))
			#expect(!lines.contains("event: forged"))
		}
	}
}

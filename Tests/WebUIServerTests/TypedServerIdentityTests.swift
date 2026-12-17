import Foundation
import Logging
import Testing
import WebUI
import WebUIServer

// U17: the typed identities the server surface grew — the page region as a
// `DOMTarget`, structural arena addressing that resolves a `.scopedID`
// declaration through its `idScope` path, the multipart file-field subscript,
// and `RoomID`/`RoomScope` doors across the room ports.
//
// every claim is measured against the artifact, not against the declaration:
// the scoped address is compared with the id the render actually wrote, the
// multipart form is parsed by the real body reader, and every typed room door
// is driven through the same store/backplane instance the string door uses.

// MARK: - fixtures

/// the declaration-site element id the scoped-leaf test renders: a fixed
/// source site, so the id is deterministic across runs.
private let scopedLeaf = ElementID(file: "U17TypedServerIdentityTests", line: 24, column: 9)

/// a workspace's room vocabulary: the protocol derives `<namespace>:<name>`.
private struct U17Room: RoomScope {
	static let namespace = "u17"
	let roomName: String

	init(_ roomName: String) {
		self.roomName = roomName
	}
}

/// the scoped row: a root div (readable id) holding one span whose id is a
/// `.scopedID` declaration, all inside one `idScope`.
private func scopedRow(_ text: String) -> ViewNode {
	let row = Element(.div, [.id("scope-root")]) {
		Element(.span, [.id(scopedLeaf)]) { Text(text) }
	}
	return row.viewNode.idScope(key: "u17-instance")
}

/// the first `<span id="…">` value in rendered markup.
private func spanID(in html: String) -> String? {
	guard let open = html.range(of: "<span id=\"") else { return nil }
	let rest = html[open.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

/// one multipart body carrying two file parts under `upload` and one text
/// field, so the typed subscript and the plural door have something to find.
private let multipartBody = """
--u17boundary\r
Content-Disposition: form-data; name="note"\r
\r
hello\r
--u17boundary\r
Content-Disposition: form-data; name="upload"; filename="first.txt"\r
Content-Type: text/plain\r
\r
first bytes\r
--u17boundary\r
Content-Disposition: form-data; name="upload"; filename="second.bin"\r
Content-Type: application/octet-stream\r
\r
\u{01}\u{02}\u{03}\r
--u17boundary--\r

"""

// MARK: - page region

@Suite("typed server identity")
struct TypedServerIdentityTests {}

extension TypedServerIdentityTests {
	@Suite("page region")
	struct PageRegionTests {
		@Test("the page region is a DOMTarget beside the legacy string")
		func pageRegionIsATypedTarget() {
			// the typed door renders the 8-byte token.
			#expect(WebUIServer.pageRegion.idToken == WebUIServer.pageRegion.token.domID)
			#expect(WebUIServer.pageRegion.idToken.hasPrefix("i-"))
			// the compatibility door is unchanged for the wave-2–4 consumers.
			#expect(WebUIServer.pageRegionID == "webui-page")
			#expect(WebUIServer.pageRegion.idToken != WebUIServer.pageRegionID)

			// a page names the region once; the rendered id is the token.
			let page = Element(.div, []) { Text("page") }.viewNode.region(WebUIServer.pageRegion)
			#expect(page.markup.html.contains("id=\"\(WebUIServer.pageRegion.idToken)\""))

			// a fragment update can address the declaration instead of the id.
			let frame = FragmentUpdate.text(WebUIServer.pageRegion, value: "next")
			#expect(frame.id == WebUIServer.pageRegion.idToken)
			#expect(frame.op == .text)
		}
	}
}

// MARK: - structural arena addressing

extension TypedServerIdentityTests {
	@Suite("arena differ addresses")
	struct ArenaDifferAddressTests {
		@Test("a scoped leaf is addressed at the id its render wrote, with one text op")
		func scopedLeafGetsOneTextOp() {
			let before = scopedRow("one")
			let after = scopedRow("two")

			// the rendered bytes are the truth: the span carries the scoped id,
			// which is not the declaration-site spelling.
			guard let rendered = spanID(in: after.markup.html) else {
				Issue.record("the scoped row rendered no <span id=…>")
				return
			}
			#expect(rendered != scopedLeaf.domID, "the declaration-site id must not be what a scope renders")

			// the outline resolves the same id the render wrote.
			let outline = after.arenaOutline()
			let span = outline.nodes.first { node in
				if case .element(let tag, _) = node.content { return tag == "span" }
				return false
			}
			#expect(span?.domID == rendered)
			#expect(span.map { $0.scopePath != IDToken.root } == true)

			// and the differ ships one surgical op at that id — no `.id("…")`
			// was written on the leaf.
			let ops = ArenaDiffer().diff(previous: before, next: after, root: "scope-root")
			#expect(ops == [.text(id: rendered, value: "two")])
		}

		@Test("an explicit IDToken leaf is addressed at its token, with one setAttr")
		func explicitTokenLeafGetsOneSetAttrOp() {
			let token = IDToken.root.child(0x17)
			func page(_ title: String) -> ViewNode {
				Element(.div, [.id("token-root")]) {
					Element(.p, [.idToken(token), .title(title)]) { Text("body") }
				}.viewNode
			}
			let ops = ArenaDiffer().diff(previous: page("old"), next: page("new"), root: "token-root")
			#expect(ops == [.setAttr(id: token.domID, name: "title", value: "new")])
			#expect(page("new").markup.html.contains("id=\"\(token.domID)\""))
		}

		@Test("the typed root door addresses the token it was handed")
		func typedRootDoorAddressesTheToken() {
			let node = Element(.div, []) { Text("page") }.viewNode
			let ops = ArenaDiffer().diff(previous: nil, next: node, root: WebUIServer.pageRegion)
			#expect(ops.count == 1)
			#expect(ops.first?.id == WebUIServer.pageRegion.idToken)

			// the raw-token spelling reaches the same address.
			let byToken = ArenaDiffer().diff(
				previous: nil, next: node, root: WebUIServer.pageRegion.token
			)
			#expect(byToken.first?.id == WebUIServer.pageRegion.idToken)

			// and so does the string spelling.
			let byString = ArenaDiffer().diff(
				previous: nil, next: node, root: WebUIServer.pageRegion.idToken
			)
			#expect(byString.first?.id == WebUIServer.pageRegion.idToken)
		}
	}
}

// MARK: - the consumer-facing structural door

extension TypedServerIdentityTests {
	@Suite("page differ structural door")
	struct PageDifferStructuralTests {
		@Test("an arena render patches by node, never by bytes")
		func structuralDifferPatchesWithoutBytes() {
			let differ = PageDiffer()
			// the first call has no previous arena: a whole-root replace.
			let first = differ.messages(forNode: scopedRow("one"), root: WebUIServer.pageRegion)
			#expect(first.count == 1)
			#expect(first.first?.id == WebUIServer.pageRegion.idToken)
			#expect(first.first?.op == nil, "no op is the whole-root replace")

			// a moved leaf ships one text op at its scoped address.
			let rendered = spanID(in: scopedRow("two").markup.html) ?? ""
			let second = differ.messages(forNode: scopedRow("two"), root: WebUIServer.pageRegion)
			#expect(second == [.text(id: rendered, value: "two")])

			// an identical render puts nothing on the wire.
			let third = differ.messages(forNode: scopedRow("two"), root: WebUIServer.pageRegion)
			#expect(third.isEmpty)

			// reset forgets the arena, so the next call is a root replace again.
			differ.reset()
			let afterReset = differ.messages(forNode: scopedRow("two"), root: WebUIServer.pageRegion)
			#expect(afterReset.count == 1)
			#expect(afterReset.first?.id == WebUIServer.pageRegion.idToken)

			// the string spelling addresses the same root.
			let byString = PageDiffer().messages(
				forNode: scopedRow("one"), root: WebUIServer.pageRegion.idToken
			)
			#expect(byString.first?.id == WebUIServer.pageRegion.idToken)
		}
	}
}

// MARK: - multipart file fields

extension TypedServerIdentityTests {
	@Suite("multipart form typed file field")
	struct MultipartFileFieldTests {
		private func form() throws -> MultipartForm {
			try BodyReader().multipart(
				Array(multipartBody.utf8),
				contentType: "multipart/form-data; boundary=u17boundary"
			)
		}

		@Test("the typed subscript reads the first file under the field")
		func typedSubscriptReadsThePart() throws {
			let field = FormField<UploadedFile>("upload")
			let multipart = try form()
			let part = multipart[field]
			#expect(part?.field == "upload")
			#expect(part?.filename == "first.txt")
			#expect(part?.contentType == "text/plain")
			#expect(part?.bytes == Array("first bytes".utf8))
			// the text field is not a file, and an unposted field is nil.
			#expect(multipart[FormField<UploadedFile>("note")] == nil)
			#expect(multipart[FormField<UploadedFile>("missing")] == nil)
		}

		@Test("the plural door returns every file under the field, in order")
		func pluralDoorReturnsEveryPart() throws {
			let field = FormField<UploadedFile>("upload")
			let parts = try form().files(field)
			#expect(parts.map(\.filename) == ["first.txt", "second.bin"])
			#expect(parts.last?.bytes == [0x01, 0x02, 0x03])
			#expect(try form().files(FormField<UploadedFile>("note")).isEmpty)
		}
	}
}

// MARK: - rooms

extension TypedServerIdentityTests {
	@Suite("typed room identity")
	struct RoomIdentityTests {
		@Test("a room scope derives its namespaced id")
		func roomScopeDerivesANamespacedID() {
			let room = U17Room("main")
			#expect(room.roomID == RoomID("u17:main"))
			#expect(room.roomID.rawValue == "u17:main")
			#expect(room.roomID != RoomID("main"), "two namespaces cannot collide")
			#expect(Set([room.roomID, RoomID(namespace: "u17", name: "main")]).count == 1)
		}

		@Test("the authorizer answers the typed and scoped doors with the string grant")
		func authorizerTypedDoors() async {
			let room = U17Room("main")
			let byString = StaticRoomAuthorizer(sessionID: "editor", roomID: "u17:main", role: .editor)
			let byToken = StaticRoomAuthorizer(sessionID: "editor", roomID: room.roomID, role: .editor)
			let byScope = StaticRoomAuthorizer(sessionID: "editor", room: room, role: .editor)

			for authorizer in [byString, byToken, byScope] {
				#expect(await authorizer.role(for: "editor", roomID: "u17:main") == .editor)
				#expect(await authorizer.role(for: "editor", roomID: room.roomID) == .editor)
				#expect(await authorizer.role(for: "editor", room: room) == .editor)
				#expect(await authorizer.role(for: "stranger", room: room) == nil)
			}
			#expect(StaticRoomAuthorizer.Grant(sessionID: "editor", roomID: room.roomID, role: .editor)
				== StaticRoomAuthorizer.Grant(sessionID: "editor", room: room, role: .editor))
		}

		@Test("the directory's typed doors reach the same resident room")
		func directoryTypedDoors() async throws {
			let room = U17Room("main")
			let store = InMemoryDocumentStore()
			let directory = RoomDirectory(
				authorizer: StaticRoomAuthorizer(sessionID: "editor", room: room, role: .editor),
				persistence: store,
				backplane: InMemoryPubSubBackplane(),
				clock: ManualRoomClock()
			)

			let role = try await directory.join(room: room, sessionID: "editor")
			#expect(role == .editor)
			#expect(await directory.isResident(roomID: room.roomID))
			#expect(await directory.residentRooms() == [room.roomID])

			let frame = WSBinaryFrame(
				header: WSBinaryHeader(lane: .durableOp, seq: 1),
				payload: [7, 7, 7]
			).encoded
			try await directory.commit(roomID: room.roomID, sessionID: "editor", frame: frame)
			#expect(await directory.lastSequence(roomID: room.roomID) == 1)
			#expect(await directory.history(roomID: room.roomID) == [frame])
			#expect(await store.walCount(roomID: room.roomID) == 1)

			// the scope door commits to the same room.
			let second = WSBinaryFrame(
				header: WSBinaryHeader(lane: .durableOp, seq: 2),
				payload: [8]
			).encoded
			try await directory.commit(room: room, sessionID: "editor", frame: second)
			#expect(await directory.lastSequence(roomID: room.roomID) == 2)
			#expect(await directory.history(roomID: room.roomID) == [frame, second])

			// the string door sees the same room the scope door opened.
			#expect(try await directory.join(roomID: "u17:main", sessionID: "editor") == .editor)
			await directory.leave(roomID: room.roomID, sessionID: "editor")
		}

		@Test("an ingress names its room by token and by scope")
		func ingressTypedIdentity() async {
			let room = U17Room("main")
			let authorizer = StaticRoomAuthorizer(sessionID: "editor", room: room, role: .editor)
			let directory = RoomDirectory(
				authorizer: authorizer,
				persistence: InMemoryDocumentStore(),
				backplane: InMemoryPubSubBackplane(),
				clock: ManualRoomClock()
			)
			let presence = PresenceBeacon(
				backplane: InMemoryPubSubBackplane(),
				clock: ManualRoomClock()
			)
			let tokenIngress = RoomIngress(
				roomID: room.roomID, rooms: directory, presence: presence,
				authorizer: authorizer
			) { _, _ in [] }
			let scopeIngress = RoomIngress(
				room: room, rooms: directory, presence: presence,
				authorizer: authorizer
			) { _, _ in [] }

			#expect(await tokenIngress.room == room.roomID)
			#expect(await scopeIngress.room == room.roomID)
			#expect(RoomIngress.roomHash(room.roomID) == RoomIngress.roomHash("u17:main"))
			#expect(RoomIngress.roomHash(room.roomID) != RoomIngress.roomHash("main"))
		}

		@Test("presence and the backplane speak the typed room")
		func presenceAndBackplaneTypedDoors() async {
			let room = U17Room("main")
			let backplane = InMemoryPubSubBackplane()
			let presence = PresenceBeacon(backplane: backplane, clock: ManualRoomClock())

			await presence.update(room: room, peerID: 7, x: 1.5, y: -2.5)
			await presence.update(roomID: room.roomID, peerID: 7, x: 2, y: -3)
			#expect(await presence.slotCount(room: room) == 1)
			#expect(await presence.slotCount(roomID: room.roomID) == 1)
			await presence.removePeer(roomID: room.roomID, peerID: 7)
			await presence.update(roomID: room.roomID, peerID: 8, x: 0, y: 0)
			await presence.removePeer(room: room, peerID: 8)
			#expect(await presence.slotCount(roomID: room.roomID) == 0)

			let stream = await backplane.subscribe(room: room)
			#expect(await backplane.subscriberCount(roomID: room.roomID) == 1)
			await backplane.publish(roomID: room.roomID, frame: [9])
			await backplane.publish(room: room, frame: [10])
			var received: [[UInt8]] = []
			for await frame in stream {
				received.append(frame)
				if received.count == 2 { break }
			}
			#expect(received == [[9], [10]])

			// the typed-id subscribe door reaches the same room.
			_ = await backplane.subscribe(roomID: room.roomID)
			#expect(await backplane.subscriberCount(roomID: room.roomID) == 2)
		}

		@Test("the persistence port's typed doors read what the string door wrote")
		func persistenceTypedDoors() async throws {
			let room = U17Room("main")
			let store = InMemoryDocumentStore()
			try await store.appendWAL(room: room, frame: [1, 2, 3])
			try await store.appendWAL(roomID: room.roomID, frame: [4])
			#expect(await store.walCount(roomID: room.roomID) == 2)

			let loaded = try await store.load(room: room)
			#expect(loaded.walOps == [[1, 2, 3], [4]])
			#expect(loaded.snapshot == nil)
			#expect(try await store.load(roomID: room.roomID).walOps.count == 2)

			try await store.compact(roomID: room.roomID, snapshot: [4, 5], throughSeq: 9)
			#expect(await store.snapshot(roomID: room.roomID) == [4, 5])
			#expect(await store.throughSeq(roomID: room.roomID) == 9)
			#expect(try await store.load(roomID: room.roomID).snapshot == [4, 5])
		}
	}
}

// MARK: - region policy

extension TypedServerIdentityTests {
	@Suite("region policy typed exclusions")
	struct RegionPolicyTypedTests {
		@Test("a token exclusion equals the spelling the scan derives")
		func tokenExclusionMatchesTheScan() throws {
			let policy = RegionPolicy(excluding: [WebUIServer.pageRegion.token])
			let scanned = try #require(RegionID(domID: WebUIServer.pageRegion.idToken))
			#expect(policy.excluded == [scanned])
			#expect(policy.excluded.contains(RegionID(WebUIServer.pageRegion.token)))
			#expect(!policy.excluded.contains(RegionID(seed: "webui-page")))
		}
	}
}

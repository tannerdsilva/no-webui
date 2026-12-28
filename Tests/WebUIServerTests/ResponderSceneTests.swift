import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import WebUI
import WebUIServer

// MARK: - the general responder scene

// `WebSceneItem.responder` is the door a host needs (a route table that is a
// runtime value, answered from the request's own session) and a probe needs (a
// route with response headers or a non-GET method). the claim under test is
// that a scene row really becomes a route with that method, and that the
// responder's own status and headers survive to the wire.

private struct ItemPath: StaticRoutePath { static let pattern: PathPattern = "/item" }

/// answers whatever method it is routed for, echoing the method as a header.
private struct MethodEchoResponder: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		HTTPResponse(status: .ok, headers: ["x-echo-method": request.method.rawValue])
	}
}

private struct ResponderApp: WebApp {
	let port: Int

	/// the protocol's door; a test drives the port-taking one.
	init() { self.port = 0 }
	init(port: Int) { self.port = port }

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.responder(.delete, ItemPath.self, MethodEchoResponder())
		WebSceneItem.routes([
			Route(method: .get, pattern: PathPattern("/table"), responder: MethodEchoResponder()),
		])
	}
}

@Suite("WebSceneItem.responder", .serialized)
struct ResponderSceneTests {

	@Test("a responder scene routes its own method and keeps its headers")
	func responderSceneRoutesItsMethod() async throws {
		let port = try await hostFreePort()
		let running = Task { try await ResponderApp(port: port).run() }
		try await hostWaitForListening(port: port)

		var delete = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/item")!)
		delete.httpMethod = "DELETE"
		let (_, deleteResponse) = try await URLSession.shared.data(for: delete)
		let deleteHTTP = try #require(deleteResponse as? HTTPURLResponse)
		#expect(deleteHTTP.statusCode == 200, "the scene named DELETE, so DELETE must route")
		#expect(deleteHTTP.value(forHTTPHeaderField: "x-echo-method") == "delete", "the responder's header must survive to the wire")

		// the scene named ONE method: the same path on a GET must not reach it.
		let (_, getResponse) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/item")!)
		#expect((getResponse as? HTTPURLResponse)?.statusCode != 200, "an unrouted method must not answer 200")

		// an adopted route table answers too: this is the door a framework
		// route family (a chunked-upload set) uses, and it must route exactly
		// as a scene row does.
		let (_, tableResponse) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/table")!)
		let tableHTTP = try #require(tableResponse as? HTTPURLResponse)
		#expect(tableHTTP.statusCode == 200, "an adopted route must answer")
		#expect(tableHTTP.value(forHTTPHeaderField: "x-echo-method") == "get")

		running.cancel()
		try await hostRun(bounded: .seconds(15), "the responder app's group to finish shutting down") {
			try await running.value
		}
		try await hostAssertClosed(port: port)
	}
}

import Testing
import WebUI

// the contract of `RouteValue`: the inverse of `RoutePath`.
//
// a `RoutePath` value emits an href from its fields; a `RouteValue` is the same
// declaration read the other way — `match(path:)` turns a path back into the
// value that would have emitted it. the round trip is the point: the pattern,
// the href and the parser are one declaration, so a path a page links to is a
// path a handler can read back, and a traversal path is rejected instead of
// decoding into a capture that escapes the route.

private struct PostRoute: RouteValue {
	static let pattern = PathPattern("/posts/:id")
	let id: String

	init(id: String) {
		self.id = id
	}

	init?(params: [String: String]) {
		guard let id = params["id"], !id.isEmpty else { return nil }
		self.id = id
	}

	var href: String { "/posts/\(id)" }
}

private struct FolderRoute: RouteValue {
	static let pattern = PathPattern("/folders/:folder/files/*path")
	let folder: String
	let path: String

	init(folder: String, path: String) {
		self.folder = folder
		self.path = path
	}

	init?(params: [String: String]) {
		guard let folder = params["folder"], !folder.isEmpty,
		      let path = params["path"], !path.isEmpty
		else { return nil }
		self.folder = folder
		self.path = path
	}

	var href: String { "/folders/\(folder)/files/\(path)" }
}

private struct IndexRoute: RouteValue {
	static let pattern = PathPattern("/index")
	var href: String { "/index" }

	init() {}

	init?(params: [String: String]) {
		self.init()
	}
}

@Suite("route value")
struct RouteValueTests {

	@Test("a parameterized route round-trips from value to href to value")
	func roundTrip() {
		let route = PostRoute(id: "7")
		#expect(route.href == "/posts/7")

		let parsed = PostRoute.match(path: route.href)
		#expect(parsed?.id == "7", "got: \(String(describing: parsed))")
		#expect(parsed?.href == route.href)
	}

	@Test("a capture is percent-decoded on the way back")
	func percentDecodedCapture() {
		let parsed = PostRoute.match(path: "/posts/hello%20world")
		#expect(parsed?.id == "hello world", "got: \(String(describing: parsed))")
	}

	@Test("a trailing slash is insignificant to the match")
	func trailingSlash() {
		#expect(PostRoute.match(path: "/posts/7/")?.id == "7")
	}

	@Test("a wildcard capture round-trips a nested path")
	func wildcardRoundTrip() {
		let route = FolderRoute(folder: "docs", path: "a/b/c.txt")
		#expect(route.href == "/folders/docs/files/a/b/c.txt")

		let parsed = FolderRoute.match(path: route.href)
		#expect(parsed?.folder == "docs")
		#expect(parsed?.path == "a/b/c.txt")
		#expect(parsed?.href == route.href)
	}

	@Test("a literal route matches itself and rejects another path")
	func literalRoute() {
		#expect(IndexRoute.match(path: "/index") != nil)
		#expect(IndexRoute.match(path: "/index/") != nil)
		#expect(IndexRoute.match(path: "/other") == nil)
		#expect(IndexRoute.match(path: "") == nil)
	}

	@Test("a path that does not fit the pattern does not match")
	func wrongShape() {
		#expect(PostRoute.match(path: "/posts") == nil)
		#expect(PostRoute.match(path: "/posts/7/comments") == nil)
		#expect(PostRoute.match(path: "/comments/7") == nil)
		#expect(PostRoute.match(path: "/posts/hello") != nil)
	}

	@Test("captures that do not name a value answer nil")
	func invalidCaptures() {
		// /posts/:id requires a non-empty id; the trailing slash collapses, so
		// this path has no capture to hand `init?(params:)`.
		#expect(PostRoute.match(path: "/posts/") == nil)
	}

	@Test("traversal paths are rejected")
	func traversalRejected() {
		#expect(PostRoute.match(path: "/posts/..") == nil, "a .. segment")
		#expect(PostRoute.match(path: "/posts/.") == nil, "a . segment")
		#expect(PostRoute.match(path: "/posts/../admin") == nil, "a .. segment above the route")
		#expect(PostRoute.match(path: "/posts/%2e%2e") == nil, "an encoded ..")
		#expect(PostRoute.match(path: "/posts/%2E%2E") == nil, "an upper-case encoded ..")
		#expect(PostRoute.match(path: "/posts/..%2fadmin") == nil, "an encoded path separator")
		#expect(PostRoute.match(path: "/posts/a%2fb") == nil, "an encoded separator inside a capture")
		#expect(PostRoute.match(path: "/posts/..%5cadmin") == nil, "an encoded backslash")
		#expect(FolderRoute.match(path: "/folders/docs/files/../../secrets") == nil)
		#expect(FolderRoute.match(path: "/folders/docs/files/a%2f..%2f..") == nil)
	}

	@Test("a dot inside a segment is not a traversal")
	func dotInsideSegment() {
		#expect(PostRoute.match(path: "/posts/a..b")?.id == "a..b")
		#expect(PostRoute.match(path: "/posts/v1.2")?.id == "v1.2")
	}
}

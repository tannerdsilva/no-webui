import Logging
import WebUI
import WebUIBlocks
import WebUIServer

// MARK: - the standalone blocks app
//
// one block per process: `WebUIShowcase --block <name>` (default `index`, which
// lists every block). the app's route table is two scenes — the block at `/`
// plus the historic `/index.html` alias the render-closure init served — served
// through `WebApp`, so the page and its events share the one runtime the app
// mints. serving one block per process keeps every block genuinely standalone,
// which is the property the p6 exit gate asks for, and the index links them all.

/// the block this process serves, read once from the process arguments.
///
/// one block per process is a process-level fact, and a `WebPage` is named by
/// type (not by instance), so the selection is a static: `--block <name>`
/// selects one block, absent/`index` selects the index.
enum ServedBlock {
	/// the raw `--block` value, default `index`.
	static let name = selectorValue("--block", default: "index")

	/// the selected block, or nil for the index.
	static let block = Block(rawValue: name)

	/// `--dir` (the document's base direction), or nil when absent/empty.
	static let dir: String? = {
		let dir = stringFlag(named: "--dir", default: "")
		return dir.isEmpty ? nil : dir
	}()
}

/// the block page: one block's standalone document, with the app's runtime
/// config folded in.
struct BlocksPage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		guard let block = ServedBlock.block else {
			return WebUIBlocks.indexDocument(dir: ServedBlock.dir, runtime: runtime)
		}
		return WebUIBlocks.document(for: block, dir: ServedBlock.dir, runtime: runtime)
	}
}

/// the block's route: the root path, spelled once.
struct BlocksRootPath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// the historic alias the render-closure init answered beside `/`.
struct BlocksIndexAliasPath: StaticRoutePath {
	static let pattern = PathPattern("/index.html")
}

/// the standalone blocks server, as one `WebApp`.
struct WebUIBlocksApp: WebApp {
	let port: Int

	init() {
		self.init(port: selectorPort("--block", default: 9093))
	}

	init(port: Int) {
		self.port = port
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.page(BlocksRootPath.self, BlocksPage.self)
		WebSceneItem.page(BlocksIndexAliasPath.self, BlocksPage.self)
	}
}

/// the process door `main.swift` dispatches to.
struct WebUIBlocksServer {
	static func run(port: Int) async throws {
		guard ServedBlock.name == "index" || ServedBlock.block != nil else {
			let known = (["index"] + Block.allCases.map { $0.rawValue }).joined(separator: ", ")
			Logger(label: "webui.blocks").error("unknown block '\(ServedBlock.name)'; known blocks: \(known)")
			return
		}
		Logger(label: "webui.blocks").info(
			"serving block '\(ServedBlock.name)' on http://0.0.0.0:\(port)"
		)
		try await WebUIBlocksApp(port: port).run()
	}
}

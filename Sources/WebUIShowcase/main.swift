import Foundation

// MARK: - dispatcher
//
// one binary, three doors:
//
//   WebUIShowcase                       render the static artifact (today's
//                                       `--generate` behavior, written to
//                                       designer/previews/showcase.html)
//   WebUIShowcase --generate <path>     render the static artifact to <path>
//   WebUIShowcase --serve [port]        host the live showcase (the old
//                                       WebUIShowcaseServer, default :9092)
//   WebUIShowcase --block <name>        host one standalone block (the old
//                                       WebUIBlocksServer, default index/:9093)
//
// the port rides the selector positionally (`--serve 9092`) because that is how
// the designer scripts call it; `--port N` is still honored, exactly as each of
// the absorbed binaries accepted it.

let showcaseArguments = CommandLine.arguments

if showcaseArguments.contains("--serve") {
	try await WebUIShowcaseServer.run(port: selectorPort("--serve", default: 9092))
} else if showcaseArguments.contains("--block") {
	try await WebUIBlocksServer.run(
		port: selectorPort("--block", default: 9093),
		blockName: selectorValue("--block", default: "index")
	)
} else if showcaseArguments.contains("--render-bench") {
	// the old showcase server's profiling flag printed its table and exited;
	// it stays reachable without the selector so that invocation is unchanged.
	try await WebUIShowcaseServer.run(port: selectorPort("--serve", default: 9092))
} else {
	let path = stringFlag(named: "--generate", default: "designer/previews/showcase.html")
	try writeShowcase(to: path)
}

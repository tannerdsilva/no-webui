import Foundation

// MARK: - dispatcher
//
// one binary, five doors:
//
//   WebUIProbe --styled                 the styled-element probe (byte-identical
//                                       component comparisons, then exits)
//   WebUIProbe --cascade --generate <path>
//   WebUIProbe --cascade --control <path>
//                                       the host-cascade pair (W5.3)
//   WebUIProbe --event-deck [port]      the wave-4 event deck (default :39000)
//   WebUIProbe --desktop [port]         the phase-1 desktop workspace shell
//                                       (default :39001)
//   WebUIProbe bench                    the render benchmark (µs/render, bytes,
//                                       allocs/render, peak RSS)
//
// a mode's own flags are unchanged from the binary it came from; the event
// deck's port rides the selector positionally (`--event-deck 39000`) because
// that is how the designer script calls it, and `--port N` still works. the
// desktop workspace follows the same selector form.

let probeArguments = CommandLine.arguments

if probeArguments.contains("--styled") {
	runStyledProbe()
} else if probeArguments.contains("--cascade") {
	runCascadeProbe()
} else if probeArguments.contains("--event-deck") {
	try await WebUIEventDeck.run(port: selectorPort("--event-deck", default: 39000))
} else if probeArguments.contains("--desktop") {
	try await WebUIDesktopProbe.run(port: selectorPort("--desktop", default: 39001))
} else if probeArguments.contains("--canva-sync") {
	try await CanvaSyncProbe.run(port: selectorPort("--canva-sync", default: CanvaSyncProbe.defaultPort))
} else if probeArguments.contains("--canva") {
	try await CanvaProbe.run(port: selectorPort("--canva", default: CanvaProbe.defaultPort))
} else if probeArguments.contains("--sheets") {
	try await SheetsProbe.run(port: selectorPort("--sheets", default: SheetsProbe.defaultPort))
} else if probeArguments.contains("--docs") {
	try await DocsProbe.run(port: selectorPort("--docs", default: DocsProbe.defaultPort))
} else if probeArguments.contains("--media") {
	try await MediaProbe.run(port: selectorPort("--media", default: MediaProbe.defaultPort))
} else if probeArguments.contains("--extensions") {
	try await ExtensionProbe.run(port: selectorPort("--extensions", default: ExtensionProbe.defaultPort))
} else if probeArguments.contains("--webgl2-fixtures") {
	WebGL2Fixtures.run()
} else if probeArguments.contains("bench") || probeArguments.contains("--bench") {
	runBench()
} else {
	print("usage: WebUIProbe --styled")
	print("       WebUIProbe --cascade --generate <path> | --cascade --control <path>")
	print("       WebUIProbe --event-deck [port]")
	print("       WebUIProbe --desktop [port]")
	print("       WebUIProbe --canva [port]")
	print("       WebUIProbe --canva-sync [port]")
	print("       WebUIProbe --sheets [port]")
	print("       WebUIProbe --docs [port]")
	print("       WebUIProbe --media [port]")
	print("       WebUIProbe --extensions [port]")
	print("       WebUIProbe --webgl2-fixtures")
	print("       WebUIProbe bench [--iterations N] [--warmup N]")
	exit(1)
}

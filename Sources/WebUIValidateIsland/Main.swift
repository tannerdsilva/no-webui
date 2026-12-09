import WebUIClientRuntime
import WebUIIslandFixtures

// the validate product. its region's `data-webui-args` is the rules envelope
// (`{"value": …, "rules": […]}`, rewritten in place by the engine's
// `data-island-input` wiring), so the payload *is* the mount args object:
// `IslandEntry.runArgs` is the door that carries the whole object to
// `ValidateIsland.body`. the generic string `run` extracts `args.input` and
// would render every region from an empty input, dropping the rules.
//
// the host build just needs a main (the target is wasm-only in practice); the
// whole surface is the shared harness's five exports.
@main
struct WebUIValidateIsland {
	static func main() {
		IslandEntry.runArgs(ValidateIsland.self)
	}
}

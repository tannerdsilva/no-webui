import Foundation

// MARK: - flag parsing (shared by the three modes)

/// `--flag <int>` with a default (the same parser shape the showcase and blocks
/// servers shared before the merge).
func intFlag(named name: String, default fallback: Int) -> Int {
	if let i = CommandLine.arguments.firstIndex(of: name),
	   i + 1 < CommandLine.arguments.count,
	   let v = Int(CommandLine.arguments[i + 1]), v > 0 {
		return v
	}
	return fallback
}

/// `--flag <string>` with a default.
func stringFlag(named name: String, default fallback: String) -> String {
	if let i = CommandLine.arguments.firstIndex(of: name),
	   i + 1 < CommandLine.arguments.count {
		return CommandLine.arguments[i + 1]
	}
	return fallback
}

/// the value a selector carries positionally (`--block dashboard`), or the
/// fallback when the selector has no value of its own. a following `--flag` is
/// never mistaken for the value.
func selectorValue(_ selector: String, default fallback: String) -> String {
	guard let i = CommandLine.arguments.firstIndex(of: selector),
	      i + 1 < CommandLine.arguments.count else { return fallback }
	let value = CommandLine.arguments[i + 1]
	return value.hasPrefix("--") ? fallback : value
}

/// the port a selector carries: `--serve 9092` positionally (the contract the
/// designer scripts use), else `--port N`, else the mode's own default.
func selectorPort(_ selector: String, default fallback: Int) -> Int {
	if let i = CommandLine.arguments.firstIndex(of: selector),
	   i + 1 < CommandLine.arguments.count,
	   let value = Int(CommandLine.arguments[i + 1]), value > 0 {
		return value
	}
	return intFlag(named: "--port", default: fallback)
}

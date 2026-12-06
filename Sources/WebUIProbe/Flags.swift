import Foundation

// MARK: - flag parsing (shared by the modes that take one)

/// `--flag <int>` with a default.
func intFlag(named name: String, default fallback: Int) -> Int {
	if let i = CommandLine.arguments.firstIndex(of: name),
	   i + 1 < CommandLine.arguments.count,
	   let v = Int(CommandLine.arguments[i + 1]), v > 0 {
		return v
	}
	return fallback
}

/// the port a selector carries: `--event-deck 39000` positionally (the contract
/// the designer script uses), else `--port N`, else the mode's own default.
func selectorPort(_ selector: String, default fallback: Int) -> Int {
	if let i = CommandLine.arguments.firstIndex(of: selector),
	   i + 1 < CommandLine.arguments.count,
	   let value = Int(CommandLine.arguments[i + 1]), value > 0 {
		return value
	}
	return intFlag(named: "--port", default: fallback)
}

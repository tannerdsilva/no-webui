import WebUIMarkup
import WebUISharedCore

// MARK: - Validate capability island
//
// the same swift validation logic the server/authority runs
// (`ClientFieldValidator`), compiled into a small standalone wasm module
// (next architecture d3). the engine lazily fetches the artifact when a page
// declares the `validate` capability, calls `webui_render_region` /
// `webui_validate`, and applies the result locally — no round trip.

public enum ValidateIsland {

	/// decode a rules array from js object form:
	/// `{"rules":[{"rule":"required"},{"rule":"minLength","arg":3},{"rule":"email"}]}`
	/// returns nil on malformed input (the caller degrades to server-authoritative).
	public static func decodeRules(json: String) -> [ClientValidationRule]? {
		guard let root = try? JSONValue.parse(json),
		      case .object(let dict) = root,
		      case .array(let entries)? = dict["rules"] else { return nil }
		var rules: [ClientValidationRule] = []
		for entry in entries {
			guard case .object(let obj) = entry,
			      case .string(let kind)? = obj["rule"] else { return nil }
			let kindScalars = Array(kind.unicodeScalars)
			func matches(_ literal: String) -> Bool {
				kindScalars.elementsEqual(literal.unicodeScalars)
			}
			if matches("required") {
				rules.append(.required)
			} else if matches("minLength") {
				guard let arg = intArgument(obj["arg"]) else { return nil }
				rules.append(.minLength(arg))
			} else if matches("maxLength") {
				guard let arg = intArgument(obj["arg"]) else { return nil }
				rules.append(.maxLength(arg))
			} else if matches("email") {
				rules.append(.email)
			} else if matches("contains") {
				guard case .string(let needle)? = obj["arg"] else { return nil }
				rules.append(.contains(needle))
			} else {
				return nil
			}
		}
		return rules
	}

	/// evaluate `{"value": "...", "rules":[...]}`; returns the first failing
	/// rule's message (or `("", true)` when every rule passes).
	public static func evaluate(json: String) -> (ok: Bool, message: String) {
		guard let root = try? JSONValue.parse(json),
		      case .object(let dict) = root else {
			return (false, "invalid request")
		}
		let value: String
		if case .string(let v)? = dict["value"] {
			value = v
		} else {
			value = ""
		}
		guard let rules = rules(from: dict["rules"]) else {
			return (false, "unknown rules")
		}
		let validator = ClientFieldValidator(rules: rules)
		if let message = validator.validate(value) {
			return (false, message)
		}
		return (true, "")
	}

	/// the region html emitted for a `data-webui-args` json payload — stamped
	/// with `role="status"` so the live result is announced.
	///
	/// the markup is the `ViewNode` DSL: the same `Div`/`Span`/`Text` a page
	/// uses, settled through the one arena serializer. the input stays the
	/// region's whole json args (`{value, rules}`) because that is what this
	/// artifact's `webui_render_region` receives — see `WebUIValidateIsland`'s
	/// entry, which keeps the rules-aware hook rather than the generic string
	/// `run` (the generic mount envelope carries `{"input": …}`, not rules).
	public static func regionHTML(argsJSON: String) -> String {
		let result = evaluate(json: argsJSON)
		let stateClass = result.ok ? "island--ok" : "island--error"
		let text = result.ok ? "valid" : (result.message.isEmpty ? "not valid" : result.message)
		return Element(
			.div,
			[
				.class(ClassName("island island--validate " + stateClass)),
				.role(.status),
			]
		) {
			Span(class: "island__dot") {}
			Span(class: "island__msg") {
				Text(text)
			}
		}.viewNode.markup.html
	}

	private static func rules(from value: JSONValue?) -> [ClientValidationRule]? {
		guard let value else { return [] }
		let json = value.serialize()
		return decodeRules(json: "{\"rules\":\(json)}")
	}

	private static func intArgument(_ value: JSONValue?) -> Int? {
		if case .number(let n)? = value { return Int(n) }
		if case .string(let s)? = value { return Int(s) }
		return nil
	}
}

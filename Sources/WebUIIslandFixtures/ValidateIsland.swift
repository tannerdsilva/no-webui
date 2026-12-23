import WebUIWire

// MARK: - Validate capability island
//
// the same swift validation logic the server/authority runs
// (`ClientFieldValidator`), compiled into a small standalone wasm module
// (next architecture d3). the engine lazily fetches the artifact when a page
// declares the `validate` capability, calls `webui_render_region`, and applies
// the result locally — no round trip.
//
// the region's `data-webui-args` is the whole payload
// (`{"value": …, "rules": […]}`), which the engine rewrites in place on
// `data-island-input`, so the product mounts through `IslandEntry.runArgs`:
// the args object *is* the input, and no envelope extraction can drop the
// rules.

// MARK: - ValidateIslandClass

/// the validate region's class tokens.
///
/// `island`, `island--ok` and `island--error` are the class selectors the
/// design-system sheet declares; `island--validate` is the region's own marker,
/// which the sheet does not style. an island artifact cannot import the design
/// system's generated `SheetClass` catalog (it links only the wire leaf), so the
/// fixture names the four tokens it writes as one vocabulary instead of spelling
/// them at the call site.
enum ValidateIslandClass: String, Sendable, CSSClass {
	/// the chip frame the sheet styles.
	case island
	/// the region marker the smoke page's validate fixture carries.
	case validate = "island--validate"
	/// a passing result.
	case ok = "island--ok"
	/// a failing result.
	case error = "island--error"
}

/// the validate island: a field's rules and its current value in, its result
/// markup out.
///
/// ``body(_:width:)`` is both the page's server-rendered fallback and the
/// artifact's `webui_render_region` answer — one markup path, so the two
/// cannot drift.
public enum ValidateIsland: Island {
	/// the mount args object, verbatim: `{"value": …, "rules": […]}`.
	public typealias Input = String

	/// the region renders the shipped sheet's own classes (`island`,
	/// `island--ok`, `island--error`) plus its own marker, so it declares no
	/// ``Style`` of its own and the host document ships no `@layer host` rule
	/// for it. naming ``EmptyStyleScope`` is the explicit spelling of the
	/// contract's default, not a second vocabulary.
	public typealias Styles = EmptyStyleScope

	/// the capability name the engine fetches `/__assets/webui-validate.wasm`
	/// under.
	public static let name = "validate"

	/// the region's `data-webui-args` is the payload itself (`{value, rules}`),
	/// not the `{input, width}` envelope: a bundle member renders through the
	/// whole-args door, matching the product's `IslandEntry.runArgs` entry.
	public static let argsStyle: IslandArgsStyle = .wholeArgs

	/// the region's identity as a value: the grant, the engine's lazy-fetch url
	/// for it, and the two flags.
	///
	/// a page can mount this region from the handle alone
	/// (`IslandMount(ValidateIsland.handle, …)`), so a host that cannot name the
	/// conformance — the product target is wasm-only — still mounts the exact
	/// identity the artifact declares.
	public static let handle = IslandHandle(name: name)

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

	/// the region's markup for its mount args: the dot and the message, stamped
	/// `role="status"` so the live result is announced.
	///
	/// `width` is not consulted — the strip is a two-span row that wraps on its
	/// own — but the island contract carries it.
	public static func body(_ argsJSON: String, width: Int?) -> ViewNode {
		let result = evaluate(json: argsJSON)
		let stateClass: ValidateIslandClass = result.ok ? .ok : .error
		let text = result.ok ? "valid" : (result.message.isEmpty ? "not valid" : result.message)
		return Element(
			.div,
			[
				.class(ClassName(
					ClassName(ValidateIslandClass.island),
					ClassName(ValidateIslandClass.validate),
					ClassName(stateClass)
				)),
				.role(.status),
			]
		) {
			Span(class: "island__dot") {}
			Span(class: "island__msg") {
				Text(text)
			}
		}.viewNode
	}

	/// the region html for a `data-webui-args` payload — the server-side
	/// fallback, rendered through ``body(_:width:)`` so there is one markup path.
	public static func regionHTML(argsJSON: String) -> String {
		body(argsJSON, width: nil).markup.html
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

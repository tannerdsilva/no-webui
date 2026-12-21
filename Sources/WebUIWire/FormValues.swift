
// MARK: - FormValues
//
// the decoded urlencoded/multipart field set, and the same set as the engine's
// submit payload hands it to a handler: a repeated key keeps its first value
// for the dictionary-style getters and all of them for `all(_:)`. typed
// getters coerce the form spellings a browser actually sends.
//
// it lives here (not in `WebUIServer`, where it started) so the HTTP body
// reader and `EventData` share one type: `WebUI` re-exports this module, so
// the move is invisible to a consumer. the `FieldID` door below is additive —
// a string literal keeps resolving to the string-keyed subscript above it.

/// the text fields of a parsed request body, keyed by field name.
public struct FormValues: Sendable {
	private let storage: [String: [String]]

	package init(_ storage: [String: [String]]) {
		self.storage = storage
	}

	/// build the form an event carried. each payload value becomes the text the
	/// browser would have posted for it: a string as itself, a bool as
	/// `"true"`/`"false"`, a number as its decimal text, an array element-wise
	/// in order. `.null` and `.object` carry no form text and are skipped.
	public init(event: EventData) {
		var storage: [String: [String]] = [:]
		for (name, value) in event.data {
			guard let strings = Self.strings(of: value) else { continue }
			storage[name] = strings
		}
		self.storage = storage
	}

	/// the first value for `name`, or nil.
	public subscript(_ name: String) -> String? {
		storage[name]?.first
	}

	/// the first value for `name`, or nil.
	public func string(_ name: String) -> String? {
		storage[name]?.first
	}

	/// the first value for `name` parsed as an integer, or nil.
	public func int(_ name: String) -> Int? {
		storage[name]?.first.flatMap(Int.init)
	}

	/// the first value for `name` parsed as a boolean, or nil. recognized
	/// spellings are the ones a browser sends for checkboxes and switches.
	public func bool(_ name: String) -> Bool? {
		guard let raw = storage[name]?.first else { return nil }
		switch raw.lowercased() {
		case "true", "1", "on", "yes": return true
		case "false", "0", "off", "no": return false
		default: return nil
		}
	}

	/// every value for a repeated `name`, in submission order.
	public func all(_ name: String) -> [String] {
		storage[name] ?? []
	}

	/// whether the body carried no fields at all.
	public var isEmpty: Bool {
		storage.isEmpty
	}

	// MARK: - the event payload

	/// the text a payload value contributes to a form, or nil when it carries
	/// none (`.null`, `.object`).
	private static func strings(of value: JSONValue) -> [String]? {
		switch value {
		case .null, .object:
			return nil
		case .bool(let flag):
			return [flag ? "true" : "false"]
		case .number(let number):
			return [decimalText(number)]
		case .string(let text):
			return [text]
		case .array(let items):
			return items.compactMap { strings(of: $0)?.first }
		}
	}

	/// a number as the text a form field would carry. integral values print
	/// without a fractional part — the same shape `JSONValue.serialize` emits —
	/// and everything else uses the stdlib's `Double.description`, so the type
	/// reaches for no platform string library.
	private static func decimalText(_ value: Double) -> String {
		guard value.isFinite else { return "" }
		let rounded = value.rounded()
		if rounded == value, value >= -9_007_199_254_740_992, value <= 9_007_199_254_740_992 {
			return String(Int64(value))
		}
		return String(value)
	}
}

// MARK: - the FieldID door

// the `FieldID` door lives beside the string-keyed members rather than replacing
// them: a `String` key names a posted form name, a `FieldID` names the field's
// own identity, and the doors differ in return type, not name.

extension FormValues {
	/// the first value for a field, or `""` when the form did not carry it.
	public subscript(_ field: FieldID) -> String {
		storage[field.rawValue]?.first ?? ""
	}

	/// the first value for a field, or nil when the form did not carry it.
	public func string(_ field: FieldID) -> String? {
		storage[field.rawValue]?.first
	}

	/// whether a checkbox/switch field is on.
	///
	/// absence is `false`: `extractFormData` omits an unchecked checkbox from
	/// the payload entirely, so "not submitted" and "off" are one answer.
	/// unrecognized text is also `false` — reading a form is not validation.
	public func bool(_ field: FieldID) -> Bool {
		guard let raw = storage[field.rawValue]?.first else { return false }
		switch raw.lowercased() {
		case "true", "1", "on", "yes": return true
		case "false", "0", "off", "no": return false
		default: return false
		}
	}

	/// the first value for a field parsed as an integer, or nil.
	public func int(_ field: FieldID) -> Int? {
		storage[field.rawValue]?.first.flatMap(Int.init)
	}
}

// MARK: - the typed field door

extension FormValues {
	/// the first value for a typed field, decoded as that field's value type, or
	/// nil when the form did not carry the field or its text is not that type.
	///
	/// the same decode ``FormField/decode(_:)-(FormValues)`` runs, reached
	/// through the subscript a handler reads a form with. a string key still
	/// resolves to the string-keyed subscript, so the typed door is additive.
	///
	/// both field kinds resolve here: `FormField<UploadedFile>` is spellable now
	/// that `WebUI.UploadedFile` conforms to `FormFieldValue` (the conformance
	/// lives with the type in `UploadZone.swift`), and `FormField<Password>`
	/// decodes to the redacted value.
	public subscript<V: FormFieldValue>(_ field: FormField<V>) -> V? {
		self[field.wireName].flatMap(V.decodeFormValue)
	}
}

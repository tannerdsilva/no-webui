import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - IslandPayloadMacro

/// `@IslandPayload` — the compile-time payload codec.
///
/// two roles: **member** emits the five members the two payload protocols need
/// (the buffer-level `islandEncode(count:)`, `islandEncode(_:destination:)` and
/// `init?(islandDecode:)`, plus the cursor-level `islandEncode(into:)` and
/// `init(islandDecoding:)` the layout actually lives in), and **extension**
/// attaches the four conformances. the host writes the type and its stored
/// properties; the layout is generated from the declarations, with zero
/// reflection at run time and zero `Codable`.
///
/// ```swift
/// @IslandPayload
/// public struct ChartSpec: Sendable, Equatable {
///     public var title: String
///     public var values: [Double]
/// }
/// ```
///
/// the emitted bytes are the layout ``WebUIIslandWire/IslandCodec`` documents,
/// and are byte-identical to the hand-rolled `ChartSpec` conformance this
/// replaces (`W7` moves the type onto the macro). a nested `@IslandPayload`
/// struct is written in place, with no length prefix; an integer raw-value
/// enum is written as its raw value.
///
/// the macro diagnoses what it cannot encode instead of emitting code that
/// would not compile: a class, a generic payload, a computed property, a `let`
/// stored property, an attributed (property-wrapped) property, a type outside
/// the supported set, and any enum that is not a plain integer raw-value enum.
public struct IslandPayloadMacro: MemberMacro, ExtensionMacro {

	// MARK: - extension role: the conformances

	public static func expansion(
		of node: AttributeSyntax,
		attachedTo declaration: some DeclGroupSyntax,
		providingExtensionsOf type: some TypeSyntaxProtocol,
		conformingTo _: [TypeSyntax],
		in _: some MacroExpansionContext
	) throws -> [ExtensionDeclSyntax] {
		// the member role owns every diagnostic. when it refused the host it
		// emitted no members, so adding the conformance here would only stack a
		// "does not conform" error on top of the message that explains why.
		guard case .shape(let shape) = analyse(declaration, attribute: node) else { return [] }

		// the initializers live here, not in the member role: a member the macro
		// adds to the struct body suppresses the synthesized memberwise
		// initializer, and `Point(x: 1)` must keep working. an extension member
		// does not suppress it.
		let access = accessPrefix(declaration)
		let decodeBody = decodeBody(for: shape, indent: "        ").joined(separator: "\n")
		return [
			try ExtensionDeclSyntax("""
			extension \(type.trimmed): IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
			    \(raw: access)init?(islandDecode buffer: UnsafeRawBufferPointer) {
			        guard let decoded = Self.islandDecoded(from: buffer) else { return nil }
			        self = decoded
			    }

			    \(raw: access)init(islandDecoding reader: inout WebUIIslandWire.IslandReader) throws(WebUIIslandWire.IslandCodecError) {
			\(raw: decodeBody)
			    }
			}
			"""),
		]
	}

	// MARK: - member role: the codec

	public static func expansion(
		of node: AttributeSyntax,
		providingMembersOf declaration: some DeclGroupSyntax,
		conformingTo _: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [DeclSyntax] {
		switch analyse(declaration, attribute: node) {
		case .shape(let shape):
			return members(for: shape, declaration: declaration)
		case .rejected(let rejections):
			for rejection in rejections {
				context.diagnose(
					Diagnostic(
						node: rejection.node,
						message: MacroExpansionErrorMessage(rejection.message),
						fixIts: rejection.fixIt.map { [$0] } ?? []
					)
				)
			}
			return []
		}
	}

	// MARK: - the emitted members

	private static func members(for shape: Shape, declaration: some DeclGroupSyntax) -> [DeclSyntax] {
		let access = accessPrefix(declaration)
		let encodeBody = encodeBody(for: shape).joined(separator: "\n")

		return [
			// the measure pass: the same write code, with the stores skipped, so
			// the count can never disagree with the bytes.
			DeclSyntax("""
			\(raw: access)func islandEncode(count: inout Int) {
			    count = islandEncodedByteCount()
			}
			"""),

			DeclSyntax("""
			@discardableResult
			\(raw: access)func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
			    let written = islandEncode(into: destination, capacity: islandEncodedByteCount())
			    return destination.advanced(by: written)
			}
			"""),

			DeclSyntax("""
			\(raw: access)func islandEncode(into writer: inout WebUIIslandWire.IslandWriter) {
			\(raw: encodeBody)
			}
			"""),
		]
	}

	private static func encodeBody(for shape: Shape) -> [String] {
		switch shape {
		case .record(let fields):
			return fields.flatMap { field in
				encodeLines(
					field.type,
					expression: "self.\(field.name)",
					slot: "_island\(slotName(field.name))",
					indent: "    "
				)
			}
		case .enumeration(let scalar):
			return ["    writer.\(scalar.write)(self.rawValue)"]
		}
	}

	private static func decodeBody(for shape: Shape, indent: String) -> [String] {
		switch shape {
		case .record(let fields):
			return fields.flatMap { field in
				let local = "_island\(slotName(field.name))"
				var lines = decodeLines(field.type, slot: local, indent: indent)
				lines.append("\(indent)self.\(field.name) = \(local)")
				return lines
			}
		case .enumeration(let scalar):
			return [
				"\(indent)let _islandRawStart = reader.offset",
				"\(indent)let _islandRaw = try reader.\(scalar.read)()",
				"\(indent)guard let _islandValue = Self(rawValue: _islandRaw) else {",
				"\(indent)    throw WebUIIslandWire.IslandCodecError(reason: .invalidEnumCase, offset: _islandRawStart)",
				"\(indent)}",
				"\(indent)self = _islandValue",
			]
		}
	}

	// MARK: - the layout, one type at a time

	/// the write statements for one value.
	///
	/// - Parameters:
	///   - type: the value's type, already classified.
	///   - expression: how to read the value at this level, e.g. `self.values`
	///     or `self.values[_islandValuesIndex0]`.
	///   - slot: the base name for the locals this level introduces. two levels
	///     of the same field never share a slot (each suffix is new), so a
	///     nested array declares distinct counters.
	private static func encodeLines(
		_ type: PayloadType,
		expression: String,
		slot: String,
		indent: String
	) -> [String] {
		switch type {
		case .scalar(let scalar):
			return ["\(indent)writer.\(scalar.write)(\(expression))"]
		case .string:
			return ["\(indent)writer.writeString(\(expression))"]
		case .nested:
			return ["\(indent)\(expression).islandEncode(into: &writer)"]
		case .optional(let inner):
			let value = "\(slot)Value"
			var lines = ["\(indent)if let \(value) = \(expression) {"]
			lines.append("\(indent)    writer.writePresence(true)")
			lines += encodeLines(inner, expression: value, slot: value, indent: indent + "    ")
			lines.append("\(indent)} else {")
			lines.append("\(indent)    writer.writePresence(false)")
			lines.append("\(indent)}")
			return lines
		case .array(let element):
			let count = "\(slot)Count"
			let index = "\(slot)Index"
			var lines = [
				"\(indent)let \(count) = min(\(expression).count, Int(UInt16.max))",
				"\(indent)writer.writeElementCount(\(count))",
				"\(indent)for \(index) in 0 ..< \(count) {",
			]
			lines += encodeLines(
				element,
				expression: "\(expression)[\(index)]",
				slot: "\(slot)Element",
				indent: indent + "    "
			)
			lines.append("\(indent)}")
			return lines
		}
	}

	/// the read statements for one value: they bind `slot` in the current scope.
	private static func decodeLines(_ type: PayloadType, slot: String, indent: String) -> [String] {
		switch type {
		case .scalar(let scalar):
			return ["\(indent)let \(slot) = try reader.\(scalar.read)()"]
		case .string:
			return ["\(indent)let \(slot) = try reader.readString()"]
		case .nested(let text):
			return ["\(indent)let \(slot) = try \(text)(islandDecoding: &reader)"]
		case .optional(let inner):
			// the presence tag is read first, so "absent" and "truncated here"
			// stay different facts: a missing tag throws, an absent value does not.
			var lines = ["\(indent)var \(slot): \(inner.text)?"]
			lines.append("\(indent)if try reader.readPresence() {")
			lines += decodeLines(inner, slot: "\(slot)Present", indent: indent + "    ")
			lines.append("\(indent)    \(slot) = \(slot)Present")
			lines.append("\(indent)}")
			return lines
		case .array(let element):
			let count = "\(slot)Count"
			var lines = [
				"\(indent)var \(slot): \(type.text) = []",
				"\(indent)let \(count) = try reader.readElementCount()",
				"\(indent)\(slot).reserveCapacity(\(count))",
				"\(indent)for _ in 0 ..< \(count) {",
			]
			lines += decodeLines(element, slot: "\(slot)Element", indent: indent + "    ")
			lines.append("\(indent)    \(slot).append(\(slot)Element)")
			lines.append("\(indent)}")
			return lines
		}
	}

	// MARK: - classification

	private enum Analysis {
		case shape(Shape)
		case rejected([Rejection])
	}

	private enum Shape {
		/// a struct: its stored properties, in declaration order.
		case record([Field])
		/// an integer raw-value enum: the width its raw value is written at.
		case enumeration(Scalar)
	}

	private struct Field {
		/// the property's source spelling, backticks intact.
		let name: String
		let type: PayloadType
	}

	private struct Scalar {
		let text: String
		let read: String
		let write: String
	}

	private struct Rejection {
		let node: Syntax
		let message: String
		let fixIt: FixIt?
	}

	private indirect enum PayloadType {
		case scalar(Scalar)
		case string
		case optional(PayloadType)
		case array(PayloadType)
		case nested(text: String)

		/// the type as written, for the one declaration an optional needs.
		var text: String {
			switch self {
			case .scalar(let scalar): return scalar.text
			case .string: return "String"
			case .optional(let inner): return "\(inner.text)?"
			case .array(let element): return "[\(element.text)]"
			case .nested(let text): return text
			}
		}
	}

	// MARK: - analysis

	/// the integer scalar at a fixed wire width, or `nil` for anything else.
	///
	/// `Int`/`UInt` are written at 8 bytes on every platform — the reader
	/// narrows them with `Int(exactly:)`, so a wasm32 island refuses a value it
	/// cannot hold instead of truncating one.
	private static func fixedWidthScalar(named name: String) -> Scalar? {
		switch name {
		case "Bool": return Scalar(text: "Bool", read: "readBool", write: "writeBool")
		case "Int": return Scalar(text: "Int", read: "readInt", write: "writeInt")
		case "UInt": return Scalar(text: "UInt", read: "readUInt", write: "writeUInt")
		case "Int32": return Scalar(text: "Int32", read: "readInt32", write: "writeInt32")
		case "Int64": return Scalar(text: "Int64", read: "readInt64", write: "writeInt64")
		case "UInt8": return Scalar(text: "UInt8", read: "readUInt8", write: "writeUInt8")
		case "UInt16": return Scalar(text: "UInt16", read: "readUInt16", write: "writeUInt16")
		case "UInt32": return Scalar(text: "UInt32", read: "readUInt32", write: "writeUInt32")
		case "UInt64": return Scalar(text: "UInt64", read: "readUInt64", write: "writeUInt64")
		case "Double": return Scalar(text: "Double", read: "readDouble", write: "writeDouble")
		default: return nil
		}
	}

	private static func classify(_ type: TypeSyntax) -> PayloadType? {
		if let identifier = type.as(IdentifierTypeSyntax.self) {
			let name = identifier.name.text
			if let arguments = identifier.genericArgumentClause?.arguments {
				// `Optional<T>` / `Array<T>` are the generic spellings of the two
				// shapes the layout has. any other generic spelling is unsupported.
				guard arguments.count == 1,
				      let first = arguments.first,
				      case .type(let argument) = first.argument else {
					return nil
				}
				if name == "Optional", let inner = classify(argument) {
					return .optional(inner)
				}
				if name == "Array", let element = classify(argument) {
					return .array(element)
				}
				return nil
			}
			if let scalar = fixedWidthScalar(named: name) { return .scalar(scalar) }
			if name == "String" { return .string }
			return .nested(text: identifier.trimmedDescription)
		}

		if let optional = type.as(OptionalTypeSyntax.self) {
			guard let inner = classify(optional.wrappedType) else { return nil }
			return .optional(inner)
		}

		if let array = type.as(ArrayTypeSyntax.self) {
			guard let element = classify(array.element) else { return nil }
			return .array(element)
		}

		// a qualified name is a nested payload too: the type's own conformance
		// is what the expansion calls, and `Module.Type` spells it exactly.
		if type.is(MemberTypeSyntax.self) {
			return .nested(text: type.trimmedDescription)
		}

		return nil
	}

	private static func analyse(_ declaration: some DeclGroupSyntax, attribute: AttributeSyntax) -> Analysis {
		if let structDecl = declaration.as(StructDeclSyntax.self) {
			return analyse(struct: structDecl)
		}
		if let enumDecl = declaration.as(EnumDeclSyntax.self) {
			return analyse(enum: enumDecl)
		}
		return .rejected([
			Rejection(
				node: Syntax(attribute),
				message: "@IslandPayload can only be applied to a struct or an enum",
				fixIt: nil
			),
		])
	}

	private static func analyse(struct structDecl: StructDeclSyntax) -> Analysis {
		var rejections: [Rejection] = []

		if let clause = structDecl.genericParameterClause {
			rejections.append(
				Rejection(
					node: Syntax(clause),
					message: "@IslandPayload does not support a generic payload: the wire layout is fixed at compile time, so every stored property needs a concrete type",
					fixIt: nil
				)
			)
		}

		var fields: [Field] = []
		for member in structDecl.memberBlock.members {
			guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { continue }
			// `static` members are not instance payload, and a `lazy` var has a
			// storage the initializer must not own.
			if varDecl.modifiers.contains(where: { ["static", "class", "lazy"].contains($0.name.text) }) {
				continue
			}

			for binding in varDecl.bindings {
				if let attribute = varDecl.attributes.first {
					rejections.append(
						Rejection(
							node: Syntax(attribute),
							message: "@IslandPayload cannot encode an attributed stored property: the stored type is the wrapper's, not the payload's — declare a plain `var`",
							fixIt: nil
						)
					)
					continue
				}

				if varDecl.bindingSpecifier.text == "let" {
					rejections.append(
						Rejection(
							node: Syntax(varDecl.bindingSpecifier),
							message: "@IslandPayload decodes into every stored property, so a payload property must be declared `var`",
							fixIt: FixIt(
								message: MacroExpansionFixItMessage("change 'let' to 'var'"),
								changes: [
									.replaceText(
										range: varDecl.bindingSpecifier.positionAfterSkippingLeadingTrivia
											..< varDecl.bindingSpecifier.endPositionBeforeTrailingTrivia,
										with: "var",
										in: Syntax(varDecl)
									),
								]
							)
						)
					)
					continue
				}

				if isComputed(binding.accessorBlock) {
					rejections.append(
						Rejection(
							node: Syntax(binding),
							message: "@IslandPayload encodes stored properties only: a computed property has no storage to write, so it cannot ride the wire",
							fixIt: nil
						)
					)
					continue
				}

				guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else {
					rejections.append(
						Rejection(
							node: Syntax(binding),
							message: "@IslandPayload requires each stored property to be a single named binding",
							fixIt: nil
						)
					)
					continue
				}

				guard let annotation = binding.typeAnnotation else {
					rejections.append(
						Rejection(
							node: Syntax(binding),
							message: "@IslandPayload needs an explicit type annotation on '\(identifier.identifier.trimmedDescription)': the wire width is chosen from the declared type, and the macro cannot infer one",
							fixIt: nil
						)
					)
					continue
				}

				guard let type = classify(annotation.type) else {
					rejections.append(
						Rejection(
							node: Syntax(annotation.type),
							message: "@IslandPayload cannot encode '\(annotation.type.trimmedDescription)': supported are Bool, Int, UInt, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Double, String, Optional<T>, [T], an integer raw-value enum, and a nested @IslandPayload struct",
							fixIt: nil
						)
					)
					continue
				}

				fields.append(Field(name: identifier.identifier.trimmedDescription, type: type))
			}
		}

		if !rejections.isEmpty { return .rejected(rejections) }
		return .shape(.record(fields))
	}

	private static func analyse(enum enumDecl: EnumDeclSyntax) -> Analysis {
		if enumDecl.modifiers.contains(where: { $0.name.text == "indirect" }) {
			return .rejected([
				Rejection(
					node: Syntax(enumDecl),
					message: "@IslandPayload does not support an indirect enum: a payload enum is a flat integer raw value",
					fixIt: nil
				),
			])
		}

		// the raw type is the one inherited entry that names an integer scalar.
		// `String`, `Double` and `Character` raw values have no wire width here,
		// so they are refused with the reason instead of a generic message.
		var scalar: Scalar?
		var foreignRawType: TypeSyntax?
		if let inheritance = enumDecl.inheritanceClause {
			for inherited in inheritance.inheritedTypes {
				let name = inherited.type.as(IdentifierTypeSyntax.self)?.name.text
					?? inherited.type.as(MemberTypeSyntax.self)?.name.text
				guard let name else { continue }
				if let found = fixedWidthScalar(named: name) {
					scalar = found
					break
				}
				if ["String", "Double", "Character", "Float"].contains(name) {
					foreignRawType = inherited.type
				}
			}
		}

		if let foreignRawType {
			return .rejected([
				Rejection(
					node: Syntax(foreignRawType),
					message: "@IslandPayload supports integer raw-value enums only: '\(foreignRawType.trimmedDescription)' has no fixed wire width",
					fixIt: nil
				),
			])
		}

		guard let scalar else {
			return .rejected([
				Rejection(
					node: Syntax(enumDecl.name),
					message: "@IslandPayload needs an integer raw type on \(enumDecl.name.text): declare e.g. 'enum \(enumDecl.name.text): UInt8'",
					fixIt: nil
				),
			])
		}

		var caseCount = 0
		for member in enumDecl.memberBlock.members {
			guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
			for element in caseDecl.elements {
				if element.parameterClause != nil {
					return .rejected([
						Rejection(
							node: Syntax(element),
							message: "@IslandPayload cannot encode '\(element.name.text)' with associated values: a payload enum is a raw value, and no wire format exists for a payload-carrying case",
							fixIt: nil
						),
					])
				}
				caseCount += 1
			}
		}

		guard caseCount > 0 else {
			return .rejected([
				Rejection(
					node: Syntax(enumDecl.name),
					message: "@IslandPayload needs at least one case: '\(enumDecl.name.text)' has no raw value to encode",
					fixIt: nil
				),
			])
		}

		return .shape(.enumeration(scalar))
	}

	// MARK: - helpers

	/// a computed property has an accessor block that reads; `willSet`/`didSet`
	/// observers do not make a stored property computed.
	private static func isComputed(_ block: AccessorBlockSyntax?) -> Bool {
		guard let block else { return false }
		switch block.accessors {
		case .getter:
			return true
		case .accessors(let list):
			return list.contains { accessor in
				let name = accessor.accessorSpecifier.text
				return name == "get" || name == "_read" || name == "read"
			}
		}
	}

	private static func accessPrefix(_ declaration: some DeclGroupSyntax) -> String {
		if declaration.modifiers.contains(where: { $0.name.text == "public" }) { return "public " }
		if declaration.modifiers.contains(where: { $0.name.text == "package" }) { return "package " }
		return ""
	}

	/// the local-name stem for a property: its identifier with the backticks
	/// and any punctuation removed, first letter capitalized.
	private static func slotName(_ name: String) -> String {
		var cleaned = ""
		for character in name where character.isLetter || character.isNumber {
			cleaned.append(character)
		}
		guard let first = cleaned.first else { return "Field" }
		return first.uppercased() + cleaned.dropFirst()
	}
}

import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing
@testable import WebUIDesignSystemMacros

// `@IslandPayload`'s expansion is the wire contract, so it is pinned textually:
// a change to the emitted layout is a change to what ships on the wire and
// must show up as a diff here, never as a silent byte shift.

private func assertExpansion(
	_ source: String,
	expanded expected: String
) {
	assertMacroExpansion(
		source,
		expandedSource: expected,
		macroSpecs: ["IslandPayload": MacroSpec(type: IslandPayloadMacro.self)],
		failureHandler: { spec in Issue.record(Comment(stringLiteral: spec.message)) }
	)
}

/// asserts a misuse produces the expected diagnostic. uses the raw expander and
/// compares messages (position-immune), like the other macro suites here.
private func assertDiagnostic(_ source: String, message: String) {
	let file = Parser.parse(source: source)
	let context = BasicMacroExpansionContext()
	_ = file.expand(
		macros: ["IslandPayload": IslandPayloadMacro.self],
		contextGenerator: { _ in context }
	)
	let messages = context.diagnostics.map(\.message)
	#expect(messages.contains(message), "expected diagnostic \(String(reflecting: message)); got \(messages)")
}

// MARK: - expansion fixtures

@Suite("@IslandPayload macro expansion")
struct IslandPayloadMacroExpansionTests {

	@Test("String, [Double] and Int? expand to the documented layout")
	func structExpansion() {
		assertExpansion(
			"""
			@IslandPayload
			public struct ChartPayload: Sendable {
			    public var title: String
			    public var values: [Double]
			    public var count: Int?
			}
			""",
			expanded: """
			public struct ChartPayload: Sendable {
			    public var title: String
			    public var values: [Double]
			    public var count: Int?

			    public func islandEncode(count: inout Int) {
			        count = islandEncodedByteCount()
			    }

			    @discardableResult
			    public func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
			        let written = islandEncode(into: destination, capacity: islandEncodedByteCount())
			        return destination.advanced(by: written)
			    }

			    public func islandEncode(into writer: inout WebUIIslandWire.IslandWriter) {
			        writer.writeString(self.title)
			        let _islandValuesCount = min(self.values.count, Int(UInt16.max))
			        writer.writeElementCount(_islandValuesCount)
			        for _islandValuesIndex in 0 ..< _islandValuesCount {
			            writer.writeDouble(self.values[_islandValuesIndex])
			        }
			        if let _islandCountValue = self.count {
			            writer.writePresence(true)
			            writer.writeInt(_islandCountValue)
			        } else {
			            writer.writePresence(false)
			        }
			    }
			}

			extension ChartPayload: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
			    public init?(islandDecode buffer: UnsafeRawBufferPointer) {
			        guard let decoded = Self.islandDecoded(from: buffer) else {
			            return nil
			        }
			        self = decoded
			    }

			    public init(islandDecoding reader: inout WebUIIslandWire.IslandReader) throws(WebUIIslandWire.IslandCodecError) {
			        let _islandTitle = try reader.readString()
			        self.title = _islandTitle
			        var _islandValues: [Double] = []
			        let _islandValuesCount = try reader.readElementCount()
			        _islandValues.reserveCapacity(_islandValuesCount)
			        for _ in 0 ..< _islandValuesCount {
			            let _islandValuesElement = try reader.readDouble()
			            _islandValues.append(_islandValuesElement)
			        }
			        self.values = _islandValues
			        var _islandCount: Int?
			        if try reader.readPresence() {
			            let _islandCountPresent = try reader.readInt()
			            _islandCount = _islandCountPresent
			        }
			        self.count = _islandCount
			    }
			}
			"""
		)
	}

	@Test("a nested payload is encoded in place through the cursor")
	func nestedExpansion() {
		assertExpansion(
			"""
			@IslandPayload
			struct Shape: Sendable {
			    var origin: Point
			    var points: [Point]
			    var flags: [Bool]?
			}
			""",
			expanded: """
			struct Shape: Sendable {
			    var origin: Point
			    var points: [Point]
			    var flags: [Bool]?

			    func islandEncode(count: inout Int) {
			        count = islandEncodedByteCount()
			    }

			    @discardableResult
			    func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
			        let written = islandEncode(into: destination, capacity: islandEncodedByteCount())
			        return destination.advanced(by: written)
			    }

			    func islandEncode(into writer: inout WebUIIslandWire.IslandWriter) {
			        self.origin.islandEncode(into: &writer)
			        let _islandPointsCount = min(self.points.count, Int(UInt16.max))
			        writer.writeElementCount(_islandPointsCount)
			        for _islandPointsIndex in 0 ..< _islandPointsCount {
			            self.points[_islandPointsIndex].islandEncode(into: &writer)
			        }
			        if let _islandFlagsValue = self.flags {
			            writer.writePresence(true)
			            let _islandFlagsValueCount = min(_islandFlagsValue.count, Int(UInt16.max))
			            writer.writeElementCount(_islandFlagsValueCount)
			            for _islandFlagsValueIndex in 0 ..< _islandFlagsValueCount {
			                writer.writeBool(_islandFlagsValue[_islandFlagsValueIndex])
			            }
			        } else {
			            writer.writePresence(false)
			        }
			    }
			}

			extension Shape: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
			    init?(islandDecode buffer: UnsafeRawBufferPointer) {
			        guard let decoded = Self.islandDecoded(from: buffer) else {
			            return nil
			        }
			        self = decoded
			    }

			    init(islandDecoding reader: inout WebUIIslandWire.IslandReader) throws(WebUIIslandWire.IslandCodecError) {
			        let _islandOrigin = try Point(islandDecoding: &reader)
			        self.origin = _islandOrigin
			        var _islandPoints: [Point] = []
			        let _islandPointsCount = try reader.readElementCount()
			        _islandPoints.reserveCapacity(_islandPointsCount)
			        for _ in 0 ..< _islandPointsCount {
			            let _islandPointsElement = try Point(islandDecoding: &reader)
			            _islandPoints.append(_islandPointsElement)
			        }
			        self.points = _islandPoints
			        var _islandFlags: [Bool]?
			        if try reader.readPresence() {
			            var _islandFlagsPresent: [Bool] = []
			            let _islandFlagsPresentCount = try reader.readElementCount()
			            _islandFlagsPresent.reserveCapacity(_islandFlagsPresentCount)
			            for _ in 0 ..< _islandFlagsPresentCount {
			                let _islandFlagsPresentElement = try reader.readBool()
			                _islandFlagsPresent.append(_islandFlagsPresentElement)
			            }
			            _islandFlags = _islandFlagsPresent
			        }
			        self.flags = _islandFlags
			    }
			}
			"""
		)
	}

	@Test("an integer raw-value enum expands to its raw value")
	func enumExpansion() {
		assertExpansion(
			"""
			@IslandPayload
			enum Level: UInt8 {
			    case low
			    case high = 9
			}
			""",
			expanded: """
			enum Level: UInt8 {
			    case low
			    case high = 9

			    func islandEncode(count: inout Int) {
			        count = islandEncodedByteCount()
			    }

			    @discardableResult
			    func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
			        let written = islandEncode(into: destination, capacity: islandEncodedByteCount())
			        return destination.advanced(by: written)
			    }

			    func islandEncode(into writer: inout WebUIIslandWire.IslandWriter) {
			        writer.writeUInt8(self.rawValue)
			    }
			}

			extension Level: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
			    init?(islandDecode buffer: UnsafeRawBufferPointer) {
			        guard let decoded = Self.islandDecoded(from: buffer) else {
			            return nil
			        }
			        self = decoded
			    }

			    init(islandDecoding reader: inout WebUIIslandWire.IslandReader) throws(WebUIIslandWire.IslandCodecError) {
			        let _islandRawStart = reader.offset
			        let _islandRaw = try reader.readUInt8()
			        guard let _islandValue = Self(rawValue: _islandRaw) else {
			            throw WebUIIslandWire.IslandCodecError(reason: .invalidEnumCase, offset: _islandRawStart)
			        }
			        self = _islandValue
			    }
			}
			"""
		)
	}

	@Test("the initializers land in the extension, so the memberwise init survives")
	func memberwiseInitPreserved() {
		// a member the macro adds to the struct body would suppress the
		// synthesized memberwise initializer; the inits are emitted into the
		// extension for exactly that reason, so the expanded struct body carries
		// the three encode members and no `init`.
		assertExpansion(
			"""
			@IslandPayload
			struct Point: Sendable {
			    var x: Double
			}
			""",
			expanded: """
			struct Point: Sendable {
			    var x: Double

			    func islandEncode(count: inout Int) {
			        count = islandEncodedByteCount()
			    }

			    @discardableResult
			    func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
			        let written = islandEncode(into: destination, capacity: islandEncodedByteCount())
			        return destination.advanced(by: written)
			    }

			    func islandEncode(into writer: inout WebUIIslandWire.IslandWriter) {
			        writer.writeDouble(self.x)
			    }
			}

			extension Point: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
			    init?(islandDecode buffer: UnsafeRawBufferPointer) {
			        guard let decoded = Self.islandDecoded(from: buffer) else {
			            return nil
			        }
			        self = decoded
			    }

			    init(islandDecoding reader: inout WebUIIslandWire.IslandReader) throws(WebUIIslandWire.IslandCodecError) {
			        let _islandX = try reader.readDouble()
			        self.x = _islandX
			    }
			}
			"""
		)
	}
}

// MARK: - negative cases

@Suite("@IslandPayload macro misuse")
struct IslandPayloadMacroNegativeTests {

	@Test("a class is refused")
	func classRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			class NotAPayload {}
			""",
			message: "@IslandPayload can only be applied to a struct or an enum"
		)
	}

	@Test("a computed property is refused")
	func computedPropertyRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Computed: Sendable {
			    var value: Int
			    var doubled: Int { value * 2 }
			}
			""",
			message: "@IslandPayload encodes stored properties only: a computed property has no storage to write, so it cannot ride the wire"
		)
	}

	@Test("a let stored property is refused")
	func letPropertyRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Let: Sendable {
			    let value: Int
			}
			""",
			message: "@IslandPayload decodes into every stored property, so a payload property must be declared `var`"
		)
	}

	@Test("a dictionary is refused, and the message names the supported set")
	func dictionaryRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Unsupported: Sendable {
			    var values: [String: Int]
			}
			""",
			message: "@IslandPayload cannot encode '[String: Int]': supported are Bool, Int, UInt, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Double, String, Optional<T>, [T], an integer raw-value enum, and a nested @IslandPayload struct"
		)
	}

	@Test("an enum with associated values is refused")
	func associatedValueEnumRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			enum Carrier: Int {
			    case a(Int)
			}
			""",
			message: "@IslandPayload cannot encode 'a' with associated values: a payload enum is a raw value, and no wire format exists for a payload-carrying case"
		)
	}

	@Test("an enum with no raw type is refused")
	func rawTypelessEnumRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			enum NoRaw {
			    case a
			}
			""",
			message: "@IslandPayload needs an integer raw type on NoRaw: declare e.g. 'enum NoRaw: UInt8'"
		)
	}

	@Test("a string raw-value enum is refused")
	func stringRawEnumRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			enum Text: String {
			    case a
			}
			""",
			message: "@IslandPayload supports integer raw-value enums only: 'String' has no fixed wire width"
		)
	}

	@Test("a generic payload is refused")
	func genericRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Generic<T>: Sendable {
			    var value: T
			}
			""",
			message: "@IslandPayload does not support a generic payload: the wire layout is fixed at compile time, so every stored property needs a concrete type"
		)
	}

	@Test("a stored property with no type annotation is refused")
	func missingAnnotationRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Inferred: Sendable {
			    var value = 1
			}
			""",
			message: "@IslandPayload needs an explicit type annotation on 'value': the wire width is chosen from the declared type, and the macro cannot infer one"
		)
	}

	@Test("an attributed stored property is refused")
	func attributedPropertyRefused() {
		assertDiagnostic(
			"""
			@IslandPayload
			struct Wrapped: Sendable {
			    @Wrapper var value: Int
			}
			""",
			message: "@IslandPayload cannot encode an attributed stored property: the stored type is the wrapper's, not the payload's — declare a plain `var`"
		)
	}
}

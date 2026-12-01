// the class-name vocabulary the element layer accepts.
//
// `ClassName` is a value type the markup leaf can carry: it names a token, it
// never reaches the router. the `extension View` that consumes it (`.class(_:)`,
// `.classes(_:)`) stays in `WebUICore` — its siblings in that file mint
// component ids and settle render-time doors.

import WebUISharedCore

/// one class token a stylesheet declares. conformance IS the declaration: an
/// app names its own vocabulary once, and the element layer accepts only that.
///
/// the framework cannot ship the words — a measured 539 of the 562 class tokens
/// one consumer spells are declared by the consumer's own sheet, and none is
/// declared only by the framework's. what the framework can ship is the contract
/// and the ergonomics: this protocol, and the `ClassName` initializers below.
///
/// `RawRepresentable` conformance is enough; a `String` raw value becomes the
/// token with no extra code.
public protocol CSSClass: Sendable, Hashable {
    var token: String { get }
}

extension CSSClass where Self: RawRepresentable, Self.RawValue == String {
    public var token: String { rawValue }
}

/// a class name, as distinct from any other string that can appear in a view
/// expression.
///
/// `.class(_:)` and its siblings merge into the content's own classes (2.0).
/// this type exists so a call site says what it means — an id, a label and an
/// event handler are different things from a class, and only one of the four
/// merges.
public struct ClassName: Sendable, ExpressibleByStringLiteral, Hashable {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(stringLiteral value: String) { self.value = value }

    /// the declared form: a token from a vocabulary the app owns.
    public init(_ css: some CSSClass) { self.value = css.token }

    /// several declared tokens, in order — the engine a variadic class
    /// initializer on an element needs.
    public init(_ css: [any CSSClass]) {
        self.value = css.map { $0.token }.joined(separator: " ")
    }

    /// several optional tokens, in order — a skipped slot contributes nothing.
    ///
    /// this is the conditional class list's door: `ClassName("row", .when(active, "active"))`.
    /// a fully skipped list is the empty token, and ``View/classes(_:)`` renders
    /// no `class` attribute at all for it.
    public init(_ tokens: ClassName?...) {
        self.value = tokens.compactMap { $0?.value }.joined(separator: " ")
    }

    /// one token, only when `condition` holds — the conditional slot inside
    /// `ClassName(_:)` or ``View/classes(_:)``.
    public static func when(_ condition: Bool, _ token: ClassName) -> ClassName? {
        condition ? token : nil
    }

    /// the declared form of ``when(_:_:)-(Bool,ClassName)``: a token from a
    /// vocabulary the app owns, skipped when the condition does not hold.
    public static func when(_ condition: Bool, _ css: some CSSClass) -> ClassName? {
        condition ? ClassName(css) : nil
    }
}

extension ClassName {
    /// the declared form as a value a call site can pass where a `ClassName`
    /// is expected, e.g. `Div(...).addClass(.init(ArcClass.setRow))`.
    ///
    /// the literal and `String` initializers above stay for the migration
    /// window; they are what a deprecation pass removes, and until then this
    /// type is a carrier, not a guarantee.
    public static func declared(_ css: some CSSClass) -> ClassName { ClassName(css) }
}

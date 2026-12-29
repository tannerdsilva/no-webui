// the behavior vocabulary's compile-time half.
//
// a behavior is a description of a client consequence, not a string the
// engine guesses at. the Swift value carries the decision; the attribute is
// derived from it, so a typo cannot reach markup and the vocabulary is
// enumerable in one place (`AttributeRepresentable.name`).
//
// the engine's half is a dispatch table keyed by exactly these attribute
// names (slice S3). `Documentation/BEHAVIOUR.md` is the contract between the
// two, and `BehaviourVocabularyTests` fails when the engine reads an
// attribute the document does not name.

// MARK: - attribute

/// a Swift value that serializes to one HTML attribute.
///
/// one behavior maps to exactly one attribute type; the mapping is injective,
/// so two behaviors cannot claim the same attribute by accident. the name is
/// the contract with the engine's dispatch table, which is why it is a static
/// constant rather than a parameter.
///
/// a behavior may be its own attribute — `ScrollFollow` is both the value the
/// view author holds and the serializer that spells `data-follow` — through
/// `Behavior where Self: AttributeRepresentable`; a behavior that keeps a
/// separate serializer type states it as its `Attribute` associated type.
///
/// the `HTMLAttributeWritable` refinement is the byte door: a behavior writes
/// its attribute straight into the caller's buffer instead of returning a
/// `String`, so a rendered page carries the same bytes with no per-attribute
/// allocation. ``writeAttribute(into:)`` has a default that spells
/// ``serializedAttribute`` and a conformer overrides it with the byte-wise
/// shape; `AttributeByteSinkTests` asserts the two agree for every conformer.
public protocol AttributeRepresentable: Sendable, HTMLAttributeWritable {
	/// the attribute name, e.g. `data-follow`.
	static var name: String { get }

	/// the client feature whose module handles this attribute.
	///
	/// no default. a default of `.core` would compile, harvest as core, and ship
	/// a page with no module to run the consequence. the requirement exists so the
	/// author names the module, and the compiler names every attribute type that
	/// forgot.
	static var clientFeature: ClientFeatures { get }

	/// the attribute value. escaped on the way out, never by the caller.
	var value: String { get }
}

extension Behavior {
	/// a behavior's feature is its attribute's feature — one spelling, read off
	/// the type that owns the name.
	public static var clientFeature: ClientFeatures { Attribute.clientFeature }
}

extension AttributeRepresentable {
	/// ` name="value"` for a value-bearing attribute, ` name` when the value is
	/// empty — the one spelling of an attribute, ready to splice into a tag.
	///
	/// the empty case is a rule, not an optimization: a presence attribute
	/// cannot be expressed by an empty value (`data-dismiss=""` is not "absent",
	/// so the generic attribute emitter cannot carry it), and `data-dismiss=""`
	/// and `data-dismiss` read the same to `hasAttribute` — which makes the
	/// quoted-empty form a second spelling of one consequence. the bare form is
	/// canonical: `DismissStack()`, `Disclosure()` and `Clipboard()` all emit it.
	/// the name is a compile-time constant and is not caller-controlled; a
	/// non-empty value goes through `htmlEscape`.
	///
	/// this is the package spelling every internal call site uses; the public
	/// `attributeText` is its deprecated alias, kept until 6.0.0.
	package var serializedAttribute: String {
		let value = self.value
		guard !value.isEmpty else { return " \(Self.name)" }
		return " \(Self.name)=\"\(htmlEscape(value))\""
	}

	// MARK: the byte door

	/// append ``serializedAttribute``'s bytes.
	///
	/// this default is the compatibility floor: it spells the attribute through
	/// a `String` exactly like ``serializedAttribute``, so a conformance that
	/// does not override it still emits the same bytes. every conformer in this
	/// module overrides it with the allocation-free shape below.
	public func writeAttribute(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: serializedAttribute.utf8)
	}

	/// the shared head of the byte spelling: one separating space and the
	/// compile-time attribute name.
	///
	/// the name is a static constant, so it is written verbatim — it is never
	/// caller-controlled and never needs escaping.
	func writeAttributeName(into buffer: inout [UInt8]) {
		buffer.append(UInt8(ascii: " "))
		buffer.append(contentsOf: Self.name.utf8)
	}

	/// ` name="value"` in bytes, or the bare ` name` when the value is empty.
	///
	/// the empty case is the presence attribute's canonical spelling, the same
	/// rule ``serializedAttribute`` states; a non-empty value goes through the
	/// escaping sink, which is `htmlEscape`'s escape set byte for byte.
	func writeAttributeNameAndValue(_ value: String, into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
		guard !value.isEmpty else { return }
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(value.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - behavior

/// a compile-time description of a client consequence — patch or interaction.
///
/// one job: name the consequence and derive its attribute. a behavior never
/// performs I/O, never touches the DOM, and cannot be a runtime string.
public protocol Behavior: Sendable {
	associatedtype Attribute: AttributeRepresentable
	/// the serialized attribute for this behavior, derived from the value.
	func attribute() -> Attribute
}

extension Behavior {
	/// ` data-name="value"` for this behavior — the package spelling every
	/// internal call site uses.
	///
	/// disfavored on purpose: a self-conforming behavior (one whose type is its
	/// own attribute) also answers `AttributeRepresentable.serializedAttribute`,
	/// and the two spell the same text, so the tie must go to the attribute
	/// door. this one re-enters `attribute()`, which for a self-conforming
	/// behavior is the identity — preferring it would resolve back to itself.
	/// a generic `B: Behavior` call site, where the attribute door is not
	/// visible, still picks this member: disfavoring only breaks a tie.
	@_disfavoredOverload
	package var serializedAttribute: String { attribute().serializedAttribute }
}

/// a self-conforming behavior: the type is its own attribute, so the
/// serializer is the value itself.
extension Behavior where Self: AttributeRepresentable {
	public func attribute() -> Self { self }
}

// MARK: - emission

/// writes a behavior's attribute onto the element that opens next.
public struct BehaviorModifier<B: Behavior>: ViewModifier {
	public let behavior: B

	public init(_ behavior: B) {
		self.behavior = behavior
	}

	public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
		AttributeContribution(behavior.serializedAttribute).decorate(content, into: &buffer)
	}
}

extension View {
	/// attach one behavior to this element.
	///
	/// the behavior settles as one typed attribute in the element's bag, so an
	/// element root carries it at depth one and a non-element root settles it
	/// the way the buffer's contribution path did. the bytes do not move: an
	/// empty value is the bare attribute (`data-dismiss`), a non-empty value is
	/// quoted and escaped once by `parsed()`.
	public consuming func behavior<B: Behavior>(_ behavior: B) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(behavior)])
	}
}

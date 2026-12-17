// the declared half of the client-side anchor engine.
//
// `AnchorPlacement` is a pure value: the swift side declares where a floating
// layer opens relative to its anchor, and the engine resolves it against the
// viewport at open time and on scroll/resize. nothing here measures a box,
// reads a viewport, or knows a browser — the declaration is `data-anchor`, and
// `webui-engine-ext.js` is the resolver.
//
// the serialized form is one attribute,
// `data-anchor="<side> <align> <offset> <flip> <padding>"`, so the five
// declarations travel together and cannot drift apart:
//
//   side      which edge of the anchor the layer opens against
//   align     where along that edge the layer sits
//   offset    the gap, in css pixels
//   flip      whether the engine may flip to the opposite side on overflow
//   padding   the viewport collision padding, in css pixels
//
// `leading`/`trailing` are logical and resolve under the anchor's direction,
// which is why both are offered beside `left`/`right`. the engine always
// shifts a layer inside the collision padding after it has resolved the side,
// so `flip` decides only whether the side may change.
//
// `OverlayTrigger`, `OverlayHover` and `OverlayContext` are the typed doors to
// the engine's three other overlay entry points: a click toggle, a hover group,
// and a cursor-anchored context menu. each names the panel it drives by id; the
// panel carries the ``AnchorPlacement`` and the engine owns the rest.

/// where a floating layer opens relative to its anchor: side, alignment, gap, flip policy and viewport collision padding.
public struct AnchorPlacement: Sendable, Hashable {
	/// which edge of the anchor the layer opens against.
	public enum Side: String, Sendable, Hashable, CaseIterable {
		case top, bottom, left, right, leading, trailing
	}

	/// where along that edge the layer sits.
	public enum Align: String, Sendable, Hashable, CaseIterable {
		case start, center, end
	}

	public let side: Side
	public let align: Align
	/// the gap between the anchor and the layer, in css pixels.
	public let offset: Int
	/// whether the engine may flip the layer to the opposite side when the
	/// declared side would overflow the viewport.
	public let flip: Bool
	/// the viewport collision padding, in css pixels.
	public let collisionPadding: Int

	public init(
		side: Side = .bottom,
		align: Align = .start,
		offset: Int = 4,
		flip: Bool = true,
		collisionPadding: Int = 8
	) {
		self.side = side
		self.align = align
		self.offset = offset
		self.flip = flip
		self.collisionPadding = collisionPadding
	}

	/// the one declaration string the engine reads.
	public var serialized: String {
		"\(side.rawValue) \(align.rawValue) \(offset) \(flip ? "flip" : "none") \(collisionPadding)"
	}
}

extension AnchorPlacement: Behavior {
	public func attribute() -> AnchorPlacementAttribute {
		AnchorPlacementAttribute(placement: self)
	}
}

/// `data-anchor` — the serialized form of ``AnchorPlacement``.
public struct AnchorPlacementAttribute: AttributeRepresentable {
	public static let name = "data-anchor"
	public static let clientFeature: ClientFeatures = .anchor

	public let placement: AnchorPlacement

	public init(placement: AnchorPlacement) {
		self.placement = placement
	}

	public var value: String { placement.serialized }

	public func writeAttribute(into buffer: inout [UInt8]) {
		// the five declarations are composed in `serialized`; this door escapes
		// that one string rather than re-spelling the grammar.
		writeAttributeNameAndValue(placement.serialized, into: &buffer)
	}
}

// MARK: - overlay entry points

/// a click toggle: the element opens and closes the panel named by `panelID`.
///
/// this is the door a caller's own trigger takes when the component cannot
/// inject attributes into it (the verbatim-trigger form of `WebUIDropdown`, a
/// page's own button). the engine suppresses the click's frame dispatch — the
/// toggle is client-side by definition, so a `data-component-id` on the same
/// element never hears it.
public struct OverlayTrigger: Behavior {
	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public func attribute() -> OverlayTriggerAttribute {
		OverlayTriggerAttribute(panelID: panelID)
	}
}

/// `data-overlay-trigger` — the serialized form of ``OverlayTrigger``.
public struct OverlayTriggerAttribute: AttributeRepresentable {
	public static let name = "data-overlay-trigger"
	public static let clientFeature: ClientFeatures = .anchor

	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public var value: String { panelID }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(panelID, into: &buffer)
	}
}

/// a hover group: the element shows the panel on hover/focus and hides it on
/// leave/blur, and travel between the trigger and the panel does not dismiss
/// it (the engine holds both halves of the group open with one grace window).
public struct OverlayHover: Behavior {
	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public func attribute() -> OverlayHoverAttribute {
		OverlayHoverAttribute(panelID: panelID)
	}
}

/// `data-overlay-hover` — the serialized form of ``OverlayHover``.
public struct OverlayHoverAttribute: AttributeRepresentable {
	public static let name = "data-overlay-hover"
	public static let clientFeature: ClientFeatures = .anchor

	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public var value: String { panelID }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(panelID, into: &buffer)
	}
}

/// a cursor-anchored context menu: a right click inside this element opens the
/// panel at the pointer instead of at the element's box.
public struct OverlayContext: Behavior {
	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public func attribute() -> OverlayContextAttribute {
		OverlayContextAttribute(panelID: panelID)
	}
}

/// `data-overlay-context` — the serialized form of ``OverlayContext``.
public struct OverlayContextAttribute: AttributeRepresentable {
	public static let name = "data-overlay-context"
	public static let clientFeature: ClientFeatures = .anchor

	public let panelID: String

	public init(panelID: String) {
		self.panelID = panelID
	}

	public var value: String { panelID }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(panelID, into: &buffer)
	}
}

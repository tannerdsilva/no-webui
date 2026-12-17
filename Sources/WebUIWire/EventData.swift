// the event payload vocabulary: the component id an event names, the event it
// reports, and the typed payloads the engine attaches.
//
// this is data, not runtime: a handler is a closure the router owns, but the
// value it receives crosses into the markup leaf because `ControlBinding`
// carries it. `Codable` is host-only — the embedded stdlib has no reflection to
// synthesize it — which is exactly the gate every wire type in this leaf keeps.

// MARK: - ComponentID
/// the identity an event names — the `data-component-id` the router minted for a component.
///
/// one storage, one identity: the 8-byte ``IDToken``. a runtime string is a
/// seed folded into a token, and a rendered `i-<8 base36>` spelling decodes
/// back through `init?(domID:)`. equality and hashing are over the 41 bits the
/// spelling carries, because the wire only ever carries bytes — a handler
/// registered under a token fires for the engine's string frame `t.domID`.
public struct ComponentID: Sendable, Hashable {
	/// the one storage: the 8-byte identity. no string, no compatibility case.
	public let token: IDToken

	/// the rendered id: what `data-component-id` writes and the router routes by.
	public var value: String { token.domID }

	/// an id from its 8-byte token: no heap allocation until the id renders.
	public init(_ token: IDToken) { self.token = token }

	/// an id from a runtime string seed: the seed is folded, never rendered.
	public init(seed: String) { self.token = IDToken(seed: seed) }

	/// the identity a string door names. a string that already is a minted
	/// `i-<8 base36>` spelling decodes to that token; anything else folds as a
	/// seed.
	///
	/// a typed door forwards a target's rendered spelling (`id.idToken`) into
	/// the string door, and the pass counter mints a spelling before the door
	/// reads it — seeding either would give one element two identities: the
	/// element id the patch targets and the `data-component-id` the router
	/// routes by. decoding a spelling first keeps them one identity, and a
	/// readable id still folds.
	package init(spellingOrSeed: String) {
		self.token = IDToken(domID: spellingOrSeed) ?? IDToken(seed: spellingOrSeed)
	}

	/// an id from a typed dom target, spelled as that target's token renders.
	public init(_ target: some DOMTarget) { self.token = target.token }

	/// the decoded wire spelling. `nil` for anything but a minted `i-<8 base36>`.
	public init?(domID: String) {
		guard let token = IDToken(domID: domID) else { return nil }
		self.token = token
	}

	// equality and hashing are over the rendered identity, never the hash above it.
	public static func == (lhs: ComponentID, rhs: ComponentID) -> Bool {
		lhs.token.domIdentity == rhs.token.domIdentity
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(token.domIdentity)
	}
}

// MARK: - EventData

/// the payload a handler receives: which component, which event, and the typed fields the engine attached.
public struct EventData: Sendable {
    public let component: ComponentID
    public let event: HTMLEvent
    /// widened (p3): typed payload values — flat string fields are read with
    /// `string(_:)`; structured values (search terms, row ids, numeric
    /// filters) flow through the hand-rolled `JSONValue` object unchanged.
    public let data: [String: JSONValue]
    public init(component: ComponentID, event: HTMLEvent, data: [String: JSONValue] = [:]) {
        self.component = component
        self.event = event
        self.data = data
    }

    /// a flat string field (most event payloads: `value`, `targetId`, `key`, …).
    public func string(_ key: String) -> String? {
        guard case .string(let value)? = data[key] else { return nil }
        return value
    }

    /// a numeric field.
    public func number(_ key: String) -> Double? {
        guard case .number(let value)? = data[key] else { return nil }
        return value
    }

    /// an integral field (`Double` on the wire, `Int` in a handler).
    public func int(_ key: String) -> Int? {
        number(key).map(Int.init)
    }

    /// a boolean field.
    public func bool(_ key: String) -> Bool? {
        guard case .bool(let value)? = data[key] else { return nil }
        return value
    }

    // MARK: the named payload fields

    // every framework-shipped handler reads these instead of the stringly
    // accessors above, so the pattern a reader copies out of the source is the
    // typed one, and a typo is a compile error in framework code immediately and
    // in consumer code on migration. `string(_:)` stays — it is frozen surface —
    // for a field the framework does not name.

    /// the id of the nearest id-bearing element *inside* the component boundary.
    ///
    /// a click usually lands on a label or an icon child rather than the item
    /// itself, which is why this exists: it is how a container handler learns
    /// which row was clicked. clicking the component's own root reports `nil`.
    public var targetID: String? { string("targetId") }

    /// the class of the nearest class-bearing element inside the boundary.
    public var targetClass: String? { string("targetClass") }

    /// a control's current value.
    public var value: String? { string("value") }

    /// the key from a keyboard event.
    public var key: String? { string("key") }

    /// a checkbox's checked state.
    public var checked: Bool? { bool("checked") }

    /// the physical key from a keyboard event (`event.code`: `KeyS`, `Tab`).
    /// the layout-independent half of a shortcut; `key` stays the typed one.
    public var code: String? { string("code") }

    /// whether a keydown is an auto-repeat (the key was held down).
    public var isRepeat: Bool? { flag("repeat") }

    /// whether a keydown belongs to an IME composition. a composition key is
    /// never a shortcut and never an enter-to-submit.
    public var isComposing: Bool? { flag("isComposing") }

    /// the modifier set the event carried. reads both the boolean form the
    /// click payload emits and the string form the keyboard payload has always
    /// emitted, so a consumer reads one property across every event family.
    public var modifiers: Mod {
        var mods: Mod = []
        if flag("shiftKey") == true { mods.insert(.shift) }
        if flag("ctrlKey") == true { mods.insert(.control) }
        if flag("altKey") == true { mods.insert(.option) }
        if flag("metaKey") == true { mods.insert(.command) }
        return mods
    }

    /// a boolean field that tolerates the two wire spellings the engine uses:
    /// a json boolean (the deck payloads and the new key fields) and the string
    /// `"true"`/`"false"` (the keyboard modifiers, kept stable since 1.x).
    public func flag(_ key: String) -> Bool? {
        if case .bool(let value)? = data[key] { return value }
        if case .string(let value)? = data[key] {
            switch value {
                case "true", "1": return true
                case "false", "0", "": return false
                default: return nil
            }
        }
        if case .number(let value)? = data[key] { return value != 0 }
        return nil
    }

    /// the fields this event carried, read as a form.
    public var formValues: FormValues { FormValues(event: self) }
}

// MARK: - the wave-4 event deck payloads (W4.1)
//
// the events `HTMLEvent` added in wave 4 carry typed payloads, so a handler
// reads `event.pointer()?.x` instead of `event.number("x")` — the magic
// strings retired for these events in the deck's Swift surface. each struct
// decodes from the wire keys the engine emits (see `extractEventData` in
// `designer/assets/webui-engine.js`) and is `Sendable` + `Equatable` like the
// rest of the event surface, so a handler can snapshot and compare payloads.

/// one pointer position on the wire — `clientX`/`clientY` plus the button
/// state the browser reports (`event.button`, `event.buttons`).
public struct PointerPayload: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let button: Int
    public let buttons: Int
    public init(x: Double, y: Double, button: Int, buttons: Int) {
        self.x = x
        self.y = y
        self.button = button
        self.buttons = buttons
    }
}

/// the first changed touch point plus how many touches are on the surface.
public struct TouchPayload: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let identifier: Int
    public let touches: Int
    public init(x: Double, y: Double, identifier: Int, touches: Int) {
        self.x = x
        self.y = y
        self.identifier = identifier
        self.touches = touches
    }
}

/// a keyboard event's payload: the typed key, the physical code, the exact
/// modifier set, auto-repeat, and IME composition.
public struct KeyPayload: Sendable, Equatable {
    public let key: String?
    public let code: String?
    public let modifiers: Mod
    public let isRepeat: Bool
    public let isComposing: Bool
    public init(key: String?, code: String?, modifiers: Mod, isRepeat: Bool, isComposing: Bool) {
        self.key = key
        self.code = code
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.isComposing = isComposing
    }
}

/// one file carried by a drag: what the engine can read synchronously off the
/// `DataTransfer`'s `File` object (`name`, `size`, `type`).
public struct DroppedFile: Sendable, Equatable {
    public let name: String
    public let size: Int
    public let type: String
    public init(name: String, size: Int, type: String) {
        self.name = name
        self.size = size
        self.type = type
    }
}

/// what a drag/drop carried: the `DataTransfer`'s data map (mime type →
/// string) and its file list.
public struct DragPayload: Sendable, Equatable {
    public let data: [String: String]
    public let files: [DroppedFile]
    public init(data: [String: String], files: [DroppedFile]) {
        self.data = data
        self.files = files
    }
}

/// what a clipboard event carried: the plain-text and html halves of the
/// clipboard, plus every `text/*` type the payload exposed (the multi-mime
/// map; `text` and `html` are its two named members).
public struct PastePayload: Sendable, Equatable {
    public let text: String?
    public let html: String?
    public let data: [String: String]
    public init(text: String?, html: String?, data: [String: String] = [:]) {
        self.text = text
        self.html = html
        self.data = data
    }
}

/// the wheel delta the browser reported.
public struct WheelPayload: Sendable, Equatable {
    public let deltaX: Double
    public let deltaY: Double
    public init(deltaX: Double, deltaY: Double) {
        self.deltaX = deltaX
        self.deltaY = deltaY
    }
}

/// the scroll position of the scrolled element.
public struct ScrollPayload: Sendable, Equatable {
    public let scrollTop: Double
    public let scrollLeft: Double
    public init(scrollTop: Double, scrollLeft: Double) {
        self.scrollTop = scrollTop
        self.scrollLeft = scrollLeft
    }
}

/// the animation that ended.
public struct AnimationPayload: Sendable, Equatable {
    public let animationName: String
    public init(animationName: String) {
        self.animationName = animationName
    }
}

/// the css property a transition ended on, and how long it took.
public struct TransitionPayload: Sendable, Equatable {
    public let propertyName: String
    public let elapsedTime: Double
    public init(propertyName: String, elapsedTime: Double) {
        self.propertyName = propertyName
        self.elapsedTime = elapsedTime
    }
}

/// a media element's playback state. empty/null fields read as zero/nil, so a
/// `timeupdate` before metadata exists and an `error` with no media error both
/// decode into a usable value.
public struct MediaPayload: Sendable, Equatable {
    public let currentTime: Double
    public let duration: Double
    public let readyState: Int
    public let code: Int?
    public init(currentTime: Double, duration: Double, readyState: Int, code: Int?) {
        self.currentTime = currentTime
        self.duration = duration
        self.readyState = readyState
        self.code = code
    }
}

extension EventData {
    // every deck family decodes through one accessor, never a magic string —
    // the wave-4 analogue of the typed `targetID`/`value` readers above.

    /// the pointer family's payload (`pointer`, `dblclick`, `contextmenu` all
    /// report a pointer position).
    public func pointer() -> PointerPayload? {
        guard let x = number("x"), let y = number("y") else { return nil }
        return PointerPayload(x: x, y: y, button: int("button") ?? 0, buttons: int("buttons") ?? 0)
    }

    /// the touch family's payload — the first changed touch and the touch count.
    public func touch() -> TouchPayload? {
        guard let x = number("x"), let y = number("y") else { return nil }
        return TouchPayload(x: x, y: y, identifier: int("identifier") ?? 0, touches: int("touches") ?? 0)
    }

    /// the drag & drop payload — the `dataTransfer` map and file list. always
    /// decodes; a drop that carried neither data nor files is still a drop.
    public func drag() -> DragPayload {
        var dataMap: [String: String] = [:]
        if case .object(let strData)? = self.data["data"] {
            for (key, value) in strData {
                if case .string(let text) = value { dataMap[key] = text }
            }
        }
        var files: [DroppedFile] = []
        if case .array(let list)? = self.data["files"] {
            for item in list {
                guard case .object(let file) = item else { continue }
                let name = (file["name"].flatMap { if case .string(let s) = $0 { return s }; return nil }) ?? ""
                let size = (file["size"].flatMap { if case .number(let n) = $0 { return Int(n) }; return nil }) ?? 0
                let type = (file["type"].flatMap { if case .string(let s) = $0 { return s }; return nil }) ?? ""
                files.append(DroppedFile(name: name, size: size, type: type))
            }
        }
        return DragPayload(data: dataMap, files: files)
    }

    /// the keyboard family's payload — the typed key, physical code, exact
    /// modifier set, repeat and composition flags. always decodes.
    public func keyboard() -> KeyPayload {
        KeyPayload(
            key: string("key"),
            code: string("code"),
            modifiers: modifiers,
            isRepeat: isRepeat ?? false,
            isComposing: isComposing ?? false
        )
    }

    /// the clipboard payload — the plain-text/html halves plus the multi-mime
    /// map, either of the named halves nullable.
    public func paste() -> PastePayload {
        var dataMap: [String: String] = [:]
        if case .object(let strData)? = self.data["data"] {
            for (key, value) in strData {
                if case .string(let text) = value { dataMap[key] = text }
            }
        }
        return PastePayload(text: string("text"), html: string("html"), data: dataMap)
    }

    /// the wheel payload.
    public func wheel() -> WheelPayload {
        WheelPayload(deltaX: number("deltaX") ?? 0, deltaY: number("deltaY") ?? 0)
    }

    /// the scroll payload.
    public func scroll() -> ScrollPayload {
        ScrollPayload(scrollTop: number("scrollTop") ?? 0, scrollLeft: number("scrollLeft") ?? 0)
    }

    /// the animation payload.
    public func animation() -> AnimationPayload {
        AnimationPayload(animationName: string("animationName") ?? "")
    }

    /// the transition payload.
    public func transition() -> TransitionPayload {
        TransitionPayload(propertyName: string("propertyName") ?? "", elapsedTime: number("elapsedTime") ?? 0)
    }

    /// the media payload. `code` is the media element's `error.code` for an
    /// `error` event and nil otherwise.
    public func media() -> MediaPayload {
        MediaPayload(
            currentTime: number("currentTime") ?? 0,
            duration: number("duration") ?? 0,
            readyState: int("readyState") ?? 0,
            code: int("code")
        )
    }
}
#if !hasFeature(Embedded)
// the wire conformances: `WSIncoming`/`WSOutgoing` decode and encode these on a
// host. embedded has no reflection to synthesize them, and an island never
// reads a websocket frame.
//
// `ComponentID`'s conformance is hand-written: the identity is the rendered
// id, so it encodes as the one bare string the wire has always carried, and a
// decoded id must be a minted `i-<8 base36>` spelling.
extension ComponentID: Codable {
	public init(from decoder: any Decoder) throws {
		let spelling = try decoder.singleValueContainer().decode(String.self)
		guard let decoded = ComponentID(domID: spelling) else {
			throw DecodingError.dataCorruptedError(
				in: try decoder.singleValueContainer(),
				debugDescription: "component id is not a minted i-<8 base36> spelling"
			)
		}
		self = decoded
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(value)
	}
}
extension EventData: Codable {}
#endif

// MARK: - WebSocket Protocol Types

/// How a fragment update is applied by the client:
/// - `.replace` (the default): `html` replaces the element with this id wholesale.
/// - `.append`: `html` is inserted as a child of the id (before the `before` child
///   when named) — one inserted subtree, no sibling parsing. The inserted child's
///   own id makes the append idempotent (a repeat is skipped).
/// - `.text`: `text` becomes the id's text content — the token-append primitive.
///   The target must be a text-only element.
/// - `.morph`: `html` reconciles the id's subtree in place — children match by
///   `id` (then by position), the element itself is never recreated, and only the
///   differing attributes and children move. The answer to wholesale destruction:
///   `<video>`, `<canvas>` and a focused `<input>` keep their identity and caret.
/// - `.setAttr` / `.removeAttr`: one attribute on the id's own element (`name`,
///   plus `value` for the set). `on*` handlers and unsafe urls are refused
///   client-side, so a surgical op cannot become a sanitizer bypass.
/// - `.setStyle`: one css property on the id's inline style (`name`, `value`).
/// - `.toggleClass`: one class (`name`); `force` adds (`true`) or removes
///   (`false`), absent toggles.
/// - `.setProp`: one dom property from the engine's allow-list (`name`, `value`).
/// - `.reorder`: the id's children reorder to `order` (child ids), moving only
///   what the longest increasing subsequence does not already place.
/// - `.remove`: drop the element with this id.

/// how the client applies a fragment update: replace, append, set text, morph in place, or one surgical op.
public enum FragmentOp: String, Sendable, Equatable, Hashable, CaseIterable {
    case replace
    case append
    case text
    case morph
    case setAttr
    case removeAttr
    case setStyle
    case toggleClass
    case setProp
    case reorder
    case remove
}

/// one patch the server sends the client — the target id, its new markup and how to apply it.
public struct FragmentUpdate: Sendable, Equatable, Hashable {
    public let id: String
    public let html: String
    /// `false` opts this update out of the client's view-transition animation;
    /// `nil` (the default) leaves the client's transition policy in charge
    /// (see the engine's `data-webui-transition="off"` region opt-out).
    public let transition: Bool?
    /// `nil` means `.replace`; `.replace` emits no `op` on the wire.
    public let op: FragmentOp?
    /// `.text` payload.
    public let text: String?
    /// `.append` anchor: insert before this child id (default: at the end).
    public let before: String?
    /// `.setAttr`/`.removeAttr`/`.setStyle`/`.toggleClass`/`.setProp` payload: the
    /// attribute, css property, class or dom property the op addresses.
    public let name: String?
    /// `.setAttr`/`.setStyle`/`.setProp` payload: the value written.
    public let value: String?
    /// `.toggleClass` payload: `true` adds, `false` removes, `nil` toggles.
    public let force: Bool?
    /// `.reorder` payload: the child ids in their new order.
    public let order: [String]?
    public init(
        id: String,
        html: String,
        transition: Bool? = nil,
        op: FragmentOp? = nil,
        text: String? = nil,
        before: String? = nil,
        name: String? = nil,
        value: String? = nil,
        force: Bool? = nil,
        order: [String]? = nil
    ) {
        self.id = id
        self.html = html
        self.transition = transition
        self.op = op
        self.text = text
        self.before = before
        self.name = name
        self.value = value
        self.force = force
        self.order = order
    }

    /// Insert `html` as a child of `#id` (before the named child when given)
    /// instead of replacing the container.
    public static func append(id: String, html: String, before: String? = nil, transition: Bool? = nil) -> FragmentUpdate {
        FragmentUpdate(id: id, html: html, transition: transition, op: .append, before: before)
    }

    /// Write `value` into `#id`'s text content.
    public static func text(id: String, value: String, transition: Bool? = nil) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", transition: transition, op: .text, text: value)
    }

    /// Reconcile `#id`'s subtree in place: children match by `id` (then by
    /// position), and the element itself is never recreated.
    public static func morph(id: String, html: String, transition: Bool? = nil) -> FragmentUpdate {
        FragmentUpdate(id: id, html: html, transition: transition, op: .morph)
    }

    /// Set one attribute on `#id`'s own element.
    public static func setAttr(id: String, name: String, value: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .setAttr, name: name, value: value)
    }

    /// Remove one attribute from `#id`'s own element.
    public static func removeAttr(id: String, name: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .removeAttr, name: name)
    }

    /// Set one css property on `#id`'s inline style.
    public static func setStyle(id: String, name: String, value: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .setStyle, name: name, value: value)
    }

    /// Toggle one class on `#id`: `force` adds, removes, or (when nil) toggles.
    public static func toggleClass(id: String, name: String, force: Bool? = nil) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .toggleClass, name: name, force: force)
    }

    /// Set one dom property on `#id` from the engine's allow-list.
    public static func setProp(id: String, name: String, value: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .setProp, name: name, value: value)
    }

    /// Reorder `#id`'s children to `order` (child ids), with LIS-minimal moves.
    public static func reorder(id: String, order: [String]) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .reorder, order: order)
    }

    /// Remove `#id` from the document.
    public static func remove(id: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: "", op: .remove)
    }
}

// MARK: - the typed patch bridge
//
// a handler declares a `FragmentPatch`; the socket carries a `FragmentUpdate`.
// the patch holds a `ViewNode`, not markup, so the render happens here — once,
// at frame-serialization time — through the same arena walk that renders the
// page. a handler that rendered its own content would run that walk at the
// call site instead, and the two spellings of one patch could drift.

extension FragmentUpdate {
    /// bridge one typed ``FragmentPatch`` onto the wire form.
    ///
    /// the content cases render their `ViewNode` exactly once, inside this
    /// initializer, through ``BufferRendering/markup`` — the framework's
    /// materializer. ``FragmentPatch/remove(target:)`` carries no content and
    /// renders nothing.
    ///
    /// every case spells the frame its string-id factory spells, so a patch and
    /// a hand-written `(id, html)` pair produce the same bytes.
    public init(_ patch: FragmentPatch) {
        switch patch {
        case .replace(let token, let node, let transition):
            self.init(id: token, html: node.markup.html, transition: transition)
        case .morph(let token, let node, let transition):
            self.init(id: token, html: node.markup.html, transition: transition, op: .morph)
        case .append(let token, let node, let before, let transition):
            self.init(
                id: token,
                html: node.markup.html,
                transition: transition,
                op: .append,
                before: before
            )
        case .text(let token, let value, let transition):
            self.init(id: token, html: "", transition: transition, op: .text, text: value)
        case .remove(let token):
            self.init(id: token, html: "", op: .remove)
        }
    }

    /// Insert `html` as a child of `target` — the typed-target spelling of
    /// ``append(id:html:before:transition:)``.
    public static func append(
        _ target: some DOMTarget,
        html: String,
        before: String? = nil,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        append(id: target.idToken, html: html, before: before, transition: transition)
    }

    /// Write `value` into `target`'s text content — the typed-target spelling of
    /// ``text(id:value:transition:)``.
    public static func text(
        _ target: some DOMTarget,
        value: String,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        text(id: target.idToken, value: value, transition: transition)
    }

    /// Reconcile `target`'s subtree in place — the typed-target spelling of
    /// ``morph(id:html:transition:)``.
    public static func morph(
        _ target: some DOMTarget,
        html: String,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        morph(id: target.idToken, html: html, transition: transition)
    }

    /// Remove `target` from the document — the typed-target spelling of
    /// ``remove(id:)``.
    public static func remove(_ target: some DOMTarget) -> FragmentUpdate {
        remove(id: target.idToken)
    }

    // MARK: the token doors

    // a caller holding the 8-byte token renders the dom id once, here, and the
    // frame carries the same bytes the string factory spells. the typed
    // `before:` spells a sibling's id too, so two targets can never drift.

    /// Insert `html` as a child of the token-named target.
    public static func append(
        _ token: IDToken,
        html: String,
        before: String? = nil,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        append(id: token.domID, html: html, before: before, transition: transition)
    }

    /// Insert `html` as a child of the token-named target, before a typed sibling.
    public static func append(
        _ token: IDToken,
        html: String,
        before sibling: some DOMTarget,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        append(id: token.domID, html: html, before: sibling.idToken, transition: transition)
    }

    /// Insert `html` as a child of `target`, before a typed sibling target.
    public static func append(
        _ target: some DOMTarget,
        html: String,
        before sibling: some DOMTarget,
        transition: Bool? = nil
    ) -> FragmentUpdate {
        append(id: target.idToken, html: html, before: sibling.idToken, transition: transition)
    }

    /// Write `value` into the token-named target's text content.
    public static func text(_ token: IDToken, value: String, transition: Bool? = nil) -> FragmentUpdate {
        text(id: token.domID, value: value, transition: transition)
    }

    /// Reconcile the token-named target's subtree in place.
    public static func morph(_ token: IDToken, html: String, transition: Bool? = nil) -> FragmentUpdate {
        morph(id: token.domID, html: html, transition: transition)
    }

    /// Remove the token-named target from the document.
    public static func remove(_ token: IDToken) -> FragmentUpdate {
        remove(id: token.domID)
    }
}

#if !hasFeature(Embedded)
// host-only: the typed wire pair encodes/decodes on the server; embedded has no
// reflection, and an island never decodes a fragment.
extension FragmentOp: Codable {}
extension FragmentUpdate: Codable {}
#endif

// MARK: - Incoming Messages (Client → Server)
/// a frame the client sends the server: an event, a ping or a navigation request.
public enum WSIncoming: Sendable, Equatable {
    // the inbound frame's `event` is the same type the router hands a handler —
    // decoded once at the door, never re-parsed downstream. `HTMLEvent`'s
    // `Codable` is a bare string, so the wire bytes are unchanged
    // (`{"event":"click"}`) and an unknown name still arrives as `.custom`.
    case event(component: String, event: HTMLEvent, data: [String: JSONValue], token: String?)
    case ping(token: String?)
    case navigate(url: String)
}

#if !hasFeature(Embedded)
extension WSIncoming: Decodable {
    private enum CodingKeys: String, CodingKey {
        case type, component, event, data, url, token
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "event":
            let component = try container.decode(String.self, forKey: .component)
            let event = try container.decode(HTMLEvent.self, forKey: .event)
            let data = try container.decodeIfPresent([String: JSONValue].self, forKey: .data) ?? [:]
            let token = try container.decodeIfPresent(String.self, forKey: .token)
            self = .event(component: component, event: event, data: data, token: token)
        case "ping":
            let token = try container.decodeIfPresent(String.self, forKey: .token)
            self = .ping(token: token)
        case "navigate":
            let url = try container.decode(String.self, forKey: .url)
            self = .navigate(url: url)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown WSIncoming type: \(type)"
            )
        }
    }
}

#endif

// MARK: - Outgoing Messages (Server → Client)
/// a frame the server sends the client: fragments, a redirect, state, a reload, an error or a token.
public enum WSOutgoing: Sendable {
    case update(fragments: [FragmentUpdate], seq: Int? = nil)
    case redirect(url: String, replace: Bool)
    case state(path: String, value: String)
    case reload
    case error(code: String, message: String)
    case pong
    case token(String)
}

#if !hasFeature(Embedded)
extension WSOutgoing: Encodable {
    private enum CodingKeys: String, CodingKey {
        case type, fragments, seq, url, replace, path, value, code, message, token
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .update(let fragments, let seq):
            try container.encode("update", forKey: .type)
            try container.encode(fragments, forKey: .fragments)
            try container.encodeIfPresent(seq, forKey: .seq)
        case .redirect(let url, let replace):
            try container.encode("redirect", forKey: .type)
            try container.encode(url, forKey: .url)
            try container.encode(replace, forKey: .replace)
        case .state(let path, let value):
            try container.encode("state", forKey: .type)
            try container.encode(path, forKey: .path)
            try container.encode(value, forKey: .value)
        case .reload:
            try container.encode("reload", forKey: .type)
        case .error(let code, let message):
            try container.encode("error", forKey: .type)
            try container.encode(code, forKey: .code)
            try container.encode(message, forKey: .message)
        case .pong:
            try container.encode("pong", forKey: .type)
        case .token(let token):
            try container.encode("token", forKey: .type)
            try container.encode(token, forKey: .token)
        }
    }
}

#endif

// MARK: - Data-free JSON codec

/// structural errors from the hand-rolled `WSIncoming`/`WSOutgoing` json codec
/// (the `[UInt8]`-based replacement for `Data`-backed JSONDecoder/JSONEncoder).
public enum WSMessageError: Error, Equatable, Sendable {
    case malformed(String)
}

extension WSIncoming {
    /// decode from utf-8 bytes without creating `Data`.
    public init(jsonBytes: [UInt8]) throws {
        try self.init(jsonText: String(decoding: jsonBytes, as: UTF8.self))
    }

    /// decode a `{"type": ...}` message.
    public init(jsonText: String) throws {
        guard case .object(let object) = try JSONValue.parse(jsonText) else {
            throw WSMessageError.malformed("expected a json object")
        }
        guard case .string(let type) = object["type"] else {
            throw WSMessageError.malformed("missing 'type' string")
        }
        switch type {
        case "event":
            guard case .string(let component) = object["component"],
                  case .string(let eventName) = object["event"] else {
                throw WSMessageError.malformed("event requires 'component' and 'event' strings")
            }
            var data: [String: JSONValue] = [:]
            if let rawData = object["data"] {
                guard case .object(let dataObject) = rawData else {
                    throw WSMessageError.malformed("event 'data' must be an object")
                }
                // widened (p3): values ride through as typed JSONValue —
                // strings, numbers, booleans, nested structures.
                data = dataObject
            }
            let token: String?
            if let rawToken = object["token"] {
                guard case .string(let tokenValue) = rawToken else {
                    throw WSMessageError.malformed("event 'token' must be a string")
                }
                token = tokenValue
            } else {
                token = nil
            }
            // this fast path and the `Decodable` door above are both decode
            // doors: each converts the wire word once, through the same total
            // inverse, so nothing downstream carries a bare string.
            self = .event(
                component: component,
                event: HTMLEvent(rawValue: eventName),
                data: data,
                token: token
            )
        case "ping":
            let token: String?
            if let rawToken = object["token"] {
                guard case .string(let tokenValue) = rawToken else {
                    throw WSMessageError.malformed("ping 'token' must be a string")
                }
                token = tokenValue
            } else {
                token = nil
            }
            self = .ping(token: token)
        case "navigate":
            guard case .string(let url) = object["url"] else {
                throw WSMessageError.malformed("navigate requires a 'url' string")
            }
            self = .navigate(url: url)
        default:
            throw WSMessageError.malformed("unknown WSIncoming type: \(type)")
        }
    }
}

extension WSOutgoing {
    /// compact single-line json emission (data-free).
    public var jsonText: String {
        var object: [String: JSONValue] = ["type": .string(wireType)]
        switch self {
        case .update(let fragments, let seq):
            object["fragments"] = .array(fragments.map { fragment in
                var encoded: [String: JSONValue] = ["id": .string(fragment.id), "html": .string(fragment.html)]
                if let transition = fragment.transition {
                    encoded["transition"] = .bool(transition)
                }
                if let op = fragment.op, op != .replace {
                    encoded["op"] = .string(op.rawValue)
                }
                if let text = fragment.text {
                    encoded["text"] = .string(text)
                }
                if let before = fragment.before {
                    encoded["before"] = .string(before)
                }
                if let name = fragment.name {
                    encoded["name"] = .string(name)
                }
                if let value = fragment.value {
                    encoded["value"] = .string(value)
                }
                if let force = fragment.force {
                    encoded["force"] = .bool(force)
                }
                if let order = fragment.order {
                    encoded["order"] = .array(order.map { .string($0) })
                }
                return .object(encoded)
            })
            if let seq {
                object["seq"] = .number(Double(seq))
            }
        case .redirect(let url, let replace):
            object["url"] = .string(url)
            object["replace"] = .bool(replace)
        case .state(let path, let value):
            object["path"] = .string(path)
            object["value"] = .string(value)
        case .reload:
            break
        case .error(let code, let message):
            object["code"] = .string(code)
            object["message"] = .string(message)
        case .pong:
            break
        case .token(let token):
            object["token"] = .string(token)
        }
        return JSONValue.object(object).serialize()
    }

    /// utf-8 bytes of `jsonText`, for direct `ByteBuffer` writes.
    public var jsonBytes: [UInt8] {
        [UInt8](jsonText.utf8)
    }

    private var wireType: String {
        switch self {
        case .update: return "update"
        case .redirect: return "redirect"
        case .state: return "state"
        case .reload: return "reload"
        case .error: return "error"
        case .pong: return "pong"
        case .token: return "token"
        }
    }
}

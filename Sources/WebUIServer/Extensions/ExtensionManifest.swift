import Foundation
import WebUI

// MARK: - Extension Capability
/// one capability a page may grant to a sandboxed extension.
///
/// the raw value *is* the rpc method name: the grant list a page renders into
/// `data-ext-capabilities` and the method a frame sends over its port share one
/// vocabulary, so a method and the capability that admits it cannot drift.
///
/// the set is closed by construction — an extension cannot ask for a method the
/// framework has not named, and a page cannot grant one. the host's dispatcher
/// checks a request's method against the manifest's grants *and* this enum, so
/// an undeclared call is refused even when the markup carrying the grant list
/// was tampered with.
public enum ExtensionCapability: String, CaseIterable, Sendable, Hashable, Codable {
	/// read a bounded, structured summary of the host page: title, path, heading
	/// outline, and the current selection text. never cookies, tokens, raw nodes
	/// or element handles.
	case readDocument
	/// write text (or sanitizer-approved markup) into the page region the page
	/// declares with `data-webui-extension-output="<extension id>"`. text is
	/// written with `textContent`; markup goes through the engine's fragment
	/// sanitizer and is appended as nodes — never assigned through `innerHTML`.
	case writeSelection
	/// show a short status line in the page region the page declares with
	/// `data-webui-extension-status="<extension id>"` (falling back to the
	/// engine's text-only toast when no region exists).
	case notify

	/// the wire name of the rpc method this capability admits.
	public var method: String { rawValue }

	/// look a method up in the closed vocabulary. nil means the framework never
	/// declared it, which the host refuses before it consults any grant list.
	public static func method(named name: String) -> ExtensionCapability? {
		ExtensionCapability(rawValue: name)
	}
}

// MARK: - Extension ID
/// the identity one page's extension manifest names: a slug, unique per page
/// (`[a-z0-9][a-z0-9._-]{0,63}`).
///
/// the id is what `data-ext-id` carries and what a frame echoes in its
/// `hello`, so the typed door keeps it from being confused with the title or
/// the source url — the other `String`s a manifest holds. validation stays on
/// ``ExtensionManifest/init(extensionID:title:source:capabilities:)``: an
/// `ExtensionID` is a carrier, and a manifest is where a carrier becomes a
/// declaration.
public struct ExtensionID: Sendable, Hashable, CustomStringConvertible {
	/// the slug form.
	public let value: String

	public init(_ value: String) {
		self.value = value
	}

	public var description: String { value }
}

// MARK: - Extension Manifest
/// a page's declaration of one sandboxed extension: who it is, what url its
/// document is framed from, and which rpc methods it may call.
///
/// the initializer is failable and validates every field, so an invalid
/// manifest cannot reach a render: a `javascript:` source, a credential-bearing
/// url, a fragment, a relative path, a non-`http(s)` scheme or an id that is not
/// a slug all produce nil rather than a widened frame.
///
/// security note — the grant list is not a secret; the boundary is the page's
/// `frame-src`. ``cspCapability`` names exactly this manifest's origin, and the
/// page composes that capability into its policy. a frame the policy does not
/// name never loads, so a hello from it never arrives and no port is minted.
/// the runtime reads the grant list from the rendered container, and an injected
/// container can only name an origin the server already put in `frame-src`.
public struct ExtensionManifest: Sendable, Hashable {
	/// a slug, unique per page: `[a-z0-9][a-z0-9._-]{0,63}`.
	public let id: String
	/// the human title, rendered as the iframe's accessible name.
	public let title: String
	/// the absolute `http(s)` url the iframe loads. no credentials, no fragment.
	public let source: String
	/// the rpc methods this extension may call. empty is a display-only frame.
	public let capabilities: Set<ExtensionCapability>
	/// the canonical origin of ``source`` (`scheme://host[:port]`), re-serialized
	/// by the same parser the csp capability uses.
	public let origin: String

	/// validate and construct a manifest. nil means "do not frame this".
	@available(*, deprecated, message: "name the extension by its `ExtensionID`: init?(extensionID:title:source:capabilities:) — a raw string can name an extension the page never declared")
	public init?(
		id: String,
		title: String,
		source: String,
		capabilities: Set<ExtensionCapability>
	) {
		self.init(validatedID: id, title: title, source: source, capabilities: capabilities)
	}

	/// the seam both public doors forward into: the identity is resolved, and the
	/// validation below is the one place a manifest is admitted or refused.
	private init?(
		validatedID id: String,
		title: String,
		source: String,
		capabilities: Set<ExtensionCapability>
	) {
		let identifier = id.trimmingCharacters(in: .whitespacesAndNewlines)
		guard ExtensionManifest.isSlug(identifier) else { return nil }
		let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
		guard ExtensionManifest.isTitle(name) else { return nil }
		guard let resolved = ExtensionManifest.resolve(source: source) else { return nil }
		self.id = identifier
		self.title = name
		self.source = resolved.source
		self.capabilities = capabilities
		self.origin = resolved.origin
	}

	/// the typed door to `init(id:title:source:capabilities:)`: the same
	/// validation, with the identity named by its own type.
	public init?(
		extensionID: ExtensionID,
		title: String,
		source: String,
		capabilities: Set<ExtensionCapability>
	) {
		self.init(validatedID: extensionID.value, title: title, source: source, capabilities: capabilities)
	}

	/// the manifest's identity as the typed door.
	public var extensionID: ExtensionID { ExtensionID(id) }

	/// the grant list in wire order — sorted, so equal sets render equal bytes
	/// and a page's markup is deterministic.
	public var capabilityNames: [String] {
		capabilities.map(\.rawValue).sorted()
	}

	/// the `data-ext-capabilities` attribute value (space separated), or the
	/// empty string for a display-only frame.
	public var capabilityAttribute: String {
		capabilityNames.joined(separator: " ")
	}

	/// the policy directive this manifest needs: its origin in `frame-src`.
	///
	/// a page composes this into `contentSecurityPolicyCapabilities`; without it
	/// the browser refuses the frame under `default-src 'self'`.
	public var cspCapability: ClientBoot.CSPCapability {
		.sandboxedExtensions(origins: [origin])
	}

	// MARK: validation

	/// lowercase ascii slug, at most 64 characters.
	static func isSlug(_ text: String) -> Bool {
		guard (1...64).contains(text.count) else { return false }
		for (index, scalar) in text.unicodeScalars.enumerated() {
			let value = scalar.value
			let alphanumeric = (0x30...0x39).contains(value) || (0x61...0x7a).contains(value)
			if index == 0 {
				guard alphanumeric else { return false }
				continue
			}
			guard alphanumeric || value == 0x2E || value == 0x2D || value == 0x5F else { return false }
		}
		return true
	}

	/// a non-empty title with no control characters and at most 80 characters.
	/// the renderer escapes it, so this is about clean bytes, not safety.
	static func isTitle(_ text: String) -> Bool {
		guard (1...80).contains(text.count) else { return false }
		for scalar in text.unicodeScalars {
			if scalar.value < 0x20 || scalar.value == 0x7F { return false }
		}
		return true
	}

	/// validate a frame source and derive its origin.
	///
	/// accepts exactly an absolute `http`/`https` url with a host, no
	/// credentials and no fragment. the origin is re-serialized through
	/// ``ClientBoot/CSPCapability/normalizedOrigin(_:)`` so the frame the runtime
	/// loads and the token the policy names are the same string.
	static func resolve(source: String) -> (source: String, origin: String)? {
		guard source.count <= 2_048 else { return nil }
		guard source == source.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
		for scalar in source.unicodeScalars {
			// no whitespace and no control characters: a url that needs any of
			// them is not one this framework will put in an attribute.
			if scalar.value <= 0x20 || scalar.value == 0x7F { return nil }
			if scalar == "\"" || scalar == "'" || scalar == "\\" || scalar == "<" || scalar == ">" {
				return nil
			}
		}
		guard let components = URLComponents(string: source),
			let scheme = components.scheme?.lowercased(),
			scheme == "http" || scheme == "https",
			let host = components.host, !host.isEmpty,
			components.user == nil, components.password == nil,
			components.fragment == nil,
			sanitizeURL(source) != nil
		else { return nil }

		var authority = host
		if host.contains(":"), !host.hasPrefix("[") {
			// an ipv6 literal keeps its brackets in an origin token.
			authority = "[\(host)]"
		}
		var originText = "\(scheme)://\(authority)"
		if let port = components.port { originText += ":\(port)" }
		guard let origin = ClientBoot.CSPCapability.normalizedOrigin(originText) else { return nil }

		var canonical = origin
		let path = components.percentEncodedPath
		if !path.isEmpty {
			canonical += path.hasPrefix("/") ? path : "/\(path)"
		}
		if let query = components.percentEncodedQuery, !query.isEmpty {
			canonical += "?\(query)"
		}
		return (canonical, origin)
	}
}

// MARK: - Host View
/// the sandboxed iframe a page uses to host one third-party extension.
///
/// the sandbox attribute is fixed at `allow-scripts` and nothing else — there is
/// no parameter that widens it, so a host cannot accidentally pair
/// `allow-scripts` with `allow-same-origin` (the combination that hands a frame
/// its parent's origin). the engine's extension host refuses to wire a frame
/// whose rendered sandbox differs, which is the runtime half of the same rule.
///
/// the wrapper carries the declaration the host runtime reads:
/// `data-webui-extension`, `data-ext-id` and `data-ext-capabilities`. the page
/// declares two optional sinks for granted writes:
///
/// ```html
/// <div data-webui-extension-output="my-ext"></div>
/// <div data-webui-extension-status="my-ext" role="status"></div>
/// ```
///
/// and composes ``ExtensionManifest/cspCapability`` into its document's
/// `contentSecurityPolicyCapabilities` so `frame-src` names the extension's
/// origin. without both, the frame either never loads (csp) or its calls fail
/// with `no-target` (which the host counts).
///
/// the frame protocol (version 1, `webui-ext`):
///
/// * the host posts `{webui:"webui-ext", v:1, kind:"host-ping"}` to the frame;
/// * the frame answers `{…, kind:"hello", id:<extension id>, doc:<document id>}`
///   from its own window. the host grants only when `event.source` is that
///   frame's `contentWindow` **and** `event.origin` is `"null"` — the opaque
///   origin every document sandboxed without `allow-same-origin` serializes to.
///   a tuple origin is refused and counted, and a hello naming another id (or
///   no document id) is refused;
/// * the host replies with `{…, kind:"grant", id, capabilities:[…]}` carrying
///   one `MessagePort`. the grant is posted with `targetOrigin:"*"` because a
///   tuple target can never match an opaque origin (the browser drops it); the
///   port therefore travels to the exact window that spoke, and possession is
///   the authentication from then on — there is no window message a frame can
///   send to escalate.
/// * every later frame is port-only: `{v:1, kind:"request", id:<positive int>,
///   method, params:<object>, payload?:<base64>}` and `{v:1, kind:"cancel",
///   id}`. a response is `{v:1, kind:"response", id, ok:true, result}` or
///   `{ok:false, error:{code, …}}`, with codes `undeclared-method`,
///   `cancelled`, `duplicate-id`, `busy`, `bad-params`, `too-large`,
///   `bad-payload`, `bad-target`, `bad-markup`, `no-target` and
///   `no-sanitizer`.
public struct ExtensionHostView: View {
	/// the only sandbox token the view ever emits.
	public static let sandbox = "allow-scripts"

	/// the extension this frame hosts.
	public let manifest: ExtensionManifest
	/// the frame height in css pixels, clamped to 80...2_000. 320 when absent.
	public let height: Int

	public init(manifest: ExtensionManifest, height: Int? = nil) {
		self.manifest = manifest
		self.height = min(max(height ?? 320, 80), 2_000)
	}

	public func render(into buffer: inout HTMLBuffer) {
		var wrapper = " class=\"webui-extension\" data-webui-extension"
		wrapper += " data-ext-id=\"\(htmlEscape(manifest.id))\""
		wrapper += " data-ext-capabilities=\"\(htmlEscape(manifest.capabilityAttribute))\""
		buffer.beginElement("div", wrapper)
		buffer.endOpenTag()

		var frame = " src=\"\(htmlEscape(manifest.source))\""
		frame += " sandbox=\"\(Self.sandbox)\""
		frame += " title=\"\(htmlEscape(manifest.title))\""
		frame += " referrerpolicy=\"no-referrer\""
		frame += " loading=\"lazy\""
		frame += " style=\"display:block;width:100%;border:0;height:\(height)px\""
		buffer.beginElement("iframe", frame)
		buffer.endOpenTag()
		buffer.endElement()

		buffer.endElement()
	}
}

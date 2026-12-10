// MARK: - ContentSecurityPolicy
//
// a csp as typed directives and sources instead of a hand-concatenated header
// string. the renderer owns the canonical order, so two policies naming the
// same directives produce byte-identical strings however they were built, and
// a nonce is injected through one door rather than spliced in by hand.
//
// additive: `HTMLDocument` and `ClientBoot` keep their string policies until
// `T10` wires this type in; nothing here touches the document path.

/// one content-security-policy directive name.
///
/// `CaseIterable`'s declaration order is the canonical render order: the fetch
/// directives first, then the document-scoped ones, then the valueless
/// `upgrade-insecure-requests`.
public enum CSPDirective: String, Sendable, Hashable, CaseIterable {
	/// the fallback every fetch directive inherits.
	case defaultSrc = "default-src"
	/// scripts.
	case scriptSrc = "script-src"
	/// stylesheets.
	case styleSrc = "style-src"
	/// images.
	case imgSrc = "img-src"
	/// fonts.
	case fontSrc = "font-src"
	/// fetch, xhr and websocket destinations.
	case connectSrc = "connect-src"
	/// audio and video.
	case mediaSrc = "media-src"
	/// plugin content.
	case objectSrc = "object-src"
	/// nested browsing contexts.
	case frameSrc = "frame-src"
	/// workers.
	case workerSrc = "worker-src"
	/// the web app manifest.
	case manifestSrc = "manifest-src"
	/// the document base url.
	case baseURI = "base-uri"
	/// form submission destinations.
	case formAction = "form-action"
	/// who may embed this page.
	case frameAncestors = "frame-ancestors"
	/// upgrade insecure subresource requests — carries no sources.
	case upgradeInsecureRequests = "upgrade-insecure-requests"
}

/// one source in a csp directive.
public enum CSPSource: Sendable, Hashable {
	/// `'self'` — the document's own origin.
	case selfSource
	/// `'none'` — matches nothing.
	case none
	/// `'unsafe-inline'` — inline script/style, as the directive allows.
	case unsafeInline
	/// `'unsafe-eval'` — dynamic code evaluation.
	case unsafeEval
	/// `'strict-dynamic'` — trust propagated from a nonced script.
	case strictDynamic
	/// `'nonce-<value>'` — one minted nonce.
	case nonce(String)
	/// a bare scheme source (`https:`, `data:`, `blob:`).
	case scheme(String)
	/// a host source (`https://cdn.example.com`).
	case host(String)

	/// the token this source contributes to the header.
	public var rendered: String {
		switch self {
		case .selfSource: return "'self'"
		case .none: return "'none'"
		case .unsafeInline: return "'unsafe-inline'"
		case .unsafeEval: return "'unsafe-eval'"
		case .strictDynamic: return "'strict-dynamic'"
		case .nonce(let value): return "'nonce-\(value)'"
		case .scheme(let value): return value
		case .host(let value): return value
		}
	}
}

/// a content-security-policy as typed directives and sources.
///
/// the map is directive → sources; a directive with no entry is absent from
/// the header. `render(nonce:)` is the only emitter, so the meta tag a
/// document carries and the header a host sends can be the same bytes.
public struct ContentSecurityPolicy: Sendable, Equatable {
	/// the sources named per directive.
	private var directives: [CSPDirective: [CSPSource]]

	/// an empty policy — it names no directive and renders as the empty string.
	public init() { self.directives = [:] }

	/// a policy from a directive → sources map.
	public init(_ directives: [CSPDirective: [CSPSource]]) { self.directives = directives }

	/// the sources named for a directive, or `[]` when it is absent.
	///
	/// assigning an empty array leaves the directive present but source-less;
	/// `render(nonce:)` skips a source-less fetch directive and keeps a
	/// source-less `upgrade-insecure-requests` (its presence is its meaning).
	public subscript(_ directive: CSPDirective) -> [CSPSource] {
		get { directives[directive] ?? [] }
		set { directives[directive] = newValue }
	}

	/// whether the policy names no directive at all.
	public var isEmpty: Bool { directives.isEmpty }

	/// whether the policy names a directive, even one with no sources.
	public func names(_ directive: CSPDirective) -> Bool { directives[directive] != nil }

	/// add one source to a directive, keeping the sources already named and
	/// appending this one after them.
	public mutating func add(_ source: CSPSource, to directive: CSPDirective) {
		directives[directive, default: []].append(source)
	}

	/// drop a directive entirely.
	public mutating func remove(_ directive: CSPDirective) { directives[directive] = nil }

	/// the header value, in canonical directive order.
	///
	/// a nonce, when given, is appended to `script-src` — created first if the
	/// policy named no `script-src` — because the policy that names a nonce and
	/// the markup that carries it must agree. an empty or non-token nonce is
	/// ignored: the csp grammar has no quoting to escape, so a value carrying
	/// whitespace, a quote or a semicolon could rewrite the policy.
	public func render(nonce: String? = nil) -> String {
		var lines: [String] = []
		for directive in CSPDirective.allCases {
			if directive == .upgradeInsecureRequests {
				if names(directive) { lines.append(directive.rawValue) }
				continue
			}
			var sources = directives[directive] ?? []
			if directive == .scriptSrc, let nonce, Self.isInjectable(nonce: nonce) {
				let source = CSPSource.nonce(nonce)
				if !sources.contains(source) { sources.append(source) }
			}
			guard !sources.isEmpty else { continue }
			lines.append(directive.rawValue + " " + sources.map { $0.rendered }.joined(separator: " "))
		}
		return lines.joined(separator: "; ")
	}

	/// whether a nonce is a plain token that can be spliced between quotes.
	private static func isInjectable(nonce: String) -> Bool {
		guard !nonce.isEmpty else { return false }
		return nonce.utf8.allSatisfy { byte in
			switch byte {
			case 0x30...0x39, 0x41...0x5a, 0x61...0x7a, 0x2b, 0x2f, 0x3d, 0x2d, 0x5f:
				return true
			default:
				return false
			}
		}
	}
}

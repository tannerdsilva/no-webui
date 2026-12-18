import Foundation

/// the client boot configuration emitted by `HTMLDocument(clientMode:)` and
/// `WebUIDocument(clientMode:)`.
///
/// the engine is the framework's client runtime: this emits the `webui-config`
/// meta (the boot glue reads it during script execution, so it must precede the
/// script tag) and the engine script. capability islands are declared per page.
///
/// the wasm monolith boot this type used to describe (`flavor: .wasm`, the
/// chamber plus a content-addressed 55 mb artifact) was deleted: it fetched and
/// instantiated that module on every app-mode page for work a ~37 kb runtime
/// does, and it could not render server views. see `NEXT_ARCHITECTURE.md`.
public struct ClientBoot: Sendable {
	/// the route the engine boot references.
	public static let defaultEngineScriptURL = "/ui/webui-engine.js"

	/// the csp for a page that boots the engine and declares a wasm capability
	/// island (`wasm-unsafe-eval` is required to instantiate one). a page with
	/// no island capability ships ``defaultCSPNoWasm`` instead — scoped by
	/// `HTMLDocument`, which reads the page's declared capabilities.
	public static let defaultCSP = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' ws: wss:;"

	/// the policy for a page that boots the engine but declares no wasm
	/// capability island: identical directives, no `'wasm-unsafe-eval'`.
	public static let defaultCSPNoWasm = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' ws: wss:;"

	/// The default policy with this render's nonce authorised for inline scripts, plus any
	/// host directives (`extras`) merged per name.
	///
	/// `defaultCSP` names no `'nonce-…'` source, so it *blocks* any inline script —
	/// including the pre-paint theme prelude `HTMLDocument` emits carrying a nonce.
	/// measured: the browser smoke gate and the block sweeps both reported the
	/// `script-src 'self' 'wasm-unsafe-eval'` violation and the prelude never ran, so
	/// the served default policy carries the render's nonce. a host that passes its
	/// whole own policy keeps it, and `HTMLDocument` skips the prelude in that case rather
	/// than emitting a script the browser will refuse — which is exactly why a host that
	/// needs one more directive should extend the default with `extras` instead.
	///
	/// `wasm` selects the base: a page that declares a capability island keeps
	/// `'wasm-unsafe-eval'`; a pure-SSR-with-engine page does not carry it at all.
	public static func csp(nonce: String, wasm: Bool = true, extras: String? = nil) -> String {
		let base = wasm ? defaultCSP : defaultCSPNoWasm
		let anchor = wasm ? "script-src 'self' 'wasm-unsafe-eval';" : "script-src 'self';"
		let replacement = wasm
			? "script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)';"
			: "script-src 'self' 'nonce-\(nonce)';"
		return merging(
			policy: base.replacingOccurrences(of: anchor, with: replacement),
			extras: extras
		)
	}

	/// Merge host directives into a policy, by name.
	///
	/// Repeating a directive name inside one policy is undefined — a client may honour
	/// either — so an extra **replaces** the base's directive of that name, and every name
	/// the host did not mention is carried over untouched, including the nonce
	/// `csp(nonce:)` installed. That is what lets a host add `img-src`/`font-src` without
	/// losing the pre-paint theme prelude to a policy that names no nonce source.
	///
	/// Emitted in base order with new directives appended, so the same inputs render the
	/// same bytes — the sheet's content-addressing argument applies to a policy too.
	static func merging(policy: String, extras: String?) -> String {
		guard let extras, !extras.isEmpty else { return policy }
		var order: [String] = []
		var values: [String: String] = [:]
		func absorb(_ source: String) {
			for part in source.split(separator: ";") {
				let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !piece.isEmpty else { continue }
				let name = piece.prefix(while: { $0 != " " }).lowercased()
				let value = piece.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
				if values[name] == nil { order.append(name) }
				values[name] = value
			}
		}
		absorb(policy)
		absorb(extras)
		return order.map { name in
			guard let value = values[name], !value.isEmpty else { return name }
			return "\(name) \(value)"
		}.joined(separator: "; ") + ";"
	}

	/// a page capability that implies policy directives.
	///
	/// the assembly is typed so a page never writes a policy string: a capability
	/// contributes a directive set, the policy merges per name (``merging(policy:extras:)``),
	/// and a *host* origin — the one piece that may come from user content — is parsed and
	/// re-serialized by ``normalizedOrigin(_:)`` before it reaches a directive. there is no
	/// path from a caller's string to the policy that skips that parser.
	///
	/// `.wasm` contributes no directive here: `'wasm-unsafe-eval'` has to ride the base
	/// `script-src` alongside the render nonce (a directive-replacing extra would drop the
	/// nonce), so ``HTMLDocument`` reads it as the base selector instead — a page declaring
	/// any capability that needs wasm gets the wasm base.
	public enum CSPCapability: Sendable, Hashable {
		/// the page instantiates a wasm module (a capability island, a worker kernel).
		case wasm
		/// the page plays media from an object url or a data url — `media-src 'self' blob: data:`
		/// (`Video`'s csp note names the failure this fixes: `MEDIA_ERR_SRC_NOT_SUPPORTED`).
		case localMedia
		/// the page starts a worker from a blob url — `worker-src 'self' blob:`.
		case workers
		/// the page embeds a cross-origin document in a frame (a sandboxed extension, a
		/// user-content preview) — `frame-src <each origin>`.
		///
		/// every element is validated by ``normalizedOrigin(_:)``; an unusable entry is
		/// dropped rather than widened to `*`, so a malformed declaration cannot weaken
		/// the default. the surviving origins are deduped and sorted, so the same
		/// declaration renders the same policy bytes.
		case sandboxedExtensions(origins: [String])

		/// the directive set this capability contributes, or nil when it contributes
		/// none (`.wasm`; see the type's note).
		var directives: String? {
			switch self {
			case .wasm:
				return nil
			case .localMedia:
				return "media-src 'self' blob: data:"
			case .workers:
				return "worker-src 'self' blob:"
			case .sandboxedExtensions(let origins):
				var seen: Set<String> = []
				for raw in origins {
					guard let origin = CSPCapability.normalizedOrigin(raw), seen.insert(origin).inserted else {
						continue
					}
				}
				let ordered = seen.sorted()
				guard !ordered.isEmpty else { return nil }
				return "frame-src " + ordered.joined(separator: " ")
			}
		}

		/// the merged extras string for a capability set, or nil when the set
		/// contributes nothing. order is fixed (media, workers, frames) so two equal
		/// sets render equal bytes regardless of hash order.
		public static func extras(for capabilities: Set<CSPCapability>) -> String? {
			let ordered: [CSPCapability] = [.localMedia, .workers]
			var parts: [String] = []
			for capability in ordered where capabilities.contains(capability) {
				if let directive = capability.directives { parts.append(directive) }
			}
			let origins = capabilities.reduce(into: [String]()) { found, capability in
				if case .sandboxedExtensions(let list) = capability { found.append(contentsOf: list) }
			}
			if let frames = CSPCapability.sandboxedExtensions(origins: origins).directives {
				parts.append(frames)
			}
			guard !parts.isEmpty else { return nil }
			return parts.joined(separator: "; ")
		}

		/// parse and re-serialize one frame origin. nil means "not an origin this
		/// policy may name", never "allow everything".
		///
		/// accepts exactly `http(s)://host[:port]` (a single trailing slash is
		/// tolerated and dropped). anything else — a wildcard, a scheme-only token, a
		/// path, credentials, a quote or a semicolon — is refused, which is what keeps a
		/// declaration from smuggling a second directive or widening the policy.
		public static func normalizedOrigin(_ raw: String) -> String? {
			var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if text.hasSuffix("/") { text.removeLast() }
			guard !text.isEmpty, text.count <= 255 else { return nil }
			// a policy token may not carry whitespace, quotes or a separator.
			for scalar in text.unicodeScalars {
				// a policy token may not carry whitespace, quotes or a separator:
				// ;  '  "  \  space  tab  lf  cr  ,
				switch scalar.value {
				case 0x3B, 0x27, 0x22, 0x5C, 0x20, 0x09, 0x0A, 0x0D, 0x2C: return nil
				default: break
				}
			}
			let scheme: String
			let rest: Substring
			if text.hasPrefix("https://") {
				scheme = "https"
				rest = text.dropFirst("https://".count)
			} else if text.hasPrefix("http://") {
				scheme = "http"
				rest = text.dropFirst("http://".count)
			} else {
				return nil
			}
			guard !rest.isEmpty, !rest.contains("/"), !rest.contains("?"), !rest.contains("#"),
				!rest.contains("@") else { return nil }

			let host: String
			let portText: Substring?
			if rest.hasPrefix("[") {
				// a bracketed ipv6 literal keeps its colons, so the port split is
				// anchored after the closing bracket rather than at the last colon.
				guard let close = rest.firstIndex(of: "]"), close > rest.startIndex else { return nil }
				let literal = rest[rest.index(after: rest.startIndex)..<close]
				guard isIPv6Literal(literal) else { return nil }
				host = "[" + literal + "]"
				let tail = rest[rest.index(after: close)...]
				if tail.isEmpty {
					portText = nil
				} else {
					guard tail.hasPrefix(":") else { return nil }
					portText = tail.dropFirst()
				}
			} else if let colon = rest.lastIndex(of: ":") {
				let head = rest[..<colon]
				guard isDNSName(head) else { return nil }
				host = String(head)
				portText = rest[rest.index(after: colon)...]
			} else {
				guard isDNSName(rest) else { return nil }
				host = String(rest)
				portText = nil
			}
			guard let portText else { return "\(scheme)://\(host)" }
			guard portText.count <= 5, portText.allSatisfy({ "0123456789".contains($0) }),
				let number = Int(portText), number > 0, number <= 65_535 else { return nil }
			return "\(scheme)://\(host):\(portText)"
		}

		/// a dns name: ascii letters, digits, `-` and `.`, no empty label and no
		/// leading/trailing dot. deliberately narrower than the dns grammar — this
		/// is a csp token, not a resolver.
		private static func isDNSName(_ text: Substring) -> Bool {
			guard !text.isEmpty, text.count <= 253 else { return false }
			guard !text.hasPrefix("."), !text.hasSuffix("."), !text.contains("..") else { return false }
			for scalar in text.unicodeScalars {
				let value = scalar.value
				let ok = (value >= 0x30 && value <= 0x39)
					|| (value >= 0x61 && value <= 0x7a)
					|| scalar == "-" || scalar == "."
				guard ok else { return false }
			}
			return true
		}

		/// the inside of a bracketed ipv6 literal: hex digits, colons and dots.
		private static func isIPv6Literal(_ text: Substring) -> Bool {
			guard !text.isEmpty else { return false }
			for scalar in text.unicodeScalars {
				let value = scalar.value
				let hex = (value >= 0x30 && value <= 0x39) || (value >= 0x61 && value <= 0x66)
				guard hex || scalar == ":" || scalar == "." else { return false }
			}
			return true
		}
	}

	/// only-set `RuntimeConfig` knobs. behavior knobs ride through to the boot;
	/// transport knobs (debounce, reconnect) stay runtime-owned.
	public let config: RuntimeConfig?

	public init(config: RuntimeConfig? = nil) {
		self.config = config
	}

	/// the `<head>` slot markup: the feature shard (only when the set carries a
	/// bit above `.core`), then the config meta, then the engine script.
	/// the shard goes FIRST: the engine's auto-boot IIFE runs while its own script
	/// executes (`webui-engine.js:3939-3948`) and short-circuits when
	/// `window.WebUIEngineExt` already exists.
	public func headMarkup(features: ClientFeatures = .core) -> String {
		var parts: [String] = []
		if !features.subtracting(.core).isEmpty {
			parts.append(ClientAssets.scriptTag(for: features))
		}
		if let config, !config.isEmpty {
			parts.append("<meta name=\"webui-config\" content=\"\(htmlEscape(config.encodedJSON()))\">")
		} else {
			parts.append("<meta name=\"webui-config\" content=\"{}\">")
		}
		parts.append("<script src=\"\(htmlEscape(Self.defaultEngineScriptURL))\"></script>")
		return parts.joined(separator: "\n")
	}
}
// MARK: - Track Kind
/// the kind of a media `<track>`: subtitles, captions, descriptions, chapters or metadata.
public enum TrackKind: String, Sendable {
	case subtitles = "subtitles"
	case captions = "captions"
	case descriptions = "descriptions"
	case chapters = "chapters"
	case metadata = "metadata"
}

// MARK: - Loading Strategy
/// when a browser fetches a media resource or frame — up front, or as the reader approaches it.
public enum LoadingStrategy: String, Sendable {
	case eager = "eager"
	case lazy = "lazy"
}

// MARK: - Iframe Sandbox
/// one token of the html `sandbox` attribute. the raw value is the token
/// spelled in the attribute; the set a frame is built with is rendered joined
/// by spaces.
public enum IframeSandbox: String, CaseIterable, Sendable {
	case allowDownloads = "allow-downloads"
	case allowForms = "allow-forms"
	case allowModals = "allow-modals"
	case allowOrientationLock = "allow-orientation-lock"
	case allowPointerLock = "allow-pointer-lock"
	case allowPopups = "allow-popups"
	case allowPopupsToEscapeSandbox = "allow-popups-to-escape-sandbox"
	case allowPresentation = "allow-presentation"
	case allowSameOrigin = "allow-same-origin"
	case allowScripts = "allow-scripts"
	case allowTopNavigation = "allow-top-navigation"
	case allowTopNavigationByUserActivation = "allow-top-navigation-by-user-activation"
	case allowTopNavigationToCustomProtocols = "allow-top-navigation-to-custom-protocols"

}

extension Set where Element == IframeSandbox {
	/// the default sandbox set: empty — no permissions at all. `allow-scripts`
	/// is deliberately absent, so an embed cannot run script unless an author
	/// widens the set. emitted as `sandbox=""`, the strictest form the
	/// attribute has. living on `Set` (not the element type) so the
	/// `Set<IframeSandbox> = .strict` default resolves.
	public static let strict: Set<IframeSandbox> = []
}

// MARK: - Source
/// a media candidate for `Video`, `Audio`, or `Picture`: the browser picks
/// the first candidate it can play, so a host lists sources from most to
/// least preferred. the `src` runs `sanitizeURL` exactly as `Image` and
/// `Link` do — a `javascript:`/`data:` source is dropped from the document
/// entirely, never emitted.
public struct Source: ArenaBackedView {
	public let src: String
	public let type: String
	public let media: String?

	public init(src: String, type: String, media: String? = nil) {
		self.src = src
		self.type = type
		self.media = media
	}

	/// the void `<source>` element: `src`, then `type`, then an allowed `media` —
	/// the attribute order the hand-built text emitted.
	public var viewNode: ViewNode {
		guard let safeSrc = sanitizeURL(src) else { return .empty }
		var bag: [ElementAttribute] = [.src(safeSrc), .type(type)]
		if let media { bag.append(.custom(name: "media", value: media)) }
		return VoidElement(.source, bag).viewNode
	}
}

// MARK: - Track
/// a text track (captions, subtitles, chapters, ...) for `Video` or `Audio`.
/// `srclang` is required by the spec when the kind is `subtitles` or
/// `captions`, and the primitive enforces the pair by making it a plain
/// parameter rather than an optional. the `src` runs `sanitizeURL`; a hostile
/// one drops the track.
public struct Track: ArenaBackedView {
	public let src: String
	public let kind: TrackKind
	public let srclang: String
	public let label: String
	public let `default`: Bool

	public init(src: String, kind: TrackKind, srclang: String, label: String, default: Bool = false) {
		self.src = src
		self.kind = kind
		self.srclang = srclang
		self.label = label
		self.default = `default`
	}

	/// the void `<track>` element: `src`, `kind`, `srclang`, `label`, then the
	/// bare `default` flag — the hand-built order, through the typed vocabulary.
	public var viewNode: ViewNode {
		guard let safeSrc = sanitizeURL(src) else { return .empty }
		var bag: [ElementAttribute] = [
			.src(safeSrc),
			.custom(name: "kind", value: kind.rawValue),
			.custom(name: "srclang", value: srclang),
			.custom(name: "label", value: label),
		]
		// a presence-only attribute with no vocabulary case of its own: the
		// empty value is the bare form, so the flag keeps its ` default` bytes.
		if `default` { bag.append(.behavior(name: "default", value: "")) }
		return VoidElement(.track, bag).viewNode
	}
}

// MARK: - Video
/// an html5 video with an optional set of `Track`/`Source` children.
///
/// both `src` and `poster` run `sanitizeURL`: a hostile `src` drops the whole
/// element, a hostile `poster` is omitted while the video still renders. the
/// boolean flags map to the bare `controls`/`autoplay`/`muted`/`loop`/
/// `playsinline` attributes (unspecified means absent).
///
/// csp note: the served default policy has no `media-src` directive, so media
/// falls back to `default-src 'self'` and the browser blocks a `data:` or
/// `blob:` source with `MEDIA_ERR_SRC_NOT_SUPPORTED` (error code 4). a host
/// that wants inline media adds `media-src` itself — e.g. through
/// `HTMLDocument`'s `contentSecurityPolicyExtras: "media-src 'self' data: blob:"`
/// (the wave-4.1 event-deck fixture does exactly this). the framework's
/// default csp is intentionally left untouched.
public struct Video: ArenaBackedView {
	public let src: String
	public let poster: String?
	public let controls: Bool
	public let autoplay: Bool
	public let muted: Bool
	public let loop: Bool
	public let playsInline: Bool
	public let tracks: ViewNode

	public init(
		src: String,
		poster: String? = nil,
		controls: Bool = true,
		autoplay: Bool = false,
		muted: Bool = false,
		loop: Bool = false,
		playsInline: Bool = false,
		@ViewBuilder tracks: () -> ViewNode
	) {
		self.src = src
		self.poster = poster
		self.controls = controls
		self.autoplay = autoplay
		self.muted = muted
		self.loop = loop
		self.playsInline = playsInline
		self.tracks = tracks()
	}

	public var viewNode: ViewNode {
		guard sanitizeURL(src) != nil else { return .empty }
		// `src`, then an allowed `poster`, then the flags in declaration order
		// — the order the hand-built attribute text emitted.
		var bag: [ElementAttribute] = [.src(src)]
		if let poster, let safePoster = sanitizeURL(poster) {
			bag.append(.custom(name: "poster", value: safePoster))
		}
		if controls { bag.append(.flag(.controls)) }
		if autoplay { bag.append(.flag(.autoplay)) }
		if muted { bag.append(.flag(.muted)) }
		if loop { bag.append(.flag(.loop)) }
		if playsInline { bag.append(.flag(.playsinline)) }
		return .element(tag: .video, attributes: bag, children: tracks)
	}
}

// MARK: - Audio
/// an html5 audio element with an optional set of `Track`/`Source` children.
///
/// `src` runs `sanitizeURL`: a hostile source drops the whole element.
///
/// csp note: same as `Video` — the served default policy has no `media-src`
/// directive, so a `data:` or `blob:` source is blocked by the browser
/// (`MEDIA_ERR_SRC_NOT_SUPPORTED`, error code 4). a host adds `media-src`
/// itself through `HTMLDocument`'s `contentSecurityPolicyExtras`; the
/// framework default csp is not changed here.
public struct Audio: ArenaBackedView {
	public let src: String
	public let controls: Bool
	public let autoplay: Bool
	public let muted: Bool
	public let loop: Bool
	public let tracks: ViewNode

	public init(
		src: String,
		controls: Bool = true,
		autoplay: Bool = false,
		muted: Bool = false,
		loop: Bool = false,
		@ViewBuilder tracks: () -> ViewNode
	) {
		self.src = src
		self.controls = controls
		self.autoplay = autoplay
		self.muted = muted
		self.loop = loop
		self.tracks = tracks()
	}

	public var viewNode: ViewNode {
		guard sanitizeURL(src) != nil else { return .empty }
		var bag: [ElementAttribute] = [.src(src)]
		if controls { bag.append(.flag(.controls)) }
		if autoplay { bag.append(.flag(.autoplay)) }
		if muted { bag.append(.flag(.muted)) }
		if loop { bag.append(.flag(.loop)) }
		return .element(tag: .audio, attributes: bag, children: tracks)
	}
}

// MARK: - Picture
/// an html5 `<picture>`: a set of `Source` candidates (with `media`/`type`
/// constraints, in preference order) followed by the `Image` fallback the
/// browser shows when none match. every child carries `sanitizeURL` itself,
/// so a `javascript:`/`data:` candidate never reaches the document.
public struct Picture: ArenaBackedView {
	public let tracks: ViewNode

	public init(@ViewBuilder tracks: () -> ViewNode) {
		self.tracks = tracks()
	}

	public var viewNode: ViewNode {
		.element(tag: .picture, children: tracks)
	}
}

// MARK: - Iframe
/// an embedded browsing context.
///
/// the `sandbox` attribute is ALWAYS emitted, defaulting to `.strict` — an
/// empty permission set rendered as `sandbox=""`, the strictest form the
/// attribute has. `allow-scripts` is absent by default, so a scripted embed
/// stays inert unless the author widens the set deliberately. the attribute
/// never disappears: an iframe without a `sandbox` attribute is
/// unrestricted, and that state is not reachable through this initializer by
/// accident.
///
/// `src` runs `sanitizeURL` exactly as `Image`/`Link` do — a `javascript:` or
/// `data:` source drops the whole frame. `allow` holds permissions-policy
/// tokens (`"camera"`, `"microphone"`, ...), rendered in sorted order so the
/// attribute is deterministic.
public struct Iframe: View {
	public let src: String
	public let title: String
	public let sandbox: Set<IframeSandbox>
	public let allow: Set<String>
	public let loading: LoadingStrategy

	public init(
		src: String,
		title: String,
		sandbox: Set<IframeSandbox> = .strict,
		allow: Set<String> = [],
		loading: LoadingStrategy = .lazy
	) {
		self.src = src
		self.title = title
		self.sandbox = sandbox
		self.allow = allow
		self.loading = loading
	}

	/// the `<iframe>` start tag: `src`, `title`, the always-present `sandbox`, an
	/// `allow` when the set is not empty, then `loading`.
	///
	/// the bag is the typed vocabulary; the render stays primitive because
	/// `iframe` is not in the arena's element vocabulary at all (`Tag` excludes
	/// the scripting/embedding tags) and the pinned bytes are a start tag with no
	/// closing tag. `sandbox` is spelled even when empty — `sandbox=""` is the
	/// strictest permission set, and an absent attribute is the opposite
	/// statement — so the bag carries a quoted empty value rather than skipping.
	public func render(into buffer: inout HTMLBuffer) {
		guard let safeSrc = sanitizeURL(src) else { return }
		var bag: [ElementAttribute] = [
			.src(safeSrc),
			.title(title),
			.custom(name: "sandbox", value: sandbox.map(\.rawValue).sorted().joined(separator: " ")),
		]
		if !allow.isEmpty {
			bag.append(.custom(name: "allow", value: allow.sorted().joined(separator: "; ")))
		}
		bag.append(.loading(loading.rawValue))
		buffer.voidElement("iframe", bag.flatMap { $0.parsed() }.map(serializeAttr).joined())
	}
}

// MARK: - Canvas
/// a drawing surface. the `id` is what an `IslandView` pairs with — this
/// primitive only emits the element; painting behaviour comes from the island
/// that targets it. dimensions are declared (css can still scale the box).
///
/// three doors name the surface: the string one takes the id verbatim, and the
/// typed ones take a `DOMTarget` or a declaration-site `ElementID`. the
/// no-argument-identity door mints one with an internal `ElementID()`, which is
/// the shape a page takes when nothing outside the render needs to address the
/// canvas by name.
public struct Canvas: View {
	public let id: String
	public let width: Int
	public let height: Int

	public init(id: String, width: Int, height: Int) {
		self.id = id
		self.width = width
		self.height = height
	}

	/// the typed door: the canvas id is the target's rendered spelling.
	public init(id: some DOMTarget, width: Int, height: Int) {
		self.init(id: id.idToken, width: width, height: height)
	}

	/// the typed door for a surface named by a declaration site.
	public init(id: ElementID, width: Int, height: Int) {
		self.init(id: id.domID, width: width, height: height)
	}

	/// the auto-minted door: the id is one internal declaration site, so a page
	/// that renders two unnamed canvases names one of them.
	public init(width: Int, height: Int) {
		self.init(id: ElementID().domID, width: width, height: height)
	}

	/// the `<canvas>` start tag: `id`, `width`, `height`, through the typed bag.
	///
	/// the render stays primitive for one measured reason: `canvas` is a content
	/// element in the arena's vocabulary, so an arena node always closes it
	/// (`<canvas …></canvas>`), and the pinned bytes of this primitive are the
	/// start tag alone. everything else — the attribute names, the escaping — is
	/// the shared vocabulary, not a hand-built string.
	public func render(into buffer: inout HTMLBuffer) {
		let bag: [ElementAttribute] = [
			.id(id),
			.custom(name: "width", value: String(width)),
			.custom(name: "height", value: String(height)),
		]
		buffer.voidElement("canvas", bag.flatMap { $0.parsed() }.map(serializeAttr).joined())
	}
}

// MARK: - WebUIAsset

/// one asset a host ships: the payload, the address its url carries, its
/// pre-compressed variant, its content type and its cache policy.
///
/// the pairing that used to be hand-maintained per asset — the url a document
/// links and the path the server registers — is derived from this one value:
/// `url` is `path` plus the `?v=` stamp, `registration` is the bare path with a
/// year-long immutable policy. a host builds one per served asset, hands `url`
/// to the document and the value itself to `WebUIServerConfig.assets`.
///
/// the type lives in the shared leaf so an island table generated into a
/// consumer's host target, a server config and a document all name one type.
public struct WebUIAsset: Sendable {
	/// the bare request path, e.g. `/ui/style.css`. the stamp rides the url,
	/// never this.
	public let path: String
	/// the payload, exactly as it ships.
	public let bytes: [UInt8]
	/// the pre-compressed variant, or `nil` when the build host had no `gzip`.
	public let gzip: [UInt8]?
	/// the `Content-Type` header value.
	public let contentType: String
	/// `Cache-Control: max-age=<seconds>`. `nil` emits `no-store`.
	public let cacheSeconds: Int?
	/// append `, immutable` to the cache policy. has no effect when
	/// `cacheSeconds` is `nil`.
	public let immutable: Bool
	/// the address the url carries: the first 12 hex characters of the sha256 of
	/// ``bytes``, computed once at init.
	public let stamp: String

	public init(
		path: String,
		bytes: [UInt8],
		gzip: [UInt8]? = nil,
		contentType: String,
		cacheSeconds: Int? = nil,
		immutable: Bool = false
	) {
		self.path = path
		self.bytes = bytes
		self.gzip = gzip
		self.contentType = contentType
		self.cacheSeconds = cacheSeconds
		self.immutable = immutable
		self.stamp = String(SHA256Digest.hex(bytes).prefix(12))
	}

	/// a utf-8 text asset.
	public init(
		path: String,
		text: String,
		gzip: [UInt8]? = nil,
		contentType: String,
		cacheSeconds: Int? = nil,
		immutable: Bool = false
	) {
		self.init(
			path: path, bytes: Array(text.utf8), gzip: gzip, contentType: contentType,
			cacheSeconds: cacheSeconds, immutable: immutable
		)
	}

	/// what a document links: the bare path plus the `?v=<12 hex>` stamp.
	public var url: String { "\(path)?v=\(stamp)" }

	/// what the server registers for this value: the bare path, a year-long
	/// immutable cache, the pre-compressed variant attached.
	public var registration: WebUIAsset {
		WebUIAsset(
			path: path, bytes: bytes, gzip: gzip, contentType: contentType,
			cacheSeconds: 31536000, immutable: true
		)
	}
}

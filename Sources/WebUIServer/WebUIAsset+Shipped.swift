import WebUI

public extension WebUIAsset {
	/// the runtime value for a build-produced conformance — the shape generated
	/// code hands the server: the conformance's bytes, variant and content type,
	/// served at `path`.
	///
	/// the stamp is recomputed from `body`, not copied from the conformance's
	/// declared `stamp`: a payload edited without its literal cannot keep an old
	/// url alive in a year-long cache.
	init(_ shipped: any WebUIShippedAsset.Type, path: String) {
		self.init(
			path: path, bytes: shipped.body, gzip: shipped.gzip, contentType: shipped.contentType
		)
	}
}

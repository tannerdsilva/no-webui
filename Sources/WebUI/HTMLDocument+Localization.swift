extension RenderContext {
	/// the localized environment one document render binds for its body walk.
	/// an inner document render shadows an outer one; a document that sets no
	/// localization leaves it nil so the ambient context keeps its own.
	/// a body closure that escapes the walk (async or detached) loses the binding.
	@TaskLocal public static var documentLocalized: WebUILocalization?
}

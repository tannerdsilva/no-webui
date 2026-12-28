// generated from designer/assets/client-features.txt — do not edit.
//
// one bit per feature, in file order. the bit assignment is the wire: a page's
// bit set selects its client shard, so the order is stable across builds and a
// feature is never removed — a retired feature keeps its bit and its module
// becomes empty.
extension ClientFeatures {
	/// the `core` feature.
	@inlinable public static var core: ClientFeatures { ClientFeatures(rawValue: 1 << 0) }
	/// the `islands` feature.
	@inlinable public static var islands: ClientFeatures { ClientFeatures(rawValue: 1 << 1) }
	/// the `extensions` feature.
	@inlinable public static var extensions: ClientFeatures { ClientFeatures(rawValue: 1 << 2) }
	/// the `upload` feature.
	@inlinable public static var upload: ClientFeatures { ClientFeatures(rawValue: 1 << 3) }
	/// the `anchor` feature.
	@inlinable public static var anchor: ClientFeatures { ClientFeatures(rawValue: 1 << 4) }
	/// the `dnd` feature.
	@inlinable public static var dnd: ClientFeatures { ClientFeatures(rawValue: 1 << 5) }
	/// the `split` feature.
	@inlinable public static var split: ClientFeatures { ClientFeatures(rawValue: 1 << 6) }
	/// the `filter` feature.
	@inlinable public static var filter: ClientFeatures { ClientFeatures(rawValue: 1 << 7) }
	/// the `selection` feature.
	@inlinable public static var selection: ClientFeatures { ClientFeatures(rawValue: 1 << 8) }
	/// the `table` feature.
	@inlinable public static var table: ClientFeatures { ClientFeatures(rawValue: 1 << 9) }
	/// the `forms` feature.
	@inlinable public static var forms: ClientFeatures { ClientFeatures(rawValue: 1 << 10) }
	/// the `a11yExt` feature.
	@inlinable public static var a11yExt: ClientFeatures { ClientFeatures(rawValue: 1 << 11) }

	/// every bit this vocabulary declares (not `UInt16.max`; unused bits stay unset).
	@inlinable public static var all: ClientFeatures {
		[.core, .islands, .extensions, .upload, .anchor, .dnd, .split, .filter, .selection, .table, .forms, .a11yExt]
	}
}

#if !hasFeature(Embedded)
extension ClientFeatureTable {
	/// every attribute token the scope file assigns, to the feature that owns it.
	package static let byAttribute: [String: ClientFeatures] = [
		"data-action": .core,
		"data-active": .core,
		"data-bind-attr": .core,
		"data-bind-class": .core,
		"data-bind-style": .core,
		"data-bind-text": .core,
		"data-component-id": .core,
		"data-dialog": .core,
		"data-dialog-close": .core,
		"data-dismiss": .core,
		"data-draft-id": .core,
		"data-draft-value": .core,
		"data-drag-source": .core,
		"data-dragging": .core,
		"data-drop-active": .core,
		"data-drop-input": .core,
		"data-drop-passthrough": .core,
		"data-drop-target": .core,
		"data-editing": .core,
		"data-elapsed": .core,
		"data-event": .core,
		"data-events": .core,
		"data-ext-denied": .core,
		"data-ext-refused": .core,
		"data-ext-state": .core,
		"data-focus-on-appear": .core,
		"data-focus-return": .core,
		"data-follow": .core,
		"data-follow-state": .core,
		"data-highlight": .core,
		"data-key-activate": .core,
		"data-no-restore": .core,
		"data-open": .core,
		"data-open-state": .core,
		"data-optimistic": .core,
		"data-perf-tier": .core,
		"data-popover": .core,
		"data-preserve-open": .core,
		"data-prevent-enter": .core,
		"data-reading-keys": .core,
		"data-reorder": .core,
		"data-save-state": .core,
		"data-scheme": .core,
		"data-scheme-choice": .core,
		"data-scroll-flash": .core,
		"data-scroll-key": .core,
		"data-scroll-to": .core,
		"data-split-collapsed": .core,
		"data-split-dragging": .core,
		"data-split-ratio": .core,
		"data-submit-on-enter": .core,
		"data-theme": .core,
		"data-theme-choice": .core,
		"data-theme-mode": .core,
		"data-toast-expire": .core,
		"data-tone": .core,
		"data-upload-active": .core,
		"data-virtual-index": .core,
		"data-virtual-row": .core,
		"data-webui-anchor-mode": .core,
		"data-webui-args": .core,
		"data-webui-gfx": .core,
		"data-webui-island": .core,
		"data-webui-island-memory": .core,
		"data-webui-island-state": .core,
		"data-webui-key": .core,
		"data-webui-layer": .core,
		"data-webui-pump-drained": .core,
		"data-webui-state": .core,
		"data-webui-status": .core,
		"data-webui-toast": .core,
		"data-webui-transition": .core,
		"data-webui-upload-id": .core,
		"data-webui-upload-paused": .core,
		"data-webui-upload-sha256": .core,
		"data-webui-upload-state": .core,
		"data-webui-upload-tray": .core,
		"data-island-action": .islands,
		"data-island-input": .islands,
		"data-webui-island-resize": .islands,
		"data-ext-capabilities": .extensions,
		"data-ext-id": .extensions,
		"data-webui-extension": .extensions,
		"data-webui-extension-output": .extensions,
		"data-webui-extension-status": .extensions,
		"data-no-upload-pick": .upload,
		"data-open-into": .upload,
		"data-save-from": .upload,
		"data-save-name": .upload,
		"data-upload-chunk": .upload,
		"data-upload-headers": .upload,
		"data-upload-into": .upload,
		"data-upload-name-template": .upload,
		"data-upload-to": .upload,
		"data-webui-open": .upload,
		"data-webui-save": .upload,
		"data-anchor": .anchor,
		"data-anchor-to": .anchor,
		"data-overlay-context": .anchor,
		"data-overlay-hover": .anchor,
		"data-overlay-open-class": .anchor,
		"data-overlay-trigger": .anchor,
		"data-submenu-for": .anchor,
		"data-copy": .dnd,
		"data-copy-rich": .dnd,
		"data-split-collapse": .split,
		"data-split-default": .split,
		"data-split-grip": .split,
		"data-split-max": .split,
		"data-split-min": .split,
		"data-split-orientation": .split,
		"data-split-pane": .split,
		"data-split-storage": .split,
		"data-filter-clear": .filter,
		"data-filter-insert": .filter,
		"data-filter-list": .filter,
		"data-filter-panel": .filter,
		"data-filter-template": .filter,
		"data-clamp": .selection,
		"data-selection-quote": .selection,
		"data-table-enhance": .table,
		"data-table-filter": .table,
		"data-autogrow": .forms,
		"data-clear-on-submit": .forms,
		"data-drawer-toggle": .forms,
		"data-inline-edit": .forms,
		"data-focus-into": .a11yExt,
		"data-reltime": .a11yExt,
		"data-roving": .a11yExt,
		"data-scrollspy": .a11yExt,
		"data-skip-to": .a11yExt,
		"data-started": .a11yExt,
		"data-virtual-count": .a11yExt,
		"data-virtual-format": .a11yExt,
		"data-virtual-item-height": .a11yExt,
		"data-virtual-label": .a11yExt,
		"data-virtual-list": .a11yExt,
		"data-virtual-overscan": .a11yExt,
		"data-virtual-page-height": .a11yExt,
		"data-virtual-sizer": .a11yExt,
		"data-virtual-window": .a11yExt,
	]

	/// the feature that owns `name`. an unknown name answers `.core` — unknown
	/// names are what `ClientFeatureCensusTests` hunts, never a runtime trap, and
	/// because `.core` is always unioned an unknown attribute never pulls bytes.
	package static func feature(forAttributeName name: String) -> ClientFeatures {
		byAttribute[name] ?? .core
	}
}
#endif

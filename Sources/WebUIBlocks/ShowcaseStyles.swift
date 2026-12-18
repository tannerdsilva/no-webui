import WebUI

/// the showcase page's own chrome css — extracted from the shared sheet so a
/// product page never downloads `.showcase-*` / `.demo-*` rules.
public enum ShowcaseStyles {
	/// `@layer host` sheet carrying every extracted rule
	/// (`.showcase-*`, `.demo-*`, `.swatch*`, `.text-escaped`, `.highlight-box`,
	/// `.counter-*`, `.preview-box`, `.tab-content-box`, `.spacing-sample`,
	/// `.radius-sample`, `.shadow-sample`), including their `[data-theme="dark"]` twins.
	public static let sheet: StyleSheet = StyleSheet(name: "showcase-styles", layer: .host) {
		CSSRule(".demo-box", [
			showcaseDecl("display", "grid"),
			showcaseDecl("place-items", "center"),
			showcaseDecl("min-height", "4.5rem"),
			showcaseDecl("padding", "var(--space-3)"),
			showcaseDecl("background", "var(--color-primary-soft)"),
			showcaseDecl("border", "var(--border-width) dashed var(--color-primary-300)"),
			showcaseDecl("border-radius", "var(--radius-lg)"),
			showcaseDecl("font-size", "var(--font-size-xs)"),
			showcaseDecl("font-weight", "var(--font-weight-medium)"),
			showcaseDecl("color", "var(--color-primary-strong)"),
			showcaseDecl("text-align", "center")
		])
		CSSRule(".demo-box--full", [
			showcaseDecl("min-height", "3rem")
		])
		CSSRule(".demo-box--wide", [
			showcaseDecl("min-height", "3rem")
		])
		CSSRule(".demo-box--narrow", [
			showcaseDecl("min-height", "3rem")
		])
		CSSRule(".demo-box--large", [
			showcaseDecl("min-height", "7rem"),
			showcaseDecl("width", "12rem"),
			showcaseDecl("margin-inline", "auto")
		])
		CSSRule(".demo-box--accent", [
			showcaseDecl("background", "var(--color-info-soft)"),
			showcaseDecl("border-color", "var(--color-info-ring)"),
			showcaseDecl("color", "var(--color-info-strong)")
		])
		CSSRule(".showcase-header", [
			showcaseDecl("position", "sticky"),
			showcaseDecl("top", "0"),
			showcaseDecl("z-index", "var(--z-sticky, 100)"),
			showcaseDecl("align-self", "stretch"),
			showcaseDecl("display", "flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("gap", "var(--space-3)"),
			showcaseDecl("background", "color-mix(in srgb, var(--color-bg-raised) 85%, transparent)"),
			showcaseDecl("backdrop-filter", "saturate(180%) blur(12px)"),
			showcaseDecl("-webkit-backdrop-filter", "saturate(180%) blur(12px)"),
			showcaseDecl("border-bottom", "var(--border-width) solid var(--color-border)")
		])
		CSSRule(".showcase-title", [
			showcaseDecl("font-size", "var(--font-size-lg)"),
			showcaseDecl("font-weight", "var(--font-weight-bold)"),
			showcaseDecl("letter-spacing", "var(--letter-spacing-tight)"),
			showcaseDecl("color", "var(--color-text)")
		])
		CSSRule(".showcase-badge", [
			showcaseDecl("display", "inline-flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("padding", "var(--space-1) var(--space-2)"),
			showcaseDecl("font-size", "var(--font-size-xs)"),
			showcaseDecl("font-weight", "var(--font-weight-semibold)"),
			showcaseDecl("color", "var(--color-primary-700)"),
			showcaseDecl("background", "var(--color-primary-soft, var(--color-primary-100))"),
			showcaseDecl("border-radius", "var(--radius-full)")
		])
		CSSRule(".showcase-status", [
			showcaseDecl("display", "inline-flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("gap", "var(--space-2)"),
			showcaseDecl("font-size", "var(--font-size-xs)"),
			showcaseDecl("font-weight", "var(--font-weight-medium)"),
			showcaseDecl("color", "var(--color-text-muted)")
		])
		CSSRule(".showcase-status::before", [
			showcaseDecl("content", "\"\""),
			showcaseDecl("width", "0.45rem"),
			showcaseDecl("height", "0.45rem"),
			showcaseDecl("border-radius", "var(--radius-full)"),
			showcaseDecl("background", "var(--color-success)"),
			showcaseDecl("box-shadow", "0 0 0 3px color-mix(in srgb, var(--color-success) 18%, transparent)")
		])
		CSSRule(".showcase-sidebar", [
			showcaseDecl("position", "sticky"),
			showcaseDecl("top", "3.5rem"),
			showcaseDecl("align-self", "start"),
			showcaseDecl("width", "15rem"),
			showcaseDecl("flex", "none"),
			showcaseDecl("max-height", "calc(100vh - 4.5rem)"),
			showcaseDecl("overflow-y", "auto"),
			showcaseDecl("background", "var(--color-bg-raised)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("border-radius", "var(--radius-xl)")
		])
		CSSRule(".showcase-sidebar-link", [
			showcaseDecl("display", "block"),
			showcaseDecl("padding", "var(--space-2) 0.75rem"),
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("font-weight", "var(--font-weight-medium)"),
			showcaseDecl("color", "var(--color-text-muted)"),
			showcaseDecl("text-decoration", "none"),
			showcaseDecl("border-radius", "var(--radius-md)"),
			showcaseDecl("transition", "background var(--transition-fast), color var(--transition-fast)")
		])
		CSSRule(".showcase-sidebar-link:hover", [
			showcaseDecl("background", "var(--color-bg-subtle)"),
			showcaseDecl("color", "var(--color-text)")
		])
		CSSRule(".showcase-content", [
			showcaseDecl("flex", "1"),
			showcaseDecl("min-width", "0"),
			showcaseDecl("padding", "var(--space-6) var(--space-8)")
		])
		CSSRule(".showcase-content > .vstack", [
			showcaseDecl("padding", "var(--space-8)")
		])
		CSSRule(".showcase-section", [
			showcaseDecl("width", "100%"),
			showcaseDecl("scroll-margin-top", "4.5rem")
		])
		CSSRule(".showcase-section h2", [
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("font-weight", "var(--font-weight-semibold)"),
			showcaseDecl("color", "var(--color-text-muted)"),
			showcaseDecl("text-transform", "uppercase"),
			showcaseDecl("letter-spacing", "var(--letter-spacing-wider)"),
			showcaseDecl("padding-bottom", "var(--space-2)"),
			showcaseDecl("border-bottom", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("margin-bottom", "var(--space-4)")
		])
		CSSRule(".demo-card-title", [
			showcaseDecl("font-size", "var(--font-size-base)"),
			showcaseDecl("font-weight", "var(--font-weight-semibold)"),
			showcaseDecl("letter-spacing", "var(--letter-spacing-tight)"),
			showcaseDecl("color", "var(--color-text)")
		])
		CSSRule(".demo-label", [
			showcaseDecl("display", "block"),
			showcaseDecl("font-size", "var(--font-size-xs)"),
			showcaseDecl("font-weight", "var(--font-weight-semibold)"),
			showcaseDecl("letter-spacing", "var(--letter-spacing-wide)"),
			showcaseDecl("text-transform", "uppercase"),
			showcaseDecl("color", "var(--color-text-muted)"),
			showcaseDecl("margin-bottom", "var(--space-1)")
		])
		CSSRule(".demo-image", [
			showcaseDecl("max-width", "16rem"),
			showcaseDecl("width", "100%"),
			showcaseDecl("height", "auto"),
			showcaseDecl("border-radius", "var(--radius-lg)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("background", "var(--color-bg-subtle)")
		])
		CSSRule(".demo-image--sanitized", [
			showcaseDecl("border-style", "dashed"),
			showcaseDecl("padding", "var(--space-4)"),
			showcaseDecl("min-height", "3rem"),
			showcaseDecl("display", "inline-flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("justify-content", "center"),
			showcaseDecl("text-align", "center")
		])
		CSSRule(".demo-list", [
			showcaseDecl("padding-inline-start", "1.25rem"),
			showcaseDecl("font-size", "var(--font-size-sm)")
		])
		CSSRule(".demo-list li + li", [
			showcaseDecl("margin-top", "var(--space-1)")
		])
		CSSRule(".demo-nav", [
			showcaseDecl("display", "flex"),
			showcaseDecl("gap", "var(--space-4)"),
			showcaseDecl("padding", "var(--space-2) 0"),
			showcaseDecl("border-bottom", "var(--border-width) solid var(--color-border)")
		])
		CSSRule(".demo-nav a", [
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("font-weight", "var(--font-weight-medium)")
		])
		CSSRule(".demo-semantic", [
			showcaseDecl("padding", "0.5rem 0.75rem"),
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("color", "var(--color-text-muted)"),
			showcaseDecl("background", "var(--color-bg-subtle)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("border-radius", "var(--radius-md)")
		])
		CSSRule(".demo-table", [
			showcaseDecl("margin", "0")
		])
		CSSRule(".demo-overlay", [
			showcaseDecl("display", "inline-flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("padding", "var(--space-1) 0.75rem"),
			showcaseDecl("font-size", "var(--font-size-xs)"),
			showcaseDecl("font-weight", "var(--font-weight-semibold)"),
			showcaseDecl("color", "var(--color-text)"),
			showcaseDecl("background", "color-mix(in srgb, var(--color-bg-raised) 72%, transparent)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("border-radius", "var(--radius-md)"),
			showcaseDecl("box-shadow", "var(--shadow-sm)"),
			showcaseDecl("backdrop-filter", "blur(4px)"),
			showcaseDecl("-webkit-backdrop-filter", "blur(4px)")
		])
		CSSRule(".demo-highlight", [
			showcaseDecl("display", "inline"),
			showcaseDecl("padding", "0.1em 0.4em"),
			showcaseDecl("font-size", "0.9em"),
			showcaseDecl("font-weight", "var(--font-weight-medium)"),
			showcaseDecl("color", "var(--color-primary-800)"),
			showcaseDecl("background", "var(--color-primary-100)"),
			showcaseDecl("border-radius", "var(--radius-sm)")
		])
		CSSRule(".text-escaped", [
			showcaseDecl("font-family", "var(--font-mono)"),
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("color", "var(--color-text-muted)")
		])
		CSSRule(".highlight-box", [
			showcaseDecl("border", "var(--border-width) dashed var(--color-border-strong)"),
			showcaseDecl("border-radius", "var(--radius-md)")
		])
		CSSRule(".counter-display", [
			showcaseDecl("display", "grid"),
			showcaseDecl("place-items", "center"),
			showcaseDecl("padding", "var(--space-4)"),
			showcaseDecl("background", "var(--color-bg-inset)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("border-radius", "var(--radius-xl)")
		])
		CSSRule(".counter-number", [
			showcaseDecl("font-size", "var(--font-size-3xl)"),
			showcaseDecl("font-weight", "var(--font-weight-bold)"),
			showcaseDecl("font-variant-numeric", "tabular-nums"),
			showcaseDecl("color", "var(--color-text)")
		])
		CSSRule(".preview-box,\n.tab-content-box", [
			showcaseDecl("min-height", "3rem"),
			showcaseDecl("display", "flex"),
			showcaseDecl("align-items", "center"),
			showcaseDecl("padding", "var(--space-3) var(--space-4)"),
			showcaseDecl("font-size", "var(--font-size-sm)"),
			showcaseDecl("color", "var(--color-text)"),
			showcaseDecl("background", "var(--color-bg-inset)"),
			showcaseDecl("border", "var(--border-width) solid var(--color-border)"),
			showcaseDecl("border-radius", "var(--radius-lg)")
		])
		CSSRule(".swatch", [
			showcaseDecl("display", "inline-grid"),
			showcaseDecl("place-items", "center"),
			showcaseDecl("border-radius", "var(--radius-lg)"),
			showcaseDecl("border", "var(--border-width) solid rgba(0, 0, 0, 0.08)"),
			showcaseDecl("flex", "none")
		])
		CSSRule(".swatch-primary", [
			showcaseDecl("background", "var(--color-primary-500)")
		])
		CSSRule(".swatch-success", [
			showcaseDecl("background", "var(--color-success)")
		])
		CSSRule(".swatch-warning", [
			showcaseDecl("background", "var(--color-warning)")
		])
		CSSRule(".swatch-danger", [
			showcaseDecl("background", "var(--color-danger)")
		])
		CSSRule(".swatch-info", [
			showcaseDecl("background", "var(--color-info)")
		])
		CSSRule(".swatch-neutral", [
			showcaseDecl("background", "var(--color-neutral-500)")
		])
		CSSRule(".swatch-primary-50", [
			showcaseDecl("background", "var(--color-primary-50)")
		])
		CSSRule(".swatch-primary-100", [
			showcaseDecl("background", "var(--color-primary-100)")
		])
		CSSRule(".swatch-primary-200", [
			showcaseDecl("background", "var(--color-primary-200)")
		])
		CSSRule(".swatch-primary-300", [
			showcaseDecl("background", "var(--color-primary-300)")
		])
		CSSRule(".swatch-primary-400", [
			showcaseDecl("background", "var(--color-primary-400)")
		])
		CSSRule(".swatch-primary-600", [
			showcaseDecl("background", "var(--color-primary-600)")
		])
		CSSRule(".swatch-primary-700", [
			showcaseDecl("background", "var(--color-primary-700)")
		])
		CSSRule(".swatch-primary-800", [
			showcaseDecl("background", "var(--color-primary-800)")
		])
		CSSRule(".swatch-primary-900", [
			showcaseDecl("background", "var(--color-primary-900)")
		])
		CSSRule(".swatch-primary-950", [
			showcaseDecl("background", "var(--color-primary-950)")
		])
		CSSRule(".spacing-sample", [
			showcaseDecl("border-radius", "var(--radius-sm)"),
			showcaseDecl("flex", "none")
		])
		CSSRule(".radius-sample", [
			showcaseDecl("flex", "none")
		])
		CSSRule(".shadow-sample", [
			showcaseDecl("flex", "none")
		])
		CSSRule(".showcase-shell", [
			showcaseDecl("width", "100%")
		])
		CSSRule("[data-theme=\"dark\"] .demo-highlight", [
			showcaseDecl("color", "var(--color-primary-strong)"),
			showcaseDecl("background", "var(--color-primary-soft)")
		])
		CSSRule("[data-theme=\"dark\"] .showcase-badge", [
			showcaseDecl("color", "var(--color-primary-strong)")
		])
	}

	/// the showcase's raw-css payload: the narrow-viewport overrides
	/// (`@media (max-width: 48rem)`) and the system-dark media twins for the
	/// showcase dark classes. `StyleSheet` carries `[CSSRule]` only, so neither
	/// media block can ride `styleSheets:`; both attach through `rawStyles`.
	public static let narrowCSS: String = """
	@media (max-width: 48rem) {
	  .showcase-shell > .hstack {
	    flex-direction: column;
	    align-items: stretch;
	  }
	  .showcase-header .hstack {
	    flex-wrap: wrap;
	  }
	  .showcase-content {
	    padding: var(--space-4);
	  }
	  .showcase-content > .vstack {
	    padding: 0;
	  }
	  .showcase-sidebar {
	    position: static;
	    width: 100%;
	    max-height: none;
	    margin-bottom: var(--space-4);
	  }
	}

	@media (prefers-color-scheme: dark) {
	  :root:not([data-theme="light"]) .demo-highlight {
	    color: var(--color-primary-strong);
	    background: var(--color-primary-soft);
	  }
	  :root:not([data-theme="light"]) .showcase-badge {
	    color: var(--color-primary-strong);
	  }
	}
	"""
}

/// one declaration built through the audited raw door with an authored fallback.
// the failable door, kept so an authored value that fails validation falls back rather than trapping (C5 §3.2.3).
private func showcaseDecl(_ property: String, _ value: String) -> StyleDecl {
	StyleDecl.rawIfValid(.custom(property), value) ?? .custom(.custom(property), RawCSSValue.authored(value))
}

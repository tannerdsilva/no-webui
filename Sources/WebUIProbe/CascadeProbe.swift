import Foundation
import WebUI
import WebUIDesignSystem

// W5.3 host-cascade probe — renders two self-contained pages through the real
// `ViewNode` emission path and exits, so the node gate
// (designer/cascade-probe.mjs) can drive them in headless chromium:
//
//   WebUIProbe --cascade --generate <path>   the host page: framework sheet +
//                                            the host's `@layer host` rules
//   WebUIProbe --cascade --control <path>    the same markup, no host rules —
//                                            the framework baseline they override
//
// the page is typed: every button names the framework's own `SheetClass`
// tokens, and every host override is a `Style` value. the style's selector is
// its content token and its declarations are the value, so the class the
// element carries and the rule the host sheet ships cannot drift apart.
//
// the ids are typed too: each probe button is a ``CascadeRegion`` case with a
// ``CascadeHook`` beside it, so the served id is an opaque token and the gate
// selects `[data-testid="…"]`.

// MARK: - the page's identity vocabulary

/// the three probe buttons, one per specificity pair.
@IDScope
enum CascadeRegion {
	/// the plain `.button` override.
	case base
	/// the `.button--primary` override.
	case primary
	/// the `.button--icon.button--sm` override.
	case size
}

/// the readable names `designer/cascade-probe.mjs` addresses: the exact names
/// the page shipped before its ids were minted.
enum CascadeHook: String, TestHook {
	case base = "p-base"
	case primary = "p-primary"
	case size = "p-size"
}

// MARK: - the host style catalog

/// one style declaration, or nothing when the audited raw door declines it.
private func decls(_ entries: StyleDecl?...) -> [StyleDecl] {
	entries.compactMap { $0 }
}

/// the three overrides, each facing a real shipped rule:
///
///   `.button`                   -> host `.button` (padding)          — EQUAL specificity
///   `.button--primary`          -> host `.button--primary` (background) — EQUAL specificity
///   `.button--icon.button--sm`  -> host `.button--sm` (width)        — host LOWER specificity
///
/// none of them use `!important`; the host wins each by layer origin alone.
@StyleScope
enum CascadeProbeStyles {
	/// the padding override, facing the framework's equal-specificity `.button` rule.
	static let base = Style(decls(
		.raw(.padding, "43px 7px")
	))

	/// the background override, facing the framework's token-backed
	/// `.button--primary` rule at equal specificity.
	static let primary = Style(decls(
		.raw(.custom("background"), "rgb(240, 20, 20)")
	))

	/// the width override, facing the framework's two-class
	/// `.button--icon.button--sm` rule from the LOWER specificity of one class.
	static let size = Style(decls(
		.raw(.width, "9rem")
	))
}

// MARK: - the host artifact

/// the host's own stylesheet: the canonical order statement and one rule per
/// typed style, inside `@layer host`.
///
/// the selector is the style's content token and the declarations are the
/// style's, so this artifact and the class token on the element are two halves
/// of one value. a rule is `CSSRule` here because a `StyleSheet` is the file
/// artifact the host ships; the declarations still come from the typed style,
/// never from a hand-written string.
private let hostSheet = StyleSheet(name: "cascade-probe", layer: .host) {
	for style in CascadeProbeStyles.allStyles {
		CSSRule("." + style.token.cssClass, style.declarations)
	}
}

// MARK: - the page

/// one probe button: the framework's own class tokens, plus the host style's
/// token when the host page renders it.
private func probeButton(
	_ region: some DOMTarget,
	_ hook: some TestHook,
	_ label: String,
	classes: [SheetClass],
	style: Style?
) -> ViewNode {
	var attributes: [ElementAttribute] = [.id(region), .testHook(hook)]
	for token in classes {
		attributes.append(.sheetClass(token))
	}
	if let style {
		// the token half of the style. the rule half rides `hostSheet` above —
		// the gate reads the file artifact's `@layer host { … }` spelling, so
		// the page does not also harvest a second copy through `.styled`.
		attributes.append(.class(ClassName(style.token.cssClass)))
	}
	return Element(.button, attributes) { Text(label) }.viewNode
}

func page(styled: Bool) -> String {
	let body: ViewNode = Element(.main, [.style(.padding, "2rem")]) {
		probeButton(
			CascadeRegion.base,
			CascadeHook.base,
			"base",
			classes: [.button],
			style: styled ? CascadeProbeStyles.base : nil
		)
		probeButton(
			CascadeRegion.primary,
			CascadeHook.primary,
			"primary",
			classes: [.button, .buttonPrimary],
			style: styled ? CascadeProbeStyles.primary : nil
		)
		probeButton(
			CascadeRegion.size,
			CascadeHook.size,
			"size",
			classes: [.button, .buttonIcon, .buttonSm],
			style: styled ? CascadeProbeStyles.size : nil
		)
	}.viewNode
	return WebUIDocument(
		body: body,
		title: "cascade probe",
		includeRuntime: false,
		// inline the framework sheet: the page is self-contained, so the gate
		// server has a single html route and no csp-style link order surprises.
		styleSheets: styled ? [hostSheet] : [],
		stylesheetURL: nil
	).markup.html
}

func write(_ html: String, to path: String) throws {
	try html.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
}

// MARK: - the cascade mode

/// `--generate <path>` writes the host page (framework sheet + the host's
/// `@layer host` rules), `--control <path>` writes the same markup with no host
/// rules. it lives in a function because a target has exactly one main.swift
/// (the dispatcher).
func runCascadeProbe() {
	let args = CommandLine.arguments
	if let i = args.firstIndex(of: "--generate"), i + 1 < args.count {
		do {
			try write(page(styled: true), to: args[i + 1])
		} catch {
			print("error writing \(args[i + 1]): \(error)")
			exit(1)
		}
		print("host page written to \(args[i + 1])")
	} else if let i = args.firstIndex(of: "--control"), i + 1 < args.count {
		do {
			try write(page(styled: false), to: args[i + 1])
		} catch {
			print("error writing \(args[i + 1]): \(error)")
			exit(1)
		}
		print("control page written to \(args[i + 1])")
	} else {
		print("usage: WebUIProbe --cascade --generate <path> | --cascade --control <path>")
		exit(1)
	}
}

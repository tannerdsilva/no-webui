import Foundation
import WebUI
import WebUIDesignSystem
import WebUIChart

// MARK: - the page's identity vocabulary

/// every in-page section the sidebar deep-links to.
///
/// the slug is the url fragment (`#data-nav`) and the section element's `id`,
/// so the link a reader clicks and the section it scrolls to come from one
/// declaration. `@AnchorScope` maps a camelCase case to its kebab-case slug
/// unless a raw value spells it explicitly — the latter here, because these
/// fragments are a published url contract.
@AnchorScope
enum ShowcaseSection: String {
	case typography
	case layout
	case forms
	case buttons
	case media
	case lists
	case dataNav = "data-nav"
	case semantic
	case modifiers
	case designSystem = "design-system"
	case events
	case charts
	case theme
	case icons
	case shell
}

/// every region the showcase patches or anchors by identity.
///
/// the token is minted from the declaration; `idToken` renders the readable
/// spelling the live demos have always shipped, so a patch and the element it
/// replaces cannot name different regions.
@IDScope
enum ShowcaseRegion: String {
	/// the counter's value span.
	case counterValue = "counter-value"
	/// the echo demo's answer.
	case echoResult = "echo-result"
	/// the live preview's answer.
	case previewOutput = "preview-output"
	/// the content tab's panel body.
	case tabContent = "tab-content"
	/// the routed table.
	case interactiveTable = "demo-interactive"
	/// the column-visibility menu.
	case columnMenu = "column-menu"
	/// the routed pagination.
	case pagination = "demo-pagination"
	/// the routed file tree.
	case tree = "demo-tree"
	/// the live chat scroller.
	case liveChat = "live-chat"
	/// the demo modal.
	case modal = "demo-modal"
	/// the live-preview input (a gate-pinned anchor).
	case previewInput = "preview-input"
	/// the echo form (a gate-pinned anchor).
	case echoForm = "echo-form"
	/// the chat form (a gate-pinned anchor).
	case chatForm = "chat-form"
	/// the counter reset button (a gate-pinned anchor).
	case btnReset = "btn-reset"
	/// the custom-attribute demo's element.
	case customElement = "custom-element"
	/// the interactive card demo.
	case cardInteractive = "card-interactive"

	case alertDemoInfo = "alert-demo-info"
	case alertDemoWarning = "alert-demo-warning"
	case attDemo = "att-demo"
	case bannerDemo = "banner-demo"
	case btnDecrement = "btn-decrement"
	case btnIncrement = "btn-increment"
	case btnNormal = "btn-normal"
	case chatSend = "chat-send"
	case demoAttrs = "demo-attrs"
	case demoInputDisabled = "demo-input-disabled"
	case demoInputEmail = "demo-input-email"
	case demoInputError = "demo-input-error"
	case demoInputHelp = "demo-input-help"
	case demoInputLabeled = "demo-input-labeled"
	case demoInputNormal = "demo-input-normal"
	case demoInputSuccess = "demo-input-success"
	case demoInputWarning = "demo-input-warning"
	case demoTabs = "demo-tabs"
	case echoSubmit = "echo-submit"
	case fieldDomain = "field-domain"
	case fieldKey = "field-key"
	case fieldName = "field-name"
	case filterChips = "filter-chips"
	case formSubmit = "form-submit"
	case modalClose = "modal-close"
	case navSearch = "nav-search"
	case showcaseComposer = "showcase-composer"
	case showcaseList = "showcase-list"
	case showcasePanelSearch = "showcase-panel-search"
	case showcaseRail = "showcase-rail"
	case showcaseSearch = "showcase-search"
	case showcaseSegmented = "showcase-segmented"
	case showcaseSidebar = "showcase-sidebar"
	case tabDetails = "tab-details"
	case tabOverview = "tab-overview"
	case tabSettings = "tab-settings"
	case toTop = "to-top"
	case toastDemo = "toast-demo"

	var idToken: String { rawValue }
}

/// the shell demo's sidebar vocabulary.
package enum SidebarDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case chat
	case bots
	case settings

	package var description: String { rawValue }
}

/// the shell demo's segmented-control vocabulary.
package enum SegmentedDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case sessions
	case cli

	package var description: String { rawValue }
}

/// the shell demo's list vocabulary.
package enum ListDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case one
	case two

	package var description: String { rawValue }
}


/// the component-catalog tree's node vocabulary.
enum DemoTreeNode: String, Hashable, Sendable, CustomStringConvertible {
	case a
	case s
	case f
	case src
	case views
	case homeView = "HomeView"
	case settingsView = "SettingsView"

	var description: String { rawValue }
}

/// the static preview form's csrf scope.
enum ShowcaseForm: String, CSRFScope {
	case demo = "demo-form"
}

/// the static preview's csrf token: deterministic by construction (a stable
/// digest of the scope and secret — no clock, no entropy), so the generated
/// `designer/previews/showcase.html` is byte-stable across renders. the demo
/// form posts nowhere a verifier reads; a live host mints its own token with
/// ``CSRFProtection/token(for:secret:maxAge:now:)``.
func staticPreviewToken(for scope: some CSRFScope) -> String {
	let digest = SHA256Digest.hex(SHA256Digest.hash(Array("\(scope.scopeName):showcase-secret".utf8)))
	return Base64.encode(Array("\(scope.scopeName):0:preview:\(digest)".utf8))
}

extension ShowcasePage {
	// MARK: - Top Bar
	func topBar() -> some View {
		Header(class: ClassName(SheetClass.showcaseHeader.css)) {
			HStack(alignment: .center, spacing: 4) {
				Heading("WebUI Showcase", level: .h1).sheetClass(SheetClass.showcaseTitle)
				Span(class: ClassName(SheetClass.showcaseBadge.css)) { Text("v1.0") }
				WebUIThemeToggle()
				Spacer()
				Span(class: ClassName(SheetClass.showcaseStatus.css)) { WebUIEngineStatus() }
			}.padding(.horizontal, 6).padding(.vertical, 3)
		}
	}

	// MARK: - Sidebar
	func sidebar() -> some View {
		Navigation(class: ClassName(SheetClass.showcaseSidebar.css)) {
			VStack(spacing: 1) {
				sidebarLink("Typography", .typography)
				sidebarLink("Layout", .layout)
				sidebarLink("Forms & Input", .forms)
				sidebarLink("Buttons", .buttons)
				sidebarLink("Media", .media)
				sidebarLink("Lists & Tables", .lists)
				sidebarLink("Data & Navigation", .dataNav)
				sidebarLink("Semantic HTML", .semantic)
				sidebarLink("Modifiers", .modifiers)
				sidebarLink("Design System", .designSystem)
				sidebarLink("Event Handling", .events)
				sidebarLink("Charts", .charts)
				sidebarLink("CSS Theme", .theme)
				sidebarLink("Icons", .icons)
			}.padding(4)
		}
	}

	func sidebarLink(_ label: String, _ section: ShowcaseSection) -> some View {
		Link(label, href: "#" + section.fragmentSlug).sheetClass(SheetClass.showcaseSidebarLink).dynamicStyle(.display, "block").padding(.horizontal, 3).padding(.vertical, 2)
	}

}

// MARK: - Helpers

extension ShowcasePage {
	/// one validation-state field: `LabeledContent`'s label row and helper text
	/// around the stateless `TextField`, whose class list carries the state the
	/// sheet tints. the two core doors together are the bytes the deprecated
	/// field component emitted.
	func field(
		_ label: String,
		_ state: ValidationState,
		_ region: ShowcaseRegion,
		placeholder: String? = nil,
		type: InputType = .text,
		disabled: Bool = false,
		help: String? = nil
	) -> some View {
		let stateClass: String
		switch state {
		case .none: stateClass = ""
		case .success: stateClass = " " + SheetClass.inputSuccess.css
		case .warning: stateClass = " " + SheetClass.inputWarning.css
		case .error: stateClass = " " + SheetClass.inputError.css
		}
		return LabeledContent(
			label: label,
			controlID: region.idToken,
			helper: help,
			helperIsError: state == .error
		) {
			TextField(
				placeholder ?? label,
				id: region,
				type: type,
				disabled: disabled,
				class: ClassName(SheetClass.input.css + stateClass)
			)
		}
	}

	/// one alert block: the sheet's `alert` panel, its tone class, the tone's
	/// semantic glyph and the body columns.
	///
	/// a `region` makes the block dismissible: the close button patches that
	/// region away, which is the routed shape the deprecated component's
	/// `onDismiss` produced — the handler still receives a `me` ref, and the
	/// element it names is the region the page declared rather than a minted
	/// one, so a re-render cannot renumber it.
	func alertCard(
		tone: Tone,
		title: String? = nil,
		message: String,
		region: ShowcaseRegion? = nil
	) -> some View {
		let toneClass: String
		switch tone {
		case .info: toneClass = SheetClass.alertInfo.css
		case .success: toneClass = SheetClass.alertSuccess.css
		case .warning: toneClass = SheetClass.alertWarning.css
		case .danger: toneClass = SheetClass.alertDanger.css
		case .neutral: toneClass = SheetClass.alertNeutral.css
		case .primary, .secondary: toneClass = "alert--\(tone.rawValue)"
		}
		let glyph: IconName
		switch tone {
		case .info, .neutral, .primary, .secondary: glyph = .info
		case .success: glyph = .checkCircle
		case .warning: glyph = .alertTriangle
		case .danger: glyph = .xCircle
		}

		var attributes: [ElementAttribute] = [
			.class(ClassName(SheetClass.alert.css + " " + toneClass)),
			.role(.alert),
		]
		if let region { attributes.append(.id(region)) }
		if region != nil { attributes.append(.behavior(name: "data-dismissible", value: "")) }

		return Element(.div, attributes) {
			Element(.div, [.class(ClassName(SheetClass.alertIcon.css + " fill-slot"))]) { WebUIIcon(glyph, size: .slot) }
			Element(.div, [.sheetClass(SheetClass.alertBody)]) {
				if let title {
					Element(.div, [.sheetClass(SheetClass.alertTitle)]) { Text(title) }
				}
				Element(.div, [.sheetClass(SheetClass.alertMessage)]) { Text(message) }
			}
			if let region {
				Button("×", type: .button)
					.sheetClass(SheetClassText("alert__close"))
					// the close button sits inside the `if let` branch's id scope, so an unnamed binding would mint the same scoped id in every alert card; name it from the region's own token instead.
					.on(.click, token: region.token) { _ in
						.fragments([FragmentUpdate(FragmentPatch.replace(region) { EmptyView() })])
					}
			}
		}
	}

	func heatmapCells() -> [ChartMark] {
		let intensities: [[Double]] = [
			[0.1, 0.5, 0.9, 0.3, 0.7],
			[0.2, 0.8, 0.4, 0.6, 0.1],
			[0.9, 0.3, 0.7, 0.2, 0.5],
			[0.4, 0.6, 0.1, 0.8, 0.3],
			[0.7, 0.2, 0.5, 0.9, 0.6],
		]
		var marks: [ChartMark] = []
		for (h, row) in intensities.enumerated() {
			for (d, v) in row.enumerated() {
				marks.append(.rect(
					xStart: .value("Hour", Double(h)),
					xEnd: .value("Hour", Double(h + 1)),
					yStart: .value("Day", Double(d)),
					yEnd: .value("Day", Double(d + 1)),
					intensity: v
				))
			}
		}
		return marks
	}

	/// a page section: the section's node, keyed by its anchor id.
	///
	/// the builder already hands every block a `ViewNode`, so this helper takes
	/// one and adds nothing — no erasure boundary, no per-section frame. the
	/// markup is identical: a node renders its children in order.
	func section(_ section: ShowcaseSection, @ViewBuilder content: () -> ViewNode) -> ViewNode {
		Section(class: ClassName(SheetClass.showcaseSection.css)) {
			content()
		}.id(section.fragmentSlug).viewNode
	}

	func demoCard<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
		WebUICard(elevation: .outlined) {
			VStack(spacing: 3) {
				Heading(title, level: .h3).sheetClass(SheetClass.demoCardTitle)
				Div(class: ClassName(SheetClass.demoCardBody.css)) {
					content()
				}
			}.padding(4)
		}
	}

	@Sendable func div(_ text: String, _ className: ClassName) -> some View {
		Div(class: className) { Text(text) }
	}

	func colorSwatch(_ name: String, _ token: String, _ value: String) -> some View {
		// single class string: a chained .class() on a tag that already
		// carries a class attribute is skipped by attribute injection.
		HStack(alignment: .center, spacing: 3) {
			Div(class: ClassName("swatch swatch-\(name.lowercased())")) { Text("") }.width(.px(40)).height(.px(40))
			VStack(spacing: .px(2)) {
				Text(name).font(.subheadline).fontWeight(.semibold)
				Text(token).font(.caption)
				Text(value).font(.caption)
			}
		}
	}

	func tokenRow(_ name: String, _ token: String, _ value: String? = nil) -> some View {
		HStack(spacing: 3) {
			Text(name).font(.subheadline).fontWeight(.semibold).width(.px(120))
			Text(token).font(.caption).width(.px(200))
			if let value {
				Text(value).font(.caption)
			}
		}
	}

	func spacingSample(_ token: String, _ value: String) -> some View {
		VStack(spacing: 1) {
			Div(class: ClassName(SheetClass.spacingSample.css)) { Text("") }.width(.custom(value)).height(.px(24)).background(.primary)
			Text(token).styled(ShowcasePageStyles.tokenCaption)
			Text(value).styled(ShowcasePageStyles.tokenCaption)
		}
	}

	func radiusSample(_ token: String, _ value: String) -> some View {
		VStack(spacing: 1) {
			Div(class: ClassName(SheetClass.radiusSample.css)) { Text("") }
				.width(.px(40)).height(.px(40))
				.styled(ShowcasePageStyles.radiusSampleSurface)
				// the sample must actually wear the token it names — otherwise
				// five identical squares document nothing
				.dynamicStyle(.custom("border-radius"), "var(\(token))")
			Text(token).styled(ShowcasePageStyles.tokenCaption)
			Text(value).styled(ShowcasePageStyles.tokenCaption)
		}
	}

	func shadowSample(_ token: String, _ label: String) -> some View {
		Div(class: ClassName(SheetClass.shadowSample.css)) {
			VStack(spacing: 1) {
				Text(label).font(.subheadline).fontWeight(.semibold)
				Text(token).font(.caption)
			}.padding(4)
		}.styled(ShowcasePageStyles.shadowSampleSurface)
			.attribute("style", "box-shadow: var(\(token));")
	}

	func placeholderSVG() -> String {
		let svg = """
		<svg xmlns="http://www.w3.org/2000/svg" width="240" height="150" viewBox="0 0 240 150" role="img" aria-label="Sample image">
		  <defs>
		    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
		      <stop offset="0" stop-color="#eef2ff"/>
		      <stop offset="1" stop-color="#e0e7ff"/>
		    </linearGradient>
		  </defs>
		  <rect width="240" height="150" rx="10" fill="url(#bg)"/>
		  <circle cx="58" cy="52" r="16" fill="#6366f1"/>
		  <path d="M24 118 L78 74 L112 104 L150 66 L216 118 Z" fill="#6366f1" opacity="0.85"/>
		  <text x="120" y="138" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="12" fill="#3730a3">240  150 — inline svg</text>
		</svg>
		"""
		return svg
	}
}

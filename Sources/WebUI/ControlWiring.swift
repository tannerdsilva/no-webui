import Logging

// the host half of the render-environment seam (`WebUIWire.RenderEnvironment`).
//
// the markup leaf renders a page and does not know what a render pass is; the
// pass, the router and the warn-once latch all live here. this file installs the
// two closures the leaf asks for:
//
// - control wiring — the rules `Element` used to own: an explicit id ships its
//   routing pair on every render (a fragment re-render must keep routing to the
//   handler the page was built with), an unnamed binding mints through the pass
//   and registers its handler, and outside a pass it contributes nothing with
//   one warning naming the element.
// - the form-post warning — a `<form method="post">` rendered outside a pass has
//   nothing to intercept its submit.
//
// installing is idempotent by construction: the value is rebuilt and stored on
// every call, and the closures capture nothing.

/// the one logger for a binding that cannot route.
private let controlLogger = Logger(label: "webui.control")

/// the host implementation, installed at the first render door.
private let hostEnvironment = RenderEnvironment(
	controlAttributes: { controls, element in controlRouting(controls, on: element) },
	scopedControlAttributes: { controls, element, scope, ordinal in
		controlRouting(controls, on: element, scope: scope, ordinal: ordinal)
	},
	formWithoutRenderPass: {
		// inside a pass the form's submit IS intercepted (by its own binding or
		// by the server's form handling), so the warning is only about the
		// outside case.
		guard RenderContext.current == nil else { return }
		RenderDiagnostics.warnOnce(
			"form.post-without-render-context",
			"""
			a <form method="post"> rendered with no RenderContext: nothing \
			intercepts its submit, so the browser POSTs and WebUIServer \
			answers 405. use method: .get, or serve the page through \
			WebUIServer with an .onSubmit handler (POST support: W3) — see \
			Documentation/API.md#forms
			"""
		)
	},
	duplicateControlID: { id in
		// the walk emitted one component id more than once in a pass: the
		// client routes a tag's one pair, so only the last occurrence answers.
		RenderDiagnostics.warnOnce(
			"duplicate-component-id-\(id)",
			"component id '\(id)' was emitted more than once in one render pass; a tag routes one component, so only the last occurrence answers. give each control a distinct id or let the pass mint one."
		)
	},
	lostStyledClassInRawRender: { site in
		// a raw-render site's bytes named a design-system class the walk had no
		// manifest to harvest: the class ships without its rule.
		RenderDiagnostics.warnOnce(
			"raw-render-styled-class",
			"\(site) rendered a design-system class the walk could not harvest, so the rule is missing from the served sheet. mark the view's rawRender site or render it through the arena."
		)
	}
)

/// install the host implementation of the render environment.
///
/// called from `EventRouter.init` — the first door every rendering process
/// passes through, since a `RenderContext` cannot exist without a router — and
/// again from `RenderContext.init` so a context built any other way still
/// installs it. idempotent, so the second call costs one read: an environment
/// already in force is left untouched, which keeps a test's counting hook from
/// being replaced by a sibling test constructing a router in parallel.
func installRenderEnvironment() {
	if RenderEnvironment.current == nil {
		RenderEnvironment.install(hostEnvironment)
	}
}

/// resolve `controls` against the render pass in force.
///
/// an explicit id is a property of the control: its pair ships on every render,
/// inside a pass or not, because the page-build registration persists in the
/// router — the same contract `controlAttributes(id:event:outcome:)` keeps, and
/// what lets a fragment re-rendered from inside a handler keep routing to the
/// handler it was built with.
///
/// an unnamed binding has no id of its own. inside a pass it mints one through
/// the router; outside one there is nothing to name it and nothing to register
/// it, so it contributes no attributes and logs one warning naming the element —
/// never a crash, and never an id the router does not know.
///
/// `element` is the tag the warning names; the raw-render arm passes the shape
/// it wraps, since it has no tag of its own.
///
/// `scope` is the identity scope the walk is rendering under and `ordinal` is
/// the number of unnamed bindings that scope has minted so far. outside a scope
/// the pass counter mints `c0`, `c1`, … exactly as it always has; inside one the
/// id is `scope.child(ordinal)` — the element's position in the structural
/// identity, so two renders of the same subtree address the same components and
/// two instances of one component cannot collide.
package func controlRouting(
	_ controls: [ControlBinding],
	on element: String,
	scope: IDToken = .root,
	ordinal: UInt64 = 0
) -> [ElementAttribute] {
	guard !controls.isEmpty else { return [] }
	// a tag can carry one routing pair, so a second binding on it registers a
	// handler the client can never reach. name the element once rather than
	// letting a modifier plus a control's own closure fail silently.
	if controls.count > 1 {
		RenderDiagnostics.warnOnce(
			"multiple-controls-on-\(element)",
			"\(element) carries \(controls.count) control bindings; a tag has one data-component-id/data-event pair, so only the first routes. attach the second to a nested element."
		)
	}
	var pass = RenderContext.current
	var wired: [ElementAttribute] = []
	wired.reserveCapacity(controls.count * 2)
	var structuralOrdinal = ordinal
	for binding in controls {
		let id: ComponentID
		if let explicit = binding.id {
			id = explicit
			// an explicit id's pair ships outside a pass, but nothing registered
			// a handler for it: name the id once rather than dropping the click.
			if pass == nil {
				warnUnregisteredControl(explicit, element: element)
			}
		} else if scope != .root, pass != nil {
			// inside a scope the element's own position names it: no counter, so
			// a re-render of the same subtree mints the same id and a second
			// instance mints a different one.
			id = ComponentID(scope.child(structuralOrdinal))
			structuralOrdinal += 1
		} else if var minting = pass {
			id = minting.nextComponentID()
			pass = minting
		} else {
			controlLogger.warning(
				"\(element) carries a ControlBinding with no id outside a RenderContext, so it cannot route. give the binding an id, or render inside RenderContext.$current.withValue(...)."
			)
			continue
		}
		if var registering = pass {
			registering.register(outcome: binding.handler, for: id)
			pass = registering
		}
		wired.append(contentsOf: routingAttributes(id: id, events: binding.events))
	}
	return wired
}

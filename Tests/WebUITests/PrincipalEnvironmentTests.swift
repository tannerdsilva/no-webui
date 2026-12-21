import Testing
import WebUI

// MARK: - principal in the render pass and the environment
//
// B-D3 item 2's view-facing half: `PagePrincipal` is the auth-free shape a host
// maps its own identity onto, `RenderContext.principal` carries it for a pass,
// `EnvironmentValues.principal` exposes it to `@Environment(\.principal)`, and
// `RenderContext.resuming` reads the same principal back for a fragment render.

/// a view that reads the principal off the environment, the way a page body does.
private struct PrincipalProbe: View {
	@Environment(\.principal) var principal

	var body: some View {
		VStack {
			Text("id=\(principal.identityID ?? "guest")")
			Text("roles=\(principal.roles.sorted().joined(separator: ","))")
		}
	}
}

/// one render of `view` into bytes.
private func markup<V: View>(_ view: V) -> String {
	var buffer = HTMLBuffer()
	view.viewNode.render(into: &buffer)
	return buffer.finish()
}

@Suite("page principal")
struct PrincipalEnvironmentTests {

	@Test("PagePrincipal.anonymous carries no identity and no roles")
	func anonymousIsEmpty() {
		let anonymous = PagePrincipal.anonymous
		#expect(anonymous.identityID == nil)
		#expect(anonymous.roles.isEmpty)
		#expect(anonymous == PagePrincipal())
	}

	@Test("PagePrincipal stores its identity id and roles")
	func storesFields() {
		let principal = PagePrincipal(identityID: "alice", roles: ["admin", "editor"])
		#expect(principal.identityID == "alice")
		#expect(principal.roles == ["admin", "editor"])
		#expect(principal != .anonymous)
	}

	@Test("EnvironmentValues.current is anonymous outside a render pass")
	func environmentDefaultsAnonymous() {
		let environment = EnvironmentValues.current
		#expect(environment.principal == .anonymous)
		#expect(environment.hasRenderPass == false)
		#expect(environment.locale == "en")
	}

	@Test("RenderContext.principal defaults to anonymous and surfaces through EnvironmentValues")
	func contextPrincipalSurfacesInEnvironment() {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("principal-default"))
		#expect(context.principal == .anonymous)

		var pass = context
		pass.principal = PagePrincipal(identityID: "bob", roles: ["admin"])
		let environment = RenderContext.$current.withValue(pass) { EnvironmentValues.current }
		#expect(environment.principal.identityID == "bob")
		#expect(environment.principal.roles == ["admin"])
		#expect(environment.hasRenderPass)
	}

	@Test("@Environment(\\.principal) reads the pass's principal inside a body")
	func environmentWrapperReadsPrincipal() {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("principal-env"))
		// outside a pass: the anonymous defaults, the same bytes a hard-coded
		// view would render.
		let guest = markup(PrincipalProbe())
		#expect(guest.contains("id=guest"))
		#expect(guest.contains("roles="))
		#expect(!guest.contains("id=alice"))

		var pass = context
		pass.principal = PagePrincipal(identityID: "alice", roles: ["admin", "editor"])
		let rendered = RenderContext.$current.withValue(pass) { markup(PrincipalProbe()) }
		#expect(rendered.contains("id=alice"))
		#expect(rendered.contains("roles=admin,editor"))
		#expect(rendered != guest)
	}

	@Test("RenderContext.resuming carries the principal the session's render adopted")
	func resumingCarriesPrincipal() {
		let router = EventRouter()
		let session = RenderSessionID("principal-resume")
		var context = RenderContext(router: router, session: session)
		context.principal = PagePrincipal(identityID: "carol", roles: ["viewer"])
		context.adopt(principal: context.principal)

		let resumed = RenderContext.resuming(router, session: session)
		#expect(resumed.principal.identityID == "carol")
		#expect(resumed.principal.roles == ["viewer"])
		#expect(resumed.session == session)

		// an unbound session resumes anonymous.
		let other = RenderContext.resuming(router, session: RenderSessionID("principal-never-rendered"))
		#expect(other.principal == .anonymous)
	}

	@Test("ending a session drops its adopted principal")
	func endDropsPrincipal() {
		let router = EventRouter()
		let session = RenderSessionID("principal-end")
		var context = RenderContext(router: router, session: session)
		context.principal = PagePrincipal(identityID: "dave")
		context.adopt(principal: context.principal)
		_ = router.end(session)
		#expect(RenderContext.resuming(router, session: session).principal == .anonymous)
	}
}

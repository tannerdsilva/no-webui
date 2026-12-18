import Logging
import Synchronization

// MARK: - error boundary

/// a container that renders `content` and answers a failing descendant
/// handler with `fallback` rendered in the content's place (W4.2).
///
/// the mechanism is render-time: while `content` renders, every component id
/// the subtree registers is recorded, and the boundary then registers the
/// fallback for exactly those ids. when one of their handlers later throws,
/// the router's ``HandlerOutcome/fail(code:message:fallback:)`` path (W0.3)
/// patches the boundary's wrapper element — a `div` carrying a stable id
/// minted per render — with the rendered fallback. a failing handler outside
/// any boundary keeps the pre-W4.2 behaviour: the error frame fires and the
/// page keeps whatever it had.
///
/// a nested boundary claims its own subtree: ids are recorded against the
/// innermost active boundary only, so a failure inside an inner boundary
/// patches the inner fallback and the outer one answers nothing it does not
/// surround. stable-id controls (`controlAttributes`, tables, charts) are
/// covered like any other control — their registration is recorded too.
///
/// what this boundary is NOT is a trap boundary. a swift trap
/// (`precondition`, a force unwrap, an out-of-bounds index) cannot be caught
/// in-process — no view or server layer here pretends otherwise, and the
/// limit is recorded in `STABILITY.md`.
public struct ErrorBoundary: View {
	/// the fallback a failure renders. `ViewNode` is a `View`, so the
	/// `Recoverable` conformance below keeps its associated type.
	public typealias Fallback = ViewNode

	public let content: ViewNode
	public let fallback: Fallback

	// a flat block: the boundary's content and fallback are nodes, so a
	// boundary never adds a generic type per nesting level. the same
	// `@ViewBuilder` every other block in the package takes.
	public init(@ViewBuilder content: () -> ViewNode, @ViewBuilder fallback: () -> ViewNode) {
		self.content = content()
		self.fallback = fallback()
	}

	/// render the wrapper element and the content inside it.
	///
	/// a primitive and not an `ArenaBackedView`: the ids this boundary answers
	/// are recorded when the content's controls WIRE — which happens while the
	/// arena walks, not while the node is built — so the walk itself has to run
	/// inside the boundary's scoped context. a `viewNode` getter returns before
	/// the walk, so building one could only record the ids of a render that had
	/// not happened yet.
	public func render(into buffer: inout HTMLBuffer) {
		guard var context = RenderContext.current else {
			BoundaryLog.log.warning("ErrorBoundary used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The fallback will not fire.")
			content.render(into: &buffer)
			return
		}
		// the wrapper a failure replaces, by element id. minted through the
		// element counter so a re-render of the same page mints the same id
		// and the engine's replace-by-id always finds it.
		let elementID = context.nextElementID().value
		let record = ErrorBoundaryRecord(elementID: elementID)
		var scoped = context
		scoped.boundary = record
		RenderContext.$current.withValue(scoped) {
			// the wrapper a failure replaces, as one arena element: the id is the
			// only attribute, and the content's own bytes render inside it — the
			// same two-tag pair the hand-written string wrote.
			Element(.div, [.id(elementID)]) { content }.render(into: &buffer)
		}
		// the fallback renders outside the boundary scope, so ids its own
		// controls mint are not recorded against this boundary.
		let fallbackHTML = fallback.markup.html
		let updates = [FragmentUpdate(id: elementID, html: fallbackHTML)]
		let registration: FragmentHandler = { _ in updates }
		for componentID in record.componentIDs() {
			context.register(fallback: registration, for: componentID)
		}
	}
}

/// the capability's first real conformer: a boundary can supply a fallback
/// for the subtree it guards.
extension ErrorBoundary: Recoverable {}

// MARK: - the modifier

public extension View {
	/// guard this view's interactive subtree with an error boundary: a failing
	/// handler inside renders `fallback` in this view's place.
	func errorBoundary<V: View>(_ fallback: () -> V) -> some View {
		ErrorBoundary(content: { self }, fallback: { fallback() })
	}
}

// MARK: - the logger

/// the boundary's logger, parked on a non-generic type: a generic
/// `ErrorBoundary` cannot hold a `static let` of its own.
private enum BoundaryLog {
	static let log = Logger(label: "webui.boundary")
}

// MARK: - render-time record

/// the accumulation a boundary makes while its content renders: every
/// component id its subtree registered, and the wrapper element a failure
/// replaces. single render pass, but `Mutex`-backed like the rest of the
/// router state so the type is provably `Sendable` without `@unchecked`.
final class ErrorBoundaryRecord: Sendable {
	let elementID: String
	private let state = Mutex<[ComponentID]>([])

	init(elementID: String) {
		self.elementID = elementID
	}

	func record(_ componentID: ComponentID) {
		state.withLock { $0.append(componentID) }
	}

	func componentIDs() -> [ComponentID] {
		state.withLock { $0 }
	}
}

import Synchronization
import Testing
@testable import WebUI
@testable import WebUIDesignSystem

// MARK: - WebUIJsonTree per-node toggle (C8 §3.4)

@Suite("WebUIJsonTree per-node toggle")
struct JsonTreeToggleTests {

    /// two duplicate root keys, each with same-key children, and one open root:
    /// every non-leaf node exercises a derived path and a distinct toggle id.
    private static let nestedNodes: [WebUIJsonTree.Node] = [
        .init("dup", value: "", children: [
            .init("x", value: "", children: [.init("leaf", value: "1")]),
            .init("x", value: "", children: [.init("leaf", value: "2")]),
        ]),
        .init("dup", value: "", open: true, children: [
            .init("y", value: "3"),
        ]),
    ]

    private final class Box: Sendable {
        private struct State: Sendable {
            var calls: [(ref: ElementRef, identity: String)] = []
        }

        private let state = Mutex(State())

        var calls: [(ref: ElementRef, identity: String)] { state.withLock { $0.calls } }

        func record(_ ref: ElementRef, _ identity: String) {
            state.withLock { $0.calls.append((ref, identity)) }
        }
    }

    // MARK: unwired

    @Test("unwired tree keeps its base bytes: no ids, no routing pair, bare toggle span")
    func unwiredBytes() {
        let leaf = WebUIJsonTree(nodes: [.init("a", value: "1")]).markup.html
        #expect(leaf == "<div class=\"json-tree\"><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">a</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__str\">1</span></div></div></div>")

        let nested = WebUIJsonTree(nodes: [.init("user", value: "", open: true, children: [.init("name", value: "a")])]).markup.html
        #expect(nested == "<div class=\"json-tree\"><div class=\"json-tree__node json-tree__node--open\"><div class=\"json-tree__row\"><span class=\"json-tree__toggle\"></span><span class=\"json-tree__key\">user</span><span class=\"json-tree__punct\">: </span></div><div class=\"json-tree__children\"><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">name</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__str\">a</span></div></div></div></div></div>")
    }

    @Test("id without a handler warns and renders statically, byte-identical to unwired")
    func idWithoutHandlerStatic() {
        let unwired = WebUIJsonTree(nodes: Self.nestedNodes).markup.html
        let withID = WebUIJsonTree(nodes: Self.nestedNodes, id: "jt").markup.html
        #expect(withID == unwired)
        #expect(!withID.contains("data-component-id"), "static: \(withID)")
        #expect(!withID.contains("id=\""), "static: \(withID)")
    }

    // MARK: wired

    @Test("wired tree emits the routing pair and one toggle per non-leaf node with derived identities")
    func wiredAttributes() {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUIJsonTree(nodes: Self.nestedNodes, id: "jt")
                .onToggle { _, _ in .fragments([]) }
                .markup.html
        }

        #expect(html.contains("<div class=\"json-tree\" id=\"jt\" data-component-id=\"\(ComponentID(seed: "jt").value)\" data-event=\"click\">"), "emitted: \(html)")
        // every non-leaf node carries its toggle, with distinct derived paths for duplicate keys
        #expect(html.contains("<span class=\"json-tree__toggle\" id=\"jt-toggle-dup[0]\" role=\"button\" tabindex=\"0\" aria-expanded=\"false\" aria-label=\"dup\"></span>"), "emitted: \(html)")
        #expect(html.contains("<span class=\"json-tree__toggle\" id=\"jt-toggle-dup[0].x[0]\" role=\"button\" tabindex=\"0\" aria-expanded=\"false\" aria-label=\"x\"></span>"), "emitted: \(html)")
        #expect(html.contains("<span class=\"json-tree__toggle\" id=\"jt-toggle-dup[0].x[1]\" role=\"button\" tabindex=\"0\" aria-expanded=\"false\" aria-label=\"x\"></span>"), "emitted: \(html)")
        #expect(html.contains("<span class=\"json-tree__toggle\" id=\"jt-toggle-dup[1]\" role=\"button\" tabindex=\"0\" aria-expanded=\"true\" aria-label=\"dup\"></span>"), "emitted: \(html)")
        // leaf nodes keep the bare row: no toggle span and no id
        #expect(!html.contains("jt-toggle-dup[0].x[0].leaf[0]"), "emitted: \(html)")
        #expect(html.components(separatedBy: "json-tree__toggle").count - 1 == 4, "one toggle per non-leaf node: \(html)")
    }

    @Test("toggle aria-label and id escape the key")
    func toggleLabelEscapes() {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUIJsonTree(nodes: [.init("a&b<c>", value: "", children: [.init("child", value: "1")])], id: "jt")
                .onToggle { _, _ in .fragments([]) }
                .markup.html
        }
        #expect(html.contains("aria-label=\"a&amp;b&lt;c&gt;\""), "emitted: \(html)")
        #expect(html.contains("id=\"jt-toggle-a&amp;b&lt;c&gt;[0]\""), "emitted: \(html)")
    }

    @Test("a toggle click dispatches the derived identity to the handler with ElementRef.stable(id)")
    func toggleRouting() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        _ = RenderContext.$current.withValue(context) {
            WebUIJsonTree(nodes: Self.nestedNodes, id: "jt")
                .onToggle { ref, identity in
                    box.record(ref, identity)
                    return .fragments([FragmentUpdate(id: "probe", html: "hit")])
                }
                .markup.html
        }

        let root = ComponentID(seed: "jt")
        let updates = await router.handle(EventData(
            component: root,
            event: "click",
            data: ["targetId": "jt-toggle-dup[0].x[1]"]
        ))
        #expect(updates.count == 1)
        #expect(box.calls.count == 1)
        #expect(box.calls.first?.identity == "dup[0].x[1]")
        #expect(box.calls.first?.ref == ElementRef.stable("jt"))
    }

    @Test("a click on a non-toggle target yields no fragments and does not call the handler")
    func nonToggleClick() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        _ = RenderContext.$current.withValue(context) {
            WebUIJsonTree(nodes: Self.nestedNodes, id: "jt")
                .onToggle { ref, identity in
                    box.record(ref, identity)
                    return .fragments([FragmentUpdate(id: "probe", html: "hit")])
                }
                .markup.html
        }

        let root = ComponentID(seed: "jt")
        let other = await router.handle(EventData(component: root, event: "click", data: ["targetId": "jt-other"]))
        let empty = await router.handle(EventData(component: root, event: "click", data: [:]))
        #expect(other.isEmpty)
        #expect(empty.isEmpty)
        #expect(box.calls.isEmpty)
    }
}

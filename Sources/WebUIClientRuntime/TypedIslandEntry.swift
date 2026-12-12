#if os(WASI)
import WebUIWire

// MARK: - the typed entry installer
//
// a typed product's `main` is one call: install the renderer, and the shared
// harness decodes every mount envelope into the typed payload before handing
// it over. decode failure returns an empty frame, which the engine reads as
// "keep the server-rendered fallback" — the same degrade a missing artifact
// gets, with no new mechanism on the js side.
//
// every door has a handle-taking sibling: the region's root identity is the
// island's `IslandHandle` folded with the engine's region key, so a renderer
// that writes its own markup seeds the ids of the tree it emits instead of
// inventing a constant. the plain doors stay (a renderer that names no ids
// needs no identity), decoding the mount exactly as their siblings do.

/// installs a typed region renderer as the artifact's `webui_render_region`.
public enum TypedIslandEntry {
	/// static region: the mount args' frame is the whole input.
	public static func install<T: IslandPayloadDecodable>(_ input: T.Type, render: @escaping (T) -> String) {
		IslandEntry.render = { argsJSON in
			guard let mount: (payload: T, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			return render(mount.payload)
		}
	}

	/// static region, seeded with the island's identity: the render's
	/// `ComponentID` is `handle` folded with the region key the engine minted
	/// (`IslandHandle.componentID(region:)`), so two mounts of one island are
	/// two identities and a re-mount of one region is the same one.
	public static func install<T: IslandPayloadDecodable>(
		_ input: T.Type,
		handle: IslandHandle,
		render: @escaping (T, ComponentID) -> String
	) {
		IslandEntry.render = { argsJSON in
			guard let mount: (payload: T, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			return render(mount.payload, handle.componentID(region: islandRegion(argsJSON)))
		}
	}

	/// resizable region: the mount args carry the engine-measured width beside
	/// the frame, and it rides into the renderer exactly as the server's
	/// `width: nil` fallback expects.
	public static func installResizable<T: IslandPayloadDecodable>(_ input: T.Type, render: @escaping (T, Int?) -> String) {
		IslandEntry.render = { argsJSON in
			guard let mount: (payload: T, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			return render(mount.payload, mount.width)
		}
	}

	/// resizable region, seeded with the island's identity: the measured width
	/// and the region's root `ComponentID`, as ``install(_:handle:render:)``
	/// seeds it.
	public static func installResizable<T: IslandPayloadDecodable>(
		_ input: T.Type,
		handle: IslandHandle,
		render: @escaping (T, Int?, ComponentID) -> String
	) {
		IslandEntry.render = { argsJSON in
			guard let mount: (payload: T, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			return render(mount.payload, mount.width, handle.componentID(region: islandRegion(argsJSON)))
		}
	}
}
#endif

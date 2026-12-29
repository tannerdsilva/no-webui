import Synchronization

// MARK: - style class emission

extension StyleToken {
	/// append this token's ten class-name bytes (`w-` plus eight base36 digits)
	/// to `buffer`, building no `String`.
	///
	/// this is the emit door a style class takes onto an element: ``cssClass``
	/// is the readable spelling, but a page with U styles would then allocate U
	/// class strings per element. `writeBytes(into:)` packs the digits into a
	/// byte array and `appendBytes` moves them into the buffer's own storage, so
	/// `scratch` is the walk's one reusable array rather than one per element.
	package func appendClassBytes(to buffer: inout HTMLBuffer, scratch: inout [UInt8]) {
		scratch.removeAll(keepingCapacity: true)
		writeBytes(into: &scratch)
		buffer.appendBytes(scratch)
	}
}

// MARK: - control wiring doors

/// resolve `controls` against the environment in force, handing it the walk's
/// identity scope.
///
/// ``wireControls(_:on:)`` is the leaf's scope-free door — a host that renders
/// with no scope in force asks it, and it is the one `Menu` and the settle path
/// call. this overload is the walk's: it passes `scope` and `ordinal` to the
/// environment's scope-aware closure, which is where a scoped element's
/// structural id is minted. with nothing installed the explicit ids still ship
/// through the scope-free door, exactly as before.
package func wireControls(
	_ controls: [ControlBinding],
	on element: String,
	scope: IDToken,
	ordinal: UInt64
) -> [ElementAttribute] {
	guard !controls.isEmpty else { return [] }
	guard let environment = RenderEnvironment.current else {
		return wireControls(controls, on: element)
	}
	return environment.scopedControlAttributes(controls, element, scope, ordinal)
}

// MARK: - identity scopes

extension IDToken {
	/// the unscoped root every whole-page render starts at.
	///
	/// a page's own declaration-site ids render their declaration as they always
	/// have at the root, so the scope path is an addition rather than a rewrite:
	/// `.id("literal")` and `.id(ElementID())` keep the bytes they shipped
	/// before a scope existed. only a subtree that asked for a scope resolves
	/// against one.
	public static let root = IDToken(rawHash: StyleHash.offsetBasis)

	/// `local`'s declaration-site id folded into this scope.
	///
	/// the fold is the whole point: a label and the input it names declare two
	/// ids, both fold into the same scope, and two instances of that component
	/// fold into different scopes — so each instance's pair agrees with itself
	/// and with no other instance's.
	public func scoped(_ local: ElementID) -> IDToken {
		self == .root ? local.token : child(local.token.hash)
	}
}

/// the deterministic fold a hashable key contributes to a scope path.
enum ScopeSalt {
	/// fold `key`'s description into an fnv-1a state.
	///
	/// fnv-1a rather than `Hasher`: a `Hasher` is seeded per process, so a key's
	/// identity would differ between two runs of the same server. the `0xff`
	/// terminator is the same one `StyleHash.combine(_ text:)` appends, so two
	/// keys cannot concatenate into a third key's byte stream.
	static func fold(_ key: some CustomStringConvertible) -> UInt64 {
		var digest = StyleHash()
		for byte in key.description.utf8 { digest.combine(byte) }
		digest.combine(0xff as UInt8)
		return digest.state
	}
}

/// the salts the result builder folds into its structural branches.
///
/// a branch is an identity: the element in an `if` arm and the element in the
/// `else` arm are two different elements even when one declaration built both,
/// so each arm renders under its own scope and an id resolved inside the arm
/// stays distinct from its sibling's. the salts are spelled once, as fnv-1a
/// folds of their own names, so they are identical on every run and in an
/// embedded island.
enum BranchSalt {
	/// `if` with no `else`: its content is the present arm or nothing.
	static let optional = ScopeSalt.fold("webui.branch.optional")
	/// the `if` arm of an `if`/`else` or the first arm of a `switch`.
	static let first = ScopeSalt.fold("webui.branch.first")
	/// the `else` arm of an `if`/`else` or a later arm of a `switch`.
	static let second = ScopeSalt.fold("webui.branch.second")
}

// MARK: - scoped attribute resolution

extension ElementAttribute {
	/// the token this case's `id=` derives from, when it derives from one.
	///
	/// `idValue` spells the rendered id; this is the identity behind it, which
	/// is what ``ViewNode/stableToken`` reports.
	var idTokenValue: IDToken? {
		switch self {
		case .idToken(let token):
			return token
		case .scopedID(let local):
			return local.token
		default:
			return nil
		}
	}

	/// whether this case names an identity only the render scope can spell.
	///
	/// a scoped case carries a declaration-site ``ElementID``: the rendered id is
	/// that declaration folded into the scope path the node renders under. every
	/// other case is absolute — an `.idToken` names a target, an `.id("literal")`
	/// names its own bytes — and resolves without the walk's scope at all.
	var isScopeResolved: Bool {
		switch self {
		case .scopedID, .scopedFor, .scopedBehavior:
			return true
		case .aria(let list):
			for attribute in list where attribute.isScopeResolved { return true }
			return false
		default:
			return false
		}
	}

	/// append this case's attributes, resolving a declaration-site id into `scope`.
	///
	/// a bag with no scoped case takes ``appendParsed(into:)`` unchanged: the
	/// static path writes the bytes it always wrote and allocates nothing new.
	/// a scoped case at the root is not scoped either — the root renders the
	/// declaration itself, which is what keeps a page's existing ids where they
	/// were.
	package func appendParsed(into bag: inout [ParsedAttr], scope: IDToken) {
		guard scope != .root, isScopeResolved else {
			appendParsed(into: &bag)
			return
		}
		switch self {
		case .scopedID(let local):
			bag.append(scopeResolvedPair(key: "id", local: local, scope: scope))
		case .scopedFor(let local):
			bag.append(scopeResolvedPair(key: "for", local: local, scope: scope))
		case .scopedBehavior(let name, let local):
			// the behaviour's own name, resolved like the id pair beside it: the
			// value is the declaration folded into this scope, so a component
			// rendered twice names two elements. `keyLower` follows the plain
			// `.behavior` door, which lowercases the name it escapes.
			bag.append(
				scopeResolvedPair(
					key: htmlEscape(name),
					keyLower: name.lowercased(),
					local: local,
					scope: scope
				)
			)
		case .aria(let list):
			var resolved: [Aria] = []
			resolved.reserveCapacity(list.count)
			for attribute in list {
				switch attribute {
				case .labelledbyScoped(let local):
					resolved.append(.labelledbyToken(scope.scoped(local)))
				case .describedbyScoped(let local):
					resolved.append(.describedbyToken(scope.scoped(local)))
				case .controlsScoped(let local):
					resolved.append(.controlsToken(scope.scoped(local)))
				default:
					resolved.append(attribute)
				}
			}
			ElementAttribute.aria(resolved).appendParsed(into: &bag)
		default:
			appendParsed(into: &bag)
		}
	}

	/// one escaped quoted pair whose value is `local`'s id inside `scope`.
	///
	/// `keyLower` is the merge key, and only a caller-supplied name needs it
	/// spelled apart from `key`: `id` and `for` are already lowercase.
	private func scopeResolvedPair(
		key: String,
		keyLower: String? = nil,
		local: ElementID,
		scope: IDToken
	) -> ParsedAttr {
		ParsedAttr(
			key: key,
			keyLower: keyLower ?? key,
			value: htmlEscape(scope.scoped(local).domID),
			hadValue: true,
			sourceQuote: "\""
		)
	}
}

extension Aria {
	/// whether this attribute names a declaration-site id.
	var isScopeResolved: Bool {
		switch self {
		case .labelledbyScoped, .describedbyScoped, .controlsScoped:
			return true
		default:
			return false
		}
	}
}

// MARK: - keyed loops

public extension ForEach {
	/// repeats one view per element of `data`, each under a scope folded from
	/// its key.
	///
	/// an unkeyed `ForEach(data) { … }` renders every row under the one scope
	/// that encloses the loop, so a reused row's declaration-site ids are the
	/// same ids in every row. a keyed loop folds the row's own key into the
	/// scope, so row 7 and row 8 are two scopes and each row's ids are its own:
	/// they survive a reorder, and a fragment re-rendered from one row can seed
	/// the scope it sat at.
	init<S: Sequence, Key: Hashable & CustomStringConvertible>(
		_ data: S,
		id keyOf: (S.Element) -> Key,
		@ViewBuilder content: (S.Element) -> ViewNode
	) {
		self.viewNode = .group(data.map { content($0).idScope(key: keyOf($0)) })
	}
}

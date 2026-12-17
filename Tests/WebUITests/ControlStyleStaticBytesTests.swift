import Testing
import WebUI
import WebUIWire

// the compile-time class-byte projection of the control styles (B04).
//
// every built-in `ButtonStyle`/`ToggleStyle`/`PickerStyle`/`ProgressViewStyle`
// conformer and every `ControlSize` case carries a `StaticString` spelling of the
// classes it contributes, so the emission path can write the class attribute from
// a literal instead of building `[ControlClass]` -> `[String]` ->
// `[ElementAttribute]` on the heap.
//
// the claim under test is pure parity: the literal must be byte-for-byte the
// string `controlClasses.map(\.cssClass).joined(separator: " ")` builds, and a
// conformer that does not override the requirement must read `nil` so a
// third-party style keeps its `controlClasses` door.
//
// the count assertions are the census — adding a conformer without a literal, or
// deleting one, fails here rather than drifting silently.

/// the utf-8 bytes of a compile-time literal as a `String`, so a `nil` projection
/// and an empty one are different failures.
private func staticBytes(_ bytes: StaticString?) -> String? {
	bytes.map { $0.withUTF8Buffer { String(decoding: $0, as: UTF8.self) } }
}

/// the string the emitter builds from a token list today.
private func joinedClasses(_ tokens: [ControlClass]) -> String {
	tokens.map(\.cssClass).joined(separator: " ")
}

private func render(_ view: some View) -> String {
	RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

@Suite("control style static bytes")
struct ControlStyleStaticBytesTests {

	/// every built-in button appearance, in declaration order.
	private static let buttonStyles: [any ButtonStyle] = [
		PrimaryButtonStyle(), SecondaryButtonStyle(), OutlineButtonStyle(),
		GhostButtonStyle(), DangerButtonStyle(), SuccessButtonStyle(),
		WarningButtonStyle(), BorderedProminentButtonStyle(), BorderedButtonStyle(),
		PlainButtonStyle(),
	]

	/// every built-in toggle shape.
	private static let toggleStyles: [any ToggleStyle] = [
		SwitchToggleStyle(), CheckboxToggleStyle(), ButtonToggleStyle(),
	]

	/// every built-in picker presentation.
	private static let pickerStyles: [any PickerStyle] = [
		MenuPickerStyle(), SegmentedPickerStyle(), InlinePickerStyle(),
		RadioGroupPickerStyle(),
	]

	/// every built-in progress shape.
	private static let progressStyles: [any ProgressViewStyle] = [
		LinearProgressViewStyle(), CircularProgressViewStyle(),
	]

	// MARK: - parity, family by family

	@Test("every built-in button style spells its tokens byte-for-byte")
	func buttonStyleBytes() {
		#expect(Self.buttonStyles.count == 10, "the button-style census is ten conformers")
		for style in Self.buttonStyles {
			expectParity(
				name: "\(type(of: style))",
				tokens: style.controlClasses,
				bytes: style.staticClassBytes
			)
		}
	}

	@Test("every built-in toggle style spells its tokens byte-for-byte")
	func toggleStyleBytes() {
		#expect(Self.toggleStyles.count == 3, "the toggle-style census is three conformers")
		for style in Self.toggleStyles {
			expectParity(
				name: "\(type(of: style))",
				tokens: style.controlClasses,
				bytes: style.staticClassBytes
			)
		}
	}

	@Test("every built-in picker style spells its tokens byte-for-byte")
	func pickerStyleBytes() {
		#expect(Self.pickerStyles.count == 4, "the picker-style census is four conformers")
		for style in Self.pickerStyles {
			expectParity(
				name: "\(type(of: style))",
				tokens: style.controlClasses,
				bytes: style.staticClassBytes
			)
		}
	}

	@Test("every built-in progress style spells its tokens byte-for-byte")
	func progressStyleBytes() {
		#expect(Self.progressStyles.count == 2, "the progress-style census is two conformers")
		for style in Self.progressStyles {
			expectParity(
				name: "\(type(of: style))",
				tokens: style.controlClasses,
				bytes: style.staticClassBytes
			)
		}
	}

	@Test("the four families together are the nineteen built-in conformers")
	func conformerCensus() {
		let total = Self.buttonStyles.count + Self.toggleStyles.count
			+ Self.pickerStyles.count + Self.progressStyles.count
		#expect(total == 19, "the built-in conformer census is nineteen, found \(total)")
	}

	// MARK: - the literals are the sheet's own words

	@Test("the literals are pinned against the sheet's spelling")
	func literalPins() {
		// a representative pin per family: a shared helper that was wrong on both
		// sides would satisfy the parity test, not this one.
		#expect(staticBytes(PrimaryButtonStyle().staticClassBytes) == "button button--primary")
		#expect(staticBytes(BorderedProminentButtonStyle().staticClassBytes) == "button button--primary")
		#expect(staticBytes(BorderedButtonStyle().staticClassBytes) == "button button--outline")
		#expect(staticBytes(PlainButtonStyle().staticClassBytes) == "button")
		#expect(staticBytes(ButtonToggleStyle().staticClassBytes) == "toggle button")
		#expect(staticBytes(RadioGroupPickerStyle().staticClassBytes) == "radio-group")
		#expect(staticBytes(CircularProgressViewStyle().staticClassBytes) == "ring")
		// the token order is the order the emitter writes, not a set order.
		#expect(staticBytes(ButtonToggleStyle().staticClassBytes)?.hasPrefix("toggle") == true)
	}

	// MARK: - the third-party door

	@Test("a conformer that does not override the requirement reads nil")
	func thirdPartyFallback() {
		// the protocol default is the compatibility door: a consumer's own style
		// keeps compiling and keeps emitting through `controlClasses`.
		struct HostButtonStyle: ButtonStyle {
			var controlClasses: [ControlClass] { [.button, .buttonGhost] }
		}
		let host = HostButtonStyle()
		#expect(host.staticClassBytes == nil, "the default must be nil, not an empty literal")
		#expect(staticBytes(host.staticClassBytes) == nil)
		#expect(joinedClasses(host.controlClasses) == "button button--ghost")
		// the fallback path still writes the classes the host declared.
		#expect(render(Button("Go") {}.buttonStyle(host)).contains("class=\"button button--ghost\""))
	}

	// MARK: - ControlSize

	@Test("a control size projects only the two steps the sheet declares")
	func controlSizeBytes() {
		#expect(ControlSize.allCases.count == 4)
		// the literal is the token the size door emits, read off the same vocabulary.
		#expect(staticBytes(ControlSize.sm.staticButtonSizeClass) == ControlClass.buttonSmall.cssClass)
		#expect(staticBytes(ControlSize.lg.staticButtonSizeClass) == ControlClass.buttonLarge.cssClass)
		// the sheet declares no `button--md` (md is its own default) and no
		// `button--xl`, so those steps project nothing rather than inventing a class.
		#expect(ControlSize.md.staticButtonSizeClass == nil)
		#expect(ControlSize.xl.staticButtonSizeClass == nil)
		#expect(ControlSize.allCases.filter { $0.staticButtonSizeClass != nil } == [.sm, .lg])
	}

	// MARK: - the emitted bytes are unchanged

	@Test("the render path still writes the classes the tokens spell")
	func emittedBytes() {
		// this slice is additive: the emitter still reads `controlClasses`, so the
		// served bytes are the ones it wrote before — and the literals agree.
		guard let primary = staticBytes(PrimaryButtonStyle().staticClassBytes) else {
			#expect(Bool(false), "PrimaryButtonStyle has no compile-time projection")
			return
		}
		#expect(render(Button("Go") {}.buttonStyle(.primary)).contains("class=\"\(primary)\""))
		#expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.sm))
			.contains("class=\"\(primary) button--sm\""))
		#expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.lg))
			.contains("class=\"\(primary) button--lg\""))
		// md is the sheet's default: it projects nothing, so the bytes are the
		// appearance pair alone.
		#expect(ControlSize.md.staticButtonSizeClass == nil)
		#expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.md))
			.contains("class=\"\(primary)\""))
	}

	// MARK: - ButtonStyleToken

	@Test("every button style token yields its built-in style's tokens and bytes")
	func tokenParity() {
		let pairs: [(ButtonStyleToken, any ButtonStyle)] = [
			(.primary, PrimaryButtonStyle()),
			(.secondary, SecondaryButtonStyle()),
			(.outline, OutlineButtonStyle()),
			(.ghost, GhostButtonStyle()),
			(.danger, DangerButtonStyle()),
			(.success, SuccessButtonStyle()),
			(.warning, WarningButtonStyle()),
			(.borderedProminent, BorderedProminentButtonStyle()),
			(.bordered, BorderedButtonStyle()),
			(.plain, PlainButtonStyle()),
		]
		#expect(pairs.count == 10, "the token census is ten statics")
		for (token, style) in pairs {
			#expect(token.controlClasses == style.controlClasses, "\(token) tokens drift from \(type(of: style))")
			#expect(joinedClasses(token.controlClasses) == staticBytes(style.staticClassBytes))
			// the token keeps the protocol default: no compile-time projection override.
			#expect(token.staticClassBytes == nil)
		}
	}

	@Test("a token when-ternary picks self or the fallback")
	func tokenWhen() {
		let on = PrimaryButtonStyle().when(true, else: .secondary)
		let off = PrimaryButtonStyle().when(false, else: .secondary)
		#expect(on == ButtonStyleToken.primary)
		#expect(off == ButtonStyleToken.secondary)
		#expect(on != off)
		// Hashable: equal values collapse in a set.
		let set: Set<ButtonStyleToken> = [.primary, ButtonStyleToken(PrimaryButtonStyle()), .secondary]
		#expect(set.count == 2)
		#expect(ButtonStyleToken(.primary) == .primary)
	}

	// MARK: - the helper

	/// assert one conformer's literal is the string its token list builds.
	private func expectParity(name: String, tokens: [ControlClass], bytes: StaticString?) {
		let expected = joinedClasses(tokens)
		let actual = staticBytes(bytes)
		#expect(!tokens.isEmpty, "\(name) contributes no token")
		#expect(actual != nil, "\(name) has no compile-time projection")
		#expect(actual == expected, "\(name): \(actual ?? "nil") != \(expected)")
		#expect(!expected.hasPrefix(" "), "\(name) pads the literal")
		#expect(!expected.hasSuffix(" "), "\(name) pads the literal")
		#expect(!expected.contains("  "), "\(name) doubles a separator")
	}
}

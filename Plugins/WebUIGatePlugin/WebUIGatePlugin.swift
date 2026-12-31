import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PackagePlugin

// `gate` — one verb, two self-contained gates: `smoke` (served-asset byte
// integrity, page signatures, CSP, interactive-component count, and the smoke
// bundle's artifact — its alias and the manifest-pinned hashed route — with the
// three bundle-backed island regions resolved through the bundle url) and
// `fullstack-smoke` (live WebSocket round-trips through
// designer/fullstack-smoke.mjs). each one spawns the WebUISmokeTest server
// (bind() requires the sandbox to be disabled), checks it over loopback, then
// tears the server down. a long-running `dev serve` invocation holds the
// package .build lock for its whole run, so a gate can never be a separate
// invocation pointed at another plugin's server — it must host its own.
//
// SwiftPM's command capability carries exactly one custom verb and
// `performCommand` never receives the invoking verb, so the gate kind is
// dispatched from the first argument:
//
//   swift package --disable-sandbox plugin gate smoke [--port 9123]
//   swift package --disable-sandbox plugin gate fullstack-smoke [--port 9123]
//   swift package --disable-sandbox plugin gate release [--scratch .build/release-gate] [--dry-run]

@main
struct WebUIGatePlugin: CommandPlugin {
	func performCommand(context: PluginContext, arguments: [String]) async throws {
		guard let subcommand = arguments.first else {
			Diagnostics.error("gate: missing subcommand — expected one of smoke, fullstack-smoke, release")
			return
		}
		let rest = Array(arguments.dropFirst())
		switch subcommand {
		case "smoke":
			_ = try await smoke(context: context, arguments: rest)
		case "fullstack-smoke":
			_ = try await fullstackSmoke(context: context, arguments: rest)
		case "release":
			try await release(context: context, arguments: rest)
		default:
			Diagnostics.error("gate: unknown subcommand '\(subcommand)' — expected one of smoke, fullstack-smoke, release")
		}
	}

	// MARK: - smoke

	/// run the smoke checks against a server this call owns.
	///
	/// returns whether every check passed, so the release ladder can treat a
	/// failing rung exactly like a failing command. `Diagnostics.error` still
	/// fires on failure, so invoking `gate smoke` itself keeps exiting non-zero.
	///
	/// the page's three fixture island regions (counter, width-probe, validate)
	/// are served from the one smoke bundle: the check fetches the bundle's alias
	/// `/__assets/webui-smoke.wasm` (as `application/wasm`), fetches the
	/// manifest-pinned hashed route and requires it byte-identical to the alias,
	/// and asserts the page's published `islandURLs` resolves the three regions
	/// through the bundle's hashed url (no shadowed standalone route named). an
	/// absent bundle artifact or a missing `bundles[]` entry for `smoke` is a
	/// named skip — the engine's documented degrade path — never a failure.
	private func smoke(context: PluginContext, arguments: [String]) async throws -> Bool {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9123"
		let base = "http://127.0.0.1:\(port)"

		// identity nonce: the gate proves the responding server is its own
		// child — a stale/foreign process that grabbed the port (or one from
		// an earlier run) must fail the readiness probe, not pass it.
		let nonce = UUID().uuidString

		let server = try context.tool(named: "WebUISmokeTest")
		let process = Process()
		process.executableURL = server.url
		// the gate's `--port` is the port the child binds, not just the one it
		// polls: a gate that looked at 9252 while its server bound 9123 would
		// never meet its own identity nonce.
		process.arguments = ["--port", port]
		var env = ProcessInfo.processInfo.environment
		env["WEBUI_SMOKE_NONCE"] = nonce
		process.environment = env
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		try process.run()
		defer {
			if process.isRunning {
				process.terminate()
				process.waitUntilExit()
			}
		}

		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }

		var pass = 0
		var fail = 0
		var skipped = 0
		func ok(_ message: String) { pass += 1; print("  PASS \(message)") }
		func bad(_ message: String) { fail += 1; print("  FAIL \(message)") }
		// a named skip-with-reason, not a failure: an absent island artifact is the
		// documented degrade path (the engine falls back to the server-rendered
		// region), so a clone that has not run `plugin wasm-island` is reported,
		// not failed — the same philosophy the budget gate applies to islands.
		func skip(_ message: String) { skipped += 1; print("  SKIP \(message)") }

		print("=== WebUI smoke check ===")
		print("  base: \(base)")

		var ready = false
		for _ in 0..<40 {
			if let (body, headers, _) = await GETWithHeaders(session, "\(base)/"),
			   !body.isEmpty,
			   headerValue(headers, "X-WebUI-Smoke-Nonce") == nonce {
				ready = true
				break
			}
			try await Task.sleep(for: .milliseconds(250))
		}
		guard ready else {
			Diagnostics.error("server did not become ready on :\(port) with the gate's own identity (stale server holds the port, or --disable-sandbox was forgotten) — kill any WebUISmokeTest and re-run")
			return false
		}
		ok("server ready on :\(port) (identity verified)")

		let cssSource = context.package.directoryURL
			.appendingPathComponent("designer/assets/design-system.css")

		if let servedCss = await GET(session, "\(base)/__assets/css"),
		   let sourceCss = try? Data(contentsOf: cssSource),
		   let cssText = String(data: servedCss, encoding: .utf8),
		   servedCss.count <= sourceCss.count, !cssText.isEmpty, !cssText.contains("/*") {
			ok("css served is the minified sheet (comment-free, \(servedCss.count) bytes ≤ source \(sourceCss.count))")
		} else {
			bad("css served is not the minified design sheet")
		}


		// the served kernel bytes are the build's frozen kernel (WA-04/WA-05):
		// the asset tool minifies `designer/assets/webui-kernel.js` before
		// embedding, so the raw core sources are no longer the reference for
		// what the server ships. compare the served bytes at both the
		// compatibility `/ui/webui-engine.js` alias and the canonical
		// `/ui/webui-kernel.js` row to the build product's `WebUIAssets.kernel`
		// literal (one buffer, one budget row), and confirm the retired flat
		// `/ui/webui-engine-ext.js` route no longer answers.
		let kernelServed = await GET(session, "\(base)/ui/webui-kernel.js")
		let engineServed = await GET(session, "\(base)/ui/webui-engine.js")
		let kernelSource = generatedKernelBytes(packageDir: context.package.directoryURL)
		let extReply = await GETWithHeaders(session, "\(base)/ui/webui-engine-ext.js")
		let extRetired = extReply?.2 == 404
		if let servedEngine = engineServed,
		   let servedKernel = kernelServed,
		   let sourceKernel = kernelSource,
		   servedEngine == sourceKernel,
		   servedKernel == sourceKernel,
		   let kernelText = String(data: servedKernel, encoding: .utf8),
		   !kernelText.contains("/*"),
		   extRetired {
			ok("kernel served bytes == WebUIAssets.kernel at /ui/webui-kernel.js and the /ui/webui-engine.js alias (comment-free, \(sourceKernel.count) bytes); /ui/webui-engine-ext.js is 404")
		} else {
			bad("kernel or alias served bytes DIFFER from WebUIAssets.kernel, carry comments, or the retired /ui/webui-engine-ext.js route still answers")
		}

		// the embed plugin's dogfood, end to end: /ui/probe.css is served from the generated
		// `ProbeAsset` a build produced out of `Assets/webui-assets.json`, and the bytes a
		// client receives must equal that generated payload — payload in, generated type
		// out, wire bytes verified.
		let probeSource = context.package.directoryURL
			.appendingPathComponent("Sources/WebUISmokeTest/Assets/probe.css")
		if let (servedProbe, probeHeaders, _) = await GETWithHeaders(session, "\(base)/ui/probe.css"),
		   let sourceProbe = try? Data(contentsOf: probeSource),
		   let generatedPayload = generatedBodyPayload(packageDir: context.package.directoryURL) {
			let probeText = String(data: servedProbe, encoding: .utf8) ?? ""
			if servedProbe == generatedPayload,
			   !probeText.contains("/*"), !probeText.contains("dogfood"),
			   servedProbe.count < sourceProbe.count,
			   headerValue(probeHeaders, "Cache-Control")?.contains("immutable") == true {
				ok("embedded asset served == generated payload (comment-free, \(servedProbe.count) bytes < source \(sourceProbe.count), immutable)")
			} else {
				bad("embedded asset served DIFFERS from the generated payload")
			}
		} else {
			bad("the embed plugin's asset did not serve at /ui/probe.css (or its generated file is missing — run swift build)")
		}

		// the smoke bundle's artifact (C4-G): one artifact hosts the counter,
		// width-probe and validate members, and the manifest writer shadows those
		// three standalone rows (the bundle member wins the name and the route) — so
		// the smoke page's three fixture island regions all resolve to this bundle.
		// the alias `/__assets/webui-smoke.wasm` and the content-hashed route the
		// manifest pins must both serve the same `application/wasm` bytes; an absent
		// bundle is the engine's documented degrade path — reported, not failed, so a
		// fresh clone learns the ritual instead of chasing a red herring.
		let bundleHashedRoute = manifestBundleHashedRoute(
			packageDir: context.package.directoryURL, name: "smoke"
		)
		if let (servedBundle, bundleHeaders, bundleStatus) = await GETWithHeaders(session, "\(base)/__assets/webui-smoke.wasm"),
		   bundleStatus == 200, !servedBundle.isEmpty {
			if headerValue(bundleHeaders, "Content-Type")?.contains("application/wasm") == true {
				ok("smoke bundle artifact served as application/wasm (\(servedBundle.count) bytes)")
			} else {
				bad("smoke bundle artifact content-type is not application/wasm")
			}
			if let hashed = bundleHashedRoute {
				if let (servedHashed, hashedHeaders, hashedStatus) = await GETWithHeaders(session, "\(base)\(hashed)"),
				   hashedStatus == 200, servedHashed == servedBundle,
				   headerValue(hashedHeaders, "Content-Type")?.contains("application/wasm") == true {
					ok("smoke bundle artifact served byte-identically at the hashed route \(hashed)")
				} else {
					bad("smoke bundle artifact at the hashed route \(hashed) is missing, differs from the alias, or is not application/wasm")
				}
			} else {
				skip("smoke bundle hashed route not checked — no bundles[] entry for 'smoke' in .build/wasm-islands/IslandsManifest.json (run `swift package --disable-sandbox plugin wasm-island --all`)")
			}
		} else {
			skip("smoke bundle artifact absent at /__assets/webui-smoke.wasm — the engine's degrade path serves the page without it (run `swift package --disable-sandbox plugin wasm-island --all` to exercise the mounted path)")
		}

		// arc b's typed island: same artifact contract, own route. the capability name is
		// `chart` (the wasm-island plugin derives it from `WebUIChartIsland`), so the alias
		// is `/__assets/webui-chart.wasm` — the hashed `/__assets/webui-chart.<sha8>.wasm`
		// is what the engine fetches once the page publishes `islandURLs`.
		if let (servedChart, chartHeaders, chartStatus) = await GETWithHeaders(session, "\(base)/__assets/webui-chart.wasm"),
		   chartStatus == 200, !servedChart.isEmpty {
			if headerValue(chartHeaders, "Content-Type")?.contains("application/wasm") == true {
				ok("chart island artifact served as application/wasm (\(servedChart.count) bytes)")
			} else {
				bad("chart island artifact content-type is not application/wasm")
			}
		} else {
			skip("chart artifact absent at /__assets/webui-chart.wasm — the engine's degrade path serves the page without it (run `swift package --disable-sandbox plugin wasm-island --product WebUIChartIsland`)")
		}

		guard let pageData = await GET(session, "\(base)/"),
		      let html = String(data: pageData, encoding: .utf8) else {
			Diagnostics.error("page not reachable at \(base)/")
			return false
		}

		// the three smoke island regions (counter, width-probe, validate) resolve
		// through the bundle's hashed url (C4-G): the page's published config maps
		// each member name to that one route, and none still names a shadowed
		// standalone artifact.
		if let hashed = bundleHashedRoute {
			let standaloneRoutesAbsent = ["counter", "width-probe", "validate"].allSatisfy {
				!html.contains("/__assets/webui-\($0).")
			}
			if html.contains(hashed), standaloneRoutesAbsent {
				ok("three island regions resolve through the smoke bundle url \(hashed) (no shadowed standalone route)")
			} else {
				bad("island regions do not resolve through the smoke bundle url \(hashed), or the page still names a shadowed standalone route")
			}
		} else {
			skip("island-region bundle urls not checked — no bundles[] entry for 'smoke' in .build/wasm-islands/IslandsManifest.json")
		}

		// the pinned test hook: the element a gate addresses carries
		// `data-testid="counter-value"` beside its minted id, and that id is
		// the opaque `i-<8 base36>` spelling. a readable id here would be a
		// selector waiting to drift back into the gates, so the hook and the
		// obfuscation are asserted together, on the same element.
		if let counterTag = tag(in: html, carrying: "data-testid=\"counter-value\""),
		   let counterID = attributeValue("id", in: counterTag),
		   isObfuscatedID(counterID) {
			ok("interactive counter rendered (data-testid=\"counter-value\", id \(counterID) obfuscated)")
		} else {
			bad("interactive counter missing, or its id is not the opaque i-<8 base36> spelling")
		}

		let signatures: [(sig: String, label: String)] = [
			("role=\"progressbar\"", "progressbars rendered"),
			("echo-out__text", "live input echo rendered"),
			("button button--primary", "primary button rendered"),
			("smoke-chart-anchor", "interactive chart card rendered"),
			("chart__svg", "chart svg rendered"),
		]
		for entry in signatures {
			if html.contains(entry.sig) {
				ok("fix present: \(entry.label)")
			} else {
				bad("fix MISSING: \(entry.label)")
			}
		}

		// the design-sheet rules ride the /__assets/css route now (the page
		// links instead of inlining), so the css-level signatures are checked
		// against the served stylesheet body.
		if let cssData = await GET(session, "\(base)/__assets/css") {
			let cssText = String(decoding: cssData, as: UTF8.self)
			// the served sheet is minified: a declaration's `:` carries no space
			// and a block no trailing `;`, so the signatures are the minified
			// bytes (a custom property's value keeps its token spacing).
			let cssSignatures: [(sig: String, label: String)] = [
				("color-mix(in srgb, var(--color-neutral-200) 45%, var(--color-bg))", "progress groove color"),
				("box-shadow:inset 0 1px 2px rgba(15,23,42,0.12)", "progress groove inset shadow"),
				("flex-direction:row", "progress left-anchor (row)"),
				("grid-area:1 / 1", "zstack overlap"),
				("align-self:stretch", "block-component stretch"),
				("margin-top:1.75rem", "progress label lane"),
			]
			for entry in cssSignatures {
				if cssText.contains(entry.sig) {
					ok("css fix present: \(entry.label)")
				} else {
					bad("css fix MISSING: \(entry.label)")
				}
			}
		} else {
			bad("stylesheets route did not serve for the css-level signatures")
		}

		if html.range(of: #"<script[^>]+src="http|<link[^>]+href="http"#, options: .regularExpression) == nil {
			ok("no external http asset references")
		} else {
			bad("page references external http assets (not self-contained)")
		}

		let interactiveCount = html.components(separatedBy: "data-component-id=\"").count - 1
		// 3 counter + 2 progress + 1 echo + 1 column menu + 1 table root
		// (the table dispatches its sorted/selected/expanded controls through
		// the root binding) + 1 inline svg control (the standalone SVG
		// click-routing witness — the chart is a client-local island now and
		// mints no routed bar) + 1 upload form + 1 island re-render control +
		// 3 glove calendar header nav buttons + 1 tappable stat card + 1 glove
		// reset control + 1 header-bearing drop zone = 17 routed components,
		// plus 28 wired calendar day buttons (4 weeks x 7) = 45 routed
		// components.
		if interactiveCount == 45 {
			ok("served page exposes 45 interactive components, incl. inline svg control, table root routing and 28 calendar day buttons (handler wiring intact)")
		} else {
			bad("expected 45 data-component-id attributes, found \(interactiveCount)")
		}

		if html.contains("http-equiv=\"Content-Security-Policy\"") {
			ok("CSP meta present")
		} else {
			bad("CSP meta missing")
		}

		print("")
		print("=== summary: \(pass) passed, \(fail) failed\(skipped > 0 ? ", \(skipped) skipped" : "") ===")
		if fail == 0 {
			if skipped > 0 {
				print("SMOKE PASS (with skips — the island artifact is absent; the degrade path is the documented behavior)")
			} else {
				print("SMOKE PASS")
			}
			return true
		}
		Diagnostics.error("smoke gate failed")
		return false
	}

	// MARK: - fullstack-smoke

	/// run the live websocket round-trips against a server this call owns.
	/// returns whether the node driver passed, for the release ladder — and still
	/// raises `Diagnostics.error` so `gate fullstack-smoke` alone exits non-zero.
	private func fullstackSmoke(context: PluginContext, arguments: [String]) async throws -> Bool {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9123"
		let base = "http://127.0.0.1:\(port)"

		// identity nonce: the readiness probe must prove the responding
		// server is this gate's own child, never a stale process on the port.
		let nonce = UUID().uuidString

		let server = try context.tool(named: "WebUISmokeTest")
		let process = Process()
		process.executableURL = server.url
		// the gate's `--port` is the port the child binds, not just the one it
		// polls: a gate that looked at 9252 while its server bound 9123 would
		// never meet its own identity nonce.
		process.arguments = ["--port", port]
		var env = ProcessInfo.processInfo.environment
		env["WEBUI_SMOKE_NONCE"] = nonce
		process.environment = env
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		try process.run()
		defer {
			if process.isRunning {
				process.terminate()
				process.waitUntilExit()
			}
		}

		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }

		print("=== WebUI full-stack smoke check ===")
		print("  base: \(base)")

		var ready = false
		for _ in 0..<40 {
			if let (body, headers, _) = await GETWithHeaders(session, "\(base)/"),
			   !body.isEmpty,
			   headerValue(headers, "X-WebUI-Smoke-Nonce") == nonce {
				ready = true
				break
			}
			try await Task.sleep(for: .milliseconds(250))
		}
		guard ready else {
			Diagnostics.error("server did not become ready on :\(port) with the gate's own identity (stale server holds the port, or --disable-sandbox was forgotten) — kill any WebUISmokeTest and re-run")
			return false
		}
		print("  PASS server ready on :\(port) (identity verified)")

		let script = context.package.directoryURL
			.appendingPathComponent("designer/fullstack-smoke.mjs")
		let driver = Process()
		driver.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		driver.arguments = ["node", script.path, "--port", port]
		driver.standardOutput = FileHandle.standardOutput
		driver.standardError = FileHandle.standardError
		try driver.run()
		driver.waitUntilExit()

		if driver.terminationStatus != 0 {
			Diagnostics.error("full-stack smoke gate failed (exit \(driver.terminationStatus))")
			return false
		}
		return true
	}

	// MARK: - release

	/// one rung of the release ladder.
	///
	/// a rung is either a `swift` invocation or an in-process gate check — the
	/// two kinds of work the ladder actually does — so the ladder is data a
	/// reader (and a dry run) can see in order instead of a chain of ifs.
	struct ReleaseStep {
		let label: String
		/// the `swift …` arguments, for a command rung.
		let arguments: [String]?
		/// the in-process check, for a check rung (`smoke`/`fullstack-smoke`).
		let check: String?

		var line: String {
			if let arguments { return "swift " + arguments.joined(separator: " ") }
			return "in-process " + (check ?? "?")
		}
	}

	/// run the ladder in order and stop at the first failing rung.
	///
	/// `runner` is a parameter rather than an inline `Process` call so the
	/// ordering and the stop rule are one testable loop: a caller can hand in a
	/// fake runner and watch the sequence fail on rung N without spawning swift.
	@discardableResult
	func runReleasePlan(
		_ steps: [ReleaseStep],
		runner: (ReleaseStep) async -> Int32
	) async -> [(step: ReleaseStep, status: Int32)] {
		var results: [(step: ReleaseStep, status: Int32)] = []
		for step in steps {
			let status = await runner(step)
			results.append((step, status))
			if status != 0 { break }
		}
		return results
	}

	/// the one-command release gate (N4b): cross-build every island, build the
	/// release binaries, check the shipped surfaces, then run both smoke gates —
	/// all against a scratch root of its own.
	///
	/// the separate `--scratch` is the whole trick: this plugin invocation holds
	/// the package's `.build` lock for its entire run, so a nested `swift`
	/// command that used `.build` would wait on its parent forever. every rung
	/// therefore names `.build/release-gate`, whose lock nothing else holds, and
	/// the nested `swift package … plugin wasm-island` is itself handed
	/// `--disable-sandbox` so its own nested cross-build can bind its build root.
	private func release(context: PluginContext, arguments: [String]) async throws {
		var extractor = ArgumentExtractor(arguments)
		let scratchOption = extractor.extractOption(named: "scratch").first ?? ".build/release-gate"
		let dryRun = extractor.extractFlag(named: "dry-run") > 0
		let root = context.package.directoryURL
		let scratch = scratchOption.hasPrefix("/")
			? URL(fileURLWithPath: scratchOption)
			: root.appendingPathComponent(scratchOption)
		let steps = releasePlan(root: root, scratch: scratch)

		print("=== WebUI release gate ===")
		print("  package: \(root.path)")
		print("  scratch: \(scratch.path) (the invocation holds .build; every rung uses this separate root)")
		for (index, step) in steps.enumerated() {
			print("  [\(index + 1)/\(steps.count)] \(step.label): \(step.line)")
		}
		if dryRun {
			print("RELEASE PLAN (dry run — nothing was built)")
			return
		}

		let results = await runReleasePlan(steps) { step in
			if let check = step.check {
				// the smoke gates stay in-process: they own a `WebUISmokeTest`
				// child, drive it over loopback and tear it down, which a nested
				// `swift package` invocation cannot do (two servers, one port).
				switch check {
				case "smoke":
					return await runCheck { try await smoke(context: context, arguments: []) ? 0 : 1 }
				case "fullstack-smoke":
					return await runCheck { try await fullstackSmoke(context: context, arguments: []) ? 0 : 1 }
				case "probes":
					return await runCheck { await probeSuite(context: context) }
				default:
					print("  FAIL unknown check '\(check)'")
					return 1
				}
			}
			guard let arguments = step.arguments else { return 1 }
			return runSwift(arguments, in: root, label: step.label)
		}

		var failed = false
		for (step, status) in results {
			print("  \(status == 0 ? "PASS" : "FAIL") \(step.label) (exit \(status))")
			if status != 0 { failed = true }
		}
		let binaries = releasedProducts(products: context.package.products.map(\.name), scratch: scratch)
		print("  released binaries: " + (binaries.isEmpty ? "(none found under \(scratch.path))" : binaries.joined(separator: ", ")))
		let artifacts = releasedIslands(root: root)
		print("  island artifacts: " + (artifacts.isEmpty ? "(none — the island rung did not produce one)" : artifacts.joined(separator: ", ")))

		if failed {
			Diagnostics.error("release gate failed at \(results.last?.step.label ?? "a rung") (exit \(results.last?.status ?? 1))")
			return
		}
		print("RELEASE PASS (\(results.count)/\(steps.count) rungs, both smoke gates)")
	}

	/// the ladder, in order. `.build/release-gate` is the one scratch every rung
	/// names; the two smoke gates are in-process and take no scratch.
	private func releasePlan(root: URL, scratch: URL) -> [ReleaseStep] {
		let scratchPath = scratch.path
		return [
			ReleaseStep(
				label: "wasm-island --all",
				arguments: [
					"package", "--package-path", root.path, "--scratch-path", scratchPath,
					"--disable-sandbox", "plugin", "wasm-island", "--all",
				],
				check: nil
			),
			ReleaseStep(
				label: "release build",
				arguments: [
					"build", "-c", "release", "--package-path", root.path, "--scratch-path", scratchPath,
				],
				check: nil
			),
			ReleaseStep(
				label: "budget",
				// WA-HR3 HIGH 2: the budget plugin grades the scratch this ladder built
				// with (`--build-root`), not the default `.build` — and `--strict` makes a
				// nil served manifest, a missing compressed column, a missing island/bundle
				// artifact or a stale manifest a breach. the freeze rung is the
				// "kernel freeze" step immediately below.
				arguments: [
					"package", "--package-path", root.path, "--scratch-path", scratchPath,
					"plugin", "budget", "--build-root", scratchPath, "--strict",
				],
				check: nil
			),
			ReleaseStep(
				label: "kernel freeze",
				// WA-22: the measured freeze manifest is verified against the tree by the
				// freeze's own suite — canonical bytes, 15 rows vs disk (source + served
				// hashes/bytes), zero unknown `.js`, the full `/ui/*.js` route table, the
				// minifier source hash and the aggregate within its pinned ceilings. it
				// runs in the same scratch root as the build rungs, never `.build` (which
				// this invocation holds).
				arguments: [
					"test", "--package-path", root.path, "--scratch-path", scratchPath,
					"--filter", "KernelFreezeTests",
				],
				check: nil
			),
			ReleaseStep(label: "probes", arguments: nil, check: "probes"),
			ReleaseStep(label: "smoke", arguments: nil, check: "smoke"),
			ReleaseStep(label: "fullstack-smoke", arguments: nil, check: "fullstack-smoke"),
		]
	}

	/// the probe rung: the tree-only node probes — each loads the shipped sources from
	/// the working tree (or serves them from its own stdlib server) and never runs
	/// `swift build` or reads `.build/debug`, so it cannot block on the package lock this
	/// invocation holds. the probes that need the debug smoke server or a build product
	/// (`kernel-freeze-probe`, `behaviour-probe`, `bundle-probe`,
	/// `overlay-positioning-probe`) run outside the ladder in a normal root; see
	/// `Documentation/KERNEL.md`.
	///
	/// W3-6 wired three more core contract probes here:
	/// `surface-decoder-probe` (zero-browser surface-shim conformance),
	/// `ios-resume-probe` (stdlib server + `designer/assets/webui-kernel.js`),
	/// `generic-link-probe` (stdlib server + `designer/assets/webui-abi-link.js`).
	/// `wasm-kernel-probe` is NOT wired: its synthetic wasm module drives a `dom_apply`
	/// stream at `_start` against ids outside the calling module's mounted region, which
	/// the region-scoped `dom_apply` contract (`Documentation/BEHAVIOUR.md`) refuses —
	/// its fixture predates that hardening, so wiring it would fail the rung in a clean
	/// tree until the probe itself is reworked.
	private func probeSuite(context: PluginContext) async -> Int32 {
		let root = context.package.directoryURL
		let probes = [
			"engine-load-smoke", "engine-shard-smoke", "morph-probe", "fragment-restore-probe",
			"dialog-probe", "sanitizer-probe", "dom-apply-scope-probe", "keyboard-toast-probe",
			"opfs-trim-probe", "shell-offline-probe", "runtime-bounds-probe",
			"surface-decoder-probe", "ios-resume-probe", "generic-link-probe",
		]
		print("=== WebUI probe suite ===")
		print("  probes: " + probes.joined(separator: ", "))
		for name in probes {
			let script = root.appendingPathComponent("designer/\(name).mjs")
			let process = Process()
			process.currentDirectoryURL = root
			process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
			process.arguments = ["node", script.path]
			process.standardOutput = FileHandle.standardOutput
			process.standardError = FileHandle.standardError
			let started = Date()
			do {
				try process.run()
			} catch {
				print("  FAIL \(name) could not start: \(error)")
				return 1
			}
			process.waitUntilExit()
			let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
			let status = process.terminationStatus
			print("  \(status == 0 ? "PASS" : "FAIL") \(name) (exit \(status), \(milliseconds) ms)")
			if status != 0 { return 1 }
		}
		return 0
	}

	/// run one `swift` invocation under the release scratch, streaming its output.
	private func runSwift(_ arguments: [String], in root: URL, label: String) -> Int32 {
		let process = Process()
		process.currentDirectoryURL = root
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		process.arguments = ["swift"] + arguments
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		let started = Date()
		do {
			try process.run()
		} catch {
			print("  FAIL \(label) could not start: \(error)")
			return -1
		}
		process.waitUntilExit()
		let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
		print("  \(label) exited \(process.terminationStatus) in \(milliseconds) ms")
		return process.terminationStatus
	}

	/// run one in-process check, turning a thrown or failed gate into a non-zero
	/// status so the ladder's stop rule sees it exactly like a command failure.
	private func runCheck(_ body: () async throws -> Int32) async -> Int32 {
		do {
			return try await body()
		} catch {
			print("  FAIL check threw: \(error)")
			return 1
		}
	}

	/// the release binaries this ladder produced, named by path.
	private func releasedProducts(products: [String], scratch: URL) -> [String] {
		var found: [String] = []
		for product in products.sorted() {
			for candidate in [
				scratch.appendingPathComponent("out/Products/Release/\(product)"),
				scratch.appendingPathComponent("release/\(product)"),
			] where FileManager.default.isExecutableFile(atPath: candidate.path) {
				found.append("\(product)=\(candidate.path)")
				break
			}
		}
		return found
	}

	/// the island artifacts the island rung wrote (the embed table's source).
	private func releasedIslands(root: URL) -> [String] {
		let directory = root.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
		guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
		return entries
			.filter { $0.hasSuffix(".wasm") }
			.sorted()
			.map { "\($0)=\(directory.appendingPathComponent($0).path)" }
	}

	// MARK: - shared helpers

	/// the whole tag that carries `needle`, from its opening `<` to its
	/// closing `>` — the element a hook attribute names, so a second check can
	/// read another attribute on that same element.
	private func tag(in html: String, carrying needle: String) -> String? {
		guard let marker = html.range(of: needle) else { return nil }
		guard let open = html[..<marker.lowerBound].lastIndex(of: "<") else { return nil }
		guard let close = html[marker.upperBound...].firstIndex(of: ">") else { return nil }
		return String(html[open...close])
	}

	/// one attribute's value inside a tag. the leading space keeps `id="…"`
	/// from matching the tail of `data-testid="…"`.
	private func attributeValue(_ name: String, in tag: String) -> String? {
		guard let lead = tag.range(of: " \(name)=\"") else { return nil }
		let rest = tag[lead.upperBound...]
		guard let close = rest.firstIndex(of: "\"") else { return nil }
		return String(rest[..<close])
	}

	/// whether a dom id is the minted `i-<8 base36>` spelling — the one
	/// obfuscation every typed region ships (`IDToken.domID`).
	private func isObfuscatedID(_ value: String) -> Bool {
		guard value.count == 10, value.hasPrefix("i-") else { return false }
		return value.dropFirst(2).allSatisfy { character in
			character.isASCII && (character.isNumber || (character.isLetter && character.isLowercase))
		}
	}

	/// the content-hashed route the manifest pins for one bundle name
	/// (`/__assets/webui-<name>.<sha8>.wasm`), or nil when the manifest is absent or
	/// carries no such bundle — a named skip, never a guessed route.
	private func manifestBundleHashedRoute(packageDir: URL, name: String) -> String? {
		let manifest = packageDir.appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
		guard let data = try? Data(contentsOf: manifest),
		      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
		      let bundles = root["bundles"] as? [[String: Any]] else { return nil }
		for bundle in bundles where bundle["name"] as? String == name {
			guard let sha = bundle["sha256"] as? String, sha.count >= 8 else { return nil }
			return "/__assets/webui-\(name).\(String(sha.prefix(8))).wasm"
		}
		return nil
	}

	/// the minified kernel bytes the server serves, read back from the build
	/// product itself: the generated `WebUIAssets.kernel` string literal in
	/// `Assets+Generated.swift`. the asset tool minifies
	/// `designer/assets/webui-kernel.js` before embedding (WA-04), so the raw
	/// source is not the reference for the served bytes.
	private func generatedKernelBytes(packageDir: URL) -> Data? {
		let outputs = packageDir.appendingPathComponent(".build/plugins/outputs")
		guard let packages = try? FileManager.default.contentsOfDirectory(
			at: outputs, includingPropertiesForKeys: nil
		) else { return nil }
		for package in packages {
			let file = package
				.appendingPathComponent("WebUI/destination/WebUIBuildPlugin/Assets+Generated.swift")
			guard
				let source = try? String(contentsOf: file, encoding: .utf8),
				let marker = source.range(of: "public static let kernel: String = \"\"\"\n")
			else { continue }
			let remainder = source[marker.upperBound...]
			guard let close = remainder.range(of: "\n    \"\"\"") else { continue }
			// the generator indents every emitted line by four spaces, and
			// escapes a backslash as two (emitString); undo both.
			let lines = String(remainder[..<close.lowerBound]).components(separatedBy: "\n")
			let decoded = lines
				.map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : $0 }
				.joined(separator: "\n")
				.replacingOccurrences(of: "\\\\", with: "\\")
			return Data(decoded.utf8)
		}
		return nil
	}

	/// the `bodyBase64` payload of the generated embed file, decoded — the bytes the server
	/// is expected to serve, read back from the build product itself. found by walking the
	/// known plugin-output shape rather than guessing the package hash swiftpm owns.
	private func generatedBodyPayload(packageDir: URL) -> Data? {
		let outputs = packageDir.appendingPathComponent(".build/plugins/outputs")
		guard let packages = try? FileManager.default.contentsOfDirectory(
			at: outputs, includingPropertiesForKeys: nil
		) else { return nil }
		for package in packages {
			let file = package
				.appendingPathComponent("WebUISmokeTest/destination/WebUIEmbedPlugin/EmbeddedAssets.swift")
			guard
				let source = try? String(contentsOf: file, encoding: .utf8),
				let start = source.range(of: "bodyBase64 = \""),
				let end = source.range(of: "\"", range: start.upperBound..<source.endIndex)
			else { continue }
			return Data(base64Encoded: String(source[start.upperBound..<end.lowerBound]))
		}
		return nil
	}

	private func GET(_ session: URLSession, _ urlString: String) async -> Data? {
		guard let url = URL(string: urlString) else { return nil }
		return try? await session.data(from: url).0
	}

	/// case-insensitive header lookup (http header names are case-insensitive).
	private func headerValue(_ headers: [String: String], _ name: String) -> String? {
		for (key, value) in headers where key.caseInsensitiveCompare(name) == .orderedSame {
			return value
		}
		return nil
	}

	private func GETWithHeaders(_ session: URLSession, _ urlString: String) async -> (Data, [String: String], Int)? {
		guard let url = URL(string: urlString) else { return nil }
		guard let (data, response) = try? await session.data(from: url),
		      let http = response as? HTTPURLResponse else { return nil }
		var headers: [String: String] = [:]
		for (key, value) in http.allHeaderFields {
			headers["\(key)"] = "\(value)"
		}
		return (data, headers, http.statusCode)
	}
}

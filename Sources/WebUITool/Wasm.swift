import Foundation
import RAW_sha256
import WebUIBuild

// generated metadata carrier for the prebuilt wasm client artifact.
//
// the plugin runs this tool during the host build with the artifact as an
// input file; the tool validates the webassembly structure (magic + version)
// and emits a presence/sha256/byteCount carrier that the island routes and the
// serving seam consume — so the content-addressed url is known at build time,
// not re-derived per request, and a stale/corrupt artifact fails the host
// build instead of shipping wrong bytes.

enum WebUIWasmToolError: Error, CustomStringConvertible {
    case badWasmMagic
    case badWasmVersion
    case emptyArtifact
    case readFailed(String)
    case truncatedSection
    case truncatedLeb128
    case badLeb128
    case malformed(String)
    var description: String {
        switch self {
        case .badWasmMagic: return "artifact does not start with the webassembly magic bytes (\\0asm)"
        case .badWasmVersion: return "artifact webassembly version is not 1"
        case .emptyArtifact: return "wasm artifact is empty"
        case .readFailed(let path): return "cannot read artifact at \(path)"
        case .truncatedSection: return "wasm section extends past end of file"
        case .truncatedLeb128: return "truncated LEB128 in wasm section size"
        case .badLeb128: return "LEB128 encoding exceeds 64 bits"
        case .malformed(let detail): return "malformed wasm: \(detail)"
        }
    }
}

enum WebUIWasmTool {
    /// the `wasm` subcommand's entry point: the arguments after the subcommand
    /// word, parsed exactly as the standalone `WebUIWasmTool` binary parsed its
    /// own argv.
    static func run(_ args: [String]) throws {
        var wasmInput: String?
        var outputPath: String?
        var stripInput: String?
        var stripOutput: String?
        var gzipInput: String?
        var gzipOutput: String?
        var anatomyInput: String?
        var anatomyJSON = false
        var leanAudit = false
        var leanAuditUnicodeFree = false
        var symbolsInput: String?
        var namePairing = WasmNamePairing.waveC
        var capabilityModules = WasmAnatomyReport.defaultCapabilityModules
        var helpRequested = false
        var missing = false
        var sdkHint = "swift-6.4.0-RELEASE_wasm"
        var productName = "WebUIClient"

        var iterator = args.makeIterator()
        while let flag = iterator.next() {
            switch flag {
            case "--wasm-input":
                wasmInput = iterator.next()
            case "--output":
                outputPath = iterator.next()
            case "--strip-input":
                stripInput = iterator.next()
            case "--strip-output":
                stripOutput = iterator.next()
            case "--gzip-input":
                gzipInput = iterator.next()
            case "--gzip-output":
                gzipOutput = iterator.next()
            case "--anatomy":
                anatomyInput = iterator.next()
                if anatomyInput == nil {
                    print("WebUIWasmTool: --anatomy requires a wasm path")
                    exit(2)
                }
            case "--lean-audit":
                leanAudit = true
            case "--unicode-free":
                // the lean audit applies the `unicode-table` row only for a
                // product that opted into the unicode-free contract (C1-D).
                leanAuditUnicodeFree = true
            case "--symbols":
                symbolsInput = iterator.next()
                if symbolsInput == nil {
                    print("WebUIWasmTool: --symbols requires a path or -")
                    exit(2)
                }
            case "--json":
                anatomyJSON = true
            case "--name-pairing":
                guard let value = iterator.next(), let parsed = WasmNamePairing(rawValue: value) else {
                    print("WebUIWasmTool: --name-pairing takes wave-c | function-index")
                    exit(2)
                }
                namePairing = parsed
            case "--capability-module":
                if let value = iterator.next() { capabilityModules.append(value) }
            case "--help", "-h":
                helpRequested = true
            case "--missing":
                missing = true
            case "--sdk":
                sdkHint = iterator.next() ?? sdkHint
            case "--product":
                productName = iterator.next() ?? productName
            default:
                break
            }
        }

        // anatomy mode: pure parsing over the artifact bytes — the section table,
        // name-section attribution, wire family buckets, data-segment hashes and
        // the unicode-table block. `--json` prints one machine-readable object
        // (schema documented at the top of WasmAnatomy.swift); otherwise a table.
        if let anatomyInput {
            do {
                let raw = try Data(contentsOf: URL(fileURLWithPath: anatomyInput))
                let bytes = [UInt8](raw)
                let name = URL(fileURLWithPath: anatomyInput).lastPathComponent
                let options = WasmAnatomyOptions(pairing: namePairing, capabilityModules: capabilityModules)
                let report = try WasmAnatomyReport.analyze(bytes: bytes, artifact: name, options: options)
                print(anatomyJSON ? report.jsonString() : report.tableString())
            } catch let error as WebUIWasmToolError {
                print("WebUIWasmTool: anatomy failed for \(anatomyInput): \(error.description)")
                exit(1)
            } catch {
                print("WebUIWasmTool: cannot read \(anatomyInput)")
                exit(1)
            }
            return
        }

        // lean-symbol audit mode: classify `llvm-nm --defined-only` output
        // against the host-only prefix table (`WebUIBuild.LeanSymbolAuditReport`).
        // runs on the unstripped island artifact beside the plugin's symbol
        // audit; an enforced hit exits 1 so the product's build fails.
        if leanAudit {
            guard let symbolsInput else {
                print("WebUIWasmTool: --lean-audit requires --symbols <nm-output-file|->")
                exit(2)
            }
            let listing: String
            if symbolsInput == "-" {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                listing = String(decoding: data, as: UTF8.self)
            } else {
                do {
                    listing = try String(contentsOfFile: symbolsInput, encoding: .utf8)
                } catch {
                    print("WebUIWasmTool: cannot read \(symbolsInput)")
                    exit(1)
                }
            }
            let report = LeanSymbolAuditReport.audit(
                nmListing: listing,
                product: productName,
                unicodeFree: leanAuditUnicodeFree
            )
            print(anatomyJSON ? report.jsonString() : report.text())
            exit(report.passed ? 0 : 1)
        }

        if helpRequested {
            printAnatomyUsage()
            exit(0)
        }

        // gzip mode: deterministic `gzip -n -9 -c` through the one implementation
        // (`WebUIBuild.gzip`, the same door the asset tool takes), with both
        // digests on stdout so the island plugin writes its manifest from this
        // hasher instead of growing a second one. a compression failure is
        // fatal: the plugin would otherwise pin a manifest entry to a file it
        // never wrote.
        if let gzipInput, let gzipOutput {
            let data: Data
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: gzipInput))
            } catch {
                print("WebUIWasmTool: cannot read \(gzipInput)")
                exit(1)
            }
            guard !data.isEmpty else {
                print("WebUIWasmTool: \(gzipInput) is empty")
                exit(1)
            }
            guard let compressed = WebUIBuild.gzip(data) else {
                print("WebUIWasmTool: gzip failed for \(gzipInput) (no working host gzip)")
                exit(1)
            }
            do {
                try compressed.write(to: URL(fileURLWithPath: gzipOutput))
            } catch {
                print("WebUIWasmTool: cannot write \(gzipOutput)")
                exit(1)
            }
            let sha = sha256Hex(of: [UInt8](data))
            let gzipSha = sha256Hex(of: [UInt8](compressed))
            print("WebUIWasmTool: gzip \(gzipInput) → \(gzipOutput) bytes=\(data.count) sha256=\(sha) gzipBytes=\(compressed.count) gzipSha256=\(gzipSha)")
            exit(0)
        }

        // strip mode: splice out custom sections (id 0 — the wasm name table
        // and DWARF debug sections) so the shipped artifact drops ~15% of its
        // bytes with no behavior change. distinct output keeps the input
        // untouched (the build system may still reference it).
        if let stripInput, let stripOutput {
            let bytes = try readArtifact(at: stripInput)
            let stripped = try stripCustomSections(from: bytes)
            try Data(stripped).write(to: URL(fileURLWithPath: stripOutput))
            let saved = bytes.count - stripped.count
            print("WebUIWasmTool: stripped \(saved) bytes custom sections (\(bytes.count) → \(stripped.count) bytes, \(100 * saved / max(1, bytes.count))%) → \(stripOutput)")
            exit(0)
        }

        guard let outputPath else {
            print("usage: WebUIWasmTool --wasm-input <path> [--missing] --output <path> [--sdk <id>] [--product <name>] | --strip-input <wasm> --strip-output <wasm> | --gzip-input <wasm> --gzip-output <wasm.gz> | --anatomy <wasm> [--json] [--name-pairing wave-c|function-index] [--capability-module <name>] | --lean-audit --symbols <nm-output-file|-> --product <name> [--unicode-free] [--json]")
            exit(2)
        }

        if missing {
            let carrier = """
            /// wasm client artifact metadata, generated for the island build.
            /// the artifact was absent at build time — run
            /// the `wasm-island` verb produces it.
            public enum WebUIWasmInfo {
            \t/// whether a prebuilt client artifact was present at build time.
            \tpublic static let present = false
            \t/// sha-256 (lowercase hex) of the artifact bytes (empty when absent).
            \tpublic static let sha256 = ""
            \t/// artifact byte count (0 when absent).
            \tpublic static let byteCount = 0
            \t/// the swift sdk the artifact was produced for (advisory).
            \tpublic static let sdk = "\(sdkHint)"
            \t/// the product name the artifact was built from (advisory).
            \tpublic static let product = "\(productName)"
            }
            """
            try carrier.write(toFile: outputPath, atomically: true, encoding: .utf8)
            print("WebUIWasmTool: wrote absent carrier → \(outputPath)")
            exit(0)
        }

        guard let wasmInput else {
            print("usage: WebUIWasmTool --wasm-input <path> --output <path> [--sdk <id>] [--product <name>]")
            exit(2)
        }

        let bytes = try readArtifact(at: wasmInput)

        let sha = sha256Hex(of: bytes)
        let carrier = """
        /// wasm client artifact metadata, generated for the island build.
        /// the tool validates webassembly structure and records the sha-256
        /// that content-addresses the served artifact (immutable-cached route).
        public enum WebUIWasmInfo {
        \t/// whether a prebuilt client artifact was present at build time.
        \tpublic static let present = true
        \t/// sha-256 (lowercase hex) of the artifact bytes — the content-addressed url suffix.
        \tpublic static let sha256 = "\(sha)"
        \t/// artifact byte count.
        \tpublic static let byteCount = \(bytes.count)
        \t/// the swift sdk the artifact was produced for (advisory).
        \tpublic static let sdk = "\(sdkHint)"
        \t/// the product name the artifact was built from (advisory).
        \tpublic static let product = "\(productName)"
        }
        """
        try carrier.write(toFile: outputPath, atomically: true, encoding: .utf8)
        print("WebUIWasmTool: validated + hashed \(wasmInput) (\(bytes.count) bytes, sha \(sha.prefix(12))…) → \(outputPath)")
    }

    /// read + structurally validate a wasm artifact.
    static func readArtifact(at path: String) throws -> [UInt8] {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw WebUIWasmToolError.readFailed(path)
        }
        return try validateArtifactBytes([UInt8](data))
    }

    /// structural validation of artifact bytes (magic + version 1, non-empty).
    static func validateArtifactBytes(_ bytes: [UInt8]) throws -> [UInt8] {
        guard !bytes.isEmpty else { throw WebUIWasmToolError.emptyArtifact }
        guard bytes.count >= 8,
              bytes[0] == 0x00, bytes[1] == 0x61, bytes[2] == 0x73, bytes[3] == 0x6D
        else {
            throw WebUIWasmToolError.badWasmMagic
        }
        guard bytes[4] == 0x01, bytes[5] == 0x00, bytes[6] == 0x00, bytes[7] == 0x00 else {
            throw WebUIWasmToolError.badWasmVersion
        }
        return bytes
    }

    static func printAnatomyUsage() {
        print("""
        webui-tool wasm --anatomy <wasm> [--json] [--name-pairing wave-c|function-index] [--capability-module <name>]

        reads one wasm artifact (stripped or unstripped) and reports:
          sections    id, name, custom_name, payload offset, payload size
          counts      type/import/function/export entry counts + code bodies + data segments
          exports     exported names;  imports  "module.field" pairs
          code        body count + per-body byte sizes (size-prefix included per wasm rules)
          name_section  present, module name, function-name count, local-name count
          attribution (when a name section is present):
                      wireOwn wireSpec stdlib ownOwn ownSpec rt libc_lbl total
          family_buckets (when a name section is present):
                      arena-render json html-merge manifest style-css other-wire total (partitions wireOwn)
          data        segment count + each segment {index, offset (active only), bytes, sha256}
                      data_content_sha256  sha256 over the concatenated segment payloads
                      unicode_block {found, bytes, offset, segment_index, core_bytes, core_sha256, sha256, data_offset?}
                      unicode_data_bytes, wire_strings_bytes
          unicode_method  the content-signature method used to locate the unicode-table block

        --name-pairing wave-c (default) pairs code body i with the name entry at
        function index i (the wave-c §1.2 baseline pairing); function-index pairs
        code body i with the name at index (importedFunctions + i).
        --json prints the schema-1 object documented at the top of WasmAnatomy.swift.

        lean-symbol audit (the island plugin's host-only prefix gate):
          --lean-audit --symbols <nm-output-file|-> --product <name>
          [--unicode-free] [--json]
        classifies `llvm-nm --defined-only` output against the rule table in
        WebUIBuild/LeanSymbolAudit.swift; an enforced host-only hit exits 1.
        `--unicode-free` applies the conditional `unicode-table` row (only an
        opted-in product may carry zero unicode-table symbols).
        """)
    }

    /// splice out every custom section (id 0). custom sections — the name
    /// table browsers use for stack traces, DWARF, producers — are advisory;
    /// removing them shrinks the artifact and changes no execution semantics.
    /// non-custom sections are re-emitted verbatim, so all internal offsets
    /// (function/memory/type indices) stay valid.
    static func stripCustomSections(from bytes: [UInt8]) throws -> [UInt8] {
        var out = [UInt8](bytes[0 ..< 8])  // header: magic + version
        var i = 8
        while i < bytes.count {
            let sectionID = bytes[i]; i += 1
            let (size, afterSize) = try leb128(bytes, from: i)
            i = afterSize
            guard i + size <= bytes.count else {
                throw WebUIWasmToolError.truncatedSection
            }
            if sectionID != 0 {
                out.append(sectionID)
                appendLeb128(&out, size)
                out.append(contentsOf: bytes[i ..< i + size])
            }
            i += size
        }
        return out
    }

    /// decode an unsigned LEB128 from `bytes` at `from`; returns (value, index past the encoding).
    static func leb128(_ bytes: [UInt8], from start: Int) throws -> (Int, Int) {
        var result = 0
        var shift = 0
        var i = start
        while i < bytes.count {
            let b = bytes[i]; i += 1
            result |= Int(b & 0x7f) << shift
            if b & 0x80 == 0 { return (result, i) }
            shift += 7
            if shift > 63 { throw WebUIWasmToolError.badLeb128 }
        }
        throw WebUIWasmToolError.truncatedLeb128
    }

    static func appendLeb128(_ out: inout [UInt8], _ value: Int) {
        var v = value
        repeat {
            var b = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
        } while v != 0
    }

    /// lowercase hex sha-256 over the artifact bytes.
    static func sha256Hex(of bytes: [UInt8]) -> String {
        var hasher = RAW_sha256.Hasher()
        bytes.withUnsafeBytes { hasher.update($0) }
        var digest = [UInt8](repeating: 0, count: 32)
        let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return false }
            do {
                try hasher.finish(into: base)
                return true
            } catch {
                return false
            }
        }
        guard finished else { return "" }
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

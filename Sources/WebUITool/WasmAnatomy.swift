import Foundation
import WebUIBuild

// MARK: - island anatomy
//
// `WebUITool wasm --anatomy <wasm> [--json] [--name-pairing wave-c|function-index] [--capability-module <name>]`
//
// pure parsing over the artifact bytes: the section table, name-section attribution
// of code-body bytes, the wire-leaf family buckets, and the data section (segment
// hashes + the unicode-table block). the only process boundary is the shared gzip
// path (`WebUIBuild.gzip`), the same door the asset tool and the island plugin take.
//
// json schema (schema: 1) — one object per artifact:
//   schema, artifact, bytes, sha256, gz_bytes
//   sections: [{id, name, custom_name?, offset, size}]   (offset = payload start; size = payload bytes)
//   counts: {type, import, imported_functions, function, table, memory, global,
//            export, element, code_bodies, data_segments}
//   memory: {count, flags, min_pages, max_pages, min_bytes, max_bytes, limits?}
//   exports: [name...]   imports: ["module.field"...]
//   name_section: {present, module?, function_names, local_names}
//   code: {section_bytes, body_count, body_bytes}
//   name_pairing, classification_rule
//   attribution?: {wireOwn, wireSpec, stdlib, ownOwn, ownSpec, rt, libc_lbl, total}
//   family_rule, family_buckets?: {arena-render, json, html-merge, manifest, style-css, other-wire, total}
//   data: {section_bytes, segment_count, segment_bytes,
//          segments: [{index, offset?, bytes, sha256}], data_content_sha256,
//          unicode_block: {found, bytes, offset, segment_index, core_bytes, core_sha256, sha256, data_offset?},
//          unicode_data_bytes, wire_strings_bytes}
//   unicode_method
//
// attribution pairing: a wasm name section keys function names by function index,
// and the function index space is [imported functions..., defined functions...].
// `--name-pairing function-index` (correct) attributes code body i with the name
// at function index (importedFunctions + i). `--name-pairing wave-c` (default)
// pairs code body i with the name entry at index i (imports not subtracted) —
// the pairing the wave-c journal §1.2/§1.5/§1.6/§1.7 baseline was measured with,
// kept as the default so this tool reproduces those numbers byte-for-byte.

// MARK: - errors

// MARK: - byte reader

struct WasmByteReader {
    let bytes: [UInt8]
    var pos: Int

    init(_ bytes: [UInt8], at offset: Int) {
        self.bytes = bytes
        self.pos = offset
    }

    mutating func u8() throws -> UInt8 {
        guard pos < bytes.count else { throw WebUIWasmToolError.truncatedSection }
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func uleb() throws -> Int {
        let (value, next) = try WebUIWasmTool.leb128(bytes, from: pos)
        pos = next
        return value
    }

    mutating func sleb() throws -> Int {
        var result: Int64 = 0
        var shift: Int64 = 0
        while true {
            let b = try u8()
            if shift >= 64 { throw WebUIWasmToolError.badLeb128 }
            result |= Int64(b & 0x7f) << shift
            shift += 7
            if b & 0x80 == 0 {
                if shift < 64, (b & 0x40) != 0 {
                    result |= -(Int64(1) << shift)
                }
                return Int(result)
            }
            if shift > 63 { throw WebUIWasmToolError.badLeb128 }
        }
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, pos + count <= bytes.count else { throw WebUIWasmToolError.truncatedSection }
        pos += count
    }

    mutating func string() throws -> String {
        let length = try uleb()
        guard length >= 0, pos + length <= bytes.count else { throw WebUIWasmToolError.truncatedSection }
        let slice = bytes[pos ..< pos + length]
        pos += length
        return String(decoding: slice, as: UTF8.self)
    }
}

// MARK: - parsed model

struct WasmSectionRecord {
    let id: Int
    let name: String
    let customName: String?
    /// payload start (the byte after the size field).
    let offset: Int
    /// payload byte count.
    let size: Int
    var payloadStart: Int { offset }
    var payloadEnd: Int { offset + size }
}

struct WasmDataSegmentRecord {
    let index: Int
    let offset: Int?
    let bytes: Int
    let sha256: String
}

struct WasmUnicodeBlockRecord {
    let found: Bool
    let bytes: Int
    let offset: Int
    let segmentIndex: Int
    let coreBytes: Int
    let coreSHA256: String
    let sha256: String
    let dataOffset: Int?
}

struct WasmNameSectionRecord {
    var present = false
    var module: String?
    var functionNames: [Int: String] = [:]
    var functionNameCount = 0
    var localNameCount = 0
}

/// one memory entry from section 5: its limits flags, the minimum page count,
/// and the declared maximum (nil when the artifact declares no maximum).
struct WasmMemoryLimits {
    let flags: Int
    let minPages: Int
    let maxPages: Int?
}

enum WasmNamePairing: String {
    case waveC = "wave-c"
    case functionIndex = "function-index"
}

struct WasmAnatomyOptions {
    var pairing: WasmNamePairing = .waveC
    var capabilityModules: [String] = WasmAnatomyReport.defaultCapabilityModules
}

// MARK: - the anatomy report

struct WasmAnatomyReport {
    static let defaultCapabilityModules: [String] = [
        "WebUIChartSpec", "WebUICanvas", "WebUICanvaWorkspace", "WebUIWorkspaces",
        "WebUISignaturePad", "SpecCapabilities", "WebUIIslandFixtures",
    ]

    static let classificationRule = """
    bucket(name, capabilityModules): \
    no leading '$' (libc, .L* local labels, C runtime such as __stdio_write/dlmalloc/_swift_stdlib_*) -> libc_lbl; \
    else parse the embedded-swift module head (`$e<len><ident>`): \
    head == WebUIWire -> wireOwn; head == WebUIClientRuntime -> rt; head in capabilityModules -> ownOwn; \
    any other explicit module head (e.g. Synchronization) -> libc_lbl; \
    stdlib head (`$es`/`$eS`…, no explicit module ident): name contains WebUIWire -> wireSpec; \
    contains WebUIClientRuntime -> rt; contains a capability module -> ownSpec; else stdlib. \
    name pairing: wave-c = code body i takes the name entry at function index i (imports not subtracted, \
    the wave-c §1.2 baseline pairing); function-index = code body i takes the name at index (importedFunctions + i). \
    capabilityModules = [WebUIChartSpec, WebUICanvas, WebUICanvaWorkspace, WebUIWorkspaces, \
    WebUISignaturePad, SpecCapabilities, WebUIIslandFixtures] (+ any --capability-module).
    """

    static let familyRule = """
    over wireOwn function names, evaluated in this order on the raw name (substring match): \
    json: JSON; \
    html-merge: parseOpeningTag, serializeAttr, appendParsed, trimmingHTMLWhitespace, mergeAttributes, \
    mergeSmallBag, mergedAttributeText, parseAttributeString, appendSerializedAttr, writeOpenTag, \
    writeMergedAttributes, beginElement, endOpenTag, voidElement, wrapSpan, settlePendingAttributes, appendDirectAttribute; \
    manifest: DocumentManifest, IslandDescriptor, DiffExclusion, ProseGuard, DocumentAttributes; \
    style-css: StyleDecl, CSSRule, CSSProperty, ClassName, StyleToken, CascadeLayer, StyleHash, cssClass, Style; \
    arena-render: ViewNode, HTMLBuffer, ElementAttribute, Aria, HTMLEvent, PresenceAttribute, Tag, Element, \
    ArenaNode, ArenaChunk, DirectAttribute, RenderEnvironment, IDToken, ControlBinding, ControlClass, \
    InheritedStyleContext, TrustedSource, Span; \
    other-wire: anything else in wireOwn. bucket is advisory; the five named buckets plus other-wire partition wireOwn.
    """

    static let unicodeMethod = """
    the 74,628-byte libswiftUnicodeDataTables core is located by content: a 16-byte anchor match followed by \
    a full sha-256 compare of the 74,628-byte window (core_sha256). its extent is measured from the block start \
    to the end of the containing active data segment (the contiguous .rodata run): 74,628 base, 76,833 for the \
    unicode-rich islands (the extra contiguous table tail). wire_strings_bytes is the rodata prefix before \
    the block (segment-relative block offset). not found -> unicode_block.found=false, unicode_data_bytes=null.
    """

    let artifact: String
    let bytes: Int
    let sha256: String
    let gzBytes: Int?
    let sections: [WasmSectionRecord]
    let counts: [(String, Int)]
    let memoryLimits: [WasmMemoryLimits]
    let sectionSizes: [(String, Int)]
    let exports: [String]
    let imports: [String]
    let nameSection: WasmNameSectionRecord
    let codeSectionBytes: Int
    let codeBodies: [Int]
    let pairing: WasmNamePairing
    /// nil when no name section is present.
    let attribution: [(String, Int)]?
    let familyBuckets: [(String, Int)]?
    let dataSectionBytes: Int
    let dataSegments: [WasmDataSegmentRecord]
    let dataContentSHA256: String
    let unicodeBlock: WasmUnicodeBlockRecord
    let unicodeDataBytes: Int?
    let wireStringsBytes: Int?

    // MARK: analysis

    static func analyze(bytes rawBytes: [UInt8], artifact: String, options: WasmAnatomyOptions) throws -> WasmAnatomyReport {
        let bytes = try WebUIWasmTool.validateArtifactBytes(rawBytes)
        let sections = try parseSections(bytes)

        // counts + names from the individual sections
        var counts: [(String, Int)] = []
        var exports: [String] = []
        var imports: [String] = []
        var importedFunctions = 0
        var typeCount = 0
        var importCount = 0
        var functionCount = 0
        var tableCount = 0
        var memoryCount = 0
        var memoryLimits: [WasmMemoryLimits] = []
        var globalCount = 0
        var exportCount = 0
        var elementCount = 0
        var codeBodyCount = 0
        var dataSegmentCount = 0

        for section in sections {
            let reader = WasmByteReader(bytes, at: section.payloadStart)
            switch section.id {
            case 1:
                var r = reader
                typeCount = try r.uleb()
            case 2:
                var r = reader
                importCount = try r.uleb()
                importedFunctions = try parseImports(&r, count: importCount, into: &imports)
            case 3:
                var r = reader
                functionCount = try r.uleb()
            case 4:
                var r = reader
                tableCount = try r.uleb()
            case 5:
                var r = reader
                memoryCount = try r.uleb()
                for _ in 0 ..< memoryCount {
                    let flags = try r.uleb()
                    let minPages = try r.uleb()
                    var maxPages: Int?
                    if flags & 0x01 != 0 { maxPages = try r.uleb() }
                    memoryLimits.append(WasmMemoryLimits(flags: flags, minPages: minPages, maxPages: maxPages))
                }
            case 6:
                var r = reader
                globalCount = try r.uleb()
            case 7:
                var r = reader
                exportCount = try r.uleb()
                exports = try parseExports(&r, count: exportCount)
            case 9:
                var r = reader
                elementCount = try r.uleb()
            case 10:
                var r = reader
                codeBodyCount = try r.uleb()
            case 11:
                var r = reader
                dataSegmentCount = try r.uleb()
            default:
                break
            }
        }
        counts = [
            ("type", typeCount), ("import", importCount), ("imported_functions", importedFunctions),
            ("function", functionCount), ("table", tableCount), ("memory", memoryCount),
            ("global", globalCount), ("export", exportCount), ("element", elementCount),
            ("code_bodies", codeBodyCount), ("data_segments", dataSegmentCount),
        ]

        let nameSection = try parseNameSection(bytes, sections: sections)
        let code = try parseCodeSection(bytes, sections: sections)

        // payload byte size per section name (wave-c §1.1 reports these as the
        // type/import/function/export/code/data columns)
        var sectionSizes: [(String, Int)] = []
        var sizeByKey: [String: Int] = [:]
        for section in sections {
            let key = section.id == 0 ? (section.customName.map { "custom:\($0)" } ?? "custom") : section.name
            sizeByKey[key, default: 0] += section.size
        }
        var seen = Set<String>()
        for section in sections {
            let key = section.id == 0 ? (section.customName.map { "custom:\($0)" } ?? "custom") : section.name
            if seen.insert(key).inserted {
                sectionSizes.append((key, sizeByKey[key] ?? 0))
            }
        }

        // attribution (only when a name section is present)
        var attribution: [(String, Int)]?
        var familyBuckets: [(String, Int)]?
        if nameSection.present {
            let buckets = attribute(names: nameSection.functionNames, bodySizes: code.sizes,
                                    importedFunctions: importedFunctions,
                                    pairing: options.pairing,
                                    capabilityModules: options.capabilityModules)
            attribution = buckets
            familyBuckets = familyBucketsForWire(buckets: buckets, names: nameSection.functionNames,
                                                 bodySizes: code.sizes, importedFunctions: importedFunctions,
                                                 pairing: options.pairing,
                                                 capabilityModules: options.capabilityModules)
        }

        // data section
        let data = try parseDataSection(bytes, sections: sections)
        let content = dataSegmentsContent(bytes, sections: sections)
        let contentSHA = WebUIWasmTool.sha256Hex(of: content)
        let unicode = detectUnicode(bytes, sections: sections)

        let gzBytes = WebUIBuild.gzip(Data(bytes)).map { $0.count }

        return WasmAnatomyReport(
            artifact: artifact,
            bytes: bytes.count,
            sha256: WebUIWasmTool.sha256Hex(of: bytes),
            gzBytes: gzBytes,
            sections: sections,
            counts: counts,
            memoryLimits: memoryLimits,
            sectionSizes: sectionSizes,
            exports: exports,
            imports: imports,
            nameSection: nameSection,
            codeSectionBytes: code.sectionBytes,
            codeBodies: code.sizes,
            pairing: options.pairing,
            attribution: attribution,
            familyBuckets: familyBuckets,
            dataSectionBytes: data.sectionBytes,
            dataSegments: data.segments,
            dataContentSHA256: contentSHA,
            unicodeBlock: unicode.block,
            unicodeDataBytes: unicode.dataBytes,
            wireStringsBytes: unicode.wireStringsBytes
        )
    }

    // MARK: section table

    static func sectionName(_ id: Int) -> String {
        switch id {
        case 0: return "custom"
        case 1: return "type"
        case 2: return "import"
        case 3: return "function"
        case 4: return "table"
        case 5: return "memory"
        case 6: return "global"
        case 7: return "export"
        case 8: return "start"
        case 9: return "element"
        case 10: return "code"
        case 11: return "data"
        case 12: return "datacount"
        default: return "unknown-\(id)"
        }
    }

    static func parseSections(_ bytes: [UInt8]) throws -> [WasmSectionRecord] {
        var records: [WasmSectionRecord] = []
        var i = 8
        while i < bytes.count {
            let id = Int(bytes[i])
            i += 1
            let (size, afterSize) = try WebUIWasmTool.leb128(bytes, from: i)
            i = afterSize
            guard size >= 0, i + size <= bytes.count else { throw WebUIWasmToolError.truncatedSection }
            var customName: String?
            if id == 0 {
                var reader = WasmByteReader(bytes, at: i)
                customName = try reader.string()
                guard reader.pos <= i + size else { throw WebUIWasmToolError.malformed("custom section name runs past its payload") }
            }
            records.append(WasmSectionRecord(id: id, name: sectionName(id), customName: customName,
                                             offset: i, size: size))
            i += size
        }
        return records
    }

    // MARK: imports / exports

    static func parseImports(_ reader: inout WasmByteReader, count: Int, into pairs: inout [String]) throws -> Int {
        var functions = 0
        guard count >= 0, count <= reader.bytes.count else { throw WebUIWasmToolError.malformed("import count out of range") }
        for _ in 0 ..< count {
            let module = try reader.string()
            let field = try reader.string()
            let kind = try reader.u8()
            switch kind {
            case 0:
                functions += 1
                _ = try reader.uleb()
            case 1:
                _ = try reader.u8()
                try skipLimits(&reader)
            case 2:
                try skipLimits(&reader)
            case 3:
                _ = try reader.u8()
                _ = try reader.u8()
            default:
                throw WebUIWasmToolError.malformed("unknown import kind \(kind)")
            }
            pairs.append(module + "." + field)
        }
        return functions
    }

    static func skipLimits(_ reader: inout WasmByteReader) throws {
        let flags = try reader.uleb()
        _ = try reader.uleb()
        if flags & 0x01 != 0 { _ = try reader.uleb() }
    }

    static func parseExports(_ reader: inout WasmByteReader, count: Int) throws -> [String] {
        guard count >= 0, count <= reader.bytes.count else { throw WebUIWasmToolError.malformed("export count out of range") }
        var names: [String] = []
        names.reserveCapacity(count)
        for _ in 0 ..< count {
            let name = try reader.string()
            let kind = try reader.u8()
            guard kind <= 3 else { throw WebUIWasmToolError.malformed("unknown export kind \(kind)") }
            _ = try reader.uleb()
            names.append(name)
        }
        return names
    }

    // MARK: name section

    static func parseNameSection(_ bytes: [UInt8], sections: [WasmSectionRecord]) throws -> WasmNameSectionRecord {
        var info = WasmNameSectionRecord()
        for section in sections where section.id == 0 && section.customName == "name" {
            info.present = true
            var reader = WasmByteReader(bytes, at: section.payloadStart)
            _ = try reader.string()  // the custom section's own name ("name")
            let end = section.payloadEnd
            while reader.pos < end {
                let subID = try reader.u8()
                let size = try reader.uleb()
                let subStart = reader.pos
                guard size >= 0, subStart + size <= end else {
                    throw WebUIWasmToolError.malformed("name subsection \(subID) runs past the name section")
                }
                let subEnd = subStart + size
                switch subID {
                case 0:
                    info.module = try reader.string()
                case 1:
                    let count = try reader.uleb()
                    guard count >= 0, count <= bytes.count else {
                        throw WebUIWasmToolError.malformed("name function count out of range")
                    }
                    info.functionNameCount += count
                    for _ in 0 ..< count {
                        let index = try reader.uleb()
                        let name = try reader.string()
                        info.functionNames[index] = name
                    }
                case 2:
                    let count = try reader.uleb()
                    guard count >= 0, count <= bytes.count else {
                        throw WebUIWasmToolError.malformed("local name function count out of range")
                    }
                    for _ in 0 ..< count {
                        _ = try reader.uleb()  // function index
                        let locals = try reader.uleb()
                        guard locals >= 0, locals <= bytes.count else {
                            throw WebUIWasmToolError.malformed("local name count out of range")
                        }
                        for _ in 0 ..< locals {
                            _ = try reader.uleb()
                            _ = try reader.string()
                            info.localNameCount += 1
                        }
                    }
                default:
                    break
                }
                guard reader.pos <= subEnd else {
                    throw WebUIWasmToolError.malformed("name subsection \(subID) overran its size")
                }
                reader.pos = subEnd
            }
        }
        return info
    }

    // MARK: code section

    static func parseCodeSection(_ bytes: [UInt8], sections: [WasmSectionRecord]) throws -> (sectionBytes: Int, sizes: [Int]) {
        guard let section = sections.first(where: { $0.id == 10 }) else { return (0, []) }
        var reader = WasmByteReader(bytes, at: section.payloadStart)
        let count = try reader.uleb()
        guard count >= 0, count <= bytes.count else { throw WebUIWasmToolError.malformed("code body count out of range") }
        var sizes: [Int] = []
        sizes.reserveCapacity(count)
        for _ in 0 ..< count {
            let size = try reader.uleb()
            guard size >= 0 else { throw WebUIWasmToolError.malformed("negative code body size") }
            try reader.skip(size)
            sizes.append(size)
        }
        guard reader.pos <= section.payloadEnd else { throw WebUIWasmToolError.truncatedSection }
        return (section.size, sizes)
    }

    // MARK: attribution

    /// returns the embedded-swift module identifier that immediately follows `$e` as a
    /// length-prefixed token, or nil when the name carries no explicit module head
    /// (stdlib shorthand such as `$es`/`$eS…`).
    static func mangledHeadModule(_ name: String) -> String? {
        let u = Array(name.utf8)
        guard u.count > 3, u[0] == 0x24, u[1] == 0x65 else { return nil }  // "$e"
        var p = 2
        var length = 0
        var digits = 0
        while p < u.count, u[p] >= 0x30, u[p] <= 0x39 {
            if digits >= 5 { return nil }
            length = length * 10 + Int(u[p] - 0x30)
            p += 1
            digits += 1
        }
        guard digits > 0, length > 0, p + length <= u.count else { return nil }
        let first = u[p]
        let isAlpha = (first >= 0x41 && first <= 0x5a) || (first >= 0x61 && first <= 0x7a) || first == 0x5f
        guard isAlpha else { return nil }
        for k in p ..< (p + length) {
            let c = u[k]
            let ok = (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == 0x5f
            guard ok else { return nil }
        }
        return String(decoding: u[p ..< (p + length)], as: UTF8.self)
    }

    static let attributionBuckets = ["wireOwn", "wireSpec", "stdlib", "ownOwn", "ownSpec", "rt", "libc_lbl"]

    static func classify(_ name: String, capabilityModules: [String]) -> String {
        if !name.hasPrefix("$") { return "libc_lbl" }
        if let head = mangledHeadModule(name) {
            if head == "WebUIWire" { return "wireOwn" }
            if head == "WebUIClientRuntime" { return "rt" }
            if capabilityModules.contains(head) { return "ownOwn" }
            return "libc_lbl"
        }
        if name.contains("WebUIWire") { return "wireSpec" }
        if name.contains("WebUIClientRuntime") { return "rt" }
        if capabilityModules.contains(where: { name.contains($0) }) { return "ownSpec" }
        return "stdlib"
    }

    static func nameIndex(forBody i: Int, importedFunctions: Int, pairing: WasmNamePairing) -> Int {
        switch pairing {
        case .functionIndex: return importedFunctions + i
        case .waveC: return i
        }
    }

    static func attribute(names: [Int: String], bodySizes: [Int], importedFunctions: Int,
                          pairing: WasmNamePairing, capabilityModules: [String]) -> [(String, Int)] {
        var totals: [String: Int] = [:]
        var total = 0
        for (i, size) in bodySizes.enumerated() {
            let index = nameIndex(forBody: i, importedFunctions: importedFunctions, pairing: pairing)
            let name = names[index] ?? ""
            totals[classify(name, capabilityModules: capabilityModules), default: 0] += size
            total += size
        }
        var out: [(String, Int)] = attributionBuckets.map { ($0, totals[$0] ?? 0) }
        out.append(("total", total))
        return out
    }

    static let familyOrder = ["arena-render", "json", "html-merge", "manifest", "style-css", "other-wire"]

    static let familyKeywords: [(String, [String])] = [
        ("json", ["JSON"]),
        ("html-merge", [
            "parseOpeningTag", "serializeAttr", "appendParsed", "trimmingHTMLWhitespace", "mergeAttributes",
            "mergeSmallBag", "mergedAttributeText", "parseAttributeString", "appendSerializedAttr",
            "writeOpenTag", "writeMergedAttributes", "beginElement", "endOpenTag", "voidElement",
            "wrapSpan", "settlePendingAttributes", "appendDirectAttribute",
        ]),
        ("manifest", ["DocumentManifest", "IslandDescriptor", "DiffExclusion", "ProseGuard", "DocumentAttributes"]),
        ("style-css", ["StyleDecl", "CSSRule", "CSSProperty", "ClassName", "StyleToken", "CascadeLayer",
                       "StyleHash", "cssClass", "Style"]),
        ("arena-render", [
            "ViewNode", "HTMLBuffer", "ElementAttribute", "Aria", "HTMLEvent", "PresenceAttribute", "Tag",
            "Element", "ArenaNode", "ArenaChunk", "DirectAttribute", "RenderEnvironment", "IDToken",
            "ControlBinding", "ControlClass", "InheritedStyleContext", "TrustedSource", "Span",
        ]),
    ]

    static func wireFamily(_ name: String) -> String {
        for (family, keywords) in familyKeywords {
            for keyword in keywords where name.contains(keyword) {
                return family
            }
        }
        return "other-wire"
    }

    static func familyBucketsForWire(buckets: [(String, Int)], names: [Int: String], bodySizes: [Int],
                                     importedFunctions: Int, pairing: WasmNamePairing,
                                     capabilityModules: [String]) -> [(String, Int)] {
        var totals: [String: Int] = [:]
        var total = 0
        let caps = capabilityModules
        for (i, size) in bodySizes.enumerated() {
            let index = nameIndex(forBody: i, importedFunctions: importedFunctions, pairing: pairing)
            let name = names[index] ?? ""
            guard classify(name, capabilityModules: caps) == "wireOwn" else { continue }
            totals[wireFamily(name), default: 0] += size
            total += size
        }
        var out: [(String, Int)] = familyOrder.map { ($0, totals[$0] ?? 0) }
        out.append(("total", total))
        return out
    }

    // MARK: data section

    static func parseDataSection(_ bytes: [UInt8], sections: [WasmSectionRecord]) throws -> (sectionBytes: Int, segments: [WasmDataSegmentRecord]) {
        guard let section = sections.first(where: { $0.id == 11 }) else { return (0, []) }
        var reader = WasmByteReader(bytes, at: section.payloadStart)
        let count = try reader.uleb()
        guard count >= 0, count <= bytes.count else { throw WebUIWasmToolError.malformed("data segment count out of range") }
        var segments: [WasmDataSegmentRecord] = []
        for index in 0 ..< count {
            let flags = try reader.uleb()
            var offset: Int?
            switch flags {
            case 0:
                offset = try readOffsetExpression(&reader)
            case 1:
                offset = nil
            case 2:
                _ = try reader.uleb()
                offset = try readOffsetExpression(&reader)
            default:
                throw WebUIWasmToolError.malformed("unknown data segment flags \(flags)")
            }
            let length = try reader.uleb()
            guard length >= 0, reader.pos + length <= section.payloadEnd else { throw WebUIWasmToolError.truncatedSection }
            let payload = Array(reader.bytes[reader.pos ..< reader.pos + length])
            reader.pos += length
            segments.append(WasmDataSegmentRecord(index: index, offset: offset, bytes: length,
                                                  sha256: WebUIWasmTool.sha256Hex(of: payload)))
        }
        return (section.size, segments)
    }

    static func readOffsetExpression(_ reader: inout WasmByteReader) throws -> Int {
        var value: Int?
        while true {
            let op = try reader.u8()
            switch op {
            case 0x0b:  // end
                guard let v = value else { throw WebUIWasmToolError.malformed("empty data offset expression") }
                return v
            case 0x41:  // i32.const
                value = try reader.sleb()
            case 0x42:  // i64.const
                value = try reader.sleb()
            case 0x23:  // global.get
                let globalIndex = try reader.uleb()
                throw WebUIWasmToolError.malformed("data offset references global \(globalIndex) (not a static offset)")
            default:
                throw WebUIWasmToolError.malformed("unsupported data offset opcode 0x\(String(op, radix: 16))")
            }
        }
    }

    static func dataSegmentsContent(_ bytes: [UInt8], sections: [WasmSectionRecord]) -> [UInt8] {
        guard let section = sections.first(where: { $0.id == 11 }),
              let segments = try? parseRawSegments(bytes, section: section) else { return [] }
        var out: [UInt8] = []
        for segment in segments { out.append(contentsOf: segment) }
        return out
    }

    private static func parseRawSegments(_ bytes: [UInt8], section: WasmSectionRecord) throws -> [[UInt8]] {
        var reader = WasmByteReader(bytes, at: section.payloadStart)
        let count = try reader.uleb()
        var out: [[UInt8]] = []
        for _ in 0 ..< count {
            let flags = try reader.uleb()
            switch flags {
            case 0:
                _ = try readOffsetExpression(&reader)
            case 1:
                break
            case 2:
                _ = try reader.uleb()
                _ = try readOffsetExpression(&reader)
            default:
                throw WebUIWasmToolError.malformed("unknown data segment flags \(flags)")
            }
            let length = try reader.uleb()
            guard length >= 0, reader.pos + length <= section.payloadEnd else { throw WebUIWasmToolError.truncatedSection }
            out.append(Array(bytes[reader.pos ..< reader.pos + length]))
            reader.pos += length
        }
        return out
    }

    // MARK: unicode block detection

    /// the first 16 bytes of the libswiftUnicodeDataTables linked core (the embedded
    /// unicode tables block present in every island artifact).
    static let unicodeCoreAnchor: [UInt8] = [
        0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x00, 0xc0, 0x7e, 0xa1, 0x00, 0x00,
    ]
    static let unicodeCoreLength = 74_628
    static let unicodeCoreSHA256 = "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99"

    static func detectUnicode(_ bytes: [UInt8], sections: [WasmSectionRecord]) -> (block: WasmUnicodeBlockRecord, dataBytes: Int?, wireStringsBytes: Int?) {
        let notFound = WasmUnicodeBlockRecord(found: false, bytes: 0, offset: 0, segmentIndex: 0,
                                              coreBytes: unicodeCoreLength, coreSHA256: unicodeCoreSHA256,
                                              sha256: "", dataOffset: nil)
        guard let section = sections.first(where: { $0.id == 11 }),
              let segmentInfo = try? parseSegmentsWithRanges(bytes, section: section) else {
            return (notFound, nil, nil)
        }
        for info in segmentInfo {
            let payload = info.payload
            guard payload.count >= unicodeCoreLength else { continue }
            let anchor = unicodeCoreAnchor
            let limit = payload.count - unicodeCoreLength
            var offset = 0
            while offset <= limit {
                var matched = true
                for k in 0 ..< anchor.count where payload[offset + k] != anchor[k] {
                    matched = false
                    break
                }
                if matched {
                    let window = Array(payload[offset ..< offset + unicodeCoreLength])
                    if WebUIWasmTool.sha256Hex(of: window) == unicodeCoreSHA256 {
                        let extent = Array(payload[offset...])
                        let block = WasmUnicodeBlockRecord(
                            found: true,
                            bytes: extent.count,
                            offset: offset,
                            segmentIndex: info.index,
                            coreBytes: unicodeCoreLength,
                            coreSHA256: unicodeCoreSHA256,
                            sha256: WebUIWasmTool.sha256Hex(of: extent),
                            dataOffset: info.offset.map { $0 + offset }
                        )
                        return (block, extent.count, offset)
                    }
                }
                offset += 1
            }
        }
        return (notFound, nil, nil)
    }

    private static func parseSegmentsWithRanges(_ bytes: [UInt8], section: WasmSectionRecord) throws -> [(index: Int, offset: Int?, payload: [UInt8])] {
        var reader = WasmByteReader(bytes, at: section.payloadStart)
        let count = try reader.uleb()
        var out: [(index: Int, offset: Int?, payload: [UInt8])] = []
        for index in 0 ..< count {
            let flags = try reader.uleb()
            var offset: Int?
            switch flags {
            case 0:
                offset = try readOffsetExpression(&reader)
            case 1:
                break
            case 2:
                _ = try reader.uleb()
                offset = try readOffsetExpression(&reader)
            default:
                throw WebUIWasmToolError.malformed("unknown data segment flags \(flags)")
            }
            let length = try reader.uleb()
            guard length >= 0, reader.pos + length <= section.payloadEnd else { throw WebUIWasmToolError.truncatedSection }
            out.append((index, offset, Array(bytes[reader.pos ..< reader.pos + length])))
            reader.pos += length
        }
        return out
    }

    // MARK: - json

    func jsonString() -> String {
        var fields: [(String, AnatomyJSON)] = []
        fields.append(("schema", .int(1)))
        fields.append(("artifact", .string(artifact)))
        fields.append(("bytes", .int(bytes)))
        fields.append(("sha256", .string(sha256)))
        fields.append(("gz_bytes", gzBytes.map { .int($0) } ?? .null))

        fields.append(("sections", .array(sections.map { s in
            var entry: [(String, AnatomyJSON)] = [
                ("id", .int(s.id)), ("name", .string(s.name)),
            ]
            if let custom = s.customName { entry.append(("custom_name", .string(custom))) }
            entry.append(("offset", .int(s.offset)))
            entry.append(("size", .int(s.size)))
            return .object(entry)
        })))

        fields.append(("counts", .object(counts.map { ($0.0, .int($0.1)) })))
        let firstMemory = memoryLimits.first
        var memoryFields: [(String, AnatomyJSON)] = [
            ("count", .int(memoryLimits.count)),
            ("flags", firstMemory.map { .int($0.flags) } ?? .null),
            ("min_pages", firstMemory.map { .int($0.minPages) } ?? .null),
            ("max_pages", firstMemory?.maxPages.map { .int($0) } ?? .null),
            ("min_bytes", firstMemory.map { .int($0.minPages * 65536) } ?? .null),
            ("max_bytes", firstMemory?.maxPages.map { .int($0 * 65536) } ?? .null),
        ]
        if memoryLimits.count > 1 {
            memoryFields.append(("limits", .array(memoryLimits.map { limit in
                .object([
                    ("flags", .int(limit.flags)),
                    ("min_pages", .int(limit.minPages)),
                    ("max_pages", limit.maxPages.map { .int($0) } ?? .null),
                ])
            })))
        }
        fields.append(("memory", .object(memoryFields)))
        fields.append(("section_sizes", .object(sectionSizes.map { ($0.0, .int($0.1)) })))
        fields.append(("exports", .array(exports.map { .string($0) })))
        fields.append(("imports", .array(imports.map { .string($0) })))

        var nameFields: [(String, AnatomyJSON)] = [("present", .bool(nameSection.present))]
        if let module = nameSection.module { nameFields.append(("module", .string(module))) }
        nameFields.append(("function_names", .int(nameSection.functionNameCount)))
        nameFields.append(("local_names", .int(nameSection.localNameCount)))
        fields.append(("name_section", .object(nameFields)))

        fields.append(("code", .object([
            ("section_bytes", .int(codeSectionBytes)),
            ("body_count", .int(codeBodies.count)),
            ("body_bytes", .int(codeBodies.reduce(0, +))),
        ])))
        fields.append(("name_pairing", .string(pairing.rawValue)))
        fields.append(("classification_rule", .string(WasmAnatomyReport.classificationRule)))
        if let attribution {
            fields.append(("attribution", .object(attribution.map { ($0.0, .int($0.1)) })))
        }
        fields.append(("family_rule", .string(WasmAnatomyReport.familyRule)))
        if let familyBuckets {
            fields.append(("family_buckets", .object(familyBuckets.map { ($0.0, .int($0.1)) })))
        }

        var dataFields: [(String, AnatomyJSON)] = []
        dataFields.append(("section_bytes", .int(dataSectionBytes)))
        dataFields.append(("segment_count", .int(dataSegments.count)))
        dataFields.append(("segment_bytes", .int(dataSegments.reduce(0) { $0 + $1.bytes })))
        dataFields.append(("segments", .array(dataSegments.map { s in
            var entry: [(String, AnatomyJSON)] = [("index", .int(s.index))]
            if let offset = s.offset { entry.append(("offset", .int(offset))) }
            entry.append(("bytes", .int(s.bytes)))
            entry.append(("sha256", .string(s.sha256)))
            return .object(entry)
        })))
        dataFields.append(("data_content_sha256", .string(dataContentSHA256)))
        var blockFields: [(String, AnatomyJSON)] = [
            ("found", .bool(unicodeBlock.found)),
            ("bytes", .int(unicodeBlock.bytes)),
            ("offset", .int(unicodeBlock.offset)),
            ("segment_index", .int(unicodeBlock.segmentIndex)),
            ("core_bytes", .int(unicodeBlock.coreBytes)),
            ("core_sha256", .string(unicodeBlock.coreSHA256)),
            ("sha256", .string(unicodeBlock.sha256)),
        ]
        if let dataOffset = unicodeBlock.dataOffset { blockFields.append(("data_offset", .int(dataOffset))) }
        dataFields.append(("unicode_block", .object(blockFields)))
        dataFields.append(("unicode_data_bytes", unicodeDataBytes.map { .int($0) } ?? .null))
        dataFields.append(("wire_strings_bytes", wireStringsBytes.map { .int($0) } ?? .null))
        fields.append(("data", .object(dataFields)))
        fields.append(("unicode_method", .string(WasmAnatomyReport.unicodeMethod)))

        return AnatomyJSON.object(fields).render(indent: 0) + "\n"
    }

    // MARK: - human table

    func tableString() -> String {
        func pad(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
        }
        func lpad(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
        }
        var lines: [String] = []
        lines.append("artifact \(artifact)")
        lines.append("  bytes \(bytes)  sha256 \(sha256)  gz \(gzBytes.map(String.init) ?? "-")")
        lines.append("sections (\(sections.count)):")
        lines.append("  id  \(pad("name", 8))  \(pad("custom", 20))  \(lpad("offset", 9))  \(lpad("size", 9))")
        for s in sections {
            let custom = s.customName ?? ""
            lines.append("  \(lpad(String(s.id), 2))  \(pad(s.name, 8))  \(pad(custom, 20))  \(lpad(String(s.offset), 9))  \(lpad(String(s.size), 9))")
        }
        let countLine = counts.map { "\($0.0) \($0.1)" }.joined(separator: "  ")
        lines.append("counts: \(countLine)")
        if let memory = memoryLimits.first {
            let maxText = memory.maxPages.map(String.init) ?? "none"
            lines.append("memory: flags \(memory.flags)  min \(memory.minPages) pages (\(memory.minPages * 65536) B)  max \(maxText) pages\(memory.maxPages.map { " (\($0 * 65536) B)" } ?? "")")
        } else {
            lines.append("memory: none")
        }
        lines.append("section_sizes: \(sectionSizes.filter { !$0.0.hasPrefix("custom") }.map { "\($0.0) \($0.1)" }.joined(separator: "  "))")
        lines.append("exports: \(exports.joined(separator: ", "))")
        lines.append("imports: \(imports.count) (\(imports.prefix(4).joined(separator: ", "))\(imports.count > 4 ? ", …" : ""))")
        if nameSection.present {
            lines.append("name section: present  module \(nameSection.module ?? "-")  function names \(nameSection.functionNameCount)  local names \(nameSection.localNameCount)")
        } else {
            lines.append("name section: absent")
        }
        lines.append("code: \(codeBodies.count) bodies  \(codeBodies.reduce(0, +)) body bytes  (section \(codeSectionBytes) bytes)")
        lines.append("name pairing: \(pairing.rawValue)")
        if let attribution {
            lines.append("attribution:")
            for (bucket, value) in attribution {
                lines.append("  \(pad(bucket, 9))  \(lpad(String(value), 8))")
            }
        } else {
            lines.append("attribution: omitted (no name section)")
        }
        if let familyBuckets {
            lines.append("family buckets (wireOwn):")
            for (bucket, value) in familyBuckets {
                lines.append("  \(pad(bucket, 12))  \(lpad(String(value), 8))")
            }
        }
        lines.append("data: \(dataSegments.count) segments  \(dataSegments.reduce(0) { $0 + $1.bytes }) bytes  (section \(dataSectionBytes) bytes)")
        for s in dataSegments {
            let active = s.offset.map { "active offset \($0)" } ?? "passive"
            lines.append("  segment \(s.index): \(active)  bytes \(s.bytes)  sha256 \(s.sha256)")
        }
        lines.append("data_content_sha256: \(dataContentSHA256)")
        if unicodeBlock.found {
            lines.append("unicode block: found  bytes \(unicodeBlock.bytes)  offset \(unicodeBlock.offset) (segment \(unicodeBlock.segmentIndex))  sha256 \(unicodeBlock.sha256)")
            lines.append("unicode_data_bytes: \(unicodeDataBytes ?? 0)  wire_strings_bytes: \(wireStringsBytes ?? 0)")
        } else {
            lines.append("unicode block: not found  unicode_data_bytes: null")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - deterministic json value

indirect enum AnatomyJSON {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([AnatomyJSON])
    case object([(String, AnatomyJSON)])

    func render(indent: Int) -> String {
        let pad = String(repeating: " ", count: indent)
        let inner = String(repeating: " ", count: indent + 2)
        switch self {
        case .null: return "null"
        case .bool(let v): return v ? "true" : "false"
        case .int(let v): return String(v)
        case .string(let s): return AnatomyJSON.escape(s)
        case .array(let items):
            if items.isEmpty { return "[]" }
            let body = items.map { inner + $0.render(indent: indent + 2) }.joined(separator: ",\n")
            return "[\n" + body + "\n" + pad + "]"
        case .object(let pairs):
            if pairs.isEmpty { return "{}" }
            let body = pairs.map { inner + AnatomyJSON.escape($0.0) + ": " + $0.1.render(indent: indent + 2) }.joined(separator: ",\n")
            return "{\n" + body + "\n" + pad + "}"
        }
    }

    static func escape(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }
}

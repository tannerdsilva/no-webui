// the url door the typed attribute bag (`href`/`src`) sanitizes through.
//
// it lives in the markup leaf because `ElementAttribute.parsed()` is the one
// door every render path escapes at, and the leaf cannot reach `WebUICore`.

// MARK: - URL Sanitization
// the three unsafe schemes as one `0x00`-delimited byte table: a byte scan
// answers the scheme check without a `Set<String>` hash probe (String hashing
// walks the unicode normalization path, and every island reachable through
// `ElementAttribute.parsed()` calls `sanitizeURL`).
private let unsafeURLProtocolTable: StaticString = "javascript\0data\0vbscript"
private let urlForbiddenControlScalars: Set<UnicodeScalar> = {
    var set = Set<UnicodeScalar>()
    for value in 0x00...0x1F {
        if let scalar = UnicodeScalar(value) { set.insert(scalar) }
    }
    if let del = UnicodeScalar(0x7F) { set.insert(del) }
    return set
}()

// the browser strips ASCII whitespace and C0 control characters from a URL
// before parsing the scheme, so " javascript:" and "java\tscript:" both
// execute as javascript. strip the same set here so the scheme check sees
// what the browser would see.
//
// spaces are the exception: the browser *trims* them at the ends and keeps
// them in the middle, where they are ordinary url content that the parser
// percent-encodes later. stripping them everywhere turned `?q=hello world`
// into `?q=helloworld` — a silently wrong destination — so trimming is a
// separate step from the control-character filter.
private func normalizedURLString(_ url: String) -> String {
    let filtered = String(String.UnicodeScalarView(
        url.unicodeScalars.filter { !urlForbiddenControlScalars.contains($0) }
    ))
    var trimmed = Substring(filtered)
    while trimmed.first == " " { trimmed = trimmed.dropFirst() }
    while trimmed.last == " " { trimmed = trimmed.dropLast() }
    return String(trimmed)
}

public func sanitizeURL(_ url: String) -> String? {
    let normalized = normalizedURLString(url)
    guard let colonIndex = normalized.firstIndex(of: ":") else { return normalized }
    let scheme = String(normalized[normalized.startIndex..<colonIndex]).lowercased()
    guard !wireTableContains(unsafeURLProtocolTable, scheme) else { return nil }
    return normalized
}


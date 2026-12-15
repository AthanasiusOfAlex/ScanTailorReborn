import Foundation

/// Why `PDFImageStreamRewriter` left a file as it was.
public struct PDFImageRewriteError: Error, Sendable, Equatable, CustomStringConvertible {
    public let reason: String

    public init(reason: String) {
        self.reason = reason
    }

    public var description: String { reason }
}

/// Replaces the one page image of each page of a Quartz-written PDF with a JBIG2 stream.
///
/// Quartz chooses the compression of the images it draws itself (Flate for 1-bit images). This rewriter
/// takes the finished file and swaps each page's image stream for a lossless JBIG2 one, keeping every
/// other object byte for byte under its old number, so the text layer, the fonts and the page boxes are
/// those Quartz wrote.
///
/// It handles only what Quartz writes: a classic cross-reference table without object streams,
/// incremental updates or encryption, and pages that each draw exactly one 1-bit image XObject.
/// Anything else makes it throw, and a throw never touches the original file: the new file is written
/// to a temporary sibling and moved over the original only once it is complete.
public enum PDFImageStreamRewriter {

    /// The new image of one page.
    public struct Replacement: Sendable, Equatable {
        /// An embedded JBIG2 stream (page information and generic region segments; see
        /// `JBIG2GenericRegionEncoder`).
        public var data: Data
        public var width: Int
        public var height: Int

        public init(data: Data, width: Int, height: Int) {
            self.data = data
            self.width = width
            self.height = height
        }
    }

    /// Rewrites the PDF at `url` with `replacements[i]` as the image of page `i + 1`.
    /// - Throws: `PDFImageRewriteError` on any structure it does not expect, on a page whose image does
    ///   not match its replacement, and on any I/O error. The file at `url` is then unchanged.
    public static func rewrite(fileAt url: URL, replacements: [Replacement]) throws(PDFImageRewriteError) {
        do {
            // Mapped, not read: a book's PDF can be large, and only small parts of it are parsed.
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws in
                var rewriter = try Rewriter(bytes: bytes)
                try rewriter.write(replacements: replacements, to: url)
            }
        } catch let error as PDFImageRewriteError {
            throw error
        } catch {
            throw PDFImageRewriteError(reason: "I/O error: \(error.localizedDescription)")
        }
    }
}

// MARK: - Values

/// A parsed PDF object. Streams are represented by their dictionary only.
private indirect enum PDFValue: Equatable {
    case null
    case bool(Bool)
    case integer(Int)
    case real(Double)
    case name(String)
    case string([UInt8])
    case array([PDFValue])
    case dictionary([String: PDFValue])
    case reference(Int, Int)

    var dictionary: [String: PDFValue]? {
        if case .dictionary(let value) = self { return value }
        return nil
    }

    /// Every indirect reference inside this value.
    func collectReferences(into references: inout [Int]) {
        switch self {
        case .reference(let number, _):
            references.append(number)
        case .array(let items):
            for item in items { item.collectReferences(into: &references) }
        case .dictionary(let entries):
            for value in entries.values { value.collectReferences(into: &references) }
        default:
            break
        }
    }

    /// PDF syntax for the values a trailer carries over (numbers, references, strings, arrays, names).
    var serialized: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .integer(let value): return String(value)
        case .real(let value): return String(value)
        case .name(let value): return "/" + value
        case .string(let bytes): return "<" + bytes.map { String(format: "%02x", $0) }.joined() + ">"
        case .array(let items): return "[ " + items.map(\.serialized).joined(separator: " ") + " ]"
        case .dictionary(let entries):
            return "<< " + entries.keys.sorted().map { "/\($0) \(entries[$0]!.serialized)" }.joined(separator: " ") + " >>"
        case .reference(let number, let generation): return "\(number) \(generation) R"
        }
    }
}

private func fail(_ reason: String) -> PDFImageRewriteError {
    PDFImageRewriteError(reason: reason)
}

// MARK: - Lexer and parser

/// A cursor over the file's bytes that reads PDF tokens and values (ISO 32000-1, 7.2 and 7.3).
private struct PDFLexer {
    let bytes: UnsafeRawBufferPointer
    var position: Int

    var atEnd: Bool { position >= bytes.count }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x00 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D || byte == 0x20
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "["),
             UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"), UInt8(ascii: "%"):
            return true
        default:
            return false
        }
    }

    func peek(_ offset: Int = 0) -> UInt8? {
        let index = position + offset
        return index < bytes.count ? bytes[index] : nil
    }

    mutating func skipWhitespaceAndComments() {
        while let byte = peek() {
            if Self.isWhitespace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while let next = peek(), next != 0x0A, next != 0x0D { position += 1 }
            } else {
                return
            }
        }
    }

    /// The next run of regular characters (a keyword or a number); empty at a delimiter.
    mutating func regularToken() -> String {
        skipWhitespaceAndComments()
        let start = position
        while let byte = peek(), !Self.isWhitespace(byte), !Self.isDelimiter(byte) { position += 1 }
        return String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<position]), as: UTF8.self)
    }

    mutating func expectKeyword(_ keyword: String) throws(PDFImageRewriteError) {
        let at = position
        let token = regularToken()
        guard token == keyword else { throw fail("expected '\(keyword)' at byte \(at), found '\(token.prefix(20))'") }
    }

    mutating func integer() throws(PDFImageRewriteError) -> Int {
        let at = position
        let token = regularToken()
        guard let value = Int(token) else { throw fail("expected an integer at byte \(at), found '\(token.prefix(20))'") }
        return value
    }

    /// Parses one value. Depth is limited, so a malformed file cannot exhaust the stack.
    mutating func value(depth: Int = 0) throws(PDFImageRewriteError) -> PDFValue {
        guard depth < 64 else { throw fail("objects nested too deeply at byte \(position)") }
        skipWhitespaceAndComments()
        guard let byte = peek() else { throw fail("unexpected end of file") }
        switch byte {
        case UInt8(ascii: "/"):
            position += 1
            return .name(nameBody())
        case UInt8(ascii: "<"):
            if peek(1) == UInt8(ascii: "<") {
                position += 2
                var entries: [String: PDFValue] = [:]
                while true {
                    skipWhitespaceAndComments()
                    guard let next = peek() else { throw fail("unterminated dictionary") }
                    if next == UInt8(ascii: ">") {
                        guard peek(1) == UInt8(ascii: ">") else { throw fail("malformed dictionary end at byte \(position)") }
                        position += 2
                        return .dictionary(entries)
                    }
                    guard next == UInt8(ascii: "/") else { throw fail("dictionary key is not a name at byte \(position)") }
                    position += 1
                    let key = nameBody()
                    entries[key] = try value(depth: depth + 1)
                }
            }
            position += 1
            return .string(try hexStringBody())
        case UInt8(ascii: "("):
            position += 1
            return .string(try literalStringBody())
        case UInt8(ascii: "["):
            position += 1
            var items: [PDFValue] = []
            while true {
                skipWhitespaceAndComments()
                guard let next = peek() else { throw fail("unterminated array") }
                if next == UInt8(ascii: "]") {
                    position += 1
                    return .array(items)
                }
                items.append(try value(depth: depth + 1))
            }
        default:
            let at = position
            let token = regularToken()
            switch token {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            case "": throw fail("unexpected character at byte \(at)")
            default: break
            }
            if let number = Int(token) {
                // "n g R" is a reference; otherwise put back what was read after the number.
                let afterNumber = position
                let second = regularToken()
                if let generation = Int(second), number >= 0, generation >= 0 {
                    let third = regularToken()
                    if third == "R" { return .reference(number, generation) }
                }
                position = afterNumber
                return .integer(number)
            }
            if let real = Double(token) { return .real(real) }
            throw fail("unexpected token '\(token.prefix(20))' at byte \(at)")
        }
    }

    private mutating func nameBody() -> String {
        var name: [UInt8] = []
        while let byte = peek(), !Self.isWhitespace(byte), !Self.isDelimiter(byte) {
            if byte == UInt8(ascii: "#"), let high = peek(1).flatMap(Self.hexDigit), let low = peek(2).flatMap(Self.hexDigit) {
                name.append(high << 4 | low)
                position += 3
            } else {
                name.append(byte)
                position += 1
            }
        }
        return String(decoding: name, as: UTF8.self)
    }

    private static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    private mutating func hexStringBody() throws(PDFImageRewriteError) -> [UInt8] {
        var digits: [UInt8] = []
        while true {
            guard let byte = peek() else { throw fail("unterminated hex string") }
            position += 1
            if byte == UInt8(ascii: ">") { break }
            if Self.isWhitespace(byte) { continue }
            guard let digit = Self.hexDigit(byte) else { throw fail("bad hex string at byte \(position - 1)") }
            digits.append(digit)
        }
        if digits.count % 2 == 1 { digits.append(0) }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }

    private mutating func literalStringBody() throws(PDFImageRewriteError) -> [UInt8] {
        var result: [UInt8] = []
        var depth = 1
        while true {
            guard let byte = peek() else { throw fail("unterminated string") }
            position += 1
            switch byte {
            case UInt8(ascii: "\\"):
                guard let escaped = peek() else { throw fail("unterminated string") }
                position += 1
                switch escaped {
                case UInt8(ascii: "n"): result.append(0x0A)
                case UInt8(ascii: "r"): result.append(0x0D)
                case UInt8(ascii: "t"): result.append(0x09)
                case UInt8(ascii: "b"): result.append(0x08)
                case UInt8(ascii: "f"): result.append(0x0C)
                case UInt8(ascii: "0")...UInt8(ascii: "7"):
                    var code = Int(escaped - UInt8(ascii: "0"))
                    for _ in 0..<2 {
                        guard let next = peek(), next >= UInt8(ascii: "0"), next <= UInt8(ascii: "7") else { break }
                        code = code * 8 + Int(next - UInt8(ascii: "0"))
                        position += 1
                    }
                    result.append(UInt8(truncatingIfNeeded: code))
                case 0x0D:
                    if peek() == 0x0A { position += 1 }
                case 0x0A:
                    break
                default:
                    result.append(escaped)
                }
            case UInt8(ascii: "("):
                depth += 1
                result.append(byte)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return result }
                result.append(byte)
            default:
                result.append(byte)
            }
        }
    }
}

// MARK: - Rewriter

private struct Rewriter {
    let bytes: UnsafeRawBufferPointer

    /// In-use objects of the cross-reference table: number → (offset, generation).
    var inUse: [Int: (offset: Int, generation: Int)] = [:]
    /// Free entries of the table: number → generation.
    var free: [Int: Int] = [:]
    /// Entries marked in use whose offset does not hold that object's "N G obj": number → generation.
    /// Quartz sometimes writes such an entry at offset 0 for an object it never wrote. Nothing may need
    /// them (a reference to one throws); the new table lists them as free.
    var missing: [Int: Int] = [:]
    let trailer: [String: PDFValue]
    let xrefOffset: Int
    /// Parsed objects (streams: their dictionary), filled on demand.
    var cache: [Int: (value: PDFValue, isStream: Bool)] = [:]

    init(bytes: UnsafeRawBufferPointer) throws(PDFImageRewriteError) {
        self.bytes = bytes
        guard bytes.count > 32, bytes.starts(with: Array("%PDF-".utf8)) else { throw fail("not a PDF file (no %PDF- header)") }

        // startxref: the last occurrence, near the end of the file.
        let tailStart = max(0, bytes.count - 1024)
        guard let marker = Self.lastRange(of: Array("startxref".utf8), in: bytes, from: tailStart) else {
            throw fail("no startxref")
        }
        var scanner = PDFLexer(bytes: bytes, position: marker + 9)
        let offset = try scanner.integer()
        guard offset > 0 && offset < bytes.count else { throw fail("startxref \(offset) is outside the file") }
        xrefOffset = offset

        // The classic table: "xref", subsections of "first count" and 20-byte entries, "trailer" and its
        // dictionary. A cross-reference stream (PDF 1.5) is not handled.
        scanner.position = offset
        let at = scanner.position
        guard scanner.regularToken() == "xref" else { throw fail("no classic cross-reference table at byte \(at)") }
        while true {
            let save = scanner.position
            let token = scanner.regularToken()
            if token == "trailer" { break }
            scanner.position = save
            let first = try scanner.integer()
            let count = try scanner.integer()
            guard first >= 0, count >= 0, count < 10_000_000 else { throw fail("bad cross-reference subsection") }
            for number in first..<(first + count) {
                let entryOffset = try scanner.integer()
                let generation = try scanner.integer()
                let kind = scanner.regularToken()
                switch kind {
                case "n":
                    if Self.holdsObjectHeader(bytes, at: entryOffset, number: number, generation: generation) {
                        inUse[number] = (entryOffset, generation)
                        missing[number] = nil
                    } else {
                        missing[number] = generation
                        inUse[number] = nil
                    }
                    free[number] = nil
                case "f":
                    free[number] = generation
                    inUse[number] = nil
                    missing[number] = nil
                default:
                    throw fail("bad cross-reference entry for object \(number)")
                }
            }
        }
        guard case .dictionary(let trailerDictionary) = try scanner.value() else { throw fail("trailer is not a dictionary") }
        trailer = trailerDictionary
        for key in ["Prev", "XRefStm", "Encrypt"] where trailer[key] != nil {
            throw fail("the trailer has /\(key), which this rewriter does not handle")
        }
        guard case .reference = trailer["Root"] else { throw fail("the trailer has no /Root") }
        guard case .integer = trailer["Size"] else { throw fail("the trailer has no /Size") }
    }

    /// Whether `offset` lies in the file and starts with "number generation obj".
    private static func holdsObjectHeader(_ bytes: UnsafeRawBufferPointer, at offset: Int, number: Int, generation: Int) -> Bool {
        guard offset > 0, offset < bytes.count else { return false }
        var scanner = PDFLexer(bytes: bytes, position: offset)
        guard let foundNumber = try? scanner.integer(), let foundGeneration = try? scanner.integer() else { return false }
        return foundNumber == number && foundGeneration == generation && scanner.regularToken() == "obj"
    }

    /// Throws if `number` is an in-use entry that points nowhere: something needs an object the file lacks.
    func requirePresent(_ number: Int) throws(PDFImageRewriteError) {
        if missing[number] != nil {
            throw fail("object \(number) is needed, but its cross-reference entry does not point at it")
        }
    }

    private static func lastRange(of pattern: [UInt8], in bytes: UnsafeRawBufferPointer, from start: Int) -> Int? {
        var index = bytes.count - pattern.count
        while index >= start {
            var matches = true
            for k in 0..<pattern.count where bytes[index + k] != pattern[k] {
                matches = false
                break
            }
            if matches { return index }
            index -= 1
        }
        return nil
    }

    // MARK: Objects

    /// The value of object `number` (a stream's dictionary for a stream).
    mutating func object(_ number: Int) throws(PDFImageRewriteError) -> (value: PDFValue, isStream: Bool) {
        if let cached = cache[number] { return cached }
        try requirePresent(number)
        guard let entry = inUse[number] else { throw fail("object \(number) is not in the cross-reference table") }
        var scanner = PDFLexer(bytes: bytes, position: entry.offset)
        let foundNumber = try scanner.integer()
        let foundGeneration = try scanner.integer()
        guard foundNumber == number, foundGeneration == entry.generation else {
            throw fail("the cross-reference table points object \(number) at object \(foundNumber) \(foundGeneration)")
        }
        try scanner.expectKeyword("obj")
        let value = try scanner.value()
        let save = scanner.position
        let isStream = scanner.regularToken() == "stream"
        scanner.position = save
        let result = (value, isStream)
        cache[number] = result
        return result
    }

    /// `value`, or the object it refers to.
    mutating func resolve(_ value: PDFValue?) throws(PDFImageRewriteError) -> PDFValue? {
        guard let value else { return nil }
        if case .reference(let number, _) = value {
            try requirePresent(number)
            // A reference to a free or absent object is null (ISO 32000-1, 7.3.10).
            guard inUse[number] != nil else { return .null }
            return try object(number).value
        }
        return value
    }

    mutating func resolvedInteger(_ value: PDFValue?) throws(PDFImageRewriteError) -> Int? {
        if case .integer(let number) = try resolve(value) { return number }
        return nil
    }

    /// The byte range to copy for object `number`: from its "N G obj" to the end of its "endobj".
    func copyRange(of number: Int, boundaries: [Int]) throws(PDFImageRewriteError) -> Range<Int> {
        guard let start = inUse[number]?.offset else { throw fail("object \(number) is not in use") }
        // The next object or the cross-reference table, whichever comes first after this object.
        var low = 0
        var high = boundaries.count
        while low < high {
            let mid = (low + high) / 2
            if boundaries[mid] <= start { low = mid + 1 } else { high = mid }
        }
        let limit = low < boundaries.count ? boundaries[low] : bytes.count
        let keyword = Array("endobj".utf8)
        guard let end = Self.lastRange(of: keyword, in: UnsafeRawBufferPointer(rebasing: bytes[0..<limit]), from: start) else {
            throw fail("object \(number) has no endobj before byte \(limit)")
        }
        return start..<(end + keyword.count)
    }

    // MARK: Pages

    /// The pages in order, each with its resources (inherited from the page tree where the page has none).
    mutating func pages() throws(PDFImageRewriteError) -> [(number: Int, resources: PDFValue?)] {
        guard let catalog = try resolve(trailer["Root"])?.dictionary else { throw fail("the catalog is not a dictionary") }
        guard case .reference(let root, _) = catalog["Pages"] else { throw fail("the catalog has no /Pages reference") }
        var result: [(Int, PDFValue?)] = []
        var visited: Set<Int> = []
        try walk(root, inherited: nil, visited: &visited, into: &result)
        return result
    }

    private mutating func walk(
        _ number: Int,
        inherited: PDFValue?,
        visited: inout Set<Int>,
        into result: inout [(Int, PDFValue?)]
    ) throws(PDFImageRewriteError) {
        guard visited.insert(number).inserted else { throw fail("the page tree visits object \(number) twice") }
        guard let node = try object(number).value.dictionary else { throw fail("page tree node \(number) is not a dictionary") }
        let resources = node["Resources"] ?? inherited
        switch node["Type"] {
        case .name("Pages"):
            guard case .array(let kids) = try resolve(node["Kids"]) else { throw fail("page tree node \(number) has no /Kids") }
            for kid in kids {
                guard case .reference(let kidNumber, _) = kid else { throw fail("a kid of page tree node \(number) is not a reference") }
                try walk(kidNumber, inherited: resources, visited: &visited, into: &result)
            }
        case .name("Page"):
            result.append((number, resources))
        default:
            throw fail("page tree node \(number) is neither /Pages nor /Page")
        }
    }

    /// The object number of the page's only XObject, which must be a 1-bit image of the replacement's size.
    mutating func imageObject(ofPage page: Int, resources: PDFValue?, replacement: PDFImageStreamRewriter.Replacement) throws(PDFImageRewriteError) -> Int {
        guard let resourceDictionary = try resolve(resources)?.dictionary else { throw fail("page object \(page) has no resources") }
        guard let xObjects = try resolve(resourceDictionary["XObject"])?.dictionary else { throw fail("page object \(page) has no /XObject resources") }
        guard xObjects.count == 1, case .reference(let number, _) = xObjects.values.first! else {
            throw fail("page object \(page) has \(xObjects.count) XObjects; exactly one image is expected")
        }
        let image = try object(number)
        guard image.isStream, let info = image.value.dictionary, info["Subtype"] == .name("Image") else {
            throw fail("the XObject of page object \(page) is not an image")
        }
        let width = try resolvedInteger(info["Width"])
        let height = try resolvedInteger(info["Height"])
        let bits = try resolvedInteger(info["BitsPerComponent"])
        guard width == replacement.width, height == replacement.height, bits == 1 else {
            throw fail("the image of page object \(page) is \(width ?? -1)×\(height ?? -1) at \(bits ?? -1) bit(s); expected \(replacement.width)×\(replacement.height) at 1 bit")
        }
        for key in ["ImageMask", "Mask", "SMask"] where info[key] != nil && info[key] != .bool(false) {
            throw fail("the image of page object \(page) has /\(key)")
        }
        return number
    }

    /// Objects reachable from the trailer, where `replaced` objects refer to nothing.
    mutating func reachable(skippingReferencesOf replaced: Set<Int>) throws(PDFImageRewriteError) -> Set<Int> {
        var seen: Set<Int> = []
        var pending: [Int] = []
        PDFValue.dictionary(trailer).collectReferences(into: &pending)
        while let number = pending.popLast() {
            try requirePresent(number)
            guard inUse[number] != nil, seen.insert(number).inserted else { continue }
            if replaced.contains(number) { continue }
            try object(number).value.collectReferences(into: &pending)
        }
        return seen
    }

    // MARK: Writing

    mutating func write(replacements: [PDFImageStreamRewriter.Replacement], to destination: URL) throws {
        let pageList = try pages()
        guard pageList.count == replacements.count else {
            throw fail("the PDF has \(pageList.count) page(s) but \(replacements.count) replacement image(s) were given")
        }
        var imageReplacement: [Int: PDFImageStreamRewriter.Replacement] = [:]
        for (index, page) in pageList.enumerated() {
            let replacement = replacements[index]
            let number = try imageObject(ofPage: page.number, resources: page.resources, replacement: replacement)
            if let earlier = imageReplacement[number], earlier != replacement {
                throw fail("pages share image object \(number) but their replacements differ")
            }
            imageReplacement[number] = replacement
        }

        // Objects that only the replaced images used (their /Length objects, the ICC profile once no
        // image uses it) are no longer reachable and become free entries. Objects that were not
        // reachable before are kept as they are.
        let before = try reachable(skippingReferencesOf: [])
        let after = try reachable(skippingReferencesOf: Set(imageReplacement.keys))
        let dropped = before.subtracting(after)

        guard case .integer(let declaredSize) = trailer["Size"] else { throw fail("the trailer has no /Size") }
        let size = max(declaredSize, (inUse.keys.max() ?? 0) + 1)
        let boundaries = (inUse.values.map(\.offset) + [xrefOffset]).sorted()
        let order = inUse.keys.sorted { inUse[$0]!.offset < inUse[$1]!.offset }

        // Check every object's extent before anything is written.
        var ranges: [Int: Range<Int>] = [:]
        for number in order where !dropped.contains(number) && imageReplacement[number] == nil {
            ranges[number] = try copyRange(of: number, boundaries: boundaries)
        }

        // A symbolic link stays a link: its target is the file replaced, so the temporary file goes beside the target.
        let target = destination.resolvingSymlinksInPath()
        let directory = target.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw fail("cannot create \(temporary.path)")
        }
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: temporary) } }

        let handle = try FileHandle(forWritingTo: temporary)
        var output = BufferedOutput(handle: handle)
        do {
            output.append(Data("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8))
            var newOffsets: [Int: Int] = [:]
            for number in order where !dropped.contains(number) {
                let generation = inUse[number]!.generation
                newOffsets[number] = output.count
                if let replacement = imageReplacement[number] {
                    output.append(Data("""
                    \(number) \(generation) obj
                    << /Type /XObject /Subtype /Image /Width \(replacement.width) /Height \(replacement.height) \
                    /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode /Length \(replacement.data.count) >>
                    stream\n
                    """.utf8))
                    output.append(replacement.data)
                    output.append(Data("\nendstream\nendobj\n".utf8))
                } else {
                    let range = ranges[number]!
                    // A view of the mapped file, not a copy.
                    output.append(Data(
                        bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress! + range.lowerBound),
                        count: range.count,
                        deallocator: .none
                    ))
                    output.append(Data("\n".utf8))
                }
            }

            // The cross-reference table: one section, every number below /Size; free entries chained.
            let xref = output.count
            var freeNumbers: [Int] = []
            for number in 0..<size where newOffsets[number] == nil { freeNumbers.append(number) }
            var nextFree: [Int: Int] = [:]
            for (index, number) in freeNumbers.enumerated() {
                nextFree[number] = index + 1 < freeNumbers.count ? freeNumbers[index + 1] : 0
            }
            var table = "xref\n0 \(size)\n"
            table.reserveCapacity(20 * size + 32)
            for number in 0..<size {
                if let offset = newOffsets[number] {
                    table += try xrefEntry(offset, inUse[number]!.generation, "n")
                } else {
                    let generation: Int
                    if number == 0 {
                        generation = 65535
                    } else if let old = inUse[number] {
                        generation = min(65535, old.generation + 1) // freed now
                    } else {
                        generation = free[number] ?? missing[number] ?? 0
                    }
                    table += try xrefEntry(nextFree[number]!, generation, "f")
                }
            }
            var trailerText = "trailer\n<< /Size \(size) /Root \(trailer["Root"]!.serialized)"
            if let info = trailer["Info"] { trailerText += " /Info \(info.serialized)" }
            if let id = trailer["ID"] { trailerText += " /ID \(id.serialized)" }
            trailerText += " >>\nstartxref\n\(xref)\n%%EOF\n"
            output.append(Data(table.utf8))
            output.append(Data(trailerText.utf8))
            try output.flush()
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }

        // Only a complete file replaces the original, in one step.
        guard rename(temporary.path, target.path) == 0 else {
            throw fail("cannot move the rewritten PDF into place: \(String(cString: strerror(errno)))")
        }
        finished = true
    }
}

/// One 20-byte cross-reference entry: a 10-digit offset (or next free number), a 5-digit generation, the
/// kind. The digits are padded here rather than by `%010d`, whose `Int32` argument would garble offsets
/// past 2 GB; a value that needs more than 10 digits cannot be written and throws.
private func xrefEntry(_ value: Int, _ generation: Int, _ kind: Character) throws(PDFImageRewriteError) -> String {
    func padded(_ number: Int, to width: Int) throws(PDFImageRewriteError) -> String {
        let digits = String(number)
        guard number >= 0, digits.count <= width else {
            throw fail("\(number) does not fit the \(width) digits of a cross-reference entry")
        }
        return String(repeating: "0", count: width - digits.count) + digits
    }
    return "\(try padded(value, to: 10)) \(try padded(generation, to: 5)) \(kind) \n"
}

/// Collects small writes and passes large ones straight through, counting the bytes written.
private struct BufferedOutput {
    let handle: FileHandle
    private(set) var count = 0
    private var buffer = Data()
    private var error: Error?

    init(handle: FileHandle) {
        self.handle = handle
        buffer.reserveCapacity(1 << 20)
    }

    mutating func append(_ data: Data) {
        count += data.count
        guard error == nil else { return }
        if data.count >= 1 << 16 {
            flushBuffer()
            do { try handle.write(contentsOf: data) } catch { self.error = error }
        } else {
            buffer.append(data)
            if buffer.count >= 1 << 20 { flushBuffer() }
        }
    }

    private mutating func flushBuffer() {
        guard !buffer.isEmpty, error == nil else { return }
        do { try handle.write(contentsOf: buffer) } catch { self.error = error }
        buffer.removeAll(keepingCapacity: true)
    }

    mutating func flush() throws {
        flushBuffer()
        if let error { throw error }
    }
}

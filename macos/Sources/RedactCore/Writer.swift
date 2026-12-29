import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes our PDF by hand, so that every byte in it is known. `Audit` reads it back byte by byte.
/// One object after the other: the catalogue, one empty font when there are words, and for each page the page, its words and its picture.
final class PDFWriter {
    private let file: FileHandle
    private var at = 0, places: [Int: Int] = [:], pages: [Int] = []
    private let hasWords: Bool

    static let head = Data("%PDF-1.7\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 0x0A])

    init(_ f: FileHandle, hasWords: Bool) throws {
        file = f
        self.hasWords = hasWords
        try put(Self.head)
        try object(1, "<</Type/Catalog/Pages 2 0 R>>")
        if hasWords { for (n, o) in EmptyFont.objects.enumerated() { try object(3 + n, o) } }
    }
    private func put(_ d: Data) throws { try file.write(contentsOf: d); at += d.count }
    private func object(_ n: Int, _ body: String) throws { try object(n, Data(body.utf8)) }
    private func object(_ n: Int, _ body: Data) throws {
        places[n] = at
        try put(Data("\(n) 0 obj\n".utf8) + body + Data("\nendobj\n".utf8))
    }
    static func stream(_ facts: String, _ d: Data) -> Data { Data("<<\(facts)/Length \(d.count)>>stream\n".utf8) + d + Data("\nendstream".utf8) }

    static func number(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }

    func page(_ jpeg: Data, width: Int, height: Int, size: CGSize, words: [Piece]) throws {
        let n = (hasWords ? 3 + EmptyFont.objects.count : 3) + pages.count * 3, w = Self.number(size.width), h = Self.number(size.height)
        pages.append(n)
        try object(n, "<</Type/Page/Parent 2 0 R/MediaBox[0 0 \(w) \(h)]/Contents \(n + 1) 0 R/Resources<<\(hasWords ? "/Font<</F 3 0 R>>" : "")/XObject<</I \(n + 2) 0 R>>>>>>")
        var s = "q \(w) 0 0 \(h) 0 0 cm /I Do Q\n"
        for (k, p) in words.enumerated() where hasWords {
            let code = Array(p.text.utf16)
            let high = p.place.height * size.height, wide = p.place.width * size.width
            guard !code.isEmpty, high > 0.5, wide > 0.5 else { continue }
            // Every sign is as wide as it is high; stretched so that the word lies exactly over its picture. The space behind keeps words apart when they are copied.
            let isLast = k == words.count - 1 || words[k + 1].line != p.line, stretch = wide / (high * Double(code.count)) * 100
            s += "BT 3 Tr /F \(Self.number(high)) Tf \(Self.number(max(0.01, stretch))) Tz 1 0 0 1 \(Self.number(p.place.minX * size.width)) \(Self.number((1 - p.place.maxY) * size.height + high * 0.2)) Tm <"
            s += (isLast ? code : code + [32]).map { String(format: "%04X", $0) }.joined() + "> Tj ET\n"
        }
        try object(n + 1, Self.stream("", Data(s.utf8)))
        try object(n + 2, Self.stream("/Type/XObject/Subtype/Image/Width \(width)/Height \(height)/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode", jpeg))
    }
    func finish() throws {
        try object(2, "<</Type/Pages/Kids[\(pages.map { "\($0) 0 R" }.joined(separator: " "))]/Count \(pages.count)>>")
        let start = at, count = places.count + 1
        var s = "xref\n0 \(count)\n0000000000 65535 f \n"
        for n in 1..<count { s += String(format: "%010ld 00000 n \n", places[n]!) }
        s += "trailer\n<</Size \(count)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n"
        try put(Data(s.utf8))
    }
}

/// A font whose only sign is empty. It is needed so that invisible words can be searched and copied in any script.
enum EmptyFont {
    static let objects: [Data] = {
        let map = """
        /CIDInit /ProcSet findresource begin
        12 dict begin
        begincmap
        /CIDSystemInfo<</Registry(Adobe)/Ordering(UCS)/Supplement 0>>def
        /CMapName/Adobe-Identity-UCS def
        /CMapType 2 def
        1 begincodespacerange
        <0000><FFFF>
        endcodespacerange
        1 beginbfrange
        <0000><FFFF><0000>
        endbfrange
        endcmap
        CMapName currentdict/CMap defineresource pop
        end
        end
        """
        return [
            Data("<</Type/Font/Subtype/Type0/BaseFont/Empty/Encoding/Identity-H/DescendantFonts[4 0 R]/ToUnicode 7 0 R>>".utf8),
            Data("<</Type/Font/Subtype/CIDFontType2/BaseFont/Empty/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/DW 1000/CIDToGIDMap/Identity/FontDescriptor 5 0 R>>".utf8),
            Data("<</Type/FontDescriptor/FontName/Empty/Flags 4/FontBBox[0 -200 1000 800]/ItalicAngle 0/Ascent 800/Descent -200/CapHeight 800/StemV 80/FontFile2 6 0 R>>".utf8),
            PDFWriter.stream("/Length1 \(file.count)", file),
            PDFWriter.stream("", Data(map.utf8)),
        ]
    }()

    /// The smallest TrueType file: one sign with nothing in it, 1000 wide.
    private static let file: Data = {
        func n(_ v: Int...) -> [UInt8] { v.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
        func l(_ v: Int) -> [UInt8] { n(v >> 16, v) }
        let name = Array("Empty".utf16).flatMap { n(Int($0)) }
        var parts: [(String, [UInt8])] = [
            ("OS/2", n(3, 1000, 400, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) + [UInt8](repeating: 0, count: 10) + [UInt8](repeating: 0, count: 16) + Array("NOVR".utf8) + n(0x40, 0, 0xFFFF, 800, -200, 0, 800, 200) + [UInt8](repeating: 0, count: 8) + n(500, 800, 0, 32, 0)),
            ("cmap", n(0, 1, 3, 1) + l(12) + n(4, 24, 0, 2, 2, 0, 0, 0xFFFF, 0, 0xFFFF, 1, 0)),
            ("glyf", [0, 0, 0, 0]),
            ("head", l(0x10000) + l(0x10000) + l(0) + l(0x5F0F3CF5) + n(0, 1000) + [UInt8](repeating: 0, count: 16) + n(0, -200, 1000, 800, 0, 8, 2, 0, 0)),
            ("hhea", l(0x10000) + n(800, -200, 0, 1000, 0, 0, 1000, 1, 0, 0, 0, 0, 0, 0, 0, 1)),
            ("hmtx", n(1000, 0)),
            ("loca", n(0, 0)),
            ("maxp", l(0x10000) + n(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0)),
            ("name", n(0, 3, 42, 3, 1, 1033, 1, 10, 0, 3, 1, 1033, 4, 10, 0, 3, 1, 1033, 6, 10, 0) + name),
            ("post", l(0x30000) + [UInt8](repeating: 0, count: 28)),
        ]
        func sum(_ b: [UInt8]) -> Int { stride(from: 0, to: b.count, by: 4).reduce(0) { s, i in (s + (0..<4).reduce(0) { $0 << 8 | (i + $1 < b.count ? Int(b[i + $1]) : 0) }) & 0xFFFF_FFFF } }
        func whole() -> [UInt8] {
            var head = l(0x10000) + n(parts.count, 128, 3, parts.count * 16 - 128), body: [UInt8] = []
            for (tag, d) in parts {
                head += Array(tag.utf8) + l(sum(d)) + l(12 + parts.count * 16 + body.count) + l(d.count)
                body += d + [UInt8](repeating: 0, count: (4 - d.count % 4) % 4)
            }
            return head + body
        }
        let k = parts.firstIndex { $0.0 == "head" }!, fix = l((0xB1B0_AFBA - sum(whole())) & 0xFFFF_FFFF)
        var first = whole()
        // The sum of the whole file stands in `head`, which is not counted in its own sum
        let start = 12 + parts.count * 16 + parts[..<k].reduce(0) { $0 + ($1.1.count + 3) / 4 * 4 }
        first.replaceSubrange(start + 8..<start + 12, with: fix)
        parts = []
        return Data(first)
    }()
}

/// Packs dots as JPEG or PNG and leaves out every part that is not the picture.
enum Pack {
    static func jpeg(_ r: Raster, quality: Double) throws(Trouble) -> Data {
        guard let d = JPEGParts.bare(try encode(r, .jpeg, quality)) else { throw .refused("The picture could not be packed.") }
        return d
    }
    static func png(_ r: Raster) throws(Trouble) -> Data {
        guard let d = PNGParts.bare(try encode(r, .png, 1)) else { throw .refused("The picture could not be packed.") }
        return d
    }
    private static func encode(_ r: Raster, _ type: UTType, _ quality: Double) throws(Trouble) -> Data {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw .refused("The picture could not be packed.") }
        CGImageDestinationAddImage(d, r.cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw .refused("The picture could not be packed.") }
        return data as Data
    }
    /// For looking at what we packed ourselves.
    static func open(_ d: Data) -> Raster? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) == 1, let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        return try? Raster(width: i.width, height: i.height) { $0.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)) }
    }
}

enum JPEGParts {
    /// Goes through the parts up to the end mark. `body` gets the mark and the range with its two marking bytes. Returns the place behind the end, or nil when it is no whole JPEG.
    static func walk(_ d: Data, _ body: (UInt8, Range<Int>) -> Void) -> Int? {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        body(0xD8, 0..<2)
        var i = 2
        while i + 4 <= b.count || (i + 2 <= b.count && b[i + 1] == 0xD9) {
            guard b[i] == 0xFF else { return nil }
            let mark = b[i + 1]
            if mark == 0xD9 { body(mark, i..<i + 2); return i + 2 }
            guard mark > 0x01, !(0xD0...0xD8).contains(mark), mark != 0xFF else { return nil }
            var end = i + 2 + Int(b[i + 2]) << 8 + Int(b[i + 3])
            guard end >= i + 4, end <= b.count else { return nil }
            if mark == 0xDA {
                // The dots themselves: up to the next mark that is not part of them
                while end + 1 < b.count, b[end] != 0xFF || b[end + 1] == 0 || (0xD0...0xD7).contains(b[end + 1]) { end += 1 }
                guard end + 1 < b.count else { return nil }
            }
            body(mark, i..<end)
            i = end
        }
        return nil
    }
    private static func isPicture(_ m: UInt8) -> Bool { [0xD8, 0xD9, 0xDA, 0xDB, 0xDD, 0xC0, 0xC1, 0xC2, 0xC4].contains(m) }
    private static let jfif = Data([0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0])
    static func bare(_ d: Data) -> Data? {
        var out = Data()
        guard walk(d, { m, r in if isPicture(m) { out += d[d.startIndex + r.lowerBound..<d.startIndex + r.upperBound] }; if m == 0xD8 { out += jfif } }) != nil else { return nil }
        return out
    }
    /// The size, when there is nothing in it but the picture.
    static func check(_ d: Data) -> (width: Int, height: Int)? {
        var isFine = true, size: (Int, Int)?, notes = 0
        guard walk(d, { m, r in
            let p = [UInt8](d[d.startIndex + r.lowerBound..<d.startIndex + r.upperBound])
            if m == 0xE0 { notes += 1; if Data(p) != jfif { isFine = false } } else if !isPicture(m) { isFine = false }
            if [0xC0, 0xC1, 0xC2].contains(m) { if p.count < 10 || size != nil { isFine = false } else { size = (Int(p[7]) << 8 | Int(p[8]), Int(p[5]) << 8 | Int(p[6])) } }
        }) == d.count, isFine, notes == 1, let size else { return nil }
        return size
    }
}

enum PNGParts {
    private static let start = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    static func walk(_ d: Data, _ body: (String, Data) -> Void) -> Int? {
        let d = Data(d)
        guard d.prefix(8) == start else { return nil }
        var i = 8
        while i + 12 <= d.count {
            let size = d[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            guard size <= d.count - i - 12, let tag = String(data: d[i + 4..<i + 8], encoding: .isoLatin1) else { return nil }
            body(tag, d[i..<i + 12 + size])
            i += 12 + size
            if tag == "IEND" { return i }
        }
        return nil
    }
    static func bare(_ d: Data) -> Data? {
        var out = start
        guard walk(d, { t, p in if ["IHDR", "IDAT", "IEND"].contains(t) { out += p } }) != nil else { return nil }
        return out
    }
    static func check(_ d: Data) -> (width: Int, height: Int)? {
        var tags: [String] = [], head = Data()
        guard walk(d, { t, p in if tags.last != t || t != "IDAT" { tags.append(t) }; if t == "IHDR" { head = Data(p) } }) == d.count, tags == ["IHDR", "IDAT", "IEND"], head.count == 25,
              // Red, green and blue, 8 bits each, without see-through dots, which could hide something
              head[16] == 8, head[17] == 2 else { return nil }
        return (head[8..<12].reduce(0) { $0 << 8 | Int($1) }, head[12..<16].reduce(0) { $0 << 8 | Int($1) })
    }
}

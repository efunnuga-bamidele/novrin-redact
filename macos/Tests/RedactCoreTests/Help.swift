import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
@testable import RedactCore
import UniformTypeIdentifiers

/// PDFs written by hand, so that they can be as awkward as wanted. All names in here are invented.
struct Raw {
    var objects: [String]
    /// A page with `content`; fonts are F1 (Helvetica) and F2 (Times).
    init(_ content: String, media: String = "0 0 612 792", page: String = "", catalog: String = "", resources: String = "", more: [String] = []) {
        objects = ["<</Type/Catalog/Pages 2 0 R\(catalog)>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>",
                   "<</Type/Page/Parent 2 0 R/MediaBox[\(media)]/Contents 4 0 R/Resources<</Font<</F1 5 0 R/F2 6 0 R>>\(resources)>>\(page)>>",
                   Raw.stream(content), "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>", "<</Type/Font/Subtype/Type1/BaseFont/Times-Roman/Encoding/WinAnsiEncoding>>"] + more
    }
    static func stream(_ s: String, _ facts: String = "") -> String { "<<\(facts)/Length \(s.unicodeScalars.count)>>stream\n\(s)\nendstream" }
    var data: Data {
        var d = Data("%PDF-1.7\n".utf8), at: [Int] = []
        for (n, o) in objects.enumerated() { at.append(d.count); d += "\(n + 1) 0 obj\n\(o)\nendobj\n".data(using: .isoLatin1)! }
        let x = d.count
        return d + Data(("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + at.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(x)\n%%EOF\n").utf8)
    }
    /// Another version added at the end, as programs do that save quickly.
    static func updated(_ old: Data, _ number: Int, _ object: String, size: Int) -> Data {
        let text = String(decoding: old, as: UTF8.self), before = text.components(separatedBy: "startxref\n").last!.components(separatedBy: "\n")[0]
        var d = old
        let at = d.count
        d += "\(number) 0 obj\n\(object)\nendobj\n".data(using: .isoLatin1)!
        let x = d.count
        return d + Data("xref\n\(number) 1\n\(String(format: "%010d", at)) 00000 n \ntrailer\n<</Size \(size)/Root 1 0 R/Prev \(before)>>\nstartxref\n\(x)\n%%EOF\n".utf8)
    }
}

final class Folder: @unchecked Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("redact-test-\(UUID().uuidString)")
    init() { try! FileManager.default.createDirectory(at: url.appendingPathComponent("trash"), withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ n: String) -> URL { url.appendingPathComponent(n) }
    var trash: @Sendable (URL) throws -> Void { let t = url.appendingPathComponent("trash"); return { try FileManager.default.moveItem(at: $0, to: t.appendingPathComponent(UUID().uuidString)) } }
    var names: [String] { try! FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0 != "trash" }.sorted() }
}

/// Everything in a file that can be read somehow: the bytes, and each packed stream unpacked.
func layers(_ d: Data) -> [Data] {
    var out = [d], from = d.startIndex
    while let a = d.range(of: Data("stream\n".utf8), in: from..<d.endIndex), let b = d.range(of: Data("endstream".utf8), in: a.upperBound..<d.endIndex) {
        let body = d[a.upperBound..<b.lowerBound]
        if body.count > 6, let x = try? (Data(body.dropFirst(2)) as NSData).decompressed(using: .zlib) { out.append(x as Data) }
        from = b.upperBound
    }
    return out
}
/// In every way a word can be written down.
func holds(_ d: Data, _ word: String) -> Bool {
    let wide = word.utf16.map { String(format: "%04X", $0) }.joined(), narrow = word.utf8.map { String(format: "%02X", $0) }.joined()
    let forms = [Data(word.utf8), word.data(using: .utf16BigEndian)!, word.data(using: .utf16LittleEndian)!, Data(wide.utf8), Data(wide.lowercased().utf8), Data(narrow.utf8), Data(narrow.lowercased().utf8)]
    return layers(d).contains { l in forms.contains { l.range(of: $0) != nil } }
}

func reader(_ o: Original) -> @Sendable (Int) async throws -> PageRead {
    { p in try await apart { let d = o.info.dots(p, dpi: 200); return try Reader.read(try o.draw(p, width: d.width, height: d.height)) { try o.text(p) } } }
}
/// Marks every place of the words, as the window does.
func marks(_ words: [String], _ o: Original) async throws -> [Mark] {
    var out: [Mark] = []
    for p in o.info.pages.indices { let r = try await reader(o)(p); for w in words { out += r.find(w, page: p).map { Mark(page: p, places: $0.places, origin: .search) } } }
    return out
}
@discardableResult func save(_ d: Data, _ marks: [Mark], _ f: Folder, _ name: String = "New.pdf", _ options: Options = Options(), _ style: Style = Style(), searched: [String] = []) async throws -> (Report, Data) {
    let o = try Original(d), url = f.file(name)
    let r = try await Saver.save(SaveJob(source: o, marks: marks, style: style, options: options, searched: searched, read: reader(o)), to: url, original: nil, trash: f.trash)
    return (r, try Data(contentsOf: url))
}

/// A picture of a page with text, packed as asked, with everything a phone writes into it.
func photo(_ type: UTType, _ lines: [(String, CGPoint)], width: Int = 1200, height: Int = 800, size: Double = 40, turn: Int = 1, secrets: Bool = true, quality: Double = 0.6) -> Data {
    let r = try! Raster(width: width, height: height) { c in
        for (s, p) in lines { write(s, p, size, in: c) }
    }
    let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
    var facts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyOrientation: turn]
    if secrets {
        facts[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 47.1234, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 8.5678, kCGImagePropertyGPSLongitudeRef: "E"] as [CFString: Any]
        facts[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "Kamerawerk", kCGImagePropertyTIFFModel: "Blinkfix 9", kCGImagePropertyTIFFArtist: "Quintus Ambervale"] as [CFString: Any]
        facts[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: "Privatnotiz", kCGImagePropertyExifDateTimeOriginal: "2026:03:14 09:26:53"] as [CFString: Any]
        facts[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCaptionAbstract: "Heimlichort"] as [CFString: Any]
        facts[kCGImageDestinationEmbedThumbnail] = true
    }
    CGImageDestinationAddImage(d, r.cgImage, facts as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
    return out as Data
}
func write(_ s: String, _ p: CGPoint, _ size: Double, in c: CGContext, font: String = "Helvetica") {
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont(name: font, size: size)!, .foregroundColor: NSColor.black]))
    c.textMatrix = .identity
    c.textPosition = p
    CTLineDraw(l, c)
}
/// The darkest dot in a place.
func darkest(_ r: Raster, _ a: Area) -> Int { (a.top..<a.bottom).reduce(255) { m, y in (a.left..<a.right).reduce(m) { min($0, r[$1, y].red) } } }

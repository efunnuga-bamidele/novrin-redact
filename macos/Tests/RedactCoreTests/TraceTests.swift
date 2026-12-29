import AppKit
import ImageIO
@testable import RedactCore
import Testing
import UniformTypeIdentifiers

/// Papers that differ only in the name under the mark must become the same file, dot for dot. Otherwise somebody with a list of names could find out which one it was.
@Suite struct TraceTests {
    enum Ink: CaseIterable { case black, blue, red
        var color: NSColor { switch self { case .black: .black; case .blue: NSColor(srgbRed: 0.1, green: 0.1, blue: 0.75, alpha: 1); case .red: NSColor(srgbRed: 0.85, green: 0, blue: 0, alpha: 1) } }
    }
    static let names = ["Ambervale", "Quillfeather", "Zyxton", "Brindlemoor", "Oakenshaw", "Fennimore", "Jasperwick", "Holloway"]

    /// Off-white paper with a name in a fixed place.
    private func paper(_ type: UTType, _ w: Int, _ h: Int, _ name: String, _ ink: Ink, quality: Double = 0.6, more: [CFString: Any] = [:]) -> Data {
        func put(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ color: NSColor, _ c: CGContext) {
            c.textMatrix = .identity
            c.textPosition = CGPoint(x: Double(w) * x, y: Double(h) * y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont(name: "Helvetica", size: Double(h) * size)!, .foregroundColor: color])), c)
        }
        let r = try! Raster(width: w, height: h) { c in
            c.setFillColor(CGColor(srgbRed: 0.96, green: 0.95, blue: 0.92, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            put("Before the name", 0.05, 0.7, 0.04, .black, c)
            put(name, 0.31, 0.53, 0.05, ink.color, c)
        }
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, r.cgImage, more.merging([kCGImageDestinationLossyCompressionQuality: quality]) { a, _ in a } as CFDictionary)
        precondition(CGImageDestinationFinalize(d))
        return out as Data
    }
    private func scan(_ jpeg: Data, _ w: Int, _ h: Int, dpi: Double) -> Data {
        let pw = Double(w) / dpi * 72, ph = Double(h) / dpi * 72, c = "q \(pw) 0 0 \(ph) 0 0 cm /I Do Q"
        var d = Data("%PDF-1.7\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type/Pages/Kids[3 0 R]/Count 1>>\nendobj\n3 0 obj\n<</Type/Page/Parent 2 0 R/MediaBox[0 0 \(pw) \(ph)]/Contents 4 0 R/Resources<</XObject<</I 5 0 R>>>>>>\nendobj\n4 0 obj\n<</Length \(c.utf8.count)>>stream\n\(c)\nendstream\nendobj\n5 0 obj\n<</Type/XObject/Subtype/Image/Width \(w)/Height \(h)/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length \(jpeg.count)>>stream\n".utf8)
        d += jpeg
        return d + Data("\nendstream\nendobj\ntrailer\n<</Size 6/Root 1 0 R>>\n%%EOF\n".utf8)
    }
    /// Marks as closely as possible around the ink of all names, and compares the finished pages.
    private func areAlike(dpi: Double = 300, _ make: (String) -> Data) throws {
        func drawn(_ s: String) throws -> (Raster, FileInfo) { let o = try Original(make(s)), n = o.info.dots(0, dpi: dpi); return (try o.draw(0, width: n.width, height: n.height), o.info) }
        let (blank, _) = try drawn(""), all = try Self.names.map { try drawn($0) }
        var l = blank.width, t = blank.height, r = 0, b = 0
        for (a, _) in all {
            a.dots.withUnsafeBytes { p in blank.dots.withUnsafeBytes { q in
                for y in 0..<a.height where memcmp(p.baseAddress! + y * a.width * 4, q.baseAddress! + y * a.width * 4, a.width * 4) != 0 { for x in 0..<a.width { let i = (y * a.width + x) * 4; if (0..<3).contains(where: { abs(Int(p[i + $0]) - Int(q[i + $0])) > 60 }) { l = min(l, x); t = min(t, y); r = max(r, x + 1); b = max(b, y + 1) } } }
            } }
        }
        try #require(r > l && b > t, "the papers must differ before")
        let w = Double(blank.width), h = Double(blank.height), m = Mark(page: 0, places: [CGRect(x: Double(l) / w, y: Double(t) / h, width: Double(r - l) / w, height: Double(b - t) / h)], origin: .box)
        var first: Raster?
        for (n, (a, info)) in all.enumerated() {
            var a = a
            _ = try Finisher.finish(&a, [m], Style(), info, page: 0)
            guard let one = first else { first = a; continue }
            let same = a == one
            #expect(same, "\(Self.names[n]) leaves a trace")
            if !same { return }
        }
    }

    @Test(arguments: Ink.allCases, [(1200, 800), (2000, 1400)]) func jpeg(ink: Ink, size: (Int, Int)) throws { try areAlike { paper(.jpeg, size.0, size.1, $0, ink) } }
    @Test(arguments: [3, 6, 8]) func turnedJpeg(turn: Int) throws { try areAlike { paper(.jpeg, 1203, 805, $0, .red, more: [kCGImagePropertyOrientation: turn]) } }
    @Test(arguments: Ink.allCases, [(1200, 800), (2000, 1400)]) func heic(ink: Ink, size: (Int, Int)) throws { try areAlike { paper(.heic, size.0, size.1, $0, ink) } }
    @Test(arguments: Ink.allCases) func tiffWithJpegInside(ink: Ink) throws { try areAlike { paper(.tiff, 1200, 800, $0, ink, more: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 7] as [CFString: Any]]) } }
    @Test(arguments: Ink.allCases) func pngThatWasAJpeg(ink: Ink) throws { try areAlike { s in try! Pack.png(Pack.open(paper(.jpeg, 1200, 800, s, ink))!) } }
    @Test(arguments: Ink.allCases, [72.0, 100, 150, 200]) func scans(ink: Ink, dpi: Double) throws {
        let w = Int(8.27 * dpi), h = Int(5.8 * dpi)
        for out in [150.0, 200, 300] { try areAlike(dpi: out) { scan(paper(.jpeg, w, h, $0, ink, quality: 0.5), w, h, dpi: dpi) } }
    }

    @Test(arguments: Ink.allCases) func coarseScan(ink: Ink) throws { try areAlike(dpi: 200) { scan(paper(.jpeg, 413, 290, $0, ink, quality: 0.5), 413, 290, dpi: 50) } }
    /// As in a screenshot of a photo.
    @Test(arguments: [1.5, 2, 3]) func enlarged(by k: Double) throws {
        try areAlike { s in
            let small = Pack.open(paper(.jpeg, 800, 540, s, .red))!
            return try! Pack.png(Raster(width: Int(800 * k), height: Int(540 * k)) { $0.draw(small.cgImage, in: CGRect(x: 0, y: 0, width: 800 * k, height: 540 * k)) })
        }
    }
    /// A picture can hide in many places of a PDF. Then the rim must be wide.
    @Test func picturesAreFoundWhereverTheyAre() throws {
        func rim(_ content: String, _ resources: String) throws -> Double { try Original(Raw(content, resources: resources).data).info.pages[0].rim }
        #expect(try rim("0 0 m 9 9 l S", "") == 4)
        #expect(try rim("q 9 0 0 9 0 0 cm BI /W 1 /H 1 /BPC 8 /CS /G ID a EI Q", "") == 30)
        #expect(try rim("0 0 m", "/Font<</T<</Type/Font/Subtype/Type3>>>>") == 30)
        #expect(try rim("0 0 m", "/ExtGState<</G<</SMask<</S/Alpha>>>>>>") == 30)
        #expect(try rim("0 0 m", "/ExtGState<</G<</ca 0.5/SMask/None>>>>") == 4)
        let w = 1_700, h = 2_200
        #expect(try Original(scan(paper(.jpeg, w, h, "", .black), w, h, dpi: 200)).info.pages[0].rim == 18)
    }

    @Test func squaresOfAJpegAreRead() {
        func head(_ parts: [UInt8]) -> Data { Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 1, 0xFF, 0xC0, 0, UInt8(8 + parts.count * 3), 8, 0, 9, 0, 9, UInt8(parts.count)] + parts.enumerated().flatMap { [UInt8($0 + 1), $1, 0] } + [0xFF, 0xDA, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]) }
        #expect(Original.squares(head([0x22, 0x11, 0x11])) == (16, 16))
        #expect(Original.squares(head([0x21, 0x11, 0x11])) == (16, 8))
        #expect(Original.squares(head([0x41, 0x11, 0x11])) == (32, 8))
        #expect(Original.squares(head([0x11, 0x11, 0x11])) == (8, 8))
        #expect(Original.squares(head([0x22])) == (8, 8))
        // In doubt the largest
        #expect(Original.squares(head([0x00, 0x11])) == (32, 32) && Original.squares(Data([0xFF, 0xD8])) == (32, 32))
    }
}

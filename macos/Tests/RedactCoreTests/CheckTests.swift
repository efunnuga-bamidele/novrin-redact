import CoreGraphics
import Foundation
import PDFKit
@testable import RedactCore
import Testing

/// The check itself: it must not say "checked" when something is wrong.
@Suite struct CheckTests {
    private let info = FileInfo(kind: .pdf, pages: [.init(width: 306, height: 396)])
    private let mark = Mark(page: 0, places: [CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.06)], origin: .box)

    private func page(_ s: String = "Ambervale") throws -> Raster { try Raster(width: 850, height: 1100) { write(s, CGPoint(x: 190, y: 832), 44, in: $0); write("stays here", CGPoint(x: 190, y: 500), 44, in: $0) } }
    private func file(_ r: Raster, words: [Piece] = [], hasWords: Bool = true, pages: Int = 1) throws -> Data {
        let f = Folder(), u = f.file("x")
        FileManager.default.createFile(atPath: u.path, contents: nil)
        let h = try FileHandle(forWritingTo: u), w = try PDFWriter(h, hasWords: hasWords)
        for _ in 0..<pages { try w.page(try Pack.jpeg(r, quality: 0.8), width: r.width, height: r.height, size: CGSize(width: 306, height: 396), words: words) }
        try w.finish()
        try h.close()
        return try Data(contentsOf: u)
    }
    private func finished(_ r: Raster, _ boxes: [Finisher.Box]) -> Saver.Finished { .init(packed: Data(), width: r.width, height: r.height, boxes: boxes, words: [], look: .init(r)) }
    private func verdict(_ d: Data, _ made: [Saver.Finished], _ o: Options = Options(), style: Style = Style()) async -> String {
        do { let r = try await Checker.check(d, o, made, removed: [0: ["Ambervale"]], wanted: ["Ambervale"], style) { _ in }; return r.left.isEmpty ? "fine" : "left" } catch { return Trouble.text(error) }
    }

    @Test func aGoodFilePasses() async throws {
        for style in [Style(), Style(isWhite: true), Style(label: "removed"), Style(isWhite: true, label: "removed")] {
            var r = try page()
            let b = try Finisher.finish(&r, [mark], style, info, page: 0)
            #expect(await verdict(try file(r, words: [Piece("stays", CGRect(x: 0.2, y: 0.5, width: 0.1, height: 0.04), line: 0)]), [finished(r, b)], style: style) == "fine")
        }
    }
    @Test func aBoxThatDoesNotCoverFails() async throws {
        var r = try page()
        let b = Finisher.boxes([mark], info, page: 0, width: r.width, height: r.height)
        // Not overwritten at all
        #expect(await verdict(try file(r), [finished(r, b)]).contains("not empty"))
        // Overwritten except for a few dots, and with a faint trace
        try Finisher.paint(&r, b, Style())
        let good = r, a = b[0].area
        for (n, grey) in [(6, UInt8(255)), (40, 24)] {
            r = good
            for y in 0..<n { for x in 0..<n { for c in 0..<3 { r.dots[((a.top + 24 + y) * r.width + a.left + 60 + x) * 4 + c] = grey } } }
            #expect(await verdict(try file(r), [finished(r, b)]).contains("not empty"), "\(n)")
        }
    }
    @Test func anotherPageFails() async throws {
        var r = try page()
        let b = try Finisher.finish(&r, [mark], Style(), info, page: 0), other = try Raster(width: 850, height: 1100) { $0.fill(CGRect(x: 0, y: 0, width: 850, height: 300)) }
        #expect(await verdict(try file(other), [finished(r, b)]).contains("does not look like"))
        #expect(await verdict(try file(r, pages: 2), [finished(r, b)]).contains("2 pages"))
    }
    @Test func wordsInAMarkedAreaFail() async throws {
        var r = try page()
        let b = try Finisher.finish(&r, [mark], Style(), info, page: 0)
        #expect(await verdict(try file(r, words: [Piece("xyz", CGRect(x: 0.3, y: 0.21, width: 0.1, height: 0.03), line: 0)]), [finished(r, b)]).contains("xyz"))
        #expect(await verdict(try file(r, words: [Piece("Ambervale", CGRect(x: 0.3, y: 0.7, width: 0.1, height: 0.03), line: 0)]), [finished(r, b)]) == "left")
    }
    /// macOS joins the words on both sides of a box and stretches their letters into it. That is no word in the box.
    @Test func wordsBesideABoxAreFine() async throws {
        var r = try page()
        let b = try Finisher.finish(&r, [mark], Style(), info, page: 0), a = b[0].area, y = (Double(a.top) - 4) / Double(r.height), h = Double(a.height + 8) / Double(r.height)
        for (up, k) in [(0.0, 1.0), (0.004, 0.8), (-0.004, 1.2)] {
            let all = [Piece("for", CGRect(x: Double(a.left) / Double(r.width) - 0.05, y: y, width: 0.045, height: h), line: 0), Piece("of", CGRect(x: Double(a.right) / Double(r.width) + 0.005, y: y + up, width: 0.03, height: h * k), line: 0)]
            #expect(await verdict(try file(r, words: all), [finished(r, b)]) == "fine")
        }
    }
    @Test func aPlaceForWordsIsFoundAgain() throws {
        let w = [Piece("Größe", CGRect(x: 0.2, y: 0.5, width: 0.1, height: 0.04), line: 0), Piece("株式会社😀", CGRect(x: 0.4, y: 0.5, width: 0.3, height: 0.04), line: 0), Piece("x", CGRect(x: 0.4, y: 0.7, width: 0.02, height: 0.04), line: 1)]
        let d = try file(try page(), words: w), back = try Audit.pdf(d)[0].words
        #expect(back.map(\.text) == w.map(\.text) && back.map(\.line) == [0, 0, 1])
        for (a, b) in zip(back, w) { #expect(abs(a.place.minX - b.place.minX) < 0.001 && abs(a.place.minY - b.place.minY) < 0.001 && abs(a.place.width - b.place.width) < 0.001) }
        // macOS sees them in the same places
        let p = try #require(PDFDocument(data: d)?.page(at: 0)), s = try #require(p.string) as NSString, q = try #require(p.selection(for: s.range(of: "Größe"))).bounds(for: p)
        #expect(abs(q.minX / 306 - 0.2) < 0.01 && abs(q.width / 306 - 0.1) < 0.03 && abs((1 - q.midY / 396) - 0.52) < 0.02)
        #expect(s.contains("株式会社"))
    }

    /// Anything added, taken away or changed outside the pictures is noticed.
    @Test func everyByteCounts() throws {
        let d = try file(try Raster(width: 40, height: 50), words: [Piece("ab", CGRect(x: 0.2, y: 0.5, width: 0.1, height: 0.04), line: 0)])
        _ = try Audit.pdf(d)
        func isFine(_ x: Data) -> Bool { (try? Audit.pdf(x)) != nil }
        #expect(!isFine(d + Data("x".utf8)) && !isFine(d + Data("\n".utf8)) && !isFine(d.dropLast()) && !isFine(Data(" ".utf8) + d))
        #expect(!isFine(d + d) && !isFine(Raw("").data) && !isFine(Data()))
        let jpeg = try #require(d.range(of: Data([0xFF, 0xD8, 0xFF]))).lowerBound, end = try #require(d.range(of: Data([0xFF, 0xD9]))).upperBound
        var missed = 0
        for i in 0..<d.count where !(jpeg..<end).contains(i) {
            var x = d
            x.insert(32, at: i)
            if isFine(x) { missed += 1 }
        }
        #expect(missed == 0)
        // Inside the picture: a comment, a note from a camera, and something behind the end
        let j = try Pack.jpeg(try page(), quality: 0.8)
        #expect(JPEGParts.check(j)?.width == 850)
        for extra in [[0xFF, 0xFE, 0, 6, 65, 66, 67, 68], [0xFF, 0xE1, 0, 6, 65, 66, 67, 68], [0xFF, 0xE0, 0, 6, 65, 66, 67, 68]] as [[UInt8]] { #expect(JPEGParts.check(j.prefix(20) + Data(extra) + j.dropFirst(20)) == nil) }
        #expect(JPEGParts.check(j + Data([1])) == nil && JPEGParts.check(j.dropLast(2)) == nil)
        let p = try Pack.png(try Raster(width: 30, height: 20))
        #expect(PNGParts.check(p).map { $0 == (30, 20) } == true && PNGParts.check(p + Data([0])) == nil)
        let text = Data([0, 0, 0, 3]) + Data("tEXtabc".utf8) + Data([0, 0, 0, 0])
        #expect(PNGParts.check(p.prefix(33) + text + p.dropFirst(33)) == nil && PNGParts.check(PNGParts.bare(p.prefix(33) + text + p.dropFirst(33))!) != nil)
    }
}

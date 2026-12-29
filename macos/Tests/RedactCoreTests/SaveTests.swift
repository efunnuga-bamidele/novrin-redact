import CoreGraphics
import Foundation
import ImageIO
import PDFKit
@testable import RedactCore
import Testing
import UniformTypeIdentifiers

@Suite struct SaveTests {
    private static let secret = "Ambervale"

    /// Everything a PDF can hide something in, all with the same name in it.
    private static func nasty() -> Data {
        let s = secret
        var r = Raw("""
        BT /F1 14 Tf 72 700 Td (Report for \(s) of today) Tj ET
        BT /F1 14 Tf 72 660 Td (Everything else can stay here) Tj ET
        BT /F1 14 Tf 3 Tr 72 620 Td (\(s) invisible) Tj ET
        BT 0 Tr 1 1 1 rg /F1 14 Tf 72 580 Td (\(s) in white) Tj ET
        BT 0 0 0 rg /F1 14 Tf 72 540 Td (\(s) under a picture) Tj ET 0.5 0.8 0.5 rg 60 530 300 30 re f
        BT 0 0 0 rg /F1 14 Tf 72 -40 Td (\(s) beside the page) Tj ET
        /OC /L BDC BT /F1 14 Tf 72 400 Td (\(s) in a layer) Tj ET EMC
        """, page: "/CropBox[20 20 590 780]/Annots[8 0 R 9 0 R 13 0 R]/PieceInfo<</App<</Private(\(s))>>>>/Metadata 12 0 R", catalog: "/OCProperties<</OCGs[7 0 R]/D<</OFF[7 0 R]>>>>/Outlines 14 0 R/AcroForm<</Fields[9 0 R]/NeedAppearances true>>/Names<</EmbeddedFiles<</Names[(\(s).txt) 10 0 R]>>/JavaScript<</Names[(a) 16 0 R]>>>>/Metadata 12 0 R/OpenAction 16 0 R",
                    resources: "/Properties<</L 7 0 R>>", more: [
                        "<</Type/OCG/Name(\(s) layer)>>", "<</Type/Annot/Subtype/Text/Rect[400 700 420 720]/Contents(\(s) note)/T(\(s))>>",
                        "<</Type/Annot/Subtype/Widget/FT/Tx/T(\(s)field)/V(\(s) value)/F 2/Rect[72 300 300 320]/DA(/F1 12 Tf 0 g)>>",
                        "<</Type/Filespec/F(\(s).txt)/EF<</F 11 0 R>>>>", Raw.stream("\(s) attached", "/Type/EmbeddedFile"), Raw.stream("<x>\(s)</x>", "/Type/Metadata/Subtype/XML"),
                        "<</Type/Annot/Subtype/Link/Rect[72 690 200 710]/A<</S/URI/URI(https://example.org/\(s))>>>>", "<</Type/Outlines/First 15 0 R/Last 15 0 R/Count 1>>", "<</Title(\(s) chapter)/Parent 14 0 R/Dest[3 0 R/Fit]>>",
                        "<</S/JavaScript/JS(app.alert\\('\(s)'\\))>>",
                    ])
        r.objects.append("<</Title(\(s))/Author(\(s))>>")
        let first = r.data
        // An earlier state that named somebody else, and the state after it
        return Raw.updated(first, 5, r.objects[4], size: r.objects.count + 1)
    }

    @Test func nothingHiddenIsLeft() async throws {
        let f = Folder(), d = Self.nasty(), o = try Original(d), m = try await marks([Self.secret], o)
        #expect(holds(d, Self.secret))
        #expect(m.count >= 4)
        for word in ["layers", "bookmarks", "attached files", "scripts", "form data", "links"] { #expect(o.info.hidden.contains(word), "\(word)") }
        let (r, new) = try await save(d, m, f, searched: [Self.secret])
        #expect(!holds(new, Self.secret))
        for w in ["Annot", "Metadata", "Outlines", "AcroForm", "JavaScript", "Embedded", "PieceInfo", "OCG", "/Info ", "Title", "Date"] { #expect(!holds(new, w), "\(w)") }
        let p = try #require(PDFDocument(data: new))
        #expect(p.string?.contains("Everything else can stay here") == true)
        #expect(p.string?.contains("today") == true && p.string?.contains("vale") == false)
        #expect(r.left.isEmpty && r.inName.isEmpty && r.isSearchable && r.boxes == m.reduce(0) { $0 + $1.places.count })
        #expect(p.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 570, height: 760))
        #expect(f.names == ["New.pdf"])
        #expect(holds(Data("x".utf8) + Self.secret.data(using: .utf16BigEndian)!, Self.secret))
    }

    /// The strongest thing that can be said: two papers that differ only in what is under the mark give the very same file.
    @Test(arguments: ["", "/Rotate 90", "/CropBox[60 300 500 760]"]) func theNewFileDoesNotDependOnWhatWasRemoved(page: String) async throws {
        func paper(_ name: String, _ hidden: String) -> Data {
            Raw("BT /F1 14 Tf 72 700 Td (Before) Tj ET BT /F1 14 Tf 124 700 Td (\(name)) Tj ET BT /F1 14 Tf 220 700 Td (after) Tj ET BT /F1 14 Tf 3 Tr 124 500 Td (\(hidden)) Tj ET BT 0 Tr /F2 12 Tf 72 640 Td (A line that stays) Tj ET", page: "\(page)/Annots[7 0 R]",
                more: ["<</Type/Annot/Subtype/Text/Rect[400 700 420 720]/Contents(\(hidden))>>"]).data
        }
        let f = Folder(), a = paper("Ambervale", "one"), b = paper("Qwjpgyl", "something else"), o = try Original(a)
        let p = try #require(try o.text(0).first { $0.text == "Ambervale" }).place
        // As one drags it: a little larger than the longer word, both in the same place
        let m = [Mark(page: 0, places: [p.insetBy(dx: -0.012, dy: -0.004)], origin: .box)]
        for label in ["", "removed"] {
            let x = try await save(a, m, f, "a\(label).pdf", Options(), Style(label: label)).1, y = try await save(b, m, f, "b\(label).pdf", Options(), Style(label: label)).1
            #expect(x == y)
            #expect(PDFDocument(data: x)?.string?.contains("Before") == true)
        }
    }

    /// The same for photos, where packing leaves traces of the writing around it.
    @Test(arguments: [UTType.jpeg, .png], [1, 6, 3]) func photosDoNotDependOnWhatWasRemoved(type: UTType, turn: Int) async throws {
        func picture(_ s: String) -> Data { photo(type, [("Before", CGPoint(x: 60, y: 500)), (s, CGPoint(x: 260, y: 500)), ("after", CGPoint(x: 700, y: 500))], width: 1201, height: 803, turn: turn) }
        let f = Folder(), a = try Original(picture("Ambervale")), w = a.info.pages[0].width, h = a.info.pages[0].height
        let whole = try a.draw(0, width: Int(w), height: Int(h)), blank = try Original(picture("")).draw(0, width: Int(w), height: Int(h)), other = try Original(picture("Zyx Kq 71")).draw(0, width: Int(w), height: Int(h))
        // Where the two differ from an empty one is where the writing is
        var box = Area(left: Int(w), top: Int(h), right: 0, bottom: 0)
        for r in [whole, other] { for y in 0..<r.height { for x in 0..<r.width where abs(r[x, y].red - blank[x, y].red) > 60 { box = Area(left: min(box.left, x), top: min(box.top, y), right: max(box.right, x + 1), bottom: max(box.bottom, y + 1)) } } }
        let m = [Mark(page: 0, places: [CGRect(x: Double(box.left) / w, y: Double(box.top) / h, width: Double(box.width) / w, height: Double(box.height) / h)], origin: .box)]
        let e = type == .png ? "png" : "jpg", o = Options(format: type == .png ? .png : .jpeg)
        let x = try await save(picture("Ambervale"), m, f, "a.\(e)", o).1, y = try await save(picture("Zyx Kq 71"), m, f, "b.\(e)", o).1
        #expect(x == y)
    }

    @Test(arguments: [UTType.jpeg, .png, .heic]) func photosLoseEverythingButTheirDots(type: UTType) async throws {
        let f = Folder(), d = photo(type, [("Quintus Ambervale", CGPoint(x: 100, y: 400)), ("stays here", CGPoint(x: 100, y: 200))])
        let o = try Original(d), m = try await marks(["Ambervale"], o)
        #expect(m.count == 1)
        for format in Options.formats(o.info) {
            let (r, new) = try await save(d, m, f, "New.\(format.ending)", Options(format: format))
            for w in ["Blinkfix", "Kamerawerk", "Privatnotiz", "Heimlichort", "2026:03", "Ambervale", "Exif", "Photoshop", "xpacket", "ICC_PROFILE"] { #expect(!holds(new, w), "\(w) in \(format)") }
            #expect(r.left.isEmpty)
            if format != .pdf {
                let s = try #require(CGImageSourceCreateWithData(new as CFData, nil)), facts = try #require(CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any])
                #expect(facts[kCGImagePropertyGPSDictionary] == nil && facts[kCGImagePropertyPixelWidth] as? Int == 1200)
            }
        }
    }

    @Test func wordsCloseToAMarkGiveNothingAway() async throws {
        let f = Folder(), d = Raw("BT /F1 14 Tf 72 700 Td (Quintus Ambervale-Rossmore signed) Tj ET BT /F1 14 Tf 72 680 Td (gypsy quay jumpy) Tj ET").data, o = try Original(d)
        let word = try #require(try o.text(0).first { $0.text.hasPrefix("Amber") }).place
        // Only the front half of the word, as with an unsteady hand
        let m = [Mark(page: 0, places: [CGRect(x: word.minX, y: word.minY, width: word.width * 0.5, height: word.height)], origin: .box)]
        let (_, new) = try await save(d, m, f)
        let s = try #require(PDFDocument(data: new)?.string)
        #expect(!s.contains("Amber") && !s.contains("vale") && s.contains("Quintus") && s.contains("signed") && s.contains("gypsy"))
    }

    @Test func otherScriptsAndLigatures() async throws {
        let f = Folder(), url = f.file("in.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let c = CGContext(url as CFURL, mediaBox: &box, nil)!
        c.beginPDFPage(nil)
        for (n, s) in ["Der Offizier fährt zur Straße", "Привет Александра Каренина", "山田太郎は東京に住んでいます", "Ελένη Παπαδοπούλου στην Αθήνα"].enumerated() { write(s, CGPoint(x: 72, y: 700 - Double(n) * 50), 18, in: c, font: n == 0 ? "Times New Roman" : "Arial Unicode MS") }
        c.endPDFPage()
        c.closePDF()
        let d = try Data(contentsOf: url), o = try Original(d)
        for (word, rest) in [("offizier", "Der"), ("каренина", "Привет"), ("山田太郎", ""), ("Παπαδοπουλου", "")] {
            let m = try await marks([word], o)
            #expect(m.count == 1, "\(word)")
            let (r, new) = try await save(d, m, f, "\(word).pdf")
            let s = PDFDocument(data: new)?.string ?? ""
            #expect(Finder.find(word, in: [Piece(s, .zero, line: 0)], page: 0, isSeen: false).isEmpty && (rest.isEmpty || s.contains(rest)), "\(word): \(s)")
            #expect(r.left.isEmpty && !r.inName.isEmpty, "\(word): \(r.left) \(r.inName)")
        }
    }

    @Test func scannedPagesAndSeveralSizes() async throws {
        let f = Folder(), url = f.file("in.pdf")
        let c = CGContext(url as CFURL, mediaBox: nil, nil)!
        for (w, h) in [(612.0, 792.0), (3400.0, 4400.0), (200.0, 90.0)] {
            var box = CGRect(x: 0, y: 0, width: w, height: h)
            c.beginPage(mediaBox: &box)
            let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(photo(.jpeg, [("Quintus Ambervale", CGPoint(x: 100, y: 400)), ("stays here", CGPoint(x: 100, y: 200))], quality: 0.3) as CFData, nil)!, 0, nil)!
            c.draw(i, in: box)
            c.endPage()
        }
        c.closePDF()
        let d = try Data(contentsOf: url), o = try Original(d), m = try await marks(["Ambervale"], o)
        #expect(Set(m.map(\.page)) == [0, 1, 2])
        let (r, new) = try await save(d, m, f)
        #expect(r.pages == 3 && r.left.isEmpty && !holds(new, "Ambervale"))
        let big = o.info.dots(1, dpi: 300)
        #expect(max(big.width, big.height) <= Limits.side && big.width * big.height <= Limits.pageDots + 20_000)
    }

    @Test func whatIsLeftIsSaid() async throws {
        let f = Folder(), d = Raw("BT /F1 14 Tf 72 700 Td (Quintus Ambervale) Tj ET BT /F1 14 Tf 72 600 Td (Mrs Ambervale too) Tj ET").data, o = try Original(d)
        let one = try await marks(["Ambervale"], o)
        let (r, _) = try await save(d, [one[0]], f, "Letter to ambervale.pdf")
        #expect(r.left == [.init(text: "Ambervale", pages: [0])])
        #expect(r.inName == ["Ambervale"])
        await #expect(throws: Trouble.self) { try await save(d, one, f, "x.pdf", Options(), Style(label: "Ambervale")) }
        #expect(!f.names.contains("x.pdf"))
    }

    @Test func theOriginalIsNeverWritten() async throws {
        let f = Folder(), d = Raw("BT /F1 14 Tf 72 700 Td (Hello) Tj ET").data, o = try Original(d), a = f.file("a.pdf")
        try d.write(to: a)
        try FileManager.default.linkItem(at: a, to: f.file("second.pdf"))
        try FileManager.default.createSymbolicLink(at: f.file("link.pdf"), withDestinationURL: a)
        let job = SaveJob(source: o, marks: [], style: Style(), options: Options(), read: reader(o))
        for n in ["a.pdf", "second.pdf", "link.pdf", "A.pdf"] { await #expect(throws: Trouble.self, "\(n)") { try await Saver.save(job, to: f.file(n), original: a, trash: f.trash) } }
        #expect(try Data(contentsOf: a) == d)
        // Something else with that name goes to the Trash, and stays when there is none
        try Data("old".utf8).write(to: f.file("old.pdf"))
        struct NoTrash: Error {}
        await #expect(throws: Trouble.self) { try await Saver.save(job, to: f.file("old.pdf"), original: a, trash: { _ in throw NoTrash() }) }
        #expect(try Data(contentsOf: f.file("old.pdf")) == Data("old".utf8))
        _ = try await Saver.save(job, to: f.file("old.pdf"), original: a, trash: f.trash)
        let bin = try FileManager.default.contentsOfDirectory(at: f.file("trash"), includingPropertiesForKeys: nil)
        #expect(bin.count == 1 && (try? Data(contentsOf: bin[0])) == Data("old".utf8))
        #expect(!f.names.contains { $0.hasPrefix(".") })
        await #expect(throws: Trouble.self) { try await Saver.save(job, to: f.file("no such folder/x.pdf"), original: a, trash: f.trash) }
    }

    /// A page that cannot be drawn, and a save that is called off, leave nothing.
    @Test func nothingHalfDone() async throws {
        struct Broken: PageSource {
            let info = FileInfo(kind: .pdf, pages: [.init(width: 100, height: 100), .init(width: 100, height: 100)])
            func draw(_ p: Int, width: Int, height: Int) throws -> Raster { if p == 1 { throw Trouble.damaged("Bad.") }; return try Raster(width: width, height: height) }
            func text(_ p: Int) throws -> [Piece] { [] }
        }
        let f = Folder(), job = SaveJob(source: Broken(), marks: [], style: Style(), options: Options(), read: { _ in PageRead() })
        do { _ = try await Saver.save(job, to: f.file("x.pdf"), original: nil, trash: f.trash); Issue.record("saved") } catch let t as Trouble { #expect(t.text.contains("Page 2")) }
        let o = try Original(Raw("").data), good = SaveJob(source: o, marks: [], style: Style(), options: Options(), read: { _ in PageRead() })
        let t = Task { try await Saver.save(good, to: f.file("y.pdf"), original: nil, trash: f.trash) }
        t.cancel()
        _ = await t.result
        #expect(f.names.isEmpty)
    }

    @Test func removedWordsThatStayElsewhereAreNamed() async throws {
        let f = Folder(), d = Raw("BT /F1 14 Tf 72 700 Td (Quintus Ambervale, 12 Holloway Lane, and more) Tj ET BT /F1 14 Tf 72 500 Td (Dear Mr Ambervale and more) Tj ET").data, t = try Original(d).text(0)
        func box(_ n: Int) -> Mark { Mark(page: 0, places: [t.prefix(n).map(\.place).reduce(t[0].place) { $0.union($1) }.insetBy(dx: -0.004, dy: -0.002)], origin: .box) }
        // The full name is gone, the surname alone still stands there; the same for a whole line in one box
        for n in [2, 7] { #expect(try await save(d, [box(n)], f, "\(n).pdf").0.left.map(\.text) == ["Ambervale"]) }
    }
    @Test func stopIsHeardWhilePagesAreRead() async throws {
        struct Blank: PageSource { let info = FileInfo(kind: .pdf, pages: Array(repeating: .init(width: 612, height: 792), count: 500)); func draw(_ p: Int, width: Int, height: Int) throws -> Raster { try Raster(width: width, height: height) }; func text(_ p: Int) throws -> [Piece] { [] } }
        final class Count: @unchecked Sendable { private let l = NSLock(); private var n = 0; func up() { l.withLock { n += 1 } }; var now: Int { l.withLock { n } } }
        let f = Folder(), c = Count()
        let job = SaveJob(source: Blank(), marks: [Mark(page: 0, isOnEveryPage: true, places: [CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1)], origin: .box)], style: Style(), options: Options(isSearchable: false)) { _ in c.up(); withUnsafeCurrentTask { $0?.cancel() }; return PageRead() }
        let t = Task { try await Saver.save(job, to: f.file("x.pdf"), original: nil, trash: f.trash) }
        await #expect(throws: CancellationError.self) { try await t.value }
        #expect(c.now == 1 && f.names.isEmpty)
    }
    @Test func tinyPicturesCanBeSaved() async throws {
        let f = Folder()
        for (w, h) in [(1, 1), (2, 2), (40, 2), (2, 40), (6, 6)] { #expect(try await save(photo(.png, [], width: w, height: h), [], f, "\(w)-\(h).png", Options(format: .png)).0.pages == 1) }
    }
}

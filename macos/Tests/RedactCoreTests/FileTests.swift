import Foundation
import PDFKit
@testable import RedactCore
import Testing
import UniformTypeIdentifiers

@Suite struct FileTests {
    /// Where the ink of a word is must be where the word is said to stand, however the page is turned and cut.
    @Test(arguments: [0, 90, 180, 270]) func wordsStandWhereTheirInkIs(turn: Int) throws {
        for crop in ["", "/CropBox[60 90 500 740]"] {
            let o = try Original(Raw("BT /F1 14 Tf 100 600 Td (Ambervale) Tj ET", media: "-20 10 612 792", page: "/Rotate \(turn)\(crop)").data)
            let d = o.info.dots(0, dpi: 144), r = try o.draw(0, width: d.width, height: d.height), p = try #require(try o.text(0).first)
            #expect(p.text == "Ambervale")
            let a = Area(left: Int(p.place.minX * Double(d.width)) - 1, top: Int(p.place.minY * Double(d.height)) - 1, right: Int(p.place.maxX * Double(d.width)) + 2, bottom: Int(p.place.maxY * Double(d.height)) + 2)
            #expect(darkest(r, a) < 80)
            var outside = 255
            for y in 0..<r.height { for x in 0..<r.width where !a.contains(x, y) { outside = min(outside, r[x, y].red) } }
            #expect(outside > 200, "turn \(turn), crop \(crop)")
        }
    }

    @Test func wordsInPieces() throws {
        // Kerned, moved letter by letter, broken at the end of a line, and slanted
        let o = try Original(Raw("""
        BT /F1 12 Tf 100 700 Td [(Am) 40 (ber) -60 (vale)] TJ ET
        BT /F1 12 Tf 100 660 Td (Q) Tj 9.4 0 Td (u) Tj 6.7 0 Td (intus) Tj ET
        BT /F1 12 Tf 100 620 Td (the name Amber-) Tj 0 -14 Td (vale again) Tj ET
        BT /F1 12 Tf 0.7071 0.7071 -0.7071 0.7071 300 400 Tm (Ambervale) Tj ET
        """).data)
        let t = try o.text(0)
        #expect(Finder.find("Ambervale", in: t, page: 0, isSeen: false).count == 3)
        #expect(Finder.find("quintus", in: t, page: 0, isSeen: false).count == 1)
        let broken = Finder.find("Ambervale", in: t, page: 0, isSeen: false).first { $0.places.count == 2 }
        #expect(broken != nil)
    }

    @Test func whatIsNotSeenIsNotDrawn() throws {
        let o = try Original(Raw("/OC /L BDC BT /F1 60 Tf 100 400 Td (LAYER) Tj ET EMC", page: "/Annots[8 0 R 9 0 R 10 0 R]", catalog: "/OCProperties<</OCGs[7 0 R]/D<</OFF[7 0 R]>>>>", resources: "/Properties<</L 7 0 R>>",
                                 more: ["<</Type/OCG/Name(Secret layer)>>", "<</Type/Annot/Subtype/Text/Rect[200 500 220 520]/Contents(note)/Open true/Popup 10 0 R>>",
                                        "<</Type/Annot/Subtype/Square/F 2/Rect[300 500 400 600]/C[0 0 0]/IC[0 0 0]>>", "<</Type/Annot/Subtype/Popup/Rect[100 100 300 300]/Open true/Parent 8 0 R>>"]).data)
        let r = try o.draw(0, width: 612, height: 792)
        #expect(darkest(r, Area(left: 0, top: 0, right: 612, bottom: 792)) == 255)
        #expect(o.info.hidden.contains("layers") && o.info.hidden.contains { $0.contains("note") })
    }

    @Test func filesThatAreRefused() throws {
        func why(_ d: Data) -> String { do { _ = try Original(d); return "opened" } catch { return error.text } }
        #expect(why(Data()).contains("empty"))
        #expect(why(Data("%PDF-1.7 nothing".utf8)).contains("damaged"))
        #expect(why(Data("Hello".utf8)).contains("not a PDF"))
        let p = photo(.jpeg, [("Hello", CGPoint(x: 100, y: 100))])
        #expect(why(Data(p.prefix(p.count / 2))).contains("missing"))
        let locked = PDFDocument(data: Raw("").data)!, f = Folder()
        locked.write(to: f.file("l.pdf"), withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "y"])
        #expect(why(try Data(contentsOf: f.file("l.pdf"))).contains("password"))
        // A PNG that says it is enormous
        var big = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let small = photo(.png, [], width: 20, height: 20, secrets: false)
        big = small
        big.replaceSubrange(16..<24, with: [0, 1, 0, 0, 0, 1, 0, 0])
        #expect(why(big) != "opened")
        var many = Raw("")
        many.objects += Array(repeating: "<</Type/Page/Parent 2 0 R/MediaBox[0 0 10 10]>>", count: 1000)
        many.objects[1] = "<</Type/Pages/Kids[3 0 R \((7..<1007).map { "\($0) 0 R" }.joined(separator: " "))]/Count 1001>>"
        #expect(why(many.data).contains("1000 pages") || why(many.data).contains("1,000 pages"))
    }

    @Test func photosAreUprightAndTheirSquaresKnown() throws {
        for turn in 1...8 {
            let o = try Original(photo(.jpeg, [], width: 100, height: 60, turn: turn))
            #expect(o.info.pages[0].width == (turn >= 5 ? 60 : 100))
        }
        #expect(try Original(photo(.jpeg, [])).info.hidden.contains("the place"))
    }

    @Test func aLinkIsReadButNothingElse() throws {
        let f = Folder()
        try Data("abc".utf8).write(to: f.file("a"))
        try FileManager.default.createSymbolicLink(at: f.file("b"), withDestinationURL: f.file("a"))
        #expect(try Original.read(f.file("b")) == Data("abc".utf8))
        #expect(throws: Trouble.self) { try Original.read(f.url) }
        #expect(throws: Trouble.missing) { try Original.read(f.file("c")) }
    }
}

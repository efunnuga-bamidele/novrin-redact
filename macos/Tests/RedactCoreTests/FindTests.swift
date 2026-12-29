import CoreGraphics
import Foundation
@testable import RedactCore
import Testing

@Suite struct FindTests {
    /// Lines of words, each word ten letters wide at most.
    private func pieces(_ lines: String...) -> [Piece] {
        lines.enumerated().flatMap { n, l in
            var x = 0.0
            return l.split(separator: " ").map { w in defer { x += Double(w.count + 1) * 0.01 }; return Piece(String(w), CGRect(x: x, y: Double(n) * 0.05, width: Double(w.count) * 0.01, height: 0.03), line: n) }
        }
    }
    private func texts(_ word: String, _ p: [Piece], seen: Bool = false, whole: Bool = false) -> [String] { Finder.find(word, in: p, page: 0, isSeen: seen, wholeWords: whole).map(\.text) }

    @Test func spellingDoesNotMatter() {
        let p = pieces("Dr. ÉLODIE Öfﬁng, Straße 5", "Am\u{AD}ber\u{200B}vale ＡＢＣ")
        #expect(texts("elodie", p) == ["ÉLODIE"])
        #expect(texts("offing", p) == ["Öfﬁng,"])
        #expect(texts("STRASSE", p) == ["Straße"])
        #expect(texts("Ambervale", p).count == 1)
        #expect(texts("abc", p).count == 1)
        #expect(texts("Straße 5", p) == ["Straße 5"])
    }
    @Test func wholeWordAndPart() {
        let p = pieces("planning with Ann and the red hat")
        #expect(texts("ann", p) == ["planning", "Ann"])
        #expect(texts("ann", p, whole: true) == ["Ann"])
        #expect(texts("her", p).isEmpty)
        #expect(texts("", p).isEmpty && texts("  ", p).isEmpty && texts("\u{AD}", p).isEmpty)
    }
    @Test func spacedLettersAndLineBreaks() {
        #expect(texts("Meier", pieces("M e i e r")) == ["M e i e r"])
        #expect(Finder.find("Quintus Ambervale", in: pieces("signed Quintus", "Ambervale today"), page: 0, isSeen: false).first?.places.count == 2)
        #expect(texts("Ambervale", pieces("for Amber-", "vale today")).count == 1)
        #expect(texts("AB-12", pieces("AB-", "12")).count == 1)
    }
    @Test func lettersThatLookAlike() {
        #expect(texts("DE15 0S8", pieces("DEl5 O58"), seen: true).count == 1)
        #expect(texts("DE15", pieces("DEl5")).isEmpty)
    }
    @Test func writingWithoutGaps() {
        let p = "株式会社山田太郎".enumerated().map { Piece(String($1), CGRect(x: Double($0) * 0.02, y: 0, width: 0.02, height: 0.02), line: 0, isGlued: $0 > 0) }
        #expect(texts("山田", p) == ["山田"])
    }
    @Test func foundTwiceIsOnePlace() {
        let a = Hit(page: 0, places: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02)], text: "a", context: ""), b = Hit(page: 0, places: [CGRect(x: 0.11, y: 0.1, width: 0.2, height: 0.02)], text: "a", context: "")
        let m = Finder.merged([a], [b])
        #expect(m.count == 1 && abs(m[0].places[0].width - 0.21) < 1e-9)
    }

    private func suggestions(_ lines: String...) -> [String] {
        var r = PageRead()
        r.layer = lines.enumerated().flatMap { n, l in pieces(l).map { Piece($0.text, $0.place.offsetBy(dx: 0, dy: Double(n) * 0.05), line: n) } }
        return Suggest.all(r, page: 0).map { "\($0.kind.rawValue):\($0.text)" }
    }
    @Test func suggestionsAreFound() {
        #expect(suggestions("write to quintus.ambervale@example.org please") == ["email:quintus.ambervale@example.org"])
        #expect(suggestions("IBAN DE89 3704 0044 0532 0130 00 thanks") == ["bank:DE89 3704 0044 0532 0130 00"])
        #expect(suggestions("IBAN DE88 3704 0044 0532 0130 00 thanks").allSatisfy { !$0.hasPrefix("bank") })
        #expect(suggestions("card 4111 1111 1111 1111 ok") == ["card:4111 1111 1111 1111"])
        #expect(suggestions("card 4111 1111 1111 1112 ok").allSatisfy { !$0.hasPrefix("card") })
        #expect(suggestions("Date of birth", "14 March 1978") == ["birth:14 March 1978"])
        #expect(suggestions("geboren am 14.03.1978 in Basel") == ["birth:14.03.1978"])
        #expect(suggestions("invoice of 14.03.2026").isEmpty)
        #expect(suggestions("call +41 44 668 18 00 now").contains { $0.hasPrefix("phone:") })
        #expect(suggestions("see www.example.org/quintus now").contains { $0.hasPrefix("web:") })
    }
    @Test func longLinesDoNotTakeForever() {
        let start = Date()
        _ = suggestions(String(repeating: "a.", count: 100_000) + "@", String(repeating: "1 ", count: 50_000))
        var r = PageRead()
        r.layer = (0..<Limits.words).map { Piece("aaaaaaaaaa", CGRect(x: 0, y: 0, width: 0.1, height: 0.1), line: $0 / 10) }
        _ = Suggest.all(r, page: 0)
        _ = r.find(String(repeating: "a", count: 9) + "b", page: 0)
        #expect(Date().timeIntervalSince(start) < 60)
    }

    @Test func undoAndRedo() {
        var e = Editor()
        e.change("Mark") { $0.marks.append(Mark(page: 0, places: [CGRect(x: 0.1, y: 0.1, width: 2, height: 0.1)], origin: .box)) }
        #expect(e.state.marks[0].places[0].maxX == 1)
        e.change("Words", key: "label") { $0.style.label = "r" }
        e.change("Words", key: "label") { $0.style.label = "re" }
        #expect(e.undos.count == 2)
        e.undo(); #expect(e.state.style.label.isEmpty)
        e.undo(); #expect(e.state.marks.isEmpty)
        e.redo(); e.redo()
        #expect(e.state.style.label == "re" && e.state.marks.count == 1)
        e.change("Nothing") { _ in }
        #expect(e.undos.count == 2)
    }

    @Test func draftsHoldNoWords() throws {
        let f = Folder(), file = f.file("Letter.pdf")
        try Data("content".utf8).write(to: file)
        var s = Editor.State()
        s.marks = [Mark(page: 2, places: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)], origin: .search)]
        let id = UUID(), d = Draft(original: file, stamp: Stamp(Data("content".utf8)), state: s, options: Options())
        let first = try #require(Drafts(f.file("Open")))
        try first.save(d, id)
        let second = try #require(Drafts(f.file("Open")))
        // Still in use by the first
        #expect(second.leftBehind().isEmpty)
        let raw = try #require(try FileManager.default.subpathsOfDirectory(atPath: f.file("Open").path).first { $0.hasSuffix(".json") })
        #expect(try FileManager.default.attributesOfItem(atPath: f.file("Open").appendingPathComponent(raw).path)[.posixPermissions] as? Int == 0o600)
        first.remove(id)
        first.end()
        #expect(second.leftBehind().isEmpty)
        // As a crash leaves it
        let old = f.file("Open").appendingPathComponent(UUID().uuidString), place = old.appendingPathComponent(id.uuidString + ".json")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try JSONEncoder().encode(d).write(to: place)
        try Data().write(to: old.appendingPathComponent("lock"))
        let found = second.leftBehind()
        #expect(found.count == 1 && found[0].draft == d && found[0].draft?.original.lastPathComponent == "Letter.pdf")
        // A file at which the app stopped is known at the next start
        #expect(!second.begin(found[0]) && second.begin(found[0]))
        second.ended(found[0])
        #expect(!second.begin(found[0]))
        try Data("{}".utf8).write(to: place)
        #expect(second.leftBehind().first.map { $0.draft == nil } == true)
        second.forget(second.leftBehind()[0])
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func wordsArePickedAsOneDrags() throws {
        var r = PageRead()
        r.layer = [Piece("one", CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), line: 0), Piece("two", CGRect(x: 0.22, y: 0.1, width: 0.1, height: 0.02), line: 0), Piece("three", CGRect(x: 0.1, y: 0.14, width: 0.1, height: 0.02), line: 1)]
        let h = try #require(r.span(from: CGPoint(x: 0.25, y: 0.11), to: CGPoint(x: 0.4, y: 0.15), page: 3))
        #expect(h.text == "two three" && h.places.count == 2 && h.page == 3)
        // Backwards is the same; beginning on nothing is nothing
        #expect(r.span(from: CGPoint(x: 0.15, y: 0.15), to: CGPoint(x: 0.25, y: 0.11), page: 3) == h)
        #expect(r.span(from: CGPoint(x: 0.7, y: 0.7), to: CGPoint(x: 0.25, y: 0.11), page: 3) == nil)
        // Only what is seen counts when the file has no words there
        r.seen = [Piece("scan", CGRect(x: 0.6, y: 0.6, width: 0.2, height: 0.2), line: 0)]
        #expect(r.span(from: CGPoint(x: 0.7, y: 0.7), to: CGPoint(x: 0.7, y: 0.7), page: 0)?.text == "scan")
    }
    @Test func namesOfFilesAndCoveredPlaces() {
        #expect(Saver.tells("Letter to Mr Ambervale", ["ambervale", "Quintus"]) == ["ambervale"])
        #expect(Saver.tells("Letter", ["ambervale", "a"]).isEmpty)
        #expect(Saver.telling(["Mr Quintus and the 4111 1111", "20417 山田太郎"]) == ["Quintus", "20417", "山田太郎"])
        let m = [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)]
        #expect(Editor.covers(m, m) && Editor.covers(m, [CGRect(x: 0.15, y: 0.12, width: 0.1, height: 0.02)]))
        #expect(!Editor.covers(m, [CGRect(x: 0.15, y: 0.12, width: 0.2, height: 0.02)]) && !Editor.covers([], m))
    }
}

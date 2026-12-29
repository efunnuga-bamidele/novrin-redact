import CoreGraphics
import Foundation

/// A place where something stands, over one or more lines.
public struct Hit: Equatable, Sendable {
    public var page: Int
    public var places: [CGRect]
    public var text: String
    /// The line around it.
    public var context: String
}

/// Looks for words in pieces of text, whatever they are cut into.
public enum Finder {
    /// Capital letters, accents, ligatures, width and invisible signs do not matter. `isSeen`: letters that text recognition mixes up are the same.
    static func fold(_ s: String, isSeen: Bool = false) -> [UInt16] {
        let plain = s.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "ß", with: "ss")
        var out: [UInt16] = []
        for u in plain.unicodeScalars {
            switch u.properties.generalCategory {
            case .format, .control, .spaceSeparator, .lineSeparator, .paragraphSeparator, .nonspacingMark: continue
            case .dashPunctuation: out.append(45)
            default:
                switch u {
                case "\u{2018}", "\u{2019}", "\u{201A}", "`", "\u{00B4}": out.append(39)
                case "\u{2212}": out.append(45)
                case "o" where isSeen: out.append(48)
                case "l" where isSeen, "i" where isSeen, "|" where isSeen, "\u{131}" where isSeen: out.append(49)
                case "s" where isSeen: out.append(53)
                case "b" where isSeen: out.append(56)
                default: out.append(contentsOf: String(u).utf16)
                }
            }
        }
        return out
    }

    /// All pieces of a page in one row, without the gaps, which are only noted.
    struct Flow {
        var letters: [UInt16] = []
        /// For each letter the piece it is from.
        var owner: [Int] = []
        /// Letters that have a gap before them.
        var gaps: Set<Int> = []

        init(_ pieces: [Piece], isSeen: Bool) {
            var wasCut = false
            for (n, p) in pieces.enumerated() {
                var f = Finder.fold(p.text, isSeen: isSeen)
                guard !f.isEmpty else { continue }
                if !p.isGlued, !wasCut { gaps.insert(letters.count) }
                wasCut = false
                // A word broken at the end of a line
                if f.count > 1, f.last == 45, n + 1 < pieces.count, pieces[n + 1].line != p.line, pieces[n + 1].text.first?.isLowercase == true { f.removeLast(); wasCut = true }
                letters += f
                owner += Array(repeating: n, count: f.count)
            }
        }
        private func isLetter(_ i: Int) -> Bool { UnicodeScalar(letters[i]).map { CharacterSet.alphanumerics.contains($0) } ?? true }
        func isEdge(_ i: Int) -> Bool { i <= 0 || i >= letters.count || gaps.contains(i) || !isLetter(i - 1) || !isLetter(i) }
    }
    struct Term {
        var letters: [UInt16] = []
        var gaps: Set<Int> = []
        init(_ s: String, isSeen: Bool) {
            for w in s.split(whereSeparator: \.isWhitespace) {
                let f = Finder.fold(String(w), isSeen: isSeen)
                if !letters.isEmpty, !f.isEmpty { gaps.insert(letters.count) }
                letters += f
            }
        }
    }

    static func ranges(of t: Term, in f: Flow, wholeWords: Bool) -> [Range<Int>] {
        let n = t.letters.count
        guard n > 0, f.letters.count >= n else { return [] }
        var out: [Range<Int>] = [], i = 0
        f.letters.withUnsafeBufferPointer { a in
            t.letters.withUnsafeBufferPointer { b in
                next: while i + n <= a.count {
                    if a[i] == b[0] {
                        for k in 1..<max(1, n) where a[i + k] != b[k] { i += 1; continue next }
                        let isAligned = f.isEdge(i) && f.isEdge(i + n)
                        // A gap in the text that is not in the word: only when the pieces make exactly this word. “her” is not in “the red”.
                        if isAligned || (!wholeWords && !(i + 1..<max(i + 1, i + n)).contains { f.gaps.contains($0) && !t.gaps.contains($0 - i) }) { out.append(i..<i + n); i += n; continue }
                    }
                    i += 1
                }
            }
        }
        return out
    }

    public static func find(_ word: String, in pieces: [Piece], page: Int, isSeen: Bool, wholeWords: Bool = false) -> [Hit] {
        let term = Term(word, isSeen: isSeen)
        guard !term.letters.isEmpty else { return [] }
        let flow = Flow(pieces, isSeen: isSeen)
        var out: [Hit] = []
        for r in ranges(of: term, in: flow, wholeWords: wholeWords) { out.append(hit(flow.owner[r.lowerBound]...flow.owner[r.upperBound - 1], pieces, page)) }
        // Twice in one word is one place
        return out.reduce(into: []) { if $0.last?.places != $1.places { $0.append($1) } }
    }

    static func hit(_ r: ClosedRange<Int>, _ pieces: [Piece], _ page: Int) -> Hit {
        var from = r.lowerBound, to = r.upperBound
        while from > 0, pieces[from].line == pieces[r.lowerBound].line { from -= 1 }
        if pieces[from].line != pieces[r.lowerBound].line { from += 1 }
        while to < pieces.count - 1, pieces[to].line == pieces[r.upperBound].line { to += 1 }
        if pieces[to].line != pieces[r.upperBound].line { to -= 1 }
        from = max(from, r.lowerBound - 6)
        to = min(to, r.upperBound + 6)
        return Hit(page: page, places: places(Array(pieces[r])), text: join(pieces[r]), context: join(pieces[from...to]))
    }
    /// One rectangle for each line.
    static func places(_ all: [Piece]) -> [CGRect] {
        var out: [CGRect] = [], last: Piece?
        for p in all {
            if let l = last, let r = out.last, l.line == p.line, min(r.maxY, p.place.maxY) - max(r.minY, p.place.minY) > min(r.height, p.place.height) * 0.4 { out[out.count - 1] = r.union(p.place) } else { out.append(p.place) }
            last = p
        }
        return out
    }
    static func join(_ all: some Sequence<Piece>) -> String { all.enumerated().map { $0 == 0 || $1.isGlued ? $1.text : " " + $1.text }.joined() }

    /// Places that both the text and text recognition found are one, as large as both together.
    public static func merged(_ a: [Hit], _ b: [Hit]) -> [Hit] {
        var out = a
        for h in b {
            if let n = out.firstIndex(where: { $0.page == h.page && isSame($0.places, h.places) }) {
                for r in h.places {
                    if let k = out[n].places.indices.max(by: { shared(out[n].places[$0], r) < shared(out[n].places[$1], r) }), shared(out[n].places[k], r) > 0.3 { out[n].places[k] = out[n].places[k].union(r) } else { out[n].places.append(r) }
                }
            } else { out.append(h) }
        }
        return out.sorted { ($0.page, $0.places[0].minY, $0.places[0].minX) < ($1.page, $1.places[0].minY, $1.places[0].minX) }
    }
    /// How much of the smaller one lies in the other.
    static func shared(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let small = min(a.width * a.height, b.width * b.height)
        return small > 0 ? i.width * i.height / small : 1
    }
    private static func isSame(_ a: [CGRect], _ b: [CGRect]) -> Bool { a.contains { x in b.contains { shared(x, $0) > 0.5 } } }
}

/// What was found on a page: its text from the file, its text as it is seen, faces and codes.
public struct PageRead: Equatable, Sendable {
    public struct Code: Equatable, Sendable { public var place: CGRect, text: String }
    public var layer: [Piece] = [], seen: [Piece] = [], faces: [CGRect] = [], codes: [Code] = []
    /// Why the text in the file could not be used.
    public var trouble: String?
    public init() {}

    public func find(_ word: String, page: Int, wholeWords: Bool = false) -> [Hit] {
        Finder.merged(Finder.find(word, in: layer, page: page, isSeen: false, wholeWords: wholeWords), Finder.find(word, in: seen, page: page, isSeen: true, wholeWords: wholeWords))
    }
    /// The words from one place to another, as one drags over them. From the file when it has some there, else as they are seen.
    public func span(from a: CGPoint, to b: CGPoint, page: Int) -> Hit? {
        for all in [layer, seen] {
            guard let i = Self.nearest(a, all, isStart: true), let j = Self.nearest(b, all, isStart: false) else { continue }
            return Finder.hit(min(i, j)...max(i, j), all, page)
        }
        return nil
    }
    private static func nearest(_ p: CGPoint, _ all: [Piece], isStart: Bool) -> Int? {
        func away(_ r: CGRect) -> Double { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY) * (isStart ? 3 : 12)) }
        guard let n = all.indices.min(by: { away(all[$0].place) < away(all[$1].place) }) else { return nil }
        // One begins on a word, but may end beside one
        return isStart && away(all[n].place) > 0.012 ? nil : n
    }
    /// The words that lie in these places for the larger part, from the file and as seen.
    public func texts(in places: [CGRect]) -> [String] {
        func inside(_ all: [Piece]) -> String { Finder.join(all.filter { p in places.contains { r in let i = r.intersection(p.place); return !i.isNull && i.width * i.height > p.place.width * p.place.height * 0.5 } }) }
        return [inside(layer), inside(seen)].filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

import CoreGraphics
import Foundation

/// Something the app thinks may be private. It can be wrong, and it misses things.
public struct Suggestion: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Codable, Sendable { case email, phone, bank, card, birth, web, face, code }
    public var kind: Kind
    public var page: Int
    public var places: [CGRect]
    public var text: String
    public var id: String { "\(kind.rawValue)-\(page)-" + places.map { "\(Int($0.midX * 1e4)).\(Int($0.midY * 1e4))" }.joined(separator: "-") }
}

public enum Suggest {
    public static func all(_ r: PageRead, page: Int) -> [Suggestion] {
        var out: [Suggestion] = []
        for kind in Suggestion.Kind.allCases {
            let hits = Finder.merged(inText(r.layer, page).filter { $0.0 == kind }.map(\.1), inText(r.seen, page).filter { $0.0 == kind }.map(\.1))
            out += hits.map { Suggestion(kind: kind, page: page, places: $0.places, text: $0.text) }
        }
        out += r.faces.map { Suggestion(kind: .face, page: page, places: [$0], text: "") }
        out += r.codes.map { Suggestion(kind: .code, page: page, places: [$0.place], text: $0.text) }
        return out
    }

    private static let birthWords = ["born", "birth", "dob", "geboren", "geburt", "geb.", "né le", "née le", "naissance", "nacimiento", "nacido", "nacida", "nascita", "nato", "nata", "geboorte", "fødsel", "född"]
    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    private static func pattern(_ s: String) -> NSRegularExpression { try! NSRegularExpression(pattern: s, options: [.caseInsensitive]) }
    private static let email = pattern(#"[\p{L}0-9._%+\-]{1,64}\s?@\s?[\p{L}0-9\-]{1,63}(?:\.[\p{L}0-9\-]{1,63}){1,5}"#)
    private static let bank = pattern(#"(?<![A-Z0-9])[A-Z]{2}[0-9O]{2}(?:[ \-]?[A-Z0-9]){11,30}"#)
    private static let card = pattern(#"(?<![0-9])[2-6][0-9]{3}(?:[ \-]?[0-9]){9,15}(?![0-9])"#)
    private static let date = pattern(#"(?<![0-9])(?:[0-9]{1,2}\s?[./\-]\s?[0-9]{1,2}\s?[./\-]\s?(?:[0-9]{4}|[0-9]{2})|[0-9]{4}\s?[./\-]\s?[0-9]{1,2}\s?[./\-]\s?[0-9]{1,2}|[0-9]{1,2}(?:st|nd|rd|th|\.)?\s?(?:of\s)?\p{L}{3,10}\.?,?\s?[0-9]{4}|\p{L}{3,10}\.?\s[0-9]{1,2}(?:st|nd|rd|th)?,?\s[0-9]{4})(?![0-9])"#)

    private static func inText(_ pieces: [Piece], _ page: Int) -> [(Suggestion.Kind, Hit)] {
        var out: [(Suggestion.Kind, Hit)] = [], start = 0, before = ""
        while start < pieces.count {
            var end = start
            while end < pieces.count, pieces[end].line == pieces[start].line { end += 1 }
            // The line as one string, and for each letter the piece it is from
            var s = "", owner: [Int] = []
            for n in start..<end {
                if n > start, !pieces[n].isGlued { s += " "; owner.append(n) }
                s += pieces[n].text
                owner += Array(repeating: n, count: pieces[n].text.utf16.count)
            }
            let all = NSRange(location: 0, length: (s as NSString).length)
            var taken: [NSRange] = []
            func take(_ kind: Suggestion.Kind, _ r: NSRange) {
                guard r.length > 0, !taken.contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return }
                taken.append(r)
                out.append((kind, Finder.hit(owner[r.location]...owner[NSMaxRange(r) - 1], pieces, page)))
            }
            // Very long lines are no lines
            if all.length <= 5_000 {
                for m in email.matches(in: s, range: all) { take(.email, m.range) }
                for m in bank.matches(in: s, range: all) { if let n = accountLength((s as NSString).substring(with: m.range)) { take(.bank, NSRange(location: m.range.location, length: n)) } }
                for m in card.matches(in: s, range: all) where isCard((s as NSString).substring(with: m.range)) { take(.card, m.range) }
                // The word for birth may stand in the line above, as in forms
                let near = (before + " " + s).lowercased()
                if birthWords.contains(where: { near.contains($0) }) { for m in date.matches(in: s, range: all) { take(.birth, m.range) } }
                for m in detector.matches(in: s, range: all) {
                    if m.resultType == .phoneNumber, (s as NSString).substring(with: m.range).filter(\.isNumber).count >= 6 { take(.phone, m.range) }
                    if m.resultType == .link { take(m.url?.scheme == "mailto" ? .email : .web, m.range) }
                }
            }
            before = s
            start = end
        }
        return out
    }

    private static let lengths = ["AD": 24, "AE": 23, "AL": 28, "AT": 20, "BA": 20, "BE": 16, "BG": 22, "CH": 21, "CY": 28, "CZ": 24, "DE": 22, "DK": 18, "EE": 20, "ES": 24, "FI": 18, "FO": 18, "FR": 27, "GB": 22, "GE": 22, "GI": 23, "GL": 18, "GR": 27, "HR": 21, "HU": 28, "IE": 22, "IL": 23, "IS": 26, "IT": 27, "LI": 21, "LT": 20, "LU": 20, "LV": 21, "MC": 27, "MD": 24, "ME": 22, "MK": 19, "MT": 31, "NL": 18, "NO": 15, "PL": 28, "PT": 25, "RO": 24, "RS": 22, "SA": 24, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "TR": 26, "UA": 29]
    /// How many letters of `s` are an account number (IBAN) whose check digits are right.
    static func accountLength(_ s: String) -> Int? {
        guard let want = lengths[s.prefix(2).uppercased()] else { return nil }
        var kept = "", used = 0
        for c in s { used += c.utf16.count; if c.isLetter || c.isNumber { kept.append(c) }; if kept.count == want { break } }
        guard kept.count == want else { return nil }
        var rest = 0
        for c in (kept.dropFirst(4) + kept.prefix(4)).uppercased() {
            guard let v = Int(String(c), radix: 36) else { return nil }
            rest = (rest * (v > 9 ? 100 : 10) + v) % 97
        }
        return rest == 1 ? used : nil
    }
    static func isCard(_ s: String) -> Bool {
        let d = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(d.count), Set(d).count > 1 else { return false }
        return d.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : $1.element * 2 > 9 ? $1.element * 2 - 9 : $1.element * 2) } % 10 == 0
    }
}

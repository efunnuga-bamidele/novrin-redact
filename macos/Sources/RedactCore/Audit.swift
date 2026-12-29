import CoreGraphics
import Foundation

/// Goes through a finished PDF from the first byte to the last and stops at anything that is not a page, its picture or its words.
/// So whatever a PDF could hide has no place to be.
enum Audit {
    struct Page { var size: CGSize, width, height: Int, jpeg: Data, words: [Piece] }

    static func pdf(_ data: Data) throws(Trouble) -> [Page] {
        var c = Cursor(data)
        do {
            return try read(&c)
        } catch { throw .damaged("There is something in the new file that does not belong there (at byte \(c.at)).") }
    }
    private struct Stop: Error {}

    private struct Cursor {
        let d: Data
        var at = 0
        init(_ x: Data) { d = x.startIndex == 0 ? x : Data(x) }
        mutating func want(_ s: String) throws { try want(Data(s.utf8)) }
        mutating func want(_ x: Data) throws { guard d.count - at >= x.count, d[at..<at + x.count] == x else { throw Stop() }; at += x.count }
        mutating func has(_ s: String) -> Bool { do { try want(s); return true } catch { return false } }
        mutating func whole() throws -> Int {
            let from = at
            while at < d.count, (48...57).contains(d[at]), at - from < 12 { at += 1 }
            guard at > from, let n = Int(String(decoding: d[from..<at], as: UTF8.self)), at - from == String(n).count else { throw Stop() }
            return n
        }
        /// As we write them: two digits behind the point.
        mutating func number() throws -> Double {
            let isLess = has("-"), a = try whole()
            try want(".")
            guard d.count - at >= 2, (48...57).contains(d[at]), (48...57).contains(d[at + 1]) else { throw Stop() }
            defer { at += 2 }
            let v = Double(a) + Double(Int(d[at] - 48) * 10 + Int(d[at + 1] - 48)) / 100
            return isLess ? -v : v
        }
        mutating func bytes(_ n: Int) throws -> Data { guard n >= 0, d.count - at >= n else { throw Stop() }; defer { at += n }; return d.subdata(in: at..<at + n) }
        mutating func stream(_ facts: String) throws -> Data {
            try want("<<\(facts)/Length ")
            let n = try whole()
            try want(">>stream\n")
            let b = try bytes(n)
            try want("\nendstream")
            return b
        }
    }

    private static func read(_ c: inout Cursor) throws -> [Page] {
        var places: [Int: Int] = [:]
        func begin(_ n: Int) throws { places[n] = c.at; try c.want("\(n) 0 obj\n") }
        func end() throws { try c.want("\nendobj\n") }
        try c.want(PDFWriter.head)
        try begin(1)
        try c.want("<</Type/Catalog/Pages 2 0 R>>")
        try end()
        var next = 3
        let hasWords = !c.d[c.at...].starts(with: Data("3 0 obj\n<</Type/Page/".utf8))
        if hasWords { for o in EmptyFont.objects { try begin(next); try c.want(o); try end(); next += 1 } }
        var out: [Page] = [], numbers: [Int] = []
        while !c.d[c.at...].starts(with: Data("2 0 obj\n".utf8)) {
            let n = next
            numbers.append(n)
            next += 3
            try begin(n)
            try c.want("<</Type/Page/Parent 2 0 R/MediaBox[0 0 ")
            let w = try c.number()
            try c.want(" ")
            let h = try c.number()
            guard w > 0, h > 0 else { throw Stop() }
            try c.want("]/Contents \(n + 1) 0 R/Resources<<\(hasWords ? "/Font<</F 3 0 R>>" : "")/XObject<</I \(n + 2) 0 R>>>>>>")
            try end()
            try begin(n + 1)
            let words = try words(try c.stream(""), CGSize(width: w, height: h), hasWords)
            try end()
            try begin(n + 2)
            try c.want("<</Type/XObject/Subtype/Image/Width ")
            let wide = try c.whole()
            try c.want("/Height ")
            let high = try c.whole()
            try c.want("/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length ")
            let size = try c.whole()
            try c.want(">>stream\n")
            let jpeg = try c.bytes(size)
            try c.want("\nendstream")
            try end()
            guard let real = JPEGParts.check(jpeg), real == (wide, high) else { throw Stop() }
            out.append(Page(size: CGSize(width: w, height: h), width: wide, height: high, jpeg: jpeg, words: words))
        }
        guard !out.isEmpty else { throw Stop() }
        try begin(2)
        try c.want("<</Type/Pages/Kids[\(numbers.map { "\($0) 0 R" }.joined(separator: " "))]/Count \(out.count)>>")
        try end()
        let start = c.at
        try c.want("xref\n0 \(next)\n0000000000 65535 f \n")
        for n in 1..<next { guard let p = places[n] else { throw Stop() }; try c.want(String(format: "%010ld 00000 n \n", p)) }
        try c.want("trailer\n<</Size \(next)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n")
        guard c.at == c.d.count else { throw Stop() }
        return out
    }

    /// The words of a page, and where they stand.
    private static func words(_ d: Data, _ size: CGSize, _ hasWords: Bool) throws -> [Piece] {
        var c = Cursor(d), out: [Piece] = [], line = 0
        let w = PDFWriter.number(size.width), h = PDFWriter.number(size.height)
        try c.want("q \(w) 0 0 \(h) 0 0 cm /I Do Q\n")
        while c.at < c.d.count {
            guard hasWords else { throw Stop() }
            try c.want("BT 3 Tr /F ")
            let high = try c.number()
            try c.want(" Tf ")
            let stretch = try c.number()
            try c.want(" Tz 1 0 0 1 ")
            let x = try c.number()
            try c.want(" ")
            let y = try c.number()
            try c.want(" Tm <")
            var code: [UInt16] = []
            while !c.has("> Tj ET\n") {
                guard let s = String(data: try c.bytes(4), encoding: .ascii), s.allSatisfy(\.isHexDigit), let v = UInt16(s, radix: 16) else { throw Stop() }
                code.append(v)
            }
            let hasSpace = code.last == 32
            if hasSpace { code.removeLast() }
            guard !code.isEmpty, high > 0, stretch > 0 else { throw Stop() }
            let wide = high * Double(code.count) * stretch / 100
            out.append(Piece(String(decoding: code, as: UTF16.self), CGRect(x: x / size.width, y: 1 - (y + high * 0.8) / size.height, width: wide / size.width, height: high / size.height), line: line))
            if !hasSpace { line += 1 }
        }
        return out
    }
}

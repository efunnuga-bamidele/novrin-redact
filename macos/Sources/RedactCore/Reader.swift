import CoreGraphics
import Foundation
import Vision

/// Apple's Vision, on this Mac: words, faces and codes on a drawn page.
public enum Reader {
    /// `guesses`: whether likely words may be put in for what is hard to read. Good for finding, wrong for what is written into the new file.
    public static func words(_ picture: Raster, guesses: Bool) throws(Trouble) -> [Piece] {
        // Nobody can read this, and macOS refuses it
        guard min(picture.width, picture.height) >= 5 else { return [] }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = guesses
        r.automaticallyDetectsLanguage = true
        // While macOS prepares its recognition for a new program, it can fail for a moment
        for wait in [2.0, 5, 0] {
            do { try VNImageRequestHandler(cgImage: picture.cgImage).perform([r]); break } catch {
                guard wait > 0 else { throw .refused("the text reading of macOS is not ready or failed.") }
                Thread.sleep(forTimeInterval: wait)
            }
        }
        let ink = Ink(picture)
        var out: [Piece] = []
        for (n, o) in (r.results ?? []).enumerated() {
            guard let best = o.topCandidates(1).first else { continue }
            var line: [Piece] = [], isLevel = true
            for w in best.string.split(whereSeparator: \.isWhitespace) {
                for (k, w) in parts(w).enumerated() {
                    guard let b = try? best.boundingBox(for: w.startIndex..<w.endIndex) else { continue }
                    let xs = [b.topLeft.x, b.topRight.x, b.bottomRight.x, b.bottomLeft.x], ys = [b.topLeft.y, b.topRight.y, b.bottomRight.y, b.bottomLeft.y].map { 1 - $0 }
                    if abs(b.topRight.y - b.topLeft.y) * Double(picture.height) > abs(b.topRight.x - b.topLeft.x) * Double(picture.width) * 0.05 || b.topRight.x < b.topLeft.x { isLevel = false }
                    line.append(Piece(String(w), CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!), line: n, isGlued: k > 0))
                }
            }
            guard !line.isEmpty else { continue }
            guard out.count + line.count <= Limits.words else { throw .refused("There are too many words on this page.") }
            ink.fit(&line, isLevel: isLevel)
            out += line
        }
        return out
    }

    /// In writing without gaps between the words, every sign is a piece for itself.
    private static func parts(_ w: Substring) -> [Substring] {
        var out: [Substring] = [], i = w.startIndex
        while i < w.endIndex {
            var j = w.index(after: i)
            if !Original.isIdeograph(w[i]) { while j < w.endIndex, !Original.isIdeograph(w[j]) { j = w.index(after: j) } }
            out.append(w[i..<j])
            i = j
        }
        return out
    }

    public static func faces(_ picture: Raster) throws(Trouble) -> [CGRect] {
        let r = VNDetectFaceRectanglesRequest()
        do { try VNImageRequestHandler(cgImage: picture.cgImage).perform([r]) } catch { throw .refused("macOS could not look for faces: \(error.localizedDescription)") }
        return (r.results ?? []).map { f in
            let b = f.boundingBox
            // Hair, ears and chin tell a lot too
            return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height).insetBy(dx: -b.width * 0.2, dy: -b.height * 0.3).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }
    public static func codes(_ picture: Raster) throws(Trouble) -> [PageRead.Code] {
        let r = VNDetectBarcodesRequest()
        do { try VNImageRequestHandler(cgImage: picture.cgImage).perform([r]) } catch { throw .refused("macOS could not look for codes: \(error.localizedDescription)") }
        return (r.results ?? []).map { c in
            let b = c.boundingBox, more = max(b.width * Double(picture.width), b.height * Double(picture.height)) * 0.04
            return .init(place: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height).insetBy(dx: -more / Double(picture.width), dy: -more / Double(picture.height)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)), text: c.payloadStringValue ?? "")
        }
    }

    /// Everything about one page. `picture` is the page as it is drawn.
    public static func read(_ picture: Raster, text: () throws -> [Piece]) throws -> PageRead {
        var out = PageRead()
        let ink = Ink(picture)
        do { out.layer = try text().map { p in var q = p; q.place = ink.grown(p.place); return q } } catch let t as Trouble { out.trouble = t.text }
        out.seen = try words(picture, guesses: true)
        out.faces = try faces(picture)
        out.codes = try codes(picture)
        return out
    }
}

/// Where there is writing in a picture.
struct Ink {
    private let grey: [UInt8], w: Int, h: Int
    init(_ r: Raster) { grey = r.grey(); w = r.width; h = r.height }

    private func area(_ p: CGRect) -> Area {
        func clamp(_ v: Double, _ m: Int) -> Int { v.isFinite ? min(m, max(0, Int(v))) : 0 }
        return Area(left: clamp(p.minX * Double(w), w), top: clamp(p.minY * Double(h), h), right: clamp((p.maxX * Double(w)).rounded(.up), w), bottom: clamp((p.maxY * Double(h)).rounded(.up), h))
    }
    private func place(_ a: Area) -> CGRect { CGRect(x: Double(a.left) / Double(w), y: Double(a.top) / Double(h), width: Double(a.width) / Double(w), height: Double(a.height) / Double(h)) }

    /// Tells writing from its ground: the ground is what most of the place consists of.
    private func test(_ a: Area) -> (Int, Int) -> Bool {
        var counts = [Int](repeating: 0, count: 256), sum = 0
        for y in a.top..<a.bottom { for x in a.left..<a.right { counts[Int(grey[y * w + x])] += 1 } }
        let ground = counts.firstIndex { sum += $0; return sum * 2 >= a.width * a.height } ?? 255
        return { x, y in abs(Int(grey[y * w + x]) - ground) > 48 }
    }

    /// Wider where writing goes on over the edge: fonts do not always tell the truth about how large their letters are.
    func grown(_ p: CGRect) -> CGRect {
        var a = area(p)
        guard a.width > 1, a.height > 1 else { return p }
        let isInk = test(a), up = a.height * 3 / 10, side = min(a.height, a.width * 4) * 3 / 10, start = a
        /// Whether ink in this line of dots touches ink in the one beside it.
        func row(_ y: Int, _ inner: Int) -> Bool { (a.left..<a.right).contains { x in isInk(x, y) && (max(a.left, x - 1)...min(a.right - 1, x + 1)).contains { isInk($0, inner) } } }
        func column(_ x: Int, _ inner: Int) -> Bool { (a.top..<a.bottom).contains { y in isInk(x, y) && (max(a.top, y - 1)...min(a.bottom - 1, y + 1)).contains { isInk(inner, $0) } } }
        while a.top > 0, start.top - a.top < up, row(a.top - 1, a.top) { a.top -= 1 }
        while a.bottom < h, a.bottom - start.bottom < up, row(a.bottom, a.bottom - 1) { a.bottom += 1 }
        while a.left > 0, start.left - a.left < side, column(a.left - 1, a.left) { a.left -= 1 }
        while a.right < w, a.right - start.right < side, column(a.right, a.right - 1) { a.right += 1 }
        return place(a)
    }

    /// Vision's borders between the words of a line are off by up to a letter. The gaps are in the picture: each border goes to the widest one close to it.
    /// In lines that are not level each word is made a little longer instead.
    func fit(_ line: inout [Piece], isLevel: Bool) {
        var a = line.map { area($0.place) }
        let high = a.map(\.height).max() ?? 0
        guard high > 4 else { return }
        guard isLevel, let first = a.first, let last = a.last, first.left < last.right else {
            for n in line.indices { let m = Double(min(a[n].width, a[n].height)) * 0.3; line[n].place = line[n].place.insetBy(dx: -m / Double(w), dy: -m / Double(h)) }
            return
        }
        let whole = Area(left: first.left, top: a.map(\.top).min()!, right: last.right, bottom: a.map(\.bottom).max()!)
        guard !whole.isEmpty else { return }
        let isInk = test(whole)
        func empty(_ x: Int) -> Bool { !(whole.top..<whole.bottom).contains { isInk(x, $0) } }
        for n in a.indices.dropLast() {
            let middle = (a[n].right + a[n + 1].left) / 2, from = max(a[n].left + 1, middle - high * 7 / 10), to = min(a[n + 1].right - 1, middle + high * 7 / 10)
            guard from < to else { continue }
            var best = 0..<0, start: Int?
            for x in from...to {
                if x < to, empty(x) { if start == nil { start = x } } else if let s = start { if x - s > best.count { best = s..<x }; start = nil }
            }
            if best.count * 12 > high {
                a[n].right = best.lowerBound
                a[n + 1].left = best.upperBound
            } else {
                // No gap to be seen: both get what lies between them
                (a[n].right, a[n + 1].left) = (max(a[n].right, a[n + 1].left), min(a[n].right, a[n + 1].left))
            }
        }
        // The first and the last letter
        var x = a[0].left, left = high * 7 / 10
        while x > 0, left > 0, !empty(x) { x -= 1; left -= 1 }
        a[0].left = x
        x = a[a.count - 1].right
        left = high * 7 / 10
        while x < w, left > 0, !empty(x) { x += 1; left -= 1 }
        a[a.count - 1].right = min(w, x)
        for n in line.indices where !a[n].isEmpty { line[n].place = grown(place(a[n])) }
    }
}

import CoreGraphics
import CoreText
import Foundation

/// Overwrites the marked areas in the dots of a page. After this nothing knows any more what was there.
public enum Finisher {
    public struct Box: Equatable, Sendable { public var area: Area, hasLabel: Bool }

    /// The marks in whole dots, always larger than drawn, never smaller.
    static func boxes(_ marks: [Mark], _ info: FileInfo, page: Int, width: Int, height: Int) -> [Box] {
        var out: [Box] = []
        for m in marks where m.isOn(page) {
            var all: [Area] = []
            for p in m.places {
                var a = Area(left: Int((p.minX * Double(width)).rounded(.down)), top: Int((p.minY * Double(height)).rounded(.down)),
                             right: Int((p.maxX * Double(width)).rounded(.up)), bottom: Int((p.maxY * Double(height)).rounded(.up)))
                // Drawing mixes a dot with those beside it
                a.left -= 2; a.top -= 2; a.right += 2; a.bottom += 2
                if let s = info.pages[page].squares, Int(info.pages[page].width) == width {
                    func snap(_ lo: inout Int, _ hi: inout Int, _ all: Int, _ fromEnd: Bool) {
                        let shift = fromEnd ? all % s.side : 0
                        lo = Int((Double(lo - shift) / Double(s.side)).rounded(.down)) * s.side + shift
                        hi = Int((Double(hi - shift) / Double(s.side)).rounded(.up)) * s.side + shift
                    }
                    snap(&a.left, &a.right, width, s.fromRight)
                    snap(&a.top, &a.bottom, height, s.fromBottom)
                }
                a = Area(left: max(0, a.left), top: max(0, a.top), right: min(width, a.right), bottom: min(height, a.bottom))
                if !a.isEmpty { all.append(a) }
            }
            let largest = all.indices.max { all[$0].width * all[$0].height < all[$1].width * all[$1].height }
            out += all.enumerated().map { Box(area: $1, hasLabel: $0 == largest) }
        }
        return out
    }

    /// Draws a page anew without what is marked. `rim` is for pages of a PDF, which can have scans in them.
    public static func finish(_ r: inout Raster, _ marks: [Mark], _ style: Style, _ info: FileInfo, page: Int) throws(Trouble) -> [Box] {
        let all = boxes(marks, info, page: page, width: r.width, height: r.height)
        if info.kind == .pdf {
            let rim = max(2, Int((4 * Double(r.width) / info.pages[page].width).rounded(.up)))
            for b in all { clean(&r, around: b.area, rim) }
        }
        try paint(&r, all, style)
        return all
    }

    /// In a scan, faint traces of a letter lie up to a square of eight dots beside it. Around a box, what is nearly the colour of the paper becomes the colour of the paper.
    static func clean(_ r: inout Raster, around a: Area, _ rim: Int) {
        let o = a.grown(rim, in: r), w = r.width
        r.dots.withUnsafeMutableBytes { p in
            var counts = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3), n = 0
            func each(_ body: (Int) -> Void) {
                for y in o.top..<o.bottom {
                    var x = o.left
                    while x < o.right {
                        if y >= a.top, y < a.bottom, x == a.left { x = a.right; continue }
                        body((y * w + x) * 4)
                        x += 1
                    }
                }
            }
            each { i in for c in 0..<3 { counts[c][Int(p[i + c])] += 1 }; n += 1 }
            guard n > 0 else { return }
            let paper = counts.map { c in var s = 0; return c.firstIndex { s += $0; return s * 2 >= n } ?? 255 }
            each { i in if (0..<3).allSatisfy({ abs(Int(p[i + $0]) - paper[$0]) <= 40 }) { for c in 0..<3 { p[i + c] = UInt8(paper[c]) } } }
        }
    }

    /// First all areas, then what is written on them, so that no area is only half covered.
    static func paint(_ r: inout Raster, _ all: [Box], _ style: Style, hasFrame: Bool = true) throws(Trouble) {
        let ground: UInt8 = style.isWhite ? 255 : 0, w = r.width, h = r.height
        r.dots.withUnsafeMutableBytes { p in
            for b in all {
                for y in b.area.top..<b.area.bottom {
                    for i in (y * w + b.area.left) * 4..<(y * w + b.area.right) * 4 { p[i] = i % 4 == 3 ? 255 : ground }
                }
            }
        }
        guard hasFrame, style.isWhite || !style.label.isEmpty else { return }
        try r.change { c in
            for b in all {
                let q = CGRect(x: b.area.left, y: h - b.area.bottom, width: b.area.width, height: b.area.height)
                if style.isWhite, b.area.width > 6, b.area.height > 6 {
                    let line = max(1, (Double(min(w, h)) / 1_000).rounded())
                    c.setStrokeColor(CGColor(gray: 0.62, alpha: 1))
                    c.stroke(q.insetBy(dx: line / 2, dy: line / 2), width: line)
                }
                guard b.hasLabel, !style.label.isEmpty, let line = label(style, q.size) else { continue }
                var up: CGFloat = 0, down: CGFloat = 0
                let wide = CTLineGetTypographicBounds(line, &up, &down, nil)
                c.saveGState()
                c.clip(to: q)
                c.textMatrix = .identity
                c.textPosition = CGPoint(x: q.midX - wide / 2, y: q.midY - (up - down) / 2)
                CTLineDraw(line, c)
                c.restoreGState()
            }
        }
    }
    /// nil when the box is too small to be read.
    private static func label(_ s: Style, _ box: CGSize) -> CTLine? {
        func made(_ size: Double) -> CTLine {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s.label as CFString, [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: s.isWhite ? 0.35 : 1, alpha: 1)] as CFDictionary)!)
        }
        let one = CTLineGetTypographicBounds(made(100), nil, nil, nil)
        guard one > 0 else { return nil }
        let size = min(box.height * 0.6, box.width * 0.9 / one * 100, 60)
        return size >= 9 ? made(size) : nil
    }
}

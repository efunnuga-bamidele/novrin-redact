import AppKit
import NovrinUI
import RedactCore

/// The page with its marks. At a magnification of 1 all of it is seen. Boxes are drawn, moved and pulled here, and words picked.
@MainActor final class PageView: NSScrollView {
    let sheet = Sheet()
    var image: CGImage? {
        didSet {
            guard image !== oldValue else { return }
            let isOther = oldValue.map { old in image.map { abs(Double($0.width) / Double($0.height) - Double(old.width) / Double(old.height)) > 0.02 } ?? false } ?? false
            sheet.image = image
            if isOther { magnification = 1 }
            place()
        }
    }
    init() {
        super.init(frame: .zero)
        contentView = Middle()
        documentView = sheet
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 10
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() { super.layout(); place() }
    private func place() {
        guard let image, frame.width > 60, frame.height > 60 else { if image == nil { return }; sheet.setFrameSize(.zero); return }
        let k = min((frame.width - 36) / Double(image.width), (frame.height - 36) / Double(image.height))
        let size = NSSize(width: Double(image.width) * k, height: Double(image.height) * k)
        if sheet.frame.size != size { sheet.setFrameSize(size) }
        sheet.needsDisplay = true
    }
    func zoom(by f: Double) {
        let r = contentView.bounds
        setMagnification(min(maxMagnification, max(minMagnification, magnification * f)), centeredAt: NSPoint(x: r.midX, y: r.midY))
    }
    func fit() { magnification = 1 }
    /// Scrolls there when the page is enlarged.
    func reveal(_ places: [CGRect]) {
        guard magnification > 1, let first = places.first else { return }
        let r = places.reduce(first) { $0.union($1) }, s = sheet.bounds.size
        sheet.scrollToVisible(CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height).insetBy(dx: -40, dy: -40))
    }

    /// Keeps a page that is smaller than the window in the middle.
    private final class Middle: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var r = super.constrainBoundsRect(proposed)
            guard let d = documentView else { return r }
            if r.width > d.frame.width { r.origin.x = (d.frame.width - r.width) / 2 }
            if r.height > d.frame.height { r.origin.y = (d.frame.height - r.height) / 2 }
            return r
        }
    }

    /// Everything that is drawn over the page.
    struct Over: Equatable {
        var marks: [Mark] = [], picked: UUID?, hits: [CGRect] = [], suggestions: [CGRect] = []
        var isWhite = false, isWords = false
        /// Off when the result is shown.
        var isOn = true
    }

    final class Sheet: NSView {
        weak var model: RedactModel?
        var image: CGImage? { didSet { needsDisplay = true } }
        var over = Over() { didSet { if over != oldValue { needsDisplay = true; if over.isWords != oldValue.isWords || over.isOn != oldValue.isOn { window?.invalidateCursorRects(for: self) } } } }
        /// What the mouse is doing, in fractions of the page.
        private enum Act { case box(CGPoint, CGPoint), words(CGPoint, CGPoint), move(UUID, CGRect, CGPoint), pull(UUID, CGPoint) }
        private var act: Act? { didSet { needsDisplay = true } }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { if over.isOn { addCursorRect(visibleRect, cursor: over.isWords ? .iBeam : .crosshair) } }

        private func seen(_ r: CGRect) -> CGRect { CGRect(x: r.minX * bounds.width, y: r.minY * bounds.height, width: r.width * bounds.width, height: r.height * bounds.height) }
        private var scale: Double { max(1, enclosingScrollView?.magnification ?? 1) }
        private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }

        override func draw(_ dirty: NSRect) {
            guard let image, let c = NSGraphicsContext.current?.cgContext else { return }
            c.saveGState()
            c.interpolationQuality = .high
            c.translateBy(x: 0, y: bounds.height)
            c.scaleBy(x: 1, y: -1)
            c.draw(image, in: bounds)
            c.restoreGState()
            guard over.isOn else { return }
            let thin = 1.5 / scale
            func outline(_ r: CGRect, _ color: NSColor, _ width: Double, dash: [CGFloat] = []) {
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(width)
                c.setLineDash(phase: 0, lengths: dash.map { $0 / scale })
                c.stroke(seen(r).insetBy(dx: -width / 2, dy: -width / 2))
                c.setLineDash(phase: 0, lengths: [])
            }
            for r in over.suggestions { outline(r, .init(srgbRed: 0.85, green: 0.45, blue: 0, alpha: 1), thin, dash: [4, 3]) }
            for r in over.hits { c.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 0.35)); c.fill(seen(r)); outline(r, .init(srgbRed: 0.8, green: 0.55, blue: 0, alpha: 1), thin) }
            let red = NSColor(srgbRed: 0.78, green: 0.1, blue: 0.25, alpha: 1)
            for m in over.marks {
                for r in m.places {
                    // Still see-through: nothing is gone before it is saved
                    c.setFillColor(over.isWhite ? CGColor(gray: 1, alpha: 0.65) : CGColor(gray: 0, alpha: 0.5))
                    c.fill(seen(r))
                    outline(r, red, m.id == over.picked ? thin * 2 : thin)
                }
                if m.id == over.picked, m.places.count == 1 { for p in corners(seen(m.places[0])) { knob(c, p) } }
            }
            switch act {
            case .box(let a, let b): c.setFillColor(CGColor(gray: 0, alpha: 0.3)); c.fill(seen(Self.rect(a, b))); outline(Self.rect(a, b), red, thin)
            case .words(let a, let b): for r in model?.span(from: a, to: b)?.places ?? [] { c.setFillColor(CGColor(srgbRed: 0.78, green: 0.1, blue: 0.25, alpha: 0.3)); c.fill(seen(r)) }
            default: break
            }
        }
        private func knob(_ c: CGContext, _ p: CGPoint) {
            let s = 4.5 / scale, r = CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)
            c.setFillColor(.white); c.fillEllipse(in: r)
            c.setStrokeColor(CGColor(srgbRed: 0.78, green: 0.1, blue: 0.25, alpha: 1)); c.setLineWidth(1.5 / scale); c.strokeEllipse(in: r)
        }
        private func corners(_ r: CGRect) -> [CGPoint] { [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] }

        private func point(_ e: NSEvent) -> CGPoint {
            let p = convert(e.locationInWindow, from: nil)
            return CGPoint(x: min(1, max(0, p.x / max(1, bounds.width))), y: min(1, max(0, p.y / max(1, bounds.height))))
        }
        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(self)
            guard over.isOn, image != nil, let model else { return }
            let p = point(e)
            if let m = over.marks.first(where: { $0.id == over.picked }), m.places.count == 1 {
                let r = m.places[0], all = corners(seen(r)), q = CGPoint(x: p.x * bounds.width, y: p.y * bounds.height)
                if let n = all.indices.first(where: { hypot(all[$0].x - q.x, all[$0].y - q.y) < 9 / scale }) {
                    let o = all[(n + 2) % 4]
                    act = .pull(m.id, CGPoint(x: o.x / bounds.width, y: o.y / bounds.height))
                    return
                }
            }
            // The one that is picked first, then the one on top
            if let m = over.marks.first(where: { m in m.id == over.picked && m.places.contains { $0.contains(p) } }) ?? over.marks.last(where: { m in m.places.contains { $0.contains(p) } }) {
                model.picked = m.id
                model.side = .marks
                if m.places.count == 1, m.origin == .box { act = .move(m.id, m.places[0], p) }
                return
            }
            model.picked = nil
            act = over.isWords ? .words(p, p) : .box(p, p)
        }
        override func mouseDragged(with e: NSEvent) {
            let p = point(e)
            switch act {
            case .box(let a, _): act = .box(a, p)
            case .words(let a, _): act = .words(a, p)
            case .move(let id, let r, let a):
                let x = min(1 - r.width, max(0, r.minX + p.x - a.x)), y = min(1 - r.height, max(0, r.minY + p.y - a.y))
                model?.reshape(id, CGRect(x: x, y: y, width: r.width, height: r.height))
            case .pull(let id, let o):
                let r = Self.rect(o, p)
                // Never pulled to nothing
                if r.width * bounds.width > 3 / scale, r.height * bounds.height > 3 / scale { model?.reshape(id, r) }
            case nil: break
            }
            autoscroll(with: e)
        }
        override func mouseUp(with e: NSEvent) {
            defer { act = nil }
            switch act {
            case .box(let a, _):
                let r = Self.rect(a, point(e))
                // A click is no box
                if r.width * bounds.width > 3 / scale, r.height * bounds.height > 3 / scale { model?.markBox(r) }
            case .words(let a, _): model?.markWords(from: a, to: point(e))
            case .move, .pull: model?.pause()
            case nil: break
            }
        }
        /// Esc while the mouse is held.
        func giveUp() -> Bool {
            guard act != nil else { return false }
            if case .box = act { act = nil; return true }
            if case .words = act { act = nil; return true }
            return false
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .image }
        override func accessibilityLabel() -> String? {
            guard let model else { return nil }
            return model.mode == .result ? "Page \(model.page + 1) as it will be" : "Page \(model.page + 1) with \(over.marks.count) mark\(over.marks.count == 1 ? "" : "s")"
        }
    }
}

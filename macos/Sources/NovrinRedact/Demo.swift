#if DEBUG
import AppKit
import CoreImage
import CoreText
import ImageIO
import NovrinKit
import RedactCore
import UniformTypeIdentifiers

/// `NOVRIN_DEMO=1`: everything in a temporary folder of its own. Nothing real is shown or touched.
@MainActor enum Demo {
    private(set) static var root = ""
    static func desk() -> Desk? {
        let e = ProcessInfo.processInfo.environment, test = SelfTest.folder?.path
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_SNAPSHOT"] != nil || test != nil else { return nil }
        root = test ?? FileManager.default.temporaryDirectory.path + "/novrin-redact-demo-\(getpid())"
        try! FileManager.default.createDirectory(atPath: root + "/trash", withIntermediateDirectories: true)
        let bin = root + "/trash/", d = Desk(folder: AppFolder(url: URL(fileURLWithPath: root + "/data")), isReal: false)
        d.trash = { try FileManager.default.moveItem(at: $0, to: URL(fileURLWithPath: bin + UUID().uuidString.prefix(4) + " " + $0.lastPathComponent)) }
        return d
    }
    /// Only ever the folder made above.
    static func cleanUp() { if SelfTest.folder == nil, root.contains("/novrin-redact-demo-") { try? FileManager.default.removeItem(atPath: root) } }
}

/// Invented papers: names, numbers and addresses of nobody.
enum Papers {
    static let name = "Quintus Ambervale", secrets = ["Ambervale", "ambervale", "3704 0044", "7946 0958", "4111 1111"]

    private static func write(_ s: String, _ x: Double, _ y: Double, _ size: Double = 12, bold: Bool = false, grey: Double = 0.1, in c: CGContext) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: CGColor(gray: grey, alpha: 1)]))
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(l, c)
    }
    static func letter(_ c: CGContext) {
        write("Harbour Lane Dental Practice", 60, 770, 18, bold: true, in: c)
        write("12 Harbour Lane, Little Wickling", 60, 752, 10, grey: 0.4, in: c)
        c.setFillColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 0.55, alpha: 1)); c.fill(CGRect(x: 60, y: 738, width: 475, height: 2))
        for (n, s) in ["Quintus Ambervale", "7 Thistledown Row", "Little Wickling"].enumerated() { write(s, 60, 690 - Double(n) * 16, in: c) }
        write("Your treatment plan", 60, 610, 14, bold: true, in: c)
        for (n, s) in ["Dear Mr Ambervale,", "thank you for your visit in March. As discussed, two fillings are due, and we suggest",
                       "a check-up every six months. Please tell us if anything has changed since then:", "",
                       "Date of birth: 14.03.1971", "Phone: +44 20 7946 0958", "Email: q.ambervale@example.org", "",
                       "The bill will be taken from the account DE89 3704 0044 0532 0130 00.", "If Mr Ambervale cannot come, please let us know one day before.", "",
                       "Kind regards,", "Orla Fennimore"].enumerated() { write(s, 60, 582 - Double(n) * 18, in: c) }
    }
    static func form(_ c: CGContext) {
        write("Costs", 60, 770, 18, bold: true, in: c)
        for (n, r) in [("Filling, upper left", "84.00"), ("Filling, lower left", "84.00"), ("Check-up", "35.50"), ("Together", "203.50")].enumerated() {
            let y = 720 - Double(n) * 30
            c.setFillColor(CGColor(gray: n % 2 == 0 ? 0.94 : 1, alpha: 1)); c.fill(CGRect(x: 60, y: y - 10, width: 475, height: 30))
            write(r.0, 70, y, bold: n == 3, in: c); write(r.1, 470, y, bold: n == 3, in: c)
        }
        write("Paid with card 4111 1111 1111 1111 by Quintus Ambervale", 60, 560, in: c)
        write("Find your plan again at www.example.org/plans/ambervale", 60, 536, in: c)
    }
    static func pass(_ c: CGContext) {
        write("Member card", 60, 770, 18, bold: true, in: c)
        c.setFillColor(CGColor(srgbRed: 0.88, green: 0.95, blue: 0.95, alpha: 1)); c.fill(CGRect(x: 60, y: 480, width: 420, height: 250))
        write("Little Wickling Rowing Club", 84, 690, 15, bold: true, in: c)
        write("Quintus Ambervale", 84, 640, 20, in: c)
        write("Member 20417, since 2009", 84, 612, in: c)
        let f = CIFilter(name: "CIQRCodeGenerator")!
        f.setValue(Data("https://example.org/member/ambervale".utf8), forKey: "inputMessage")
        if let q = f.outputImage, let i = CIContext().createCGImage(q, from: q.extent) { c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 340, y: 500, width: 120, height: 120)) }
    }
    /// Three pages: two with text, and the last one a scan.
    static func pdf() -> Data {
        let d = NSMutableData(), size = CGRect(x: 0, y: 0, width: 595, height: 842)
        var box = size
        let c = CGContext(consumer: CGDataConsumer(data: d)!, mediaBox: &box, [kCGPDFContextTitle: "Plan of Quintus Ambervale", kCGPDFContextAuthor: "Orla Fennimore"] as CFDictionary)!
        for draw in [letter, form] { c.beginPDFPage(nil); draw(c); c.endPDFPage() }
        let scan = try! Raster(width: 1240, height: 1754) { r in r.scaleBy(x: 1240 / 595, y: 1754 / 842); r.setFillColor(CGColor(gray: 0.97, alpha: 1)); r.fill(size); pass(r) }
        c.beginPDFPage(nil)
        c.draw(scan.cgImage, in: size)
        c.endPDFPage()
        c.closePDF()
        return d as Data
    }
    /// A photo with everything a phone writes into it.
    static func photo() -> Data {
        let r = try! Raster(width: 1600, height: 1200) { c in c.scaleBy(x: 2.4, y: 2.4); c.translateBy(x: 40, y: -390); pass(c) }
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, r.cgImage, [kCGImageDestinationLossyCompressionQuality: 0.8,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.1234, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 8.5678, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Blinkfix 9"]] as CFDictionary)
        precondition(CGImageDestinationFinalize(d))
        return out as Data
    }
    static func make(in folder: URL) -> (pdf: URL, photo: URL) {
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = folder.appendingPathComponent("Treatment plan.pdf"), b = folder.appendingPathComponent("Member card.jpg")
        try! pdf().write(to: a)
        try! photo().write(to: b)
        return (a, b)
    }
}

/// `NOVRIN_SNAPSHOT=out.png` draws the window with invented papers into a file and quits, without showing it.
/// `NOVRIN_SCENE` is `start`, `find`, `suggestions`, `marks`, `result`, `save`, `done`, `photo` or `problem`; `NOVRIN_SIZE` is `1240x780` or `smallest`; `NOVRIN_LOOK` is `light` or `dark`.
@MainActor enum Snapshot {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        guard let path = e["NOVRIN_SNAPSHOT"] else { return false }
        Task {
            let d = app.newWindow(shown: false), w = d.window, m = d.model
            w.setFrameAutosaveName("")
            let size = e["NOVRIN_SIZE"] == "smallest" ? [w.contentMinSize.width, w.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1240x780").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderFrontRegardless()
            let scene = e["NOVRIN_SCENE"] ?? "find", papers = Papers.make(in: URL(fileURLWithPath: Demo.root + "/papers"))
            if scene != "start" {
                try! await m.open(scene == "photo" ? papers.photo : papers.pdf)
                for _ in 0..<1500 { if !m.isReading { break }; try? await Task.sleep(for: .milliseconds(100)) }
                m.term = "Ambervale"
                try? await Task.sleep(for: .milliseconds(300))
                await m.searchDone()
            }
            switch scene {
            case "suggestions": m.side = .suggestions
            case "marks", "result", "save", "done", "photo":
                m.markHits(m.openHits)
                m.accept(m.openSuggestions.filter { $0.kind != .web })
                m.side = .marks
                m.picked = m.marks.first?.id
                if scene == "photo" { m.edit("") { $0.style = Style(isWhite: true, label: "removed") } }
                if scene == "result" { m.edit("") { $0.style.label = "removed" }; m.mode = .result }
                if scene == "save" { m.sheet = .save }
                if scene == "done" { if let second = m.marks.dropFirst().first { m.delete(second.id) }; m.choosePlace = { _ in URL(fileURLWithPath: Demo.root + "/Treatment plan redacted.pdf") }; await m.save() }
            case "problem": m.say("Not saved", "The disk is full."); m.stopReading()
            default: break
            }
            try? await Task.sleep(for: .seconds(2.5))
            write(w.attachedSheet ?? w, to: path)
            d.shut()
            Demo.cleanUp()
            exit(0)
        }
        return true
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif

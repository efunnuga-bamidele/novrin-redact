#if DEBUG
import AppKit
import ImageIO
import PDFKit
import RedactCore

/// `NOVRIN_SELFTEST=<empty folder>` drives the app through its own keys, menu, mouse and files, with invented papers in that folder.
/// Nothing is shown, and the real files and Trash are not touched. Exit code 0 when everything was right.
@MainActor enum SelfTest {
    static let folder = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static var bad = 0, checks = 0

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard let folder else { return false }
        if ProcessInfo.processInfo.environment["NOVRIN_CRASH"] != nil { Task { await crash(app, folder) }; return true }
        // A new build waits up to a minute for macOS to prepare its text reading
        Task { try? await Task.sleep(for: .seconds(280)); say("done in time", false); exit(1) }
        Task {
            await run(app, folder)
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
        return true
    }
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout); if bad == 3 { print("BAD  stopped after three"); exit(1) } }
    private static func expect(_ what: String, within seconds: Double = 20, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        say(what, check())
    }
    private static func rest(_ s: Double = 0.1) async { try? await Task.sleep(for: .seconds(s)) }

    /// As the keyboard: our own keys first, the menu with ⌘, then the window.
    private static func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], in w: NSWindow) async {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                 characters: text, charactersIgnoringModifiers: flags.contains(.shift) ? text.uppercased() : text, isARepeat: false, keyCode: code)!
        if flags.contains(.command) { if !w.performKeyEquivalent(with: e), NSApp.mainMenu?.performKeyEquivalent(with: e) != true { w.sendEvent(e) } } else if !delegate.key(e) { w.sendEvent(e) }
        await rest()
    }
    /// As the mouse, from one place on the page to another.
    private static func drag(_ a: CGPoint, _ b: CGPoint, _ d: RedactWindow) async {
        let s = d.model.sheetView.sheet
        func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: s.convert(CGPoint(x: p.x * s.bounds.width, y: p.y * s.bounds.height), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: d.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        s.mouseDown(with: event(.leftMouseDown, a))
        for k in 1...4 { s.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * Double(k) / 4, y: a.y + (b.y - a.y) * Double(k) / 4))) }
        s.mouseUp(with: event(.leftMouseUp, b))
        await rest()
    }
    private static func hide(_ d: RedactWindow) {
        d.window.setFrameAutosaveName("")
        d.window.setContentSize(NSSize(width: 1240, height: 780))
        d.window.alphaValue = 0
        d.window.ignoresMouseEvents = true
        d.window.orderFrontRegardless()
    }

    /// A second app that is killed with marks that are not saved.
    private static func crash(_ app: AppDelegate, _ root: URL) async {
        app.desk.saveDelay = 0.2
        let m = app.newWindow(shown: false).model
        try! await m.open(root.appendingPathComponent("papers/Treatment plan.pdf"))
        m.markBox(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.05))
        m.edit("Words on Boxes") { $0.style.label = "gone" }
        while m.safe < m.editor.revision { await rest(0.02) }
        kill(getpid(), SIGKILL)
    }

    private static func run(_ app: AppDelegate, _ root: URL) async {
        let papers = Papers.make(in: root.appendingPathComponent("papers")), before = try! Data(contentsOf: papers.pdf), photo = try! Data(contentsOf: papers.photo)
        let out = root.appendingPathComponent("out")
        try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let d = app.newWindow(shown: false), w = d.window, m = d.model
        hide(d)
        func command(_ x: Command) { app.command(x.item()) }
        say("nothing real is touched", app.desk.folder.file("x").path.hasPrefix(root.path) && !app.desk.isReal)
        app.desk.saveDelay = 0.3
        say("it starts empty", m.isUntouched && !Command.save.isPossible(m) && Command.open.isPossible(m))

        // Opening and reading
        let board = NSPasteboard(name: .init("org.novrin.redact.test.\(getpid())"))
        board.clearContents()
        board.writeObjects([papers.pdf as NSURL])
        say("a file can be dropped", d.drop(board))
        await expect("three pages are open") { m.count == 3 && m.picture != nil }
        await expect("all pages are read, also the scan", within: 200) { m.reads.count == 3 && !m.isReading }
        say("title and author are named as hidden", m.info?.hidden.isEmpty == false)

        // Finding
        await press(3, "f", .command, in: w)
        m.term = "ambervale"
        await rest(0.3)
        await m.searchDone()
        say("the name is found on every page", Set(m.hits.keys) == [0, 1, 2] && m.allHits.count >= 7)
        let found = m.openHits.count
        await press(36, "\r", .command, in: w)
        say("⌘↩ marks all of them in one step", m.marks.count == found && m.openHits.isEmpty && m.editor.undos.count == 1)
        w.makeFirstResponder(nil)
        await press(6, "z", .command, in: w)
        say("⌘Z takes them away", m.marks.isEmpty)
        await press(6, "z", [.command, .shift], in: w)
        say("⇧⌘Z brings them back", m.marks.count == found)

        // Suggestions
        let kinds = Set(m.suggestions.map(\.kind))
        say("email, phone, account, card, birth, web and code are suggested", kinds.isSuperset(of: [.email, .phone, .bank, .card, .birth, .web, .code]))
        let one = m.openSuggestions.first { $0.kind == .birth }!
        m.decline([one])
        say("one that is declined is gone from the list", !m.openSuggestions.contains(one))
        await press(6, "z", .command, in: w)
        say("and can come back", m.openSuggestions.contains(one))
        command(.markSuggested)
        say("all others are marked together", m.openSuggestions.isEmpty && m.marks.count > found)

        // Boxes and words, with the mouse
        let n = m.marks.count
        await drag(CGPoint(x: 0.6, y: 0.8), CGPoint(x: 0.8, y: 0.86), d)
        say("a box can be drawn", m.marks.count == n + 1 && m.picked == m.marks.last?.id && abs(m.marks.last!.places[0].width - 0.2) < 0.01)
        await drag(CGPoint(x: 0.7, y: 0.83), CGPoint(x: 0.6, y: 0.83), d)
        say("and moved", abs(m.marks.last!.places[0].minX - 0.5) < 0.01 && abs(m.marks.last!.places[0].width - 0.2) < 0.01)
        await drag(CGPoint(x: m.marks.last!.places[0].maxX, y: m.marks.last!.places[0].maxY), CGPoint(x: 0.9, y: 0.9), d)
        say("and pulled larger", abs(m.marks.last!.places[0].maxX - 0.9) < 0.01 && abs(m.marks.last!.places[0].minX - 0.5) < 0.01)
        await press(14, "e", .command, in: w)
        say("⌘E puts it on every page", m.marks.last!.isOnEveryPage && m.editor.marks(on: 2).contains { $0.id == m.marks.last!.id })
        await press(51, "\u{7f}", in: w)
        say("⌫ deletes it", m.marks.count == n)
        await press(17, "t", .command, in: w)
        let words = m.reads[0]!.layer, a = words.first { $0.text == "fillings" }!.place, b = words.first { $0.text == "due," }!.place
        await drag(CGPoint(x: a.midX, y: a.midY), CGPoint(x: b.midX, y: b.midY), d)
        say("words can be picked", m.marks.count == n + 1 && m.text(m.marks.last!) == "fillings are due,")
        await press(6, "z", .command, in: w)
        await press(11, "b", .command, in: w)
        await press(124, String(UnicodeScalar(NSRightArrowFunctionKey)!), [.numericPad, .function], in: w)
        say("an arrow key goes to the next page", m.page == 1)
        command(.zoomIn)
        say("the page can be enlarged", m.sheetView.magnification > 1.2)
        command(.fit)

        // The result
        await press(19, "2", .command, in: w)
        await expect("⌘2 shows the result") { m.mode == .result && m.picture != nil && m.looked == [1] }
        command(.next)
        await expect("page by page") { m.looked == [1, 2] }
        await press(18, "1", .command, in: w)
        say("the marks are kept on the disk without a word of the paper", {
            let all = (try? FileManager.default.subpathsOfDirectory(atPath: app.desk.folder.url.path))?.filter { $0.hasSuffix(".json") } ?? []
            return all.count == 1 && all.allSatisfy { f in let s = (try? String(contentsOf: app.desk.folder.file(f), encoding: .utf8)) ?? "Ambervale"; return !s.lowercased().contains("ambervale") && !s.contains("7946") }
        }())

        // Saving
        say("the name it offers", m.suggestedName() == "Treatment plan redacted.pdf")
        m.choosePlace = { _ in papers.pdf }
        await m.save()
        say("the original cannot be overwritten", m.notices.contains { $0.title == RedactModel.notSaved } && (try? Data(contentsOf: papers.pdf)) == before)
        // Also not when it has another name now
        let moved = out.appendingPathComponent("Moved.pdf")
        try! before.write(to: moved)
        m.notices = []
        m.choosePlace = { _ in moved }
        await m.save()
        say("nor under another name", m.notices.contains { $0.title == RedactModel.notSaved } && (try? Data(contentsOf: moved)) == before)
        try! FileManager.default.removeItem(at: moved)
        m.notices = []
        let new = out.appendingPathComponent("New.pdf")
        m.choosePlace = { _ in new }
        await press(1, "s", .command, in: w)
        say("⌘S asks how first", m.sheet == .save)
        m.sheet = nil
        await expect("the question closes") { w.attachedSheet == nil }
        await m.save()
        var report: Report?
        if case .done(let r)? = m.sheet { report = r }
        say("it is saved and checked, and no removed word is left", report?.left.isEmpty == true && report?.pages == 3 && !m.isUnsaved)
        let raw = (try? Data(contentsOf: new)) ?? Data(Papers.secrets[0].utf8), text = PDFDocument(data: raw)?.string ?? "Ambervale"
        say("nobody can find the name, the numbers or the author in it", !Papers.secrets.contains { text.contains($0) || raw.range(of: Data($0.utf8)) != nil } && raw.range(of: Data("Fennimore".utf8)) == nil)
        say("the rest can still be searched", text.contains("treatment plan") && text.contains("Fennimore") && text.contains("Together"))
        m.sheet = nil
        await expect("the report closes") { w.attachedSheet == nil }

        // Something left on purpose
        let last = m.marks.first { $0.origin == .search && $0.page == 0 }!
        m.delete(last.id)
        m.choosePlace = { _ in out.appendingPathComponent("Ambervale.pdf") }
        await m.save()
        if case .done(let r)? = m.sheet { say("a word that is left, and one in the file’s name, are told", r.left.contains { $0.text.lowercased().contains("ambervale") && $0.pages.contains(0) } && !r.inName.isEmpty) } else { say("a word that is left, and one in the file’s name, are told", false) }
        m.sheet = nil
        await expect("the report closes") { w.attachedSheet == nil }

        // Stopped
        m.markBox(CGRect(x: 0.1, y: 0.9, width: 0.1, height: 0.02))
        m.choosePlace = { _ in out.appendingPathComponent("Stopped.pdf") }
        async let going: Void = m.save()
        while m.sheet != .saving { await rest(0.01) }
        await rest(0.1)
        m.stopSaving()
        await going
        say("a stopped one leaves nothing", ((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []).sorted() == ["Ambervale.pdf", "New.pdf"] && m.sheet == nil && m.isUnsaved)

        // A photo
        let p = app.newWindow(shown: false), q = p.model
        hide(p)
        try! await q.open(papers.photo)
        await expect("a photo is read") { !q.isReading && q.reads.count == 1 }
        q.term = "Ambervale"
        await rest(0.3)
        await q.searchDone()
        q.markHits(q.openHits)
        q.accept(q.openSuggestions)
        let clean = out.appendingPathComponent("Card.jpg")
        q.choosePlace = { _ in clean }
        await q.save()
        let made = (try? Data(contentsOf: clean)) ?? photo, facts = CGImageSourceCreateWithData(made as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        say("a photo loses place and camera", facts[kCGImagePropertyPixelWidth] as? Int == 1600 && facts[kCGImagePropertyGPSDictionary] == nil && made.range(of: Data("Blinkfix".utf8)) == nil && photo.range(of: Data("Blinkfix".utf8)) != nil)
        q.sheet = nil
        await expect("the report closes") { p.window.attachedSheet == nil }
        say("a saved one closes without a question", await RedactWindow.ready([p]))
        p.shut()

        // Files that are not right
        for (name, data) in [("Half.jpg", photo.prefix(photo.count / 2)), ("Broken.pdf", Data("%PDF-1.4 nothing".utf8)), ("Text.pdf", Data("Hello".utf8))] {
            let f = out.appendingPathComponent(name)
            try! data.write(to: f)
            await app.open([f])
            let last = app.windows.last!
            say("\(name): says so and leaves it alone", last !== d && last.model.opened == nil && last.model.notices.contains { $0.title.contains(name) } && (try? Data(contentsOf: f)) == data)
            last.shut()
        }

        // A crash
        let c = Process()
        c.executableURL = Bundle.main.executableURL
        c.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_CRASH": "1"]) { $1 }
        try! c.run()
        await expect("a second app is killed at work", within: 60) { !c.isRunning && c.terminationReason == .uncaughtSignal }
        await app.bringBack()
        let again = app.windows.last!
        say("its marks are brought back", app.windows.count == 2 && again.model.marks.count == 1 && again.model.marks[0].places[0].minX == 0.1 && again.model.editor.state.style.label == "gone" && again.model.isUnsaved)
        again.model.answerClosing = { .stay }
        let stays = await !RedactWindow.ready([again])
        say("they are not lost without a question", stays && app.windows.count == 2)
        again.model.answerClosing = { .giveUp }
        if await RedactWindow.ready([again]) { again.shut() }
        await app.bringBack()
        say("and are gone after they were given up", app.windows.count == 1)

        m.answerClosing = { .giveUp }
        if await RedactWindow.ready([d]) { d.shut() }
        say("the originals were only read", (try? Data(contentsOf: papers.pdf)) == before && (try? Data(contentsOf: papers.photo)) == photo)
        app.desk.drafts?.end()
        say("nothing is left in the app’s folder", ((try? FileManager.default.subpathsOfDirectory(atPath: app.desk.folder.url.path)) ?? ["x"]).allSatisfy { !$0.contains("-") })
    }
}
#endif

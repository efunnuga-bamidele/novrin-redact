import AppKit
import NovrinKit
import NovrinUI
import RedactCore
import UniformTypeIdentifiers

/// One window with one file.
@MainActor final class RedactWindow: NSObject, NSWindowDelegate {
    let model: RedactModel
    let window: NSWindow
    /// Its question is on the screen, or its answer is being carried out.
    private var isAsking = false

    init(_ model: RedactModel) {
        self.model = model
        window = AppWindow.make(title: "Novrin Redact", minimum: NSSize(width: 1080, height: 660), content: RootView(model: model))
        super.init()
        // Neither the contents nor the name of a private paper are kept by macOS
        window.isRestorable = false
        window.delegate = self
        window.registerForDraggedTypes([.fileURL])
        model.window = window
        model.sheetView.sheet.model = model
    }

    // MARK: Dropping. The window asks its delegate.

    @objc func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard info.draggingSource == nil, model.sheet == nil, !Self.files(info.draggingPasteboard).isEmpty else { return [] }
        model.isTargeted = true
        return .copy
    }
    @objc func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { model.isTargeted ? .copy : [] }
    @objc func draggingExited(_ info: (any NSDraggingInfo)?) { model.isTargeted = false }
    @objc func draggingEnded(_ info: any NSDraggingInfo) { model.isTargeted = false }
    @objc func performDragOperation(_ info: any NSDraggingInfo) -> Bool { model.isTargeted = false; return drop(info.draggingPasteboard) }
    private static func files(_ b: NSPasteboard) -> [URL] { b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    func drop(_ board: NSPasteboard) -> Bool {
        let all = Self.files(board)
        guard !all.isEmpty else { return false }
        Task { await delegate.open(all) }
        return true
    }

    // MARK: Closing

    /// The red button and ⌘W: first the question, then it closes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isAsking else { return false }
        Task { if await Self.ready([self]) { shut() } }
        return false
    }
    /// Asks each window until none has anything that would be lost.
    static func ready(_ all: [RedactWindow]) async -> Bool {
        for w in all {
            if w.isAsking { return false }
            w.isAsking = true
            let isFine = await w.model.readyToClose()
            w.isAsking = false
            guard isFine else { return false }
        }
        return true
    }
    func shut() {
        model.close()
        window.close()
        delegate.windows.removeAll { $0 === self }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var desk: Desk!
    var windows: [RedactWindow] = []
    private var waiting: [URL] = []
    private var isStarted = false, isQuitting = false
    private var opening: Task<Void, Never>?
    private var keys: Any?
    private var appearance: NSKeyValueObservation?

    /// The one in front, or the one a sheet belongs to.
    var front: RedactModel? {
        let key = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow ?? NSApp.mainWindow
        return (windows.first { $0.window === key } ?? (windows.count == 1 ? windows.first : nil))?.model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        desk = Demo.desk() ?? Desk(folder: AppFolder(app: "Novrin Redact"))
        if let look = ProcessInfo.processInfo.environment["NOVRIN_LOOK"] { NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        #else
        desk = Desk(folder: AppFolder(app: "Novrin Redact"))
        #endif
        NSApp.mainMenu = menu()
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.key(e) == true } ? nil : e }
        appearance = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.look() } }
        #if DEBUG
        if Snapshot.runIfAsked(self) || SelfTest.runIfAsked(self) { return }
        #endif
        Task {
            await bringBack()
            isStarted = true
            await open(waiting)
            waiting = []
            if windows.isEmpty { newWindow() }
            NSApp.activate()
        }
    }

    private func look() {
        let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        windows.forEach { $0.model.isLight = isLight }
    }

    /// ⌫, Esc and the arrows, when nobody is writing.
    func key(_ e: NSEvent) -> Bool {
        guard let w = windows.first(where: { $0.window === e.window }), w.window.attachedSheet == nil, !(w.window.firstResponder is NSText),
              e.modifierFlags.intersection([.command, .control, .option]).isEmpty, w.model.opened != nil else { return false }
        let m = w.model
        // Not while a box is being drawn: it would land on another page
        if NSEvent.pressedMouseButtons != 0, SelfTestOrSnapshot.isOff { return true }
        switch e.keyCode {
        case 51, 117: guard m.picked != nil else { return false }; Command.delete.run(m); return true
        case 53: if m.sheetView.sheet.giveUp() { return true }; guard m.picked != nil else { return false }; m.picked = nil; return true
        case 123, 126, 116: Command.previous.run(m); return true
        case 124, 125, 121: Command.next.run(m); return true
        default: return false
        }
    }

    // MARK: Windows

    @discardableResult func newWindow(shown: Bool = true) -> RedactWindow {
        let w = RedactWindow(RedactModel(desk))
        if let last = windows.last?.window { w.window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24)) }
        windows.append(w)
        look()
        if shown { w.window.makeKeyAndOrderFront(nil) }
        return w
    }

    /// One after the other, so that a file asked for twice does not get two windows.
    func open(_ files: [URL]) async {
        let before = opening
        let mine = Task { await before?.value; await self.openNow(files) }
        opening = mine
        await mine.value
    }
    private func openNow(_ all: [URL]) async {
        let files = all.filter(\.isFileURL)
        if files.count > 10 { (windows.last ?? newWindow()).model.say("Only 10 files at once", "The first 10 are opened, each in a window of its own.") }
        for f in files.prefix(10) {
            if let there = windows.first(where: { $0.model.opened.map { Disk.isSame($0.url, f) } == true }) { there.window.makeKeyAndOrderFront(nil); continue }
            let free = windows.last(where: { $0.model.isUntouched }), w = free ?? newWindow(shown: SelfTestOrSnapshot.isOff)
            if free != nil, SelfTestOrSnapshot.isOff { w.window.makeKeyAndOrderFront(nil) }
            do { try await w.model.open(f) } catch is CancellationError {
                // Its window was closed meanwhile
            } catch { w.model.say("“\(f.lastPathComponent)” cannot be opened", "\(Trouble.text(error)) The file was not touched.") }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard isStarted else { waiting += urls; return }
        Task { await open(urls) }
    }
    func askToOpen() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.pdf, .jpeg, .png, .heic, .heif, .tiff]
        p.allowsMultipleSelection = true
        p.message = "Choose a PDF or a picture. It is only read, never changed."
        p.begin { [weak self] answer in if answer == .OK { let all = p.urls; Task { await self?.open(all) } } }
    }

    /// Marks that a crash left are put on their files again.
    func bringBack() async {
        for f in desk.drafts?.leftBehind() ?? [] {
            guard let d = f.draft else {
                let m = (windows.last ?? newWindow(shown: SelfTestOrSnapshot.isOff)).model
                m.say("Marks from last time cannot be read", "The app did not close properly, and what it had kept is damaged. Your papers were not touched.", actions: [.init(title: "Throw Away") { [desk] in desk!.drafts?.forget(f) }])
                continue
            }
            await bringBack(f, d, asks: true)
        }
    }
    private func bringBack(_ f: Drafts.Found, _ d: Draft, asks: Bool = false) async {
        let w = windows.last(where: { $0.model.isUntouched }) ?? newWindow(shown: SelfTestOrSnapshot.isOff), m = w.model, file = d.original, name = file.lastPathComponent
        func ask(_ title: String, _ why: String) {
            m.say(title, why, actions: [.init(title: "Try Again") { [weak self, weak m] in m?.notices.removeAll { $0.title == title }; Task { await self?.bringBack(f, d) } },
                                        .init(title: "Throw Away") { [weak self, weak m] in m?.notices.removeAll { $0.title == title }; self?.desk.drafts?.forget(f) }])
        }
        if desk.drafts?.begin(f) == true, asks {
            ask("The marks for “\(name)” are waiting", "The app stopped while it was opening this file. It is not opened again by itself.")
            return
        }
        defer { desk.drafts?.ended(f) }
        do {
            try await m.open(file)
            guard m.opened?.stamp == d.stamp else {
                ask("The marks for “\(name)” do not fit any more", "The app did not close properly last time, and the file was changed since then. Marks are places on a page, so they could now cover the wrong thing. They are not used.")
                return
            }
            m.restore(d)
            // The old ones go when the new ones are safe
            if m.keepNow() { m.noteReading(); desk.drafts?.forget(f) }
            m.say("Marks brought back", "The app did not close properly last time. These are your marks on “\(name)” as they were then. Nothing was removed from any file yet.")
        } catch { ask("The marks for “\(name)” are waiting", "The app did not close properly last time. The file cannot be opened: \(Trouble.text(error))") }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if !hasVisibleWindows, desk != nil, windows.isEmpty { newWindow() }; return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { SelfTestOrSnapshot.isOff }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !windows.isEmpty else { return .terminateNow }
        guard !isQuitting else { return .terminateCancel }
        // Nothing to ask: then logging out is not held up
        if windows.allSatisfy({ !$0.model.isUnsaved && $0.model.sheet != .saving }) { for w in windows { w.shut() }; return .terminateNow }
        isQuitting = true
        Task {
            // Only when every window said yes is anything given up
            if await RedactWindow.ready(self.windows) {
                for w in windows { w.shut() }
                isQuitting = false
                NSApp.terminate(nil)
            } else { isQuitting = false }
        }
        return .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { desk?.drafts?.end() }

    // MARK: Menu

    private func menu() -> NSMenu {
        let main = MainMenu.make(app: "Novrin Redact", extra: Command.menus())
        guard let edit = main.items.first(where: { $0.submenu?.title == "Edit" }), let e = edit.submenu else { return main }
        main.removeItem(edit)
        main.insertItem(edit, at: 2)
        e.item(withTitle: "Undo")?.action = #selector(undoMark(_:))
        e.item(withTitle: "Redo")?.action = #selector(redoMark(_:))
        e.item(withTitle: "Redo")?.keyEquivalent = "Z"
        return main
    }
    private var isTyping: Bool { NSApp.keyWindow?.firstResponder is NSText }

    @objc func command(_ sender: NSMenuItem) {
        guard let c = Command(rawValue: sender.tag) else { return }
        switch c {
        case .newWindow: newWindow()
        case .open: askToOpen()
        default: if let m = front { c.run(m) }
        }
    }
    @objc func undoMark(_ sender: Any?) {
        if isTyping, let u = NSApp.keyWindow?.firstResponder?.undoManager, u.canUndo { u.undo(); return }
        guard let m = front, m.sheet == nil else { return }
        m.undo()
    }
    @objc func redoMark(_ sender: Any?) {
        if isTyping, let u = NSApp.keyWindow?.firstResponder?.undoManager, u.canRedo { u.redo(); return }
        guard let m = front, m.sheet == nil else { return }
        m.redo()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoMark(_:)):
            item.title = isTyping ? "Undo" : front?.editor.undos.last.map { "Undo \($0.title)" } ?? "Undo"
            return isTyping || front?.editor.undos.isEmpty == false
        case #selector(redoMark(_:)):
            item.title = isTyping ? "Redo" : front?.editor.redos.last.map { "Redo \($0.title)" } ?? "Redo"
            return isTyping || front?.editor.redos.isEmpty == false
        case #selector(command(_:)):
            guard let c = Command(rawValue: item.tag) else { return false }
            if let m = front, let on = c.isOn(m) { item.state = on ? .on : .off }
            return c.isPossible(front)
        default: return true
        }
    }
}

/// Whether this is the app as people use it. Tests and pictures show no window.
@MainActor enum SelfTestOrSnapshot {
    static var isOff: Bool {
        #if DEBUG
        let e = ProcessInfo.processInfo.environment
        return e["NOVRIN_SELFTEST"] == nil && e["NOVRIN_SNAPSHOT"] == nil
        #else
        return true
        #endif
    }
}

// The same program is also the part that unpacks files. See docs/design.md.
if CommandLine.arguments.dropFirst().first == PagesProcess.argument { PagesProcess.run() }
IconExport.runIfAsked(emblem: .redact, palette: .redact)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()

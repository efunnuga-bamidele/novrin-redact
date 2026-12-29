import AppKit
import NovrinKit
import Observation
import RedactCore

/// What all windows share.
@MainActor final class Desk {
    let folder: AppFolder
    let isReal: Bool
    /// nil when the app's own folder cannot be written. Then marks do not survive a crash, and every window says so.
    let drafts: Drafts?
    var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    var saveDelay = 2.0
    /// After this many seconds of reading the app asks before it goes on.
    var patience = 900.0

    init(folder: AppFolder, isReal: Bool = true) {
        self.folder = folder
        self.isReal = isReal
        drafts = Drafts(folder.file("Open marks"))
    }
}

struct Notice: Identifiable {
    struct Action: Identifiable { let title: String; let run: @MainActor () -> Void; var id: String { title } }
    let id = UUID()
    let title, text: String
    var actions: [Action] = []
}

/// One file in one window: its pages, what was found in it, the marks, and saving.
@MainActor @Observable final class RedactModel {
    enum Mode { case mark, result }
    enum Tool { case box, words }
    enum Side: String, CaseIterable { case find = "Find", suggestions = "Suggestions", marks = "Marks" }
    enum SheetKind: Identifiable, Equatable {
        case save, saving, done(Report)
        var id: String { switch self { case .save: "save"; case .saving: "saving"; case .done: "done" } }
    }
    /// A file that is open. Two processes unpack it: one for the page on the screen, one for reading, so that neither waits for the other.
    struct Opened: Sendable { let url: URL, stamp: Stamp, info: FileInfo, view, work: PagesClient }

    @ObservationIgnored let desk: Desk
    @ObservationIgnored weak var window: NSWindow?
    private(set) var opened: Opened?
    private(set) var isOpening = false
    private(set) var editor = Editor()
    private(set) var page = 0
    var mode = Mode.mark { didSet { if mode != oldValue { picked = nil; showPage() } } }
    var tool = Tool.box
    var side = Side.find
    var picked: UUID?
    var notices: [Notice] = []
    var sheet: SheetKind?
    var isTargeted = false
    /// Goes up when the field for words wants the keyboard.
    var wantsFind = 0
    var isLight = true
    var options = Options()
    /// The marks as they were saved last.
    private(set) var savedRevision = 0
    private(set) var isClosed = false

    var info: FileInfo? { opened?.info }
    var count: Int { info?.pages.count ?? 0 }
    var name: String { opened?.url.lastPathComponent ?? "Novrin Redact" }
    var stem: String { opened?.url.deletingPathExtension().lastPathComponent ?? "" }
    var marks: [Mark] { editor.state.marks }
    var isUntouched: Bool { opened == nil && !isOpening && !isClosed }
    var isUnsaved: Bool { editor.revision != savedRevision && !marks.isEmpty }

    init(_ desk: Desk) {
        self.desk = desk
        if desk.drafts == nil { say("Marks are not kept safe", "The app cannot write into its own folder. If it stops, your marks are lost. Saving still works.") }
    }
    func say(_ title: String, _ text: String, actions: [Notice.Action] = []) {
        notices.removeAll { $0.title == title }
        notices.append(Notice(title: title, text: text, actions: actions))
    }

    // MARK: Opening

    /// This program, which also is the second process.
    private nonisolated static let program = Bundle.main.executableURL!

    func open(_ url: URL) async throws {
        isOpening = true
        defer { isOpening = false }
        let o = try await apart {
            let data = try Original.read(url), stamp = Stamp(data), a = try PagesClient(data, program: Self.program)
            return Opened(url: url, stamp: stamp, info: a.info, view: a, work: try PagesClient(data, program: Self.program))
        }
        guard !isClosed else { o.view.close(); o.work.close(); throw CancellationError() }
        opened = o
        options.format = Options.formats(o.info)[0]
        window?.title = name
        window?.representedURL = nil
        showPage()
        startReading()
    }
    func restore(_ d: Draft) {
        editor = Editor(d.state)
        // A mark on a page that is not there any more cannot be: the file is the same
        options = d.options
        if let i = info, !Options.formats(i).contains(options.format) { options.format = Options.formats(i)[0] }
        savedRevision = -1
        side = .marks
        look()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        reading?.cancel(); picturing?.cancel(); searching?.cancel(); saving?.cancel(); safeTask?.cancel()
        desk.drafts?.remove(draft)
        opened?.view.close()
        opened?.work.close()
    }

    // MARK: Changes

    func edit(_ title: String, key: String? = nil, _ body: (inout Editor.State) -> Void) {
        guard opened != nil, sheet != .saving else { return }
        let before = editor.revision
        editor.change(title, key: key, body)
        if editor.revision != before { changed() }
    }
    func pause() { editor.pause() }
    func undo() { guard sheet != .saving else { return }; editor.undo(); changed() }
    func redo() { guard sheet != .saving else { return }; editor.redo(); changed() }
    private func changed() {
        if let p = picked, !marks.contains(where: { $0.id == p }) { picked = nil }
        looked = []
        look()
        keepSafe(after: desk.saveDelay)
    }

    /// The number of the last change that is safe on the disk.
    private(set) var safe = 0
    @ObservationIgnored let draft = UUID()
    @ObservationIgnored private var safeTask: Task<Void, Never>?
    private func keepSafe(after delay: Double) {
        safeTask?.cancel()
        guard let drafts = desk.drafts else { return }
        safeTask = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let o = opened, !isClosed else { return }
            let revision = editor.revision
            if marks.isEmpty || revision == savedRevision { drafts.remove(draft); safe = revision; return }
            do { try drafts.save(Draft(original: o.url, stamp: o.stamp, state: editor.state, options: options), draft); safe = revision } catch {
                say("Marks are not kept safe", "\(Trouble.text(error)) If the app stops, your marks are lost. Saving still works.")
            }
        }
    }

    /// Until all pages were read once, a crash means that the file is not opened again without asking.
    func noteReading() {
        desk.drafts?.begin(draft)
        Task { await reading?.value; desk.drafts?.ended(draft) }
    }
    /// Whether the marks are on the disk now.
    func keepNow() -> Bool {
        guard let drafts = desk.drafts, let o = opened else { return false }
        do { try drafts.save(Draft(original: o.url, stamp: o.stamp, state: editor.state, options: options), draft); safe = editor.revision; return true } catch {
            say("Marks are not kept safe", "\(Trouble.text(error)) If the app stops, your marks are lost. Saving still works.")
            return false
        }
    }

    func add(_ title: String, _ all: [Mark]) {
        guard !all.isEmpty else { return }
        if marks.count + all.count > Limits.marks { say("Too many marks", "A file can have \(Limits.marks) marks. The rest was not marked."); }
        edit(title) { $0.marks += all }
    }
    func markBox(_ r: CGRect) {
        let m = Mark(page: page, places: [r], origin: .box)
        guard !m.places.isEmpty else { return }
        add("Mark", [m])
        picked = m.id
    }
    func markWords(from a: CGPoint, to b: CGPoint) {
        guard let h = span(from: a, to: b) else { return }
        let m = Mark(page: page, places: h.places, origin: .words)
        add("Mark Words", [m])
        picked = m.id
    }
    func span(from a: CGPoint, to b: CGPoint) -> Hit? { reads[page]?.span(from: a, to: b, page: page) }
    func delete(_ id: UUID) { edit("Delete Mark") { $0.marks.removeAll { $0.id == id } } }
    func setEverywhere(_ id: UUID, _ on: Bool) {
        // Back to one page: the one that is looked at
        let here = page
        edit(on ? "Mark on Every Page" : "Mark on This Page Only") { s in
            guard let n = s.marks.firstIndex(where: { $0.id == id }) else { return }
            if !on, s.marks[n].isOnEveryPage { s.marks[n].page = here }
            s.marks[n].isOnEveryPage = on
        }
    }
    /// Moves or pulls a box.
    func reshape(_ id: UUID, _ r: CGRect) {
        let new = Mark(page: 0, places: [r], origin: .box).places
        guard !new.isEmpty else { return }
        edit("Change Box", key: "shape-\(id)") { s in if let n = s.marks.firstIndex(where: { $0.id == id }), s.marks[n].places.count == 1 { s.marks[n].places = new } }
    }

    // MARK: Pages

    let sheetView = PageView()
    func go(_ n: Int) {
        guard n != page, n >= 0, n < count else { return }
        page = n
        if let p = picked, !editor.marks(on: n).contains(where: { $0.id == p }) { picked = nil }
        showPage()
    }
    func show(_ m: Mark) { if !m.isOn(page) { go(m.page) }; mode = .mark; picked = m.id; sheetView.reveal(m.places) }
    func show(_ page: Int, _ places: [CGRect]) { go(page); mode = .mark; sheetView.reveal(places) }

    /// The page on the screen: as it is, or as it will be.
    private(set) var picture: CGImage?
    private(set) var pictureTrouble: String?
    private(set) var isPicturing = false
    /// Finished pages that were looked at since the last change.
    private(set) var looked: Set<Int> = []
    @ObservationIgnored private var picturing: Task<Void, Never>?
    /// Pages as they are, the last ones used.
    @ObservationIgnored private var plain: [(page: Int, image: CGImage)] = []

    private func showPage() { look(isOther: true) }
    private func look(isOther: Bool = false) {
        guard let o = opened, !isClosed, isOther || mode == .result else { return }
        picturing?.cancel()
        pictureTrouble = nil
        let page = page, mode = mode
        if mode == .mark, let k = plain.firstIndex(where: { $0.page == page }) {
            let p = plain.remove(at: k)
            plain.append(p)
            picture = p.image
            isPicturing = false
            return
        }
        if isOther { picture = nil }
        isPicturing = true
        let job = job(o)
        picturing = Task {
            // While a box is being pulled, the last state counts
            if !isOther { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            do {
                let image = try await apart {
                    if mode == .result { return try Saver.preview(job, page: page).cgImage }
                    let d = o.info.dots(page, side: 2_600)
                    return try o.view.draw(page, width: d.width, height: d.height).cgImage
                }
                guard !Task.isCancelled else { return }
                if mode == .mark { plain.append((page, image)); if plain.count > 6 { plain.removeFirst() } } else { looked.insert(page) }
                picture = image
            } catch { if !Task.isCancelled { pictureTrouble = Trouble.text(error) } }
            isPicturing = false
        }
    }

    // MARK: Small pictures

    private(set) var small: [Int: CGImage] = [:]
    @ObservationIgnored private var smallOrder: [Int] = []
    @ObservationIgnored private var smallAsked: Set<Int> = []
    func wantSmall(_ n: Int) {
        guard let o = opened, small[n] == nil, smallAsked.insert(n).inserted else { return }
        Task {
            let image = try? await apart { let d = o.info.dots(n, side: 260); return try o.view.draw(n, width: d.width, height: d.height).cgImage }
            smallAsked.remove(n)
            guard let image, !isClosed else { return }
            small[n] = image
            smallOrder.append(n)
            if smallOrder.count > 200 { let old = smallOrder.removeFirst(); if old != n { small[old] = nil } }
        }
    }

    // MARK: Reading

    private(set) var reads: [Int: PageRead] = [:]
    /// Pages that could not be read, and why.
    private(set) var unreadable: [Int: String] = [:]
    private(set) var isReading = false
    private(set) var isPaused = false
    /// macOS prepares its text recognition before the first page.
    private(set) var isPreparing = false
    private(set) var suggestions: [Suggestion] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var under: [Int: Task<PageRead, any Error>] = [:]
    var left: Int { count - reads.count - unreadable.count }

    /// Reads one page, or waits for it when it is being read.
    func read(_ n: Int) async throws -> PageRead {
        if let r = reads[n] { return r }
        guard let o = opened, !isClosed else { throw CancellationError() }
        let task = under[n] ?? Task {
            let (r, s) = try await apart {
                let d = o.info.dots(n, dpi: 200), long = max(d.width, d.height), e = long > Limits.readSide ? o.info.dots(n, side: Limits.readSide) : d
                let r = try Reader.read(try o.work.draw(n, width: e.width, height: e.height)) { try o.work.text(n) }
                return (r, Suggest.all(r, page: n))
            }
            if !isClosed, reads[n] == nil {
                reads[n] = r
                unreadable[n] = nil
                suggestions = (suggestions + s).sorted { ($0.page, $0.places.first?.minY ?? 0) < ($1.page, $1.places.first?.minY ?? 0) }
                search(only: n)
            }
            return r
        }
        under[n] = task
        defer { under[n] = nil }
        return try await task.value
    }
    private var next: Int? {
        func isOpen(_ n: Int) -> Bool { reads[n] == nil && unreadable[n] == nil && under[n] == nil }
        if isOpen(page) { return page }
        if let m = marks.first(where: { $0.page < count && isOpen($0.page) }) { return m.page }
        return (0..<count).first(where: isOpen)
    }
    func startReading() {
        guard !isReading, opened != nil, left > 0 else { return }
        isReading = true
        isPaused = false
        let start = Date()
        isPreparing = reads.isEmpty
        reading = Task {
            // Two pages at a time
            async let one: Void = readOn(start), two: Void = readOn(start)
            _ = await (one, two)
            isReading = false
            isPreparing = false
        }
    }
    private func readOn(_ start: Date) async {
        while !Task.isCancelled, !isClosed, let n = next {
            if Date().timeIntervalSince(start) > desk.patience { isPaused = true; break }
            do { _ = try await read(n) } catch { if !isClosed { unreadable[n] = Trouble.text(error) } }
            isPreparing = false
        }
    }
    func stopReading() { isPaused = true; reading?.cancel() }
    func readAgain() { unreadable = [:]; startReading() }

    // MARK: Finding

    var term = "" { didSet { if term != oldValue { search() } } }
    var isWhole = false { didSet { if isWhole != oldValue { search() } } }
    private(set) var hits: [Int: [Hit]] = [:]
    private(set) var isSearching = false
    /// Words that were looked for and marked. They are looked for again in the new file.
    @ObservationIgnored private(set) var searched: [String] = []
    @ObservationIgnored private var searching: Task<Void, Never>?
    var allHits: [Hit] { hits.keys.sorted().flatMap { hits[$0]! } }
    var openHits: [Hit] { allHits.filter { !isMarked($0.page, $0.places) } }

    private var sought: String { String(term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }
    private func search(only n: Int) {
        let t = sought
        guard !t.isEmpty, let r = reads[n] else { return }
        // A long search over all pages that is under way does not know this page
        hits[n] = r.find(t, page: n, wholeWords: isWhole).nonEmpty
    }
    private func search() {
        searching?.cancel()
        hits = [:]
        let t = sought, whole = isWhole
        guard !t.isEmpty else { isSearching = false; return }
        isSearching = true
        let all = reads
        searching = Task {
            // Not for every letter while one is typing
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            for part in stride(from: 0, to: all.count, by: 50).map({ Array(all.keys.sorted().dropFirst($0).prefix(50)) }) {
                guard let found = try? await apart({ part.map { ($0, all[$0]!.find(t, page: $0, wholeWords: whole)) } }), !Task.isCancelled else { return }
                for (n, h) in found { hits[n] = h.nonEmpty }
            }
            isSearching = false
        }
    }
    func searchDone() async { await searching?.value }
    func markHits(_ all: [Hit]) {
        let new = all.filter { !isMarked($0.page, $0.places) }
        guard !new.isEmpty else { return }
        if !searched.contains(sought) { searched.append(sought) }
        add(new.count == 1 ? "Mark “\(sought)”" : "Mark \(new.count) Places", new.map { Mark(page: $0.page, places: $0.places, origin: .search) })
    }

    /// The marked places of each page, made once for each change.
    @ObservationIgnored private var placed: (revision: Int, pages: [Int: [CGRect]], everywhere: [CGRect]) = (-1, [:], [])
    func isMarked(_ page: Int, _ places: [CGRect]) -> Bool {
        if placed.revision != editor.revision {
            placed = (editor.revision, [:], [])
            for m in marks { if m.isOnEveryPage { placed.everywhere += m.places } else { placed.pages[m.page, default: []] += m.places } }
        }
        return Editor.covers(placed.everywhere + (placed.pages[page] ?? []), places)
    }

    // MARK: Suggestions

    /// Those that were neither marked nor declined.
    var openSuggestions: [Suggestion] { suggestions.filter { !editor.state.declined.contains($0.id) && !isMarked($0.page, $0.places) } }
    func accept(_ all: [Suggestion]) { add(all.count == 1 ? "Mark Suggestion" : "Mark \(all.count) Suggestions", all.map { Mark(page: $0.page, places: $0.places, origin: .suggestion($0.kind)) }) }
    func decline(_ all: [Suggestion]) { edit(all.count == 1 ? "Leave Suggestion" : "Leave \(all.count) Suggestions") { $0.declined.formUnion(all.map(\.id)) } }

    /// What a mark covers, in words.
    func text(_ m: Mark) -> String { reads[m.isOnEveryPage ? page : m.page]?.texts(in: m.places).first ?? "" }

    // MARK: Saving

    private func job(_ o: Opened, _ searched: [String] = []) -> SaveJob {
        SaveJob(source: o.view, marks: marks, style: editor.state.style, options: options, searched: searched) { [weak self] p in
            guard let self else { throw CancellationError() }
            return try await self.read(p)
        }
    }
    /// Never with a removed word in it, as far as is known.
    func suggestedName() -> String {
        let words = searched + marks.flatMap { m in reads[m.page]?.texts(in: m.places) ?? [] }
        return (Saver.tells(stem, words).isEmpty ? "\(stem) \(marks.isEmpty ? "clean" : "redacted")" : "Redacted") + ".\(options.format.ending)"
    }
    @ObservationIgnored var choosePlace: ((String) async -> URL?)?
    private func choose() async -> URL? {
        let name = suggestedName()
        if let choosePlace { return await choosePlace(name) }
        guard let window else { return nil }
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.allowedContentTypes = [options.format == .pdf ? .pdf : options.format == .png ? .png : .jpeg]
        p.directoryURL = opened?.url.deletingLastPathComponent()
        p.message = "A new file is made. The original stays as it is."
        return await p.beginSheetModal(for: window) == .OK ? p.url : nil
    }

    private(set) var stage: Saver.Stage?
    @ObservationIgnored private(set) var saving: Task<Void, Never>?
    var canSave: Bool { opened != nil && sheet != .saving }

    /// Asks where, makes the file, checks it and says what was checked.
    func save() async {
        guard canSave, let o = opened, let url = await choose() else { return }
        while window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(30)) }
        guard canSave else { return }
        notices.removeAll { $0.title == Self.notSaved }
        // Also when the original was moved or has another name now
        if FileManager.default.fileExists(atPath: url.path), let there = try? await apart({ Stamp(try Original.read(url)) }), there == o.stamp {
            say(Self.notSaved, "That is the original, or a copy of it. Choose another name: the original is never changed.")
            return
        }
        guard canSave else { return }
        stage = nil
        sheet = .saving
        let revision = editor.revision, terms = searched, all = reads, state = editor
        let trash = desk.trash
        saving = Task {
            do {
                // A word that was looked for but has no mark any more is not wanted gone
                let still = try await apart { terms.filter { t in all.contains { n, r in r.find(t, page: n).contains { state.covers(n, $0.places) } } } }
                let report = try await Saver.save(job(o, still), to: url, original: o.url, trash: trash) { s in Task { @MainActor in if self.sheet == .saving { self.stage = s } } }
                savedRevision = revision
                desk.drafts?.remove(draft)
                sheet = .done(report)
            } catch {
                sheet = nil
                if !(error is CancellationError) { say(Self.notSaved, Trouble.text(error)) }
            }
        }
        await saving?.value
    }
    static let notSaved = "Not saved"
    func stopSaving() { saving?.cancel() }

    // MARK: Closing

    enum Answer { case save, giveUp, stay }
    @ObservationIgnored var answerClosing: (() -> Answer)?
    /// Whether the window may go. Asks when marks would be lost.
    func readyToClose() async -> Bool {
        if sheet == .saving { return false }
        guard isUnsaved else { return true }
        let answer: Answer
        if let answerClosing { answer = answerClosing() } else {
            guard let window else { return true }
            window.makeKeyAndOrderFront(nil)
            let a = NSAlert()
            a.messageText = "The marks on “\(name)” are not saved"
            a.informativeText = "Nothing has been removed yet. If you close now, the marks are lost. The original stays as it is."
            a.addButton(withTitle: "Save…")
            a.addButton(withTitle: "Stay").keyEquivalent = "\u{1b}"
            a.addButton(withTitle: "Close Without Saving").hasDestructiveAction = true
            let r = await a.beginSheetModal(for: window)
            answer = r == .alertFirstButtonReturn ? .save : r == .alertThirdButtonReturn ? .giveUp : .stay
        }
        switch answer {
        case .giveUp: return true
        case .stay: return false
        case .save:
            await save()
            // What was found while checking must be seen first
            return false
        }
    }
}

extension Array { fileprivate var nonEmpty: Self? { isEmpty ? nil : self } }

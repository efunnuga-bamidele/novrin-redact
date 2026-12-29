import CoreGraphics
import Foundation
import PDFKit

/// What was found after saving. Only made when every check was passed.
public struct Report: Equatable, Sendable {
    public struct Left: Equatable, Sendable { public var text: String, pages: [Int] }
    public var url: URL
    public var pages = 0, boxes = 0, bytes = 0
    public var isSearchable = false
    /// Removed words that can still be read elsewhere in the new file.
    public var left: [Left] = []
    /// Removed words in the name of the file.
    public var inName: [String] = []
    /// Pages of the original whose own text could not be read, so words from it could not be looked for.
    public var unread: [Int] = []
    /// There were more removed words than are looked for.
    public var isCut = false
}

public struct SaveJob: Sendable {
    public var source: any PageSource
    public var marks: [Mark], style: Style, options: Options
    /// What is known about a page of the original. Asked for every page with marks.
    public var read: @Sendable (Int) async throws -> PageRead
    /// Words the user looked for and marked.
    public var searched: [String]
    public init(source: any PageSource, marks: [Mark], style: Style, options: Options, searched: [String] = [], read: @escaping @Sendable (Int) async throws -> PageRead) {
        self.source = source; self.marks = marks; self.style = style; self.options = options; self.searched = searched; self.read = read
    }
}

public enum Saver {
    public enum Stage: Equatable, Sendable { case making(Int, of: Int), checking(Int, of: Int) }

    /// How a finished page looked, coarsely: the mean of each of 24 × 24 fields.
    struct Look: Equatable, Sendable {
        var fields: [Int]
        init(_ r: Raster) {
            var sum = [Int](repeating: 0, count: 576), n = sum
            let grey = r.grey()
            for y in 0..<r.height { let row = y * 24 / r.height * 24; for x in 0..<r.width { let f = row + x * 24 / r.width; sum[f] += Int(grey[y * r.width + x]); n[f] += 1 } }
            fields = zip(sum, n).map { $1 == 0 ? 0 : $0 / $1 }
        }
        func isLike(_ o: Look) -> Bool { zip(fields, o.fields).allSatisfy { abs($0 - $1) <= 12 } }
    }
    struct Finished: Sendable { var packed: Data, width, height: Int, boxes: [Finisher.Box], words: [Piece], look: Look }

    /// One page as it will be in the new file.
    public static func preview(_ job: SaveJob, page: Int) throws -> Raster { try make(job, page).0 }
    private static func make(_ job: SaveJob, _ page: Int) throws -> (Raster, [Finisher.Box]) {
        let info = job.source.info, d = info.dots(page, dpi: job.options.quality.dpi)
        var r = try job.source.draw(page, width: d.width, height: d.height)
        let boxes = try Finisher.finish(&r, job.marks, job.style, info, page: page)
        return (r, boxes)
    }
    static func finish(_ job: SaveJob, _ page: Int) throws -> Finished {
        let (r, boxes) = try make(job, page)
        var words: [Piece] = []
        if job.options.format == .pdf, job.options.isSearchable {
            // Read from the finished picture, without guessing: it cannot say more than one sees
            var plain = r
            try Finisher.paint(&plain, boxes.map { .init(area: $0.area, hasLabel: false) }, Style(isWhite: true), hasFrame: false)
            words = level(try Reader.words(plain, guesses: false)).filter { w in !boxes.contains { touches(w.place, $0.area, r.width, r.height) } }
        }
        let quality = job.options.format == .pdf ? (job.options.quality == .small ? 0.7 : 0.8) : 0.92
        return Finished(packed: job.options.format == .png ? try Pack.png(r) : try Pack.jpeg(r, quality: quality), width: r.width, height: r.height, boxes: boxes, words: words, look: Look(r))
    }
    /// The words of a straight line get one height, or programs take them for several lines when they are copied.
    static func level(_ words: [Piece]) -> [Piece] {
        var out = words
        for (_, line) in Dictionary(grouping: words.indices, by: { words[$0].line }) {
            func middle(_ v: (CGRect) -> CGFloat) -> CGFloat { line.map { v(words[$0].place) }.sorted()[line.count / 2] }
            let y = middle(\.midY), h = middle(\.height)
            guard line.allSatisfy({ abs(words[$0].place.midY - y) < h * 0.3 && words[$0].place.height < h * 1.6 }) else { continue }
            for i in line { out[i].place = CGRect(x: words[i].place.minX, y: y - h / 2, width: words[i].place.width, height: h) }
        }
        return out
    }
    /// Whether a word and an area have anything in common. The empty edge of a word does not count.
    static func touches(_ p: CGRect, _ a: Area, _ w: Int, _ h: Int) -> Bool {
        let q = CGRect(x: p.minX * Double(w), y: p.minY * Double(h), width: p.width * Double(w), height: p.height * Double(h))
        return q.insetBy(dx: min(1, q.width * 0.05), dy: q.height * 0.15).intersects(a.rect)
    }

    /// Makes the new file, checks it, and only then gives it its name.
    public static func save(_ job: SaveJob, to url: URL, original: URL?, trash: @Sendable (URL) throws -> Void, progress: @escaping @Sendable (Stage) -> Void = { _ in }) async throws -> Report {
        let info = job.source.info, count = info.pages.count
        guard Options.formats(info).contains(job.options.format) else { throw Trouble.refused("This file can only become a PDF.") }
        if let original, Disk.isSame(original, url) || original.standardizedFileURL.path == url.standardizedFileURL.path { throw Trouble.refused("That is the original. Choose another name: the original is never changed.") }

        // What is under the marks, to look for it later
        var removed: [Int: [String]] = [:], phrases: [String] = job.searched, unread: [Int] = []
        for p in 0..<count {
            try Task.checkCancellation()
            let here = job.marks.filter { $0.isOn(p) && !$0.places.isEmpty }
            guard !here.isEmpty else { continue }
            let r = try await job.read(p)
            if r.trouble != nil { unread.append(p) }
            for m in here {
                let t = r.texts(in: m.places)
                removed[p, default: []] += t
                // A whole paragraph under one box is not looked for as one
                phrases += t.filter { m.origin != .box || $0.split(whereSeparator: \.isWhitespace).count <= 4 }
            }
        }
        let wanted = unique(phrases), all = unique(phrases + removed.sorted { $0.key < $1.key }.flatMap { telling($0.value) }, most: .max), sought = Array(all.prefix(500))
        let label = Set(job.style.label.split(whereSeparator: \.isWhitespace).map { Finder.fold(String($0), isSeen: true) })
        if let w = wanted.first(where: { p in let f = p.split(whereSeparator: \.isWhitespace).map { Finder.fold(String($0), isSeen: true) }; return !f.isEmpty && f.allSatisfy(label.contains) }) {
            throw Trouble.refused("The words on the boxes would tell what was removed: “\(w)”. Choose other words.")
        }

        let folder = url.deletingLastPathComponent(), partial = folder.appendingPathComponent(".\(UUID().uuidString)\(Disk.partial)")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600]), let f = try? FileHandle(forWritingTo: partial) else { throw Trouble.refused("Nothing can be written there. \(Disk.reason())") }
        defer { try? f.close(); unlink(partial.path) }

        var made: [Finished] = []
        do {
            let writer = job.options.format == .pdf ? try PDFWriter(f, hasWords: job.options.isSearchable) : nil
            progress(.making(0, of: count))
            try await inOrder(count) { p in try named(p, count) { try finish(job, p) } } then: { p, m in
                if let writer {
                    let s = info.kind == .pdf ? CGSize(width: info.pages[p].width, height: info.pages[p].height) : CGSize(width: info.pages[p].width * 0.36, height: info.pages[p].height * 0.36)
                    // The largest and the smallest page a PDF can have
                    let k = min(1, 14_400 / max(s.width, s.height)), up = max(1, 3 / (min(s.width, s.height) * k))
                    try writer.page(m.packed, width: m.width, height: m.height, size: CGSize(width: min(14_400, s.width * k * up), height: min(14_400, s.height * k * up)), words: m.words)
                } else { try f.write(contentsOf: m.packed) }
                var kept = m
                kept.packed = Data()
                made.append(kept)
                progress(.making(p + 1, of: count))
            }
            try writer?.finish()
            guard fcntl(f.fileDescriptor, F_FULLFSYNC) == 0 || fsync(f.fileDescriptor) == 0 else { throw Trouble.refused(Disk.reason()) }
        } catch let e as Trouble { throw e } catch let e as CancellationError { throw e } catch { throw Trouble.refused("The new file could not be written: \(error.localizedDescription)") }

        // Read back from the disk, and only from there
        let data: Data
        do { data = try Data(contentsOf: partial, options: .uncached) } catch { throw Trouble.refused("The new file could not be opened again: \(error.localizedDescription)") }
        var report = try await Checker.check(data, job.options, made, removed: removed, wanted: sought, job.style, progress: progress)
        try Task.checkCancellation()
        chmod(partial.path, 0o644)
        try Disk.settle(partial, at: url, trash: trash)
        guard let back = try? Data(contentsOf: url, options: .uncached), back == data else { throw Trouble.refused("The disk did not keep the file as it was checked. Do not use it.") }
        report.url = url
        report.bytes = data.count
        report.unread = unread
        report.isCut = all.count > sought.count
        report.inName = tells(url.deletingPathExtension().lastPathComponent, sought)
        return report
    }

    /// The single words of what was removed that can tell something: names and numbers, not "and" or "the", and not a group of four digits out of a card number, which is found in everything.
    static func telling(_ texts: [String]) -> [String] {
        texts.flatMap { $0.split(whereSeparator: \.isWhitespace) }.map(String.init).filter { w in w.count >= 3 && (w.contains { $0.isUppercase || ($0.isLetter && !$0.isCased) } || w.count(where: \.isNumber) >= 5) }
    }
    /// Which of the words can be read in the name of a file.
    public static func tells(_ name: String, _ words: [String]) -> [String] {
        let flow = Finder.Flow([Piece(name, .zero, line: 0)], isSeen: false)
        return unique(words).filter { !Finder.ranges(of: .init($0, isSeen: false), in: flow, wholeWords: false).isEmpty }
    }
    /// Without what is too short to mean anything, and each only once.
    static func unique(_ all: [String], most: Int = 500) -> [String] {
        var seen: Set<[UInt16]> = [], out: [String] = []
        for t in all {
            let s = t.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)), f = Finder.fold(s)
            let isIdeographic = f.contains { $0 >= 0x2E80 }
            guard f.count >= (isIdeographic ? 2 : 3), f.count <= 200, seen.insert(f).inserted else { continue }
            out.append(s)
            // A file with thousands of marks must not take hours to look through
            if out.count == most { break }
        }
        return out
    }
    private static func named<T>(_ p: Int, _ count: Int, _ body: () throws -> T) throws -> T {
        do { return try body() } catch let t as Trouble { throw Trouble.refused(count == 1 ? "\(t.text) Nothing was saved." : "Page \(p + 1): \(t.text) Nothing was saved.") }
    }

    /// Three side by side, handed over in order.
    static func inOrder<R: Sendable>(_ count: Int, _ make: @escaping @Sendable (Int) throws -> R, then: (Int, R) throws -> Void) async throws {
        var ready: [Int: R] = [:], done = 0, next = 0
        try await withThrowingTaskGroup(of: (Int, R).self) { group in
            func start() { guard next < count else { return }; let n = next; next += 1; group.addTask { (n, try await apart { try make(n) }) } }
            for _ in 0..<3 { start() }
            while let (n, r) = try await group.next() {
                ready[n] = r
                while let r = ready.removeValue(forKey: done) { try then(done, r); done += 1; start() }
                try Task.checkCancellation()
            }
        }
    }
}

/// Looks at the new file as a stranger would.
enum Checker {
    private static func fail(_ why: String) -> Trouble { .refused("The new file did not pass the check: \(why) Nothing was saved.") }

    static func check(_ data: Data, _ o: Options, _ made: [Saver.Finished], removed: [Int: [String]], wanted: [String], _ style: Style, progress: @escaping @Sendable (Saver.Stage) -> Void) async throws -> Report {
        let count = made.count
        progress(.checking(0, of: count))
        var pages: [Audit.Page] = []
        var book: Book?
        if o.format == .pdf {
            do { pages = try await apart { try Audit.pdf(data) } } catch let t as Trouble { throw fail(t.text) }
            guard pages.count == count else { throw fail("It has \(pages.count) pages instead of \(count).") }
            guard let b = Book(data), b.isBare, b.count == count else { throw fail("macOS finds something in it that should not be there.") }
            book = b
        } else {
            guard let s = o.format == .png ? PNGParts.check(data) : JPEGParts.check(data), count == 1, s == (made[0].width, made[0].height) else { throw fail("There is something in it besides the picture.") }
        }
        let all = pages, b = book, phrases = wanted
        var left: [String: [Int]] = [:]
        try await Saver.inOrder(count) { p -> [String] in
            let m = made[p]
            guard let r = b == nil ? Pack.open(data) : b!.draw(p, m.width, m.height), r.width == m.width, r.height == m.height else { throw fail("Page \(p + 1) cannot be drawn.") }
            try look(r, m, style, p)
            var read = PageRead()
            if b != nil {
                read.layer = all[p].words
                if let w = read.layer.first(where: { w in m.boxes.contains { Saver.touches(w.place, $0.area.shrunk(1), m.width, m.height) } }) { throw fail("The word “\(w.text)” lies in a marked area on page \(p + 1).") }
                // And what macOS itself finds in the marked areas
                if let t = b!.text(p, m.boxes.map { $0.area.shrunk(3) }, m.width, m.height) { throw fail("There is text in a marked area on page \(p + 1): “\(t)”.") }
            }
            read.seen = try Reader.words(r, guesses: true)
            let gone = Set((removed[p] ?? []).flatMap { $0.split(whereSeparator: \.isWhitespace) }.map { Finder.fold(String($0), isSeen: true) }.filter { $0.count >= 3 })
            let label = Set(style.label.split(whereSeparator: \.isWhitespace).map { Finder.fold(String($0), isSeen: true) })
            for w in read.seen {
                let x = w.place.midX * Double(m.width), y = w.place.midY * Double(m.height), f = Finder.fold(w.text, isSeen: true)
                if m.boxes.contains(where: { $0.area.contains(Int(x), Int(y)) }), gone.contains(f), !label.contains(f) { throw fail("“\(w.text)” can still be read in a marked area on page \(p + 1).") }
            }
            return phrases.filter { !read.find($0, page: p).isEmpty }
        } then: { p, found in
            for t in found { left[t, default: []].append(p) }
            progress(.checking(p + 1, of: count))
        }
        var r = Report(url: URL(fileURLWithPath: "/"))
        r.pages = count
        r.boxes = made.reduce(0) { $0 + $1.boxes.count }
        r.isSearchable = o.format == .pdf && o.isSearchable
        r.left = wanted.compactMap { t in left[t].map { .init(text: t, pages: $0) } }
        return r
    }

    /// The marked areas hold the box and nothing else, and the page is the one that was made.
    static func look(_ r: Raster, _ m: Saver.Finished, _ style: Style, _ page: Int) throws(Trouble) {
        guard Saver.Look(r).isLike(m.look) else { throw fail("Page \(page + 1) does not look like the finished one.") }
        guard !m.boxes.isEmpty else { return }
        var want = try Raster(width: r.width, height: r.height)
        try Finisher.paint(&want, m.boxes, style)
        let w = r.width
        let isClean = r.dots.withUnsafeBytes { a in
            want.dots.withUnsafeBytes { b in
                m.boxes.allSatisfy { box in
                    // In fields of 8 × 8 dots. Packing leaves faint waves near an edge, so the edge and what is written on the box may differ a little more.
                    stride(from: box.area.top, to: box.area.bottom, by: 8).allSatisfy { y0 in
                        stride(from: box.area.left, to: box.area.right, by: 8).allSatisfy { x0 in
                            let x1 = min(x0 + 8, box.area.right), y1 = min(y0 + 8, box.area.bottom)
                            let isInside = x0 - box.area.left >= 16 && box.area.right - x1 >= 16 && y0 - box.area.top >= 16 && box.area.bottom - y1 >= 16
                            var sum = 0, most = 0
                            for y in y0..<y1 { for x in x0..<x1 { for c in 0..<3 { let i = (y * w + x) * 4 + c, d = abs(Int(a[i]) - Int(b[i])); sum += d; most = max(most, d) } } }
                            let mean = sum / ((x1 - x0) * (y1 - y0) * 3)
                            return isInside && style.label.isEmpty ? most <= 16 : mean <= 40
                        }
                    }
                }
            }
        }
        guard isClean else { throw fail("A marked area on page \(page + 1) is not empty.") }
    }

    /// The new file as macOS opens it.
    private final class Book: @unchecked Sendable {
        private let pdf: PDFDocument, lock = NSLock()
        init?(_ d: Data) { guard let p = PDFDocument(data: d) else { return nil }; pdf = p }
        var count: Int { pdf.pageCount }
        var isBare: Bool {
            (pdf.documentAttributes ?? [:]).isEmpty && pdf.outlineRoot == nil && !pdf.isEncrypted && (0..<pdf.pageCount).allSatisfy { pdf.page(at: $0)?.annotations.isEmpty == true }
        }
        func draw(_ n: Int, _ w: Int, _ h: Int) -> Raster? {
            lock.withLock {
                guard let p = pdf.page(at: n) else { return nil }
                let b = p.bounds(for: .mediaBox)
                return try? Raster(width: w, height: h) { c in c.scaleBy(x: Double(w) / b.width, y: Double(h) / b.height); p.draw(with: .mediaBox, to: c) }
            }
        }
        func text(_ n: Int, _ areas: [Area], _ w: Int, _ h: Int) -> String? {
            lock.withLock {
                guard let p = pdf.page(at: n), !areas.isEmpty, let s = p.string, !s.isEmpty else { return nil }
                let b = p.bounds(for: .mediaBox), kx = b.width / Double(w), ky = b.height / Double(h), text = s as NSString
                var i = 0
                while i < text.length {
                    let r = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: NSRange(location: i, length: text.length - i))
                    guard r.location != NSNotFound else { break }
                    let e = text.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: r.location, length: text.length - r.location))
                    let word = NSRange(location: r.location, length: (e.location == NSNotFound ? text.length : e.location) - r.location)
                    i = NSMaxRange(word)
                    func dots(_ r: NSRange) -> CGRect? { p.selection(for: r).map { let q = $0.bounds(for: p); return CGRect(x: q.minX / kx, y: Double(h) - q.maxY / ky, width: q.width / kx, height: q.height / ky) } }
                    guard let whole = dots(word), areas.contains(where: { !$0.isEmpty && $0.rect.intersects(whole) }) else { continue }
                    // macOS sometimes takes two words with a box between them for one, and stretches the letters beside the gap until they meet in the middle of it.
                    // So each letter is looked at, at both ends of the room it is given: one that lies in the area has both in it.
                    let letters = (word.location..<NSMaxRange(word)).compactMap { dots(NSRange(location: $0, length: 1)) }.filter { !$0.isEmpty }, half = (letters.map(\.width).min() ?? 0) / 2
                    if letters.contains(where: { q in areas.contains { !$0.isEmpty && $0.contains(Int(q.minX + half), Int(q.midY)) && $0.contains(Int(q.maxX - half), Int(q.midY)) } }) { return text.substring(with: word) }
                }
                return nil
            }
        }
    }
}

extension Area { func shrunk(_ n: Int) -> Area { let a = Area(left: left + n, top: top + n, right: right - n, bottom: bottom - n); return a.isEmpty ? Area(left: (left + right) / 2, top: (top + bottom) / 2, right: (left + right) / 2, bottom: (top + bottom) / 2) : a } }

import CoreGraphics
import Darwin
import Foundation

/// The second process: gets a file through a pipe, gives back dots and words. See docs/design.md.
/// A message is: the length of a JSON part (4 bytes), the length of the raw part (8 bytes), and both.
public enum PagesProcess {
    public static let argument = "--pages"

    struct Ask: Codable { var draw: Draw?, text: Int?; struct Draw: Codable { var page, width, height: Int } }
    struct Answer: Codable { var info: FileInfo?, pieces: [Piece]?, trouble: Trouble? }

    /// Never returns.
    public static func run() -> Never {
        let watch = Watch()
        watch.start()
        guard let (_, file) = Pipe.take(0, most: Limits.fileBytes, as: Ask.self) else { exit(2) }
        watch.begin()
        let original: Original
        do {
            original = try Original(file)
            watch.end()
            Pipe.give(1, Answer(info: original.info), Data())
        } catch {
            Pipe.give(1, Answer(trouble: error), Data())
            exit(0)
        }
        while let (ask, _) = Pipe.take(0, most: 0, as: Ask.self) {
            autoreleasepool {
                watch.begin()
                var answer = Answer(), raw = Data()
                do {
                    if let d = ask.draw { raw = try original.draw(d.page, width: d.width, height: d.height).dots } else if let t = ask.text { answer.pieces = try original.text(t) }
                } catch { answer.trouble = error as? Trouble ?? .refused(error.localizedDescription) }
                watch.end()
                Pipe.give(1, answer, raw)
            }
        }
        exit(0)
    }

    /// Ends this process when a job takes too long, when it uses too much memory, or when the app is gone.
    private final class Watch: @unchecked Sendable {
        private let lock = NSLock(), parent = getppid()
        private var since: Date?
        func begin() { lock.withLock { since = Date() } }
        func end() { lock.withLock { since = nil } }
        func start() {
            let t = Thread { [self] in
                while true {
                    usleep(200_000)
                    if getppid() != parent { _exit(3) }
                    if let s = lock.withLock({ since }), Date().timeIntervalSince(s) > Limits.seconds { _exit(4) }
                    if Self.memory() > Limits.memory { _exit(5) }
                }
            }
            t.qualityOfService = .userInteractive
            t.start()
        }
        private static func memory() -> Int {
            var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
            return Int(i.phys_footprint)
        }
    }
}

enum Pipe {
    static func write(_ f: Int32, _ d: Data) -> Bool {
        d.withUnsafeBytes { b in
            var done = 0
            while done < b.count {
                let n = Darwin.write(f, b.baseAddress! + done, min(b.count - done, 1 << 20))
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            return true
        }
    }
    static func read(_ f: Int32, _ count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var d = Data(count: count)
        let ok = d.withUnsafeMutableBytes { b in
            var done = 0
            while done < count {
                let n = Darwin.read(f, b.baseAddress! + done, min(count - done, 1 << 20))
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        return ok ? d : nil
    }
    @discardableResult static func give(_ f: Int32, _ m: some Encodable, _ raw: Data) -> Bool {
        guard let json = try? JSONEncoder().encode(m) else { return false }
        var head = Data()
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { head.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(raw.count).littleEndian) { head.append(contentsOf: $0) }
        return write(f, head) && write(f, json) && write(f, raw)
    }
    static func take<M: Decodable>(_ f: Int32, most: Int, as: M.Type) -> (M, Data)? {
        guard let head = read(f, 12) else { return nil }
        let a = head.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }, b = head.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self)) }
        guard a <= 200 << 20, b <= UInt64(most), let json = read(f, a), let m = try? JSONDecoder().decode(M.self, from: json), let raw = read(f, Int(b)) else { return nil }
        return (m, raw)
    }
}

/// The app's side of the second process. When that one ends, the next question starts a new one.
public final class PagesClient: PageSource, @unchecked Sendable {
    public let info: FileInfo
    private let program: URL, file: Data
    private let lock = NSLock()
    private var running: Running?
    /// Pages at which the second process ended. They are not tried again.
    private var bad: [Int: Trouble] = [:]
    /// These two are asked for while a page is being drawn, so they have a lock of their own.
    private let gate = NSLock()
    private var isClosed = false, atWork: Running?

    private final class Running: @unchecked Sendable {
        let process = Process(), to = Foundation.Pipe(), from = Foundation.Pipe()
        init(_ program: URL) throws(Trouble) {
            process.executableURL = program
            process.arguments = [PagesProcess.argument]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
            process.standardInput = to
            process.standardOutput = from
            process.standardError = FileHandle.nullDevice
            // Writing to a process that has ended must be an error, not the end of the app
            _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            do { try process.run() } catch { throw .refused("The part of the app that opens files could not be started.") }
        }
        func ask(_ m: PagesProcess.Ask, _ raw: Data, most: Int) -> (PagesProcess.Answer, Data)? {
            guard Pipe.give(to.fileHandleForWriting.fileDescriptor, m, raw) else { return nil }
            return Pipe.take(from.fileHandleForReading.fileDescriptor, most: most, as: PagesProcess.Answer.self)
        }
        /// Whoever waits for an answer gets none.
        func stop() { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        func end() -> Int32 {
            try? to.fileHandleForWriting.close()
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            return process.terminationReason == .exit ? process.terminationStatus : -1
        }
    }

    public init(_ file: Data, program: URL) throws(Trouble) {
        self.file = file
        self.program = program
        let (r, i) = try Self.start(program, file) { _ in }
        running = r
        atWork = r
        info = i
    }
    /// The number of the process that is at work.
    var process: pid_t? { lock.withLock { running?.process.processIdentifier } }
    deinit { _ = running?.end() }
    /// Returns at once, also while a page is being drawn.
    public func close() {
        gate.withLock { isClosed = true; atWork?.stop(); atWork = nil }
        if lock.try() { _ = running?.end(); running = nil; lock.unlock() }
    }
    private var isOver: Bool { gate.withLock { isClosed } }

    private static func start(_ program: URL, _ file: Data, _ note: (Running) -> Void) throws(Trouble) -> (Running, FileInfo) {
        let r = try Running(program)
        note(r)
        guard let (a, _) = r.ask(.init(), file, most: 0) else { throw why(r.end(), "file") }
        if let t = a.trouble { _ = r.end(); throw t }
        // The answer comes from where a stranger's file was opened, so it is looked at too
        guard let i = a.info, (1...Limits.pages).contains(i.pages.count), i.pages.allSatisfy(isSound) else { _ = r.end(); throw .damaged("It cannot be read.") }
        return (r, i)
    }
    private static func isSound(_ p: FileInfo.Page) -> Bool {
        (1...1e6).contains(p.width) && (1...1e6).contains(p.height) && (0...100).contains(p.rim) && (p.squares.map { (1...64).contains($0.width) && (1...64).contains($0.height) } ?? true)
    }
    static func isSound(_ p: Piece) -> Bool { [p.place.minX, p.place.minY, p.place.maxX, p.place.maxY].allSatisfy { abs($0) <= 1_000 } && p.text.utf16.count <= Limits.letters && abs(p.line) <= Limits.letters }
    private static func why(_ code: Int32, _ what: String) -> Trouble {
        switch code {
        case 4: .refused("This \(what) takes too long to unpack.")
        case 5: .refused("This \(what) needs too much memory.")
        default: .damaged("macOS could not unpack this \(what).")
        }
    }
    private func ask(_ m: PagesProcess.Ask, _ page: Int, most: Int) throws -> (PagesProcess.Answer, Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !isOver else { throw CancellationError() }
        if let t = bad[page] { throw t }
        // Every page that ends the process costs a minute at most; a file full of them is given up
        guard bad.count < 5 else { throw Trouble.refused("Too many pages of this file cannot be unpacked.") }
        if running == nil {
            do { running = try Self.start(program, file) { r in gate.withLock { atWork = r; if isClosed { r.stop() } } }.0 } catch { if isOver { throw CancellationError() }; throw error }
        }
        guard let r = running!.ask(m, Data(), most: most) else {
            let t = Self.why(running!.end(), "page")
            running = nil
            gate.withLock { atWork = nil }
            if isOver { throw CancellationError() }
            bad[page] = t
            throw t
        }
        if let t = r.0.trouble { throw t }
        return r
    }
    public func draw(_ page: Int, width: Int, height: Int) throws -> Raster {
        let (_, raw) = try ask(.init(draw: .init(page: page, width: width, height: height)), page, most: width * height * 4)
        guard let r = Raster(width: width, height: height, dots: raw) else { throw Trouble.damaged("This page cannot be drawn.") }
        return r
    }
    public func text(_ page: Int) throws -> [Piece] { try ask(.init(text: page), page, most: 0).0.pieces?.prefix(Limits.words).filter(Self.isSound) ?? [] }
}

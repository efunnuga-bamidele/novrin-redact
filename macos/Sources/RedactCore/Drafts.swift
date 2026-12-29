import Darwin
import Foundation

/// Marks that survive a crash: where the original is and the places that were marked. No words of it, no picture and no copy.
public struct Draft: Codable, Equatable, Sendable {
    public var version = 1
    /// Finds the original again, also when it was moved.
    public var bookmark: Data, path: String, stamp: Stamp
    public var state: Editor.State, options: Options
    public init(original: URL, stamp: Stamp, state: Editor.State, options: Options) {
        bookmark = (try? original.bookmarkData()) ?? Data()
        path = original.path
        self.stamp = stamp
        self.state = state
        self.options = options
    }
    public var original: URL {
        var isOld = false
        let there = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) { return there }
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isOld)) ?? there
    }
    /// The marks, when they can have been made by this app.
    var isSound: Bool {
        version == 1 && state.marks.count <= Limits.marks && state.style.label.count <= Limits.label
            && state.marks.allSatisfy { m in m.page >= 0 && m.page < Limits.pages && m.places.count <= 1_000 && m.places.allSatisfy { $0 == Mark.fixed($0) } }
    }
}

/// Every start of the app has a folder of its own with a lock. A folder without its lock was left by a crash.
public final class Drafts: @unchecked Sendable {
    public struct Found: Sendable { public let url: URL, draft: Draft? }
    private let root: URL, mine: URL, lock: Int32

    public init?(_ folder: URL) {
        root = folder
        mine = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        lock = open(mine.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { return nil }
    }
    deinit { close(lock) }

    private func place(_ id: UUID) -> URL { mine.appendingPathComponent(id.uuidString + ".json") }
    public func save(_ d: Draft, _ id: UUID) throws(Trouble) {
        let new = mine.appendingPathComponent(".\(UUID().uuidString)")
        guard let data = try? JSONEncoder().encode(d) else { throw .refused("The marks cannot be written.") }
        try Disk.write(data, to: new, mode: 0o600)
        guard rename(new.path, place(id).path) == 0 else { let why = Disk.reason(); unlink(new.path); throw .refused(why) }
    }
    public func remove(_ id: UUID) { unlink(place(id).path) }
    /// Notes that the file of these marks is being opened. True when that was noted before and never ended: then the app stopped while doing it.
    public func begin(_ f: Found) -> Bool { let u = note(f); if access(u.path, F_OK) == 0 { return true }; FileManager.default.createFile(atPath: u.path, contents: nil); return false }
    /// The same for marks that are kept here now, while their file is still being read.
    public func begin(_ id: UUID) { FileManager.default.createFile(atPath: note(Found(url: place(id), draft: nil)).path, contents: nil) }
    public func ended(_ id: UUID) { ended(Found(url: place(id), draft: nil)) }
    public func ended(_ f: Found) { unlink(note(f).path) }
    private func note(_ f: Found) -> URL { f.url.deletingLastPathComponent().appendingPathComponent("." + f.url.deletingPathExtension().lastPathComponent + ".tried") }
    public func forget(_ f: Found) { ended(f); unlink(f.url.path); tidy(f.url.deletingLastPathComponent()) }
    /// Nothing is open any more.
    public func end() { tidy(mine) }
    private func tidy(_ folder: URL) {
        let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard !left.contains(where: { $0.hasSuffix(".json") }) else { return }
        for n in left where n == "lock" || n.hasPrefix(".") { unlink(folder.appendingPathComponent(n).path) }
        rmdir(folder.path)
    }

    public func leftBehind() -> [Found] {
        var out: [Found] = []
        for run in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where run.lastPathComponent != mine.lastPathComponent && UUID(uuidString: run.lastPathComponent) != nil {
            let f = open(run.appendingPathComponent("lock").path, O_RDWR | O_CLOEXEC)
            if f >= 0 {
                let isFree = flock(f, LOCK_EX | LOCK_NB) == 0
                close(f)
                guard isFree else { continue }
            }
            let all = ((try? FileManager.default.contentsOfDirectory(at: run, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            if all.isEmpty { tidy(run); continue }
            for u in all.sorted(by: { $0.path < $1.path }) {
                let d = (try? Disk.read(u, most: 20 << 20)).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
                out.append(Found(url: u, draft: d?.isSound == true ? d : nil))
            }
        }
        return out
    }
}

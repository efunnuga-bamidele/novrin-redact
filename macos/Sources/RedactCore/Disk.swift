import CryptoKit
import Darwin
import Foundation

/// The few things done to files, each in a way that a crash or another program cannot spoil.
public enum Disk {
    static let partial = ".novrin-partial"

    /// Reads a plain file. The last part of the path may not be a link.
    static func read(_ url: URL, most: Int, what: String = "too large") throws(Trouble) -> Data {
        let f = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard f >= 0 else { throw errno == ENOENT || errno == ENOTDIR ? .missing : errno == ELOOP ? .damaged("It has a link in it that leads somewhere else.") : .refused(reason()) }
        defer { close(f) }
        var s = stat()
        guard fstat(f, &s) == 0 else { throw .refused(reason()) }
        guard s.st_mode & S_IFMT == S_IFREG else { throw .refused("It is not a file.") }
        guard s.st_size <= most else { throw .refused("It is \(what).") }
        var data = Data(count: Int(s.st_size)), done = 0
        while done < data.count {
            let from = done, count = data.count - done
            let n = data.withUnsafeMutableBytes { Darwin.read(f, $0.baseAddress! + from, count) }
            if n < 0, errno == EINTR { continue }
            if n < 0 { throw .refused(reason()) }
            if n == 0 { break }
            done += n
        }
        return done == data.count ? data : data.prefix(done)
    }

    /// Whether both names lead to the same file, also through links and second names.
    public static func isSame(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        return stat(a.path, &x) == 0 && stat(b.path, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }
    static func exists(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 }

    /// Writes a new file, sends it to the disk and reads it back.
    static func write(_ data: Data, to url: URL, mode: mode_t = 0o644) throws(Trouble) {
        let f = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode)
        guard f >= 0 else { throw .refused(reason()) }
        var done = 0
        let fine = data.withUnsafeBytes { b in
            while done < b.count {
                let n = Darwin.write(f, b.baseAddress! + done, b.count - done)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            return fcntl(f, F_FULLFSYNC) == 0 || fsync(f) == 0
        }
        let why = reason()
        guard close(f) == 0, fine, (try? Data(contentsOf: url)) == data else {
            unlink(url.path)
            throw .refused(fine ? "The disk did not keep what was written." : why)
        }
    }

    /// Gives a file or folder its name only when nothing has it.
    static func takePlace(_ a: URL, _ b: URL) throws(Trouble) {
        if renamex_np(a.path, b.path, UInt32(RENAME_EXCL)) == 0 { return }
        switch errno {
        case EEXIST: throw .taken
        case ENOTSUP, EINVAL:
            // Claim the name with an empty file, which only works when it is free; it is then replaced in one step
            let claim = Darwin.open(b.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            guard claim >= 0 else { throw errno == EEXIST ? .taken : .refused(reason()) }
            close(claim)
            guard Darwin.rename(a.path, b.path) == 0 else {
                let why = reason()
                unlink(b.path)
                throw .refused(why)
            }
        case let code: throw .refused(reason(code))
        }
    }

    /// Puts a finished file or folder in its place. What was there goes to the Trash first.
    static func settle(_ finished: URL, at place: URL, trash: (URL) throws -> Void) throws(Trouble) {
        let hadOld = exists(place)
        if hadOld { do { try trash(place) } catch { throw .refused("The old file could not be moved to the Trash: \(error.localizedDescription)") } }
        do { try takePlace(finished, place) } catch { throw hadOld ? .refused("\(error.text) The old file is in the Trash.") : error }
        sync(place.deletingLastPathComponent())
    }

    static func sync(_ folder: URL) {
        let f = Darwin.open(folder.path, O_RDONLY)
        if f >= 0 { fsync(f); close(f) }
    }

    static func reason(_ code: Int32 = errno) -> String {
        switch code {
        case ENOSPC, EDQUOT: "The disk is full."
        case EACCES, EPERM: "macOS does not allow it there."
        case EROFS: "This disk can only be read."
        default: String(cString: strerror(code)) + "."
        }
    }
}

/// Knows a file's contents again.
public struct Stamp: Codable, Equatable, Sendable {
    let hash: String
    public init(_ data: Data) { hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

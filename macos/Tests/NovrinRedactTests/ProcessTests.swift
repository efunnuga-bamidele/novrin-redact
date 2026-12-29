import CoreGraphics
import Darwin
import Foundation
@testable import RedactCore
import Testing

/// The app's own program as the second process, as it is in the finished app.
@Suite struct ProcessTests {
    private final class Here {}
    private static let program = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("NovrinRedact")
    private static func pdf(_ pages: Int = 1) -> Data {
        var d = Data(), box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let out = NSMutableData(), c = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, nil)!
        for n in 0..<pages { c.beginPDFPage(nil); c.fill(CGRect(x: 20 + n * 10, y: 20, width: 100, height: 50)); c.endPDFPage() }
        c.closePDF()
        d.append(out as Data)
        return d
    }
    private static func children() -> [pid_t] {
        var all = [pid_t](repeating: 0, count: 4_096)
        let n = proc_listchildpids(getpid(), &all, Int32(all.count * 4))
        return Array(all.prefix(Int(max(0, n))))
    }

    @Test func itGivesTheSameAsTheFileItself() throws {
        let d = Self.pdf(2), c = try PagesClient(d, program: Self.program), o = try Original(d)
        defer { c.close() }
        #expect(c.info == o.info)
        for p in 0..<2 { #expect(try c.draw(p, width: 150, height: 200) == o.draw(p, width: 150, height: 200)); #expect(try c.text(p) == o.text(p)) }
    }
    @Test func aDamagedFileIsNamed() {
        #expect(throws: Trouble.self) { try PagesClient(Data("%PDF-1.4 nothing".utf8), program: Self.program) }
        #expect(throws: Trouble.self) { try PagesClient(Data("hello".utf8), program: Self.program) }
        // A program that is not there, and one that says nothing
        #expect(throws: Trouble.self) { try PagesClient(Self.pdf(), program: URL(fileURLWithPath: "/nowhere")) }
        #expect(throws: Trouble.self) { try PagesClient(Self.pdf(), program: URL(fileURLWithPath: "/usr/bin/true")) }
        // One that talks nonsense
        #expect(throws: Trouble.self) { try PagesClient(Self.pdf(), program: URL(fileURLWithPath: "/usr/bin/yes")) }
    }
    /// Killed from outside in the middle: that page is given up, the next one starts a new process.
    @Test func itStartsAgainAfterItsEnd() throws {
        let before = Set(Self.children()), c = try PagesClient(Self.pdf(3), program: Self.program)
        defer { c.close() }
        _ = try c.draw(0, width: 30, height: 40)
        let mine = Self.children().filter { !before.contains($0) && c.process == $0 }
        #expect(mine.count == 1)
        if let p = mine.first { kill(p, SIGKILL) }
        #expect(throws: Trouble.self) { try c.draw(1, width: 30, height: 40) }
        #expect(try c.draw(2, width: 30, height: 40).width == 30)
        #expect(try c.draw(0, width: 30, height: 40).width == 30)
        // The page at which it ended is not tried again
        #expect(throws: Trouble.self) { try c.draw(1, width: 30, height: 40) }
    }
    @Test func closingEndsIt() throws {
        let c = try PagesClient(Self.pdf(), program: Self.program), p = try #require(c.process)
        #expect(kill(p, 0) == 0)
        c.close()
        #expect(kill(p, 0) != 0)
        #expect(throws: CancellationError.self) { try c.draw(0, width: 30, height: 40) }
    }
    /// Without the app it does not go on by itself.
    @Test func itEndsWhenNobodyAsksAnyMore() throws {
        let p = Process(), to = Foundation.Pipe()
        p.executableURL = Self.program
        p.arguments = [PagesProcess.argument]
        p.standardInput = to
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        try to.fileHandleForWriting.close()
        p.waitUntilExit()
        #expect(p.terminationStatus == 2)
    }
}

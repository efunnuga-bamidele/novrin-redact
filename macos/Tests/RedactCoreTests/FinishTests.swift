import CoreGraphics
import Foundation
@testable import RedactCore
import Testing

@Suite struct FinishTests {
    private let info = FileInfo(kind: .png, pages: [.init(width: 100, height: 100)])
    private func mark(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Mark { Mark(page: 0, places: [CGRect(x: x, y: y, width: w, height: h)], origin: .box) }

    @Test func halfCoveredDotsGoCompletely() throws {
        var r = try Raster(width: 100, height: 100) { $0.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 100, height: 100)) }
        let b = try Finisher.finish(&r, [mark(0.105, 0.205, 0.301, 0.101)], Style(), info, page: 0)
        #expect(b.map(\.area) == [Area(left: 8, top: 18, right: 43, bottom: 33)])
        for y in 0..<100 { for x in 0..<100 { let c = r[x, y]; #expect(b[0].area.contains(x, y) ? c == (0, 0, 0) : c.red > 200) } }
    }
    @Test func edgesOfThePage() throws {
        var r = try Raster(width: 100, height: 100)
        let b = try Finisher.finish(&r, [mark(-1, -1, 1.015, 1.015), mark(0.99, 0.99, 5, 5), mark(0.5, 0.5, 0, 0.1), mark(.nan, 0, 1, 1)], Style(), info, page: 0)
        #expect(b.map(\.area) == [Area(left: 0, top: 0, right: 4, bottom: 4), Area(left: 97, top: 97, right: 100, bottom: 100)])
        #expect(r[0, 0] == (0, 0, 0) && r[99, 99] == (0, 0, 0) && r[50, 50] == (255, 255, 255))
    }
    @Test func jpegSquaresGoAsAWhole() {
        for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
            let i = FileInfo(kind: .jpeg, pages: [.init(width: 101, height: 83, squares: .init(width: 8, height: 8, fromRight: right, fromBottom: bottom))])
            let a = Finisher.boxes([mark(0.3, 0.3, 0.1, 0.1)], i, page: 0, width: 101, height: 83)[0].area
            // Whole squares, and two dots more, because colour is smeared a little over the edge
            #expect((right ? 101 - a.left - 2 : a.left + 2) % 8 == 0 && (right ? 101 - a.right + 2 : a.right - 2) % 8 == 0)
            #expect((bottom ? 83 - a.top - 2 : a.top + 2) % 8 == 0 && (bottom ? 83 - a.bottom + 2 : a.bottom - 2) % 8 == 0)
            #expect(a.left <= 28 && a.right >= 43 && a.top <= 22 && a.bottom >= 35)
        }
    }
    @Test func faintTracesAroundABoxGo() throws {
        let i = FileInfo(kind: .pdf, pages: [.init(width: 100, height: 100)])
        var r = try Raster(width: 200, height: 200) { c in
            c.setFillColor(CGColor(gray: 0.93, alpha: 1)); c.fill(CGRect(x: 78, y: 78, width: 60, height: 4))
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 124, y: 100, width: 3, height: 10))
        }
        let a = try Finisher.finish(&r, [Mark(page: 0, places: [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.18)], origin: .box)], Style(), i, page: 0)[0].area
        for x in a.left..<a.right { for y in a.bottom..<a.bottom + 7 { #expect(r[x, y].red == 255) } }
        // Real writing right beside it stays
        #expect(r[125, 95].red == 0)
    }
    @Test func labelsStayInside() throws {
        for isWhite in [false, true] {
            var r = try Raster(width: 400, height: 200)
            let i = FileInfo(kind: .png, pages: [.init(width: 400, height: 200)])
            let b = try Finisher.finish(&r, [mark(0.2, 0.2, 0.5, 0.3), mark(0.01, 0.9, 0.02, 0.02)], Style(isWhite: isWhite, label: "removed"), i, page: 0)
            for y in 0..<200 { for x in 0..<400 where !b.contains(where: { $0.area.contains(x, y) }) { #expect(r[x, y] == (255, 255, 255)) } }
            let a = b[0].area, middle = (a.left..<a.right).filter { r[$0, (a.top + a.bottom) / 2] != (isWhite ? (255, 255, 255) : (0, 0, 0)) }
            #expect(middle.count > 10)
        }
    }
    @Test func everyPage() {
        var m = mark(0.1, 0.1, 0.1, 0.1)
        m.isOnEveryPage = true
        let i = FileInfo(kind: .pdf, pages: [.init(width: 100, height: 100), .init(width: 200, height: 50)])
        #expect(Finisher.boxes([m], i, page: 1, width: 400, height: 100).count == 1)
        m.isOnEveryPage = false
        #expect(Finisher.boxes([m], i, page: 1, width: 400, height: 100).isEmpty)
    }
    /// The colour around one mark must not depend on what is under the next one.
    @Test func whatIsUnderANeighbourDoesNotShow() throws {
        let i = FileInfo(kind: .pdf, pages: [.init(width: 100, height: 100, rim: 18)])
        func page(_ grey: Double) throws -> Raster {
            var r = try Raster(width: 100, height: 100) { c in
                c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
                c.setFillColor(CGColor(gray: grey, alpha: 1)); c.fill(CGRect(x: 50, y: 0, width: 50, height: 100))
            }
            _ = try Finisher.finish(&r, [mark(0.3, 0.4, 0.1, 0.1), mark(0.48, 0, 0.52, 1)], Style(), i, page: 0)
            return r
        }
        #expect(try page(0.9) == page(0.2))
    }
}

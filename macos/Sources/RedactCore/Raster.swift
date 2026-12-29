import CoreGraphics
import Foundation

/// A picture as plain dots: red, green, blue and an unused byte that is always 255. sRGB, the first row on top.
/// Nothing else travels with it.
public struct Raster: Sendable, Equatable {
    public let width, height: Int
    public internal(set) var dots: Data

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init?(width: Int, height: Int, dots: Data) {
        guard width > 0, height > 0, dots.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.dots = dots.startIndex == 0 ? dots : Data(dots)
    }

    /// White, and then drawn on; y goes up in `draw`.
    public init(width: Int, height: Int, draw: (CGContext) -> Void = { _ in }) throws(Trouble) {
        self.width = max(1, width)
        self.height = max(1, height)
        dots = Data(repeating: 255, count: self.width * self.height * 4)
        try change(draw)
    }

    mutating func change(_ draw: (CGContext) -> Void) throws(Trouble) {
        let w = width, h = height
        let ok = dots.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Self.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .high
            draw(c)
            c.flush()
            // What drawing leaves in the unused byte is not defined
            var i = 3
            while i < b.count { b[i] = 255; i += 4 }
            return true
        }
        guard ok else { throw .refused("There is not enough memory for this page.") }
    }

    public var cgImage: CGImage {
        CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: dots as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    public subscript(x: Int, y: Int) -> (red: Int, green: Int, blue: Int) {
        let i = (y * width + x) * 4
        return (Int(dots[i]), Int(dots[i + 1]), Int(dots[i + 2]))
    }

    /// Brightness alone.
    func grey() -> [UInt8] {
        dots.withUnsafeBytes { p in
            [UInt8](unsafeUninitializedCapacity: width * height) { o, n in
                for i in 0..<width * height { o[i] = UInt8((Int(p[i * 4]) * 77 + Int(p[i * 4 + 1]) * 150 + Int(p[i * 4 + 2]) * 29) >> 8) }
                n = width * height
            }
        }
    }
}

/// A rectangle of whole dots; `right` and `bottom` are the first dots outside.
public struct Area: Equatable, Sendable {
    public var left, top, right, bottom: Int
    public init(left: Int, top: Int, right: Int, bottom: Int) { self.left = left; self.top = top; self.right = right; self.bottom = bottom }
    public var width: Int { right - left }
    public var height: Int { bottom - top }
    var isEmpty: Bool { right <= left || bottom <= top }
    func grown(_ n: Int, in r: Raster) -> Area { Area(left: max(0, left - n), top: max(0, top - n), right: min(r.width, right + n), bottom: min(r.height, bottom + n)) }
    func contains(_ x: Int, _ y: Int) -> Bool { x >= left && x < right && y >= top && y < bottom }
    var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
}

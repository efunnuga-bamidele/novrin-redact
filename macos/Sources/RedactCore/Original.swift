import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// A word, or a part of one, and where it stands on the page: 0 to 1, y going down.
public struct Piece: Codable, Equatable, Sendable {
    public var text: String
    public var place: CGRect
    public var line: Int
    /// Nothing is between this and the piece before it.
    public var isGlued: Bool
    public init(_ text: String, _ place: CGRect, line: Int, isGlued: Bool = false) { self.text = text; self.place = place; self.line = line; self.isGlued = isGlued }
}

public struct FileInfo: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case pdf, jpeg, png, heic, tiff }
    public struct Page: Codable, Equatable, Sendable {
        /// As it is shown: points in a PDF, dots in a picture.
        public var width, height: Double
        /// JPEG and HEIC are made of small squares. They are counted from the left and the top, or from the other side in a turned photo.
        public var squares: Squares?
        public init(width: Double, height: Double, squares: Squares? = nil) { self.width = width; self.height = height; self.squares = squares }
    }
    public struct Squares: Codable, Equatable, Sendable { public var side: Int, fromRight, fromBottom: Bool }
    public var kind: Kind
    public var pages: [Page]
    /// What the file holds besides what one sees, in words for the user.
    public var hidden: [String]
    public init(kind: Kind, pages: [Page], hidden: [String] = []) { self.kind = kind; self.pages = pages; self.hidden = hidden }

    /// How many dots a page gets. Large pages get fewer for each inch.
    public func dots(_ page: Int, dpi: Double) -> (width: Int, height: Int) {
        let p = pages[page]
        guard kind == .pdf else { return (Int(p.width), Int(p.height)) }
        let k = min(dpi / 72, Double(Limits.side) / max(p.width, p.height), (Double(Limits.pageDots) / (p.width * p.height)).squareRoot())
        return (max(1, Int((p.width * k).rounded())), max(1, Int((p.height * k).rounded())))
    }
    /// The same page, at most `side` dots long.
    public func dots(_ page: Int, side: Int) -> (width: Int, height: Int) {
        let p = pages[page], long = max(p.width, p.height), k = Double(side) / long
        if kind != .pdf, k >= 1 { return (Int(p.width), Int(p.height)) }
        return (max(1, Int((p.width * k).rounded())), max(1, Int((p.height * k).rounded())))
    }
}

/// Something that gives the pages of a file: `Original` itself, or the second process that has one.
public protocol PageSource: Sendable {
    var info: FileInfo { get }
    func draw(_ page: Int, width: Int, height: Int) throws -> Raster
    /// The text that is in a PDF.
    func text(_ page: Int) throws -> [Piece]
}

/// The file somebody gave us. Reads and draws; never writes.
public final class Original: PageSource, @unchecked Sendable {
    public let info: FileInfo
    private let pdf: PDFDocument?
    private let image: CGImageSource?
    private let lock = NSLock()

    /// Reads the file once. Never more than the limit, and nothing but a plain file.
    public static func read(_ url: URL) throws(Trouble) -> Data { try Disk.read(url.resolvingSymlinksInPath(), most: Limits.fileBytes, what: "larger than 300 MB") }

    /// Looks at the contents, not at the name.
    public init(_ data: Data) throws(Trouble) {
        guard !data.isEmpty else { throw .damaged("It is empty.") }
        guard data.count <= Limits.fileBytes else { throw .refused("It is larger than 300 MB.") }
        if data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil {
            guard let d = PDFDocument(data: data), let cg = d.documentRef else { throw .damaged("This PDF cannot be read.") }
            guard !d.isLocked || d.unlock(withPassword: "") else { throw .refused("This PDF has a password. Open it in another app, save it without one, and try again.") }
            guard d.pageCount > 0 else { throw .damaged("This PDF has no pages.") }
            guard d.pageCount <= Limits.pages else { throw .refused("This PDF has more than \(Limits.pages) pages.") }
            var pages: [FileInfo.Page] = []
            for n in 0..<d.pageCount {
                guard let p = d.page(at: n), let (_, size) = Self.box(p) else { throw .damaged("Page \(n + 1) of this PDF cannot be read.") }
                pages.append(.init(width: size.width, height: size.height))
            }
            pdf = d
            image = nil
            info = FileInfo(kind: .pdf, pages: pages, hidden: Hidden.pdf(d, cg, data))
            return
        }
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(s) > 0 else { throw .refused("It is not a PDF or a picture that this app can read.") }
        let kind: FileInfo.Kind, ending: String
        switch CGImageSourceGetType(s).flatMap({ UTType($0 as String) }) {
        case .jpeg?: (kind, ending) = (.jpeg, "jpg")
        case .png?: (kind, ending) = (.png, "png")
        case .tiff?: (kind, ending) = (.tiff, "tif")
        case .heic?, .heif?, UTType("public.heics")?, UTType("public.heifs")?: (kind, ending) = (.heic, "heic")
        default: throw .refused("It is not a PDF, JPEG, PNG, HEIC or TIFF file.")
        }
        guard Whole.isWhole(data, ending) else { throw .damaged("A part of the picture is missing. It was probably not copied completely.") }
        // Only a TIFF holds pages
        let count = kind == .tiff ? CGImageSourceGetCount(s) : 1
        guard count <= Limits.pages else { throw .refused("It has more than \(Limits.pages) pictures.") }
        var pages: [FileInfo.Page] = []
        for n in 0..<count {
            guard let p = CGImageSourceCopyPropertiesAtIndex(s, kind == .tiff ? n : CGImageSourceGetPrimaryImageIndex(s), nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw .damaged("The picture in it cannot be read.") }
            guard w <= 100_000, h <= 100_000, w * h <= Limits.pictureDots else { throw .refused("The picture is too large: \(w) × \(h) dots. The most is \(Limits.pictureDots / 1_000_000) million.") }
            let turn = p[kCGImagePropertyOrientation] as? Int ?? 1
            let squares = kind == .jpeg || kind == .heic ? FileInfo.Squares(side: max(w, h) >= 1_600 ? 16 : 8, fromRight: [2, 3, 6, 7].contains(turn), fromBottom: [3, 4, 7, 8].contains(turn)) : nil
            pages.append(.init(width: Double(turn >= 5 ? h : w), height: Double(turn >= 5 ? w : h), squares: squares))
        }
        pdf = nil
        image = s
        info = FileInfo(kind: kind, pages: pages, hidden: Hidden.picture(s, kind))
    }

    /// The visible frame, and its size as it is shown.
    private static func box(_ page: PDFPage) -> (PDFDisplayBox, CGSize)? {
        let kind = page.bounds(for: .cropBox).isEmpty ? PDFDisplayBox.mediaBox : .cropBox, b = page.bounds(for: kind)
        guard b.width.isFinite, b.height.isFinite, b.width >= 1, b.height >= 1, b.width < 1e6, b.height < 1e6 else { return nil }
        return (kind, page.rotation % 180 != 0 ? CGSize(width: b.height, height: b.width) : b.size)
    }

    public func draw(_ page: Int, width: Int, height: Int) throws -> Raster {
        lock.lock()
        defer { lock.unlock() }
        guard info.pages.indices.contains(page), width > 0, height > 0, width * height <= Limits.pictureDots else { throw Trouble.refused("There is no such page.") }
        if let pdf {
            guard let p = pdf.page(at: page), let (kind, size) = Self.box(p) else { throw Trouble.damaged("This page cannot be read.") }
            // PDFKit draws filled-in fields and stamps, which Core Graphics leaves out. Notes are not part of what one sees on paper.
            for a in p.annotations where ["Popup", "Text", "FileAttachment", "Sound", "Movie"].contains(a.type ?? "") { a.shouldDisplay = false }
            return try Raster(width: width, height: height) { c in
                c.scaleBy(x: Double(width) / size.width, y: Double(height) / size.height)
                c.clip(to: CGRect(origin: .zero, size: size))
                p.draw(with: kind, to: c)
            }
        }
        guard let image else { throw Trouble.missing }
        let n = info.kind == .tiff ? page : CGImageSourceGetPrimaryImageIndex(image)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceShouldAllowFloat: false,
                                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        guard let i = CGImageSourceCreateThumbnailAtIndex(image, n, options as CFDictionary) else { throw Trouble.damaged("The picture cannot be unpacked.") }
        return try Raster(width: width, height: height) { $0.draw(i, in: CGRect(x: 0, y: 0, width: width, height: height)) }
    }

    /// Chinese, Japanese, Korean and Thai are written without gaps between the words, or with few.
    private static func isIdeograph(_ c: unichar) -> Bool { (0x2E80...0x9FFF).contains(c) || (0xAC00...0xD7AF).contains(c) || (0xF900...0xFAFF).contains(c) || (0x0E00...0x0EFF).contains(c) }
    static func isIdeograph(_ c: Character) -> Bool { c.utf16.first.map(isIdeograph) ?? false }

    public func text(_ page: Int) throws -> [Piece] {
        guard let pdf else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let p = pdf.page(at: page), let (kind, size) = Self.box(p) else { throw Trouble.damaged("This page cannot be read.") }
        let s = (p.string ?? "") as NSString, t = p.transform(for: kind)
        guard s.length <= Limits.letters else { throw Trouble.refused("There is too much text on this page.") }
        var out: [Piece] = [], line = 0, i = 0
        func isSpace(_ c: unichar) -> Bool { UnicodeScalar(c).map { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) } ?? false }
        func isIdeograph(_ c: unichar) -> Bool { Self.isIdeograph(c) }
        while i < s.length {
            let c = s.character(at: i)
            if isSpace(c) { if c == 10 || c == 13 { line += 1 }; i += 1; continue }
            var j = i + 1
            // Writing without gaps between the words: every sign for itself
            if !isIdeograph(c) { while j < s.length, !isSpace(s.character(at: j)), !isIdeograph(s.character(at: j)) { j += 1 } }
            guard out.count < Limits.words else { throw Trouble.refused("There are too many words on this page.") }
            // `characterBounds` counts wrongly over several lines, and in turned text gives places that are not turned; a selection is right
            if let q = p.selection(for: NSRange(location: i, length: j - i)) {
                // A word broken over two lines by PDFKit itself has two places
                for (n, part) in (q.selectionsByLine().count > 1 ? q.selectionsByLine() : [q]).enumerated() {
                    let r = part.bounds(for: p).applying(t).standardized
                    guard r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite else { continue }
                    let f = CGRect(x: r.minX / size.width, y: 1 - r.maxY / size.height, width: r.width / size.width, height: r.height / size.height)
                    let whole = s.substring(with: NSRange(location: i, length: j - i))
                    out.append(Piece(n == 0 && q.selectionsByLine().count <= 1 ? whole : part.string ?? whole, f, line: line, isGlued: n > 0 || (i > 0 && !isSpace(s.character(at: i - 1)))))
                }
            }
            i = j
        }
        // PDFKit makes gaps out of a wide space between two letters; what stands close together is one word
        for n in out.indices.dropFirst() where !out[n].isGlued && out[n].line == out[n - 1].line {
            let a = out[n - 1].place, b = out[n].place, high = min(a.height, b.height) * size.height
            if abs(a.midY - b.midY) * size.height < high * 0.3, (b.minX - a.maxX) * size.width < high * 0.1, b.minX > a.minX { out[n].isGlued = true }
        }
        return out
    }
}

/// What a file holds besides what one sees. Only told, never needed: none of it gets into the new file.
enum Hidden {
    static func pdf(_ d: PDFDocument, _ cg: CGPDFDocument, _ data: Data) -> [String] {
        var out: [String] = []
        let facts = d.documentAttributes ?? [:]
        var names: [String] = []
        for (key, name) in [(PDFDocumentAttribute.titleAttribute, "title"), (.authorAttribute, "author"), (.subjectAttribute, "subject"), (.keywordsAttribute, "keywords")] {
            if let s = facts[key] as? String, !s.isEmpty { names.append(name) } else if key == .keywordsAttribute, let a = facts[key] as? [String], !a.isEmpty { names.append(name) }
        }
        if !names.isEmpty { out.append(names.joined(separator: ", ")) }
        if facts[PDFDocumentAttribute.creationDateAttribute] != nil || facts[PDFDocumentAttribute.creatorAttribute] != nil { out.append("when and with which app it was made") }
        var notes = 0, fields = 0, links = 0
        for n in 0..<d.pageCount { for a in d.page(at: n)?.annotations ?? [] { switch a.type { case "Popup": break; case "Widget": fields += 1; case "Link": links += 1; default: notes += 1 } } }
        if notes > 0 { out.append(notes == 1 ? "a note or drawing" : "\(notes) notes and drawings") }
        if fields > 0 { out.append("form data") }
        if links > 0 { out.append("links") }
        if d.outlineRoot.map({ $0.numberOfChildren > 0 }) == true { out.append("bookmarks") }
        if let c = cg.catalog {
            var x: CGPDFDictionaryRef?, y: CGPDFObjectRef?
            if CGPDFDictionaryGetDictionary(c, "Names", &x), let x {
                if CGPDFDictionaryGetObject(x, "EmbeddedFiles", &y) { out.append("attached files") }
                if CGPDFDictionaryGetObject(x, "JavaScript", &y) { out.append("scripts") }
            }
            if CGPDFDictionaryGetObject(c, "OCProperties", &y) { out.append("layers") }
        }
        // Each saving can add to the end and leave the old state in the file
        var ends = 0, from = data.startIndex
        while ends < 50, let r = data.range(of: Data("%%EOF".utf8), in: from..<data.endIndex) { ends += 1; from = r.upperBound }
        if ends > 2 { out.append("perhaps earlier versions of itself") }
        return out
    }
    static func picture(_ s: CGImageSource, _ kind: FileInfo.Kind) -> [String] {
        let n = CGImageSourceGetPrimaryImageIndex(s), p = CGImageSourceCopyPropertiesAtIndex(s, n, nil) as? [CFString: Any] ?? [:]
        var out: [String] = []
        if p[kCGImagePropertyGPSDictionary] != nil { out.append("the place") }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:], exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        if tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil { out.append("the camera") }
        if exif[kCGImagePropertyExifDateTimeOriginal] != nil || tiff[kCGImagePropertyTIFFDateTime] != nil { out.append("the time") }
        if p[kCGImagePropertyIPTCDictionary] != nil { out.append("a description") }
        if [kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity, kCGImageAuxiliaryDataTypePortraitEffectsMatte].contains(where: { CGImageSourceCopyAuxiliaryDataInfoAtIndex(s, n, $0) != nil }) { out.append("depth and portrait data") }
        if kind != .tiff, CGImageSourceGetCount(s) > 1 { out.append("more pictures") }
        return out
    }
}

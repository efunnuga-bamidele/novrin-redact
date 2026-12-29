import CoreGraphics
import Foundation

/// Something that must go: one or more rectangles, 0 to 1 on the page, y going down.
public struct Mark: Codable, Equatable, Sendable, Identifiable {
    public enum Origin: Codable, Equatable, Sendable { case box, words, search, suggestion(Suggestion.Kind) }
    public var id: UUID
    public var page: Int
    public var isOnEveryPage: Bool
    public var places: [CGRect]
    public var origin: Origin
    public init(id: UUID = UUID(), page: Int, isOnEveryPage: Bool = false, places: [CGRect], origin: Origin) {
        self.id = id; self.page = page; self.isOnEveryPage = isOnEveryPage; self.origin = origin
        self.places = places.map(Self.fixed).filter { $0.width > 0 && $0.height > 0 }
    }
    static func fixed(_ r: CGRect) -> CGRect {
        guard [r.origin.x, r.origin.y, r.size.width, r.size.height].allSatisfy(\.isFinite) else { return .zero }
        let i = r.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return i.isNull ? .zero : i
    }
    public func isOn(_ p: Int) -> Bool { isOnEveryPage || p == page }
}

public struct Style: Codable, Equatable, Sendable {
    public var isWhite = false
    /// Written on boxes that are large enough.
    public var label = ""
    public init(isWhite: Bool = false, label: String = "") { self.isWhite = isWhite; self.label = String(label.prefix(Limits.label)) }
}

public struct Options: Codable, Equatable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable { case pdf = "PDF", jpeg = "JPEG", png = "PNG"; public var ending: String { self == .jpeg ? "jpg" : rawValue.lowercased() } }
    public enum Quality: String, Codable, CaseIterable, Sendable { case small, good, best; public var dpi: Double { self == .small ? 150 : self == .good ? 200 : 300 } }
    public var format: Format, quality: Quality, isSearchable: Bool
    public init(format: Format = .pdf, quality: Quality = .good, isSearchable: Bool = true) { self.format = format; self.quality = quality; self.isSearchable = isSearchable }
    /// What a file can become. Several pages only fit into a PDF.
    public static func formats(_ i: FileInfo) -> [Format] { i.pages.count > 1 || i.kind == .pdf ? [.pdf] : i.kind == .jpeg || i.kind == .heic ? [.jpeg, .png, .pdf] : [.png, .jpeg, .pdf] }
}

/// The marks on one file, with every step back and forth.
public struct Editor: Sendable {
    public struct State: Equatable, Sendable, Codable {
        public var marks: [Mark] = [], style = Style()
        /// Suggestions the user does not want.
        public var declined: Set<String> = []
        public init() {}
    }
    public struct Step: Sendable { public let title: String; let state: State; let key: String? }

    public private(set) var state: State
    public private(set) var undos: [Step] = [], redos: [Step] = []
    /// Goes up with every change.
    public private(set) var revision = 0
    public init(_ s: State = State()) { state = s }

    /// `key`: changes with the same key that follow each other are one step, such as typing.
    public mutating func change(_ title: String, key: String? = nil, _ body: (inout State) -> Void) {
        var new = state
        body(&new)
        if new.marks.count > Limits.marks { new.marks.removeLast(new.marks.count - Limits.marks) }
        guard new != state else { return }
        if key == nil || undos.last?.key != key || !redos.isEmpty { undos.append(Step(title: title, state: state, key: key)) }
        if undos.count > 500 { undos.removeFirst() }
        redos = []
        state = new
        revision += 1
    }
    /// The next change is a step of its own.
    public mutating func pause() { if let u = undos.last, u.key != nil { undos[undos.count - 1] = Step(title: u.title, state: u.state, key: nil) } }
    public mutating func undo() { guard let u = undos.popLast() else { return }; redos.append(Step(title: u.title, state: state, key: nil)); state = u.state; revision += 1 }
    public mutating func redo() { guard let r = redos.popLast() else { return }; undos.append(Step(title: r.title, state: state, key: nil)); state = r.state; revision += 1 }

    /// Whether these places are under marks already.
    public func covers(_ page: Int, _ places: [CGRect]) -> Bool { Self.covers(marks(on: page).flatMap(\.places), places) }
    public static func covers(_ all: [CGRect], _ places: [CGRect]) -> Bool {
        places.allSatisfy { p in let q = Mark.fixed(p); return all.contains { $0.insetBy(dx: -0.0002, dy: -0.0002).contains(q) } }
    }
    public func marks(on page: Int) -> [Mark] { state.marks.filter { $0.isOn(page) } }
}

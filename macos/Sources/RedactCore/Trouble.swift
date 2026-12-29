import Foundation

public enum Trouble: Error, Equatable, Sendable, Codable {
    /// The file is not what it should be.
    case damaged(String)
    case missing
    /// Something else got the name first.
    case taken
    case refused(String)

    public var text: String {
        switch self {
        case .damaged(let why): "It is damaged. \(why)"
        case .missing: "It is not there."
        case .taken: "Something else got this name in the meantime."
        case .refused(let why): why
        }
    }
    public static func text(_ e: any Error) -> String { (e as? Trouble)?.text ?? e.localizedDescription }
}

public enum Limits {
    public static let fileBytes = 300 << 20
    public static let pages = 1_000
    public static let pictureDots = 120_000_000
    public static let pageDots = 70_000_000
    public static let side = 10_000
    /// Text recognition does not get better with more.
    public static let readSide = 5_000
    public static let marks = 5_000
    public static let words = 20_000
    public static let letters = 200_000
    public static let label = 40
    public static let seconds = 60.0
    public static let memory = 6 << 30
}

/// Does something slow on a thread of its own: Swift's own threads are few and must not be blocked.
public func apart<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, any Error>) in
        let t = Thread { c.resume(with: autoreleasepool { Result { try body() } }) }
        t.stackSize = 8 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }
}

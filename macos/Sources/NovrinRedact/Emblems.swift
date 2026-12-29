import NovrinUI

extension Palette { static let redact = Palette(main: 0xB23A52, deep: 0x5E1E3C, dark: 0x1E0A1C, bright: 0xFFB3BE) }

extension Emblem {
    /// A sheet with lines of writing, of which two are covered by bars.
    static let redact = Emblem(light: 0xFFC2CB, middle: 0xB23A52, dark: 0x4A1230, body: folded, marks: [
        .init("M74 86h64", stroke: 9, opacity: 0.6),
        .init("M74 108h84a5 5 0 0 1 5 5v14a5 5 0 0 1-5 5H74a5 5 0 0 1-5-5v-14a5 5 0 0 1 5-5Z"),
        .init("M74 152h30", stroke: 9, opacity: 0.6),
        .init("M122 143h36a5 5 0 0 1 5 5v9a5 5 0 0 1-5 5h-36a5 5 0 0 1-5-5v-9a5 5 0 0 1 5-5Z"),
        .init("M74 180h70", stroke: 9, opacity: 0.6),
    ])
}

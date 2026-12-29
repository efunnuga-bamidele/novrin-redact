import AppKit
import NovrinUI
import RedactCore

/// Everything the app can do, once: for the menu bar, the buttons and the tests.
@MainActor enum Command: Int, CaseIterable {
    case newWindow, open, save
    case find, markFound, markSuggested, boxTool, wordsTool, wholePage, everywhere, delete, deleteAll, black, white, readAgain
    case markMode, resultMode, zoomIn, zoomOut, fit, next, previous

    var title: String {
        switch self {
        case .newWindow: "New Window"
        case .open: "Open…"
        case .save: "Save a Clean Copy…"
        case .find: "Find Words"
        case .markFound: "Mark All Found"
        case .markSuggested: "Mark All Suggestions"
        case .boxTool: "Draw Boxes"
        case .wordsTool: "Pick Words"
        case .wholePage: "Mark the Whole Page"
        case .everywhere: "The Same Place on Every Page"
        case .delete: "Delete Mark"
        case .deleteAll: "Delete All Marks"
        case .black: "Black Boxes"
        case .white: "White Boxes"
        case .readAgain: "Read the Pages Again"
        case .markMode: "Mark"
        case .resultMode: "Result"
        case .zoomIn: "Larger"
        case .zoomOut: "Smaller"
        case .fit: "Show Whole Page"
        case .next: "Next Page"
        case .previous: "Previous Page"
        }
    }
    var shortcut: (String, NSEvent.ModifierFlags)? {
        switch self {
        case .newWindow: ("n", .command)
        case .open: ("o", .command)
        case .save: ("s", .command)
        case .find: ("f", .command)
        case .markFound: ("\r", .command)
        case .boxTool: ("b", .command)
        case .wordsTool: ("t", .command)
        case .everywhere: ("e", .command)
        case .markMode: ("1", .command)
        case .resultMode: ("2", .command)
        case .zoomIn: ("+", .command)
        case .zoomOut: ("-", .command)
        case .fit: ("0", .command)
        case .next: ("]", .command)
        case .previous: ("[", .command)
        default: nil
        }
    }

    func isPossible(_ m: RedactModel?) -> Bool {
        switch self {
        case .newWindow, .open: return true
        default: break
        }
        guard let m, m.opened != nil, m.sheet == nil, m.window?.attachedSheet == nil else { return false }
        return switch self {
        case .save: m.canSave
        case .markFound: !m.openHits.isEmpty
        case .markSuggested: !m.openSuggestions.isEmpty
        case .everywhere: m.picked != nil && m.count > 1
        case .delete: m.picked != nil
        case .deleteAll: !m.marks.isEmpty
        case .next: m.page < m.count - 1
        case .previous: m.page > 0
        case .readAgain: !m.isReading && m.left + m.unreadable.count > 0
        case .wholePage: m.mode == .mark
        default: true
        }
    }

    func run(_ m: RedactModel) {
        guard isPossible(m) else { return }
        switch self {
        case .newWindow: delegate.newWindow()
        case .open: delegate.askToOpen()
        case .save: m.sheet = .save
        case .find: m.mode = .mark; m.side = .find; m.wantsFind += 1
        case .markFound: m.markHits(m.openHits)
        case .markSuggested: m.accept(m.openSuggestions)
        case .boxTool: m.mode = .mark; m.tool = .box
        case .wordsTool: m.mode = .mark; m.tool = .words
        case .wholePage: m.markBox(CGRect(x: 0, y: 0, width: 1, height: 1))
        case .everywhere: if let p = m.picked, let k = m.marks.first(where: { $0.id == p }) { m.setEverywhere(p, !k.isOnEveryPage) }
        case .delete: if let p = m.picked { m.delete(p) }
        case .deleteAll: m.edit("Delete All Marks") { $0.marks = [] }
        case .black: m.edit("Black Boxes") { $0.style.isWhite = false }
        case .white: m.edit("White Boxes") { $0.style.isWhite = true }
        case .readAgain: m.readAgain()
        case .markMode: m.mode = .mark
        case .resultMode: m.mode = .result
        case .zoomIn: m.sheetView.zoom(by: 1.25)
        case .zoomOut: m.sheetView.zoom(by: 0.8)
        case .fit: m.sheetView.fit()
        case .next: m.go(m.page + 1)
        case .previous: m.go(m.page - 1)
        }
    }
    func isOn(_ m: RedactModel) -> Bool? {
        switch self {
        case .boxTool: m.tool == .box
        case .wordsTool: m.tool == .words
        case .black: !m.editor.state.style.isWhite
        case .white: m.editor.state.style.isWhite
        case .everywhere: m.marks.first { $0.id == m.picked }?.isOnEveryPage ?? false
        case .markMode: m.mode == .mark
        case .resultMode: m.mode == .result
        default: nil
        }
    }

    func item() -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(AppDelegate.command(_:)), keyEquivalent: shortcut?.0 ?? "")
        i.keyEquivalentModifierMask = shortcut?.1 ?? []
        i.target = delegate
        i.tag = rawValue
        return i
    }
    static func menus() -> [NSMenuItem] {
        func menu(_ title: String, _ all: [Command?]) -> NSMenuItem {
            let m = NSMenu(title: title), holder = NSMenuItem()
            all.forEach { m.addItem($0?.item() ?? .separator()) }
            holder.submenu = m
            return holder
        }
        return [menu("File", [.newWindow, .open, nil, .save]),
                menu("Mark", [.boxTool, .wordsTool, nil, .find, .markFound, .markSuggested, .wholePage, nil, .everywhere, .delete, .deleteAll, nil, .black, .white, nil, .readAgain]),
                menu("View", [.markMode, .resultMode, nil, .zoomIn, .zoomOut, .fit, nil, .next, .previous])]
    }
}

import NovrinUI
import RedactCore
import SwiftUI

struct RootView: View {
    @Bindable var model: RedactModel

    var body: some View {
        ZStack(alignment: .top) {
            Backdrop(.redact)
            VStack(spacing: 10) {
                ForEach(model.notices) { n in NoticeView(notice: n) { model.notices.removeAll { $0.id == n.id } } }
                if model.opened == nil { StartView(model: model) } else { working }
            }
            .padding(EdgeInsets(top: 44, leading: 14, bottom: 12, trailing: 14))
            if model.isTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.redact.bright, style: StrokeStyle(lineWidth: 3, dash: [10, 7])).padding(8).allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(Palette.redact.bright)
        .environment(\.palette, .redact)
        .environment(\.colorScheme, .dark)
        .sheet(item: $model.sheet) { s in
            Group {
                switch s {
                case .save: SaveView(model: model)
                case .saving: SavingView(model: model)
                case .done(let r): DoneView(model: model, report: r)
                }
            }
            .background(Backdrop(.redact)).foregroundStyle(.white).environment(\.colorScheme, .dark).tint(Palette.redact.bright)
        }
    }
    private var working: some View {
        HStack(spacing: 12) {
            if model.count > 1 { PageList(model: model).frame(width: 150) }
            VStack(spacing: 10) {
                Toolbar(model: model)
                Stage(model: model)
                ReadingRow(model: model)
            }
            SidePanel(model: model).frame(width: 292)
        }
    }
}

/// What the user should know. Stays until it is dismissed or solved.
private struct NoticeView: View {
    let notice: Notice
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title).font(.system(size: 13, weight: .semibold))
                Text(notice.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(notice.actions) { a in Button(a.title, action: a.run).buttonStyle(.chip) }
            if notice.actions.isEmpty { Button("OK", action: dismiss).buttonStyle(.chip) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Palette.redact.dark.opacity(0.75), in: .rect(cornerRadius: 12))
    }
}

// MARK: Start page

private struct StartView: View {
    let model: RedactModel
    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            HStack(spacing: 22) {
                EmblemView(.redact, moving: true).frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Redact").font(.system(size: 40, weight: .light)).accessibilityAddTraits(.isHeader)
                    Text("Remove private things from PDFs and pictures for good.").font(.system(size: 16, weight: .light)).foregroundStyle(Tone.secondary)
                }
            }
            Button { delegate.askToOpen() } label: {
                VStack(spacing: 10) {
                    if model.isOpening { ProgressView().controlSize(.regular) } else { Image(systemName: "doc.badge.ellipsis").font(.system(size: 34, weight: .light)).foregroundStyle(Palette.redact.bright).accessibilityHidden(true) }
                    Text(model.isOpening ? "Opening…" : "Drop a PDF or a picture here").font(.system(size: 20, weight: .light))
                    Text("or click to choose one. The original is only read, never changed.").font(.system(size: 13)).foregroundStyle(Tone.secondary)
                }
                .frame(width: 620, height: 190)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(model.isOpening).accessibilityLabel("Choose a file")
            HStack(alignment: .top, spacing: 34) {
                step("1", "Mark", "Draw boxes, pick words, or search. Suggestions help.")
                step("2", "Look", "See every page as it will be.")
                step("3", "Save", "You get a new file. It is opened again and checked.")
            }
            Text("Everything stays on this Mac. The app does not remember which files you opened.").font(.system(size: 13)).foregroundStyle(Tone.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func step(_ n: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.system(size: 13, weight: .bold)).frame(width: 24, height: 24).background(.white.opacity(0.18), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 200, alignment: .leading).accessibilityElement(children: .combine)
    }
}

// MARK: The pages

private struct PageList: View {
    let model: RedactModel
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 6) { ForEach(0..<model.count, id: \.self) { PageRow(model: model, number: $0).id($0) } }.padding(8).frame(width: 150)
            }
            .scrollIndicators(.never)
            .onChange(of: model.page) { _, n in withAnimation { reader.scrollTo(n) } }
        }
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
        .accessibilityElement(children: .contain).accessibilityLabel("Pages")
    }
}
private struct PageRow: View {
    let model: RedactModel
    let number: Int
    var body: some View {
        let on = model.page == number, marks = model.editor.marks(on: number).count
        Button { model.go(number) } label: {
            VStack(spacing: 5) {
                ZStack {
                    if let i = model.small[number] { Image(decorative: i, scale: 1).resizable().scaledToFit().shadow(color: .black.opacity(0.35), radius: 4, y: 2) } else { RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.1)).frame(width: 80) }
                }
                .frame(height: 112)
                .overlay(alignment: .topTrailing) {
                    if marks > 0 { Text("\(marks)").font(.system(size: 11, weight: .bold)).monospacedDigit().padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20).background(Palette.redact.main, in: .capsule).overlay(Capsule().strokeBorder(.white.opacity(0.7))).offset(x: 6, y: -4) }
                }
                Text("\(number + 1)").font(.system(size: 12, weight: on ? .semibold : .regular)).monospacedDigit()
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(.white.opacity(on ? 0.22 : 0), in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(on ? 0.55 : 0), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { model.wantSmall(number) }
        .accessibilityLabel("Page \(number + 1), \(marks) mark\(marks == 1 ? "" : "s")").accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Above and below the page

private struct Toolbar: View {
    let model: RedactModel
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(state).font(.system(size: 11)).foregroundStyle(Tone.secondary).lineLimit(1)
            }
            .frame(minWidth: 80, maxWidth: 230, alignment: .leading)
            Spacer(minLength: 0)
            group {
                choice(.markMode, "Mark", on: model.mode == .mark, help: "The page with your marks (⌘1)")
                choice(.resultMode, "Result", on: model.mode == .result, help: "The page as it will be (⌘2)")
            }
            group {
                symbol(.boxTool, "rectangle.dashed", on: model.mode == .mark && model.tool == .box, help: "Draw boxes (⌘B)")
                symbol(.wordsTool, "text.cursor", on: model.mode == .mark && model.tool == .words, help: "Pick words (⌘T)")
            }
            group {
                Button { delegate.undoMark(nil) } label: { picture("arrow.uturn.backward") }.disabled(model.editor.undos.isEmpty).help("Undo (⌘Z)").accessibilityLabel("Undo")
                Button { delegate.redoMark(nil) } label: { picture("arrow.uturn.forward") }.disabled(model.editor.redos.isEmpty).help("Redo (⇧⌘Z)").accessibilityLabel("Redo")
            }
            group {
                symbol(.zoomOut, "minus.magnifyingglass", on: false, help: "Smaller (⌘−)")
                symbol(.zoomIn, "plus.magnifyingglass", on: false, help: "Larger (⌘+)")
            }
            Button { Command.save.run(model) } label: { Label("Save…", systemImage: "checkmark.shield").fixedSize() }.buttonStyle(.chip).disabled(!model.canSave).help("A new file without the marked parts (⌘S)")
        }
        .frame(height: 34)
    }
    private var state: String {
        let n = model.marks.count
        if n == 0 { return "Nothing marked yet" }
        return "\(n) mark\(n == 1 ? "" : "s"), " + (model.isUnsaved ? "not saved" : "saved")
    }
    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 0, content: content).buttonStyle(.plain).background(.white.opacity(0.14), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.edge))
    }
    private func choice(_ c: Command, _ t: String, on: Bool, help: String) -> some View {
        Button { c.run(model) } label: { Text(t).font(.system(size: 12, weight: .medium)).frame(width: 58, height: 30).background(.white.opacity(on ? 0.28 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
            .help(help).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func symbol(_ c: Command, _ s: String, on: Bool, help: String) -> some View {
        Button { c.run(model) } label: { picture(s).background(.white.opacity(on ? 0.28 : 0), in: .rect(cornerRadius: 8)) }.help(help).accessibilityLabel(c.title).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func picture(_ s: String) -> some View { Image(systemName: s).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 30).contentShape(Rectangle()) }
}

private struct ReadingRow: View {
    let model: RedactModel
    var body: some View {
        if model.isPreparing { row("macOS is preparing its text reading. This happens once and can take a minute.", "Stop") { model.stopReading() } } else if model.isReading, model.left > 0 {
            row("Reading the pages to find words: \(model.left) to go", "Stop") { model.stopReading() }
        } else if model.left > 0 {
            row("\(pages(model.left)) not read yet. Words on \(model.left == 1 ? "it" : "them") are not found.", "Go On") { model.startReading() }
        } else if !model.unreadable.isEmpty {
            row("Page \(model.unreadable.keys.sorted().prefix(5).map { "\($0 + 1)" }.joined(separator: ", ")) could not be read: \(model.unreadable.sorted { $0.key < $1.key }[0].value)", "Try Again") { model.readAgain() }
        }
    }
    private func pages(_ n: Int) -> String { n == 1 ? "1 page is" : "\(n) pages are" }
    private func row(_ t: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(t).font(.system(size: 12)).monospacedDigit().lineLimit(2)
            Spacer(minLength: 0)
            Button(button, action: action).buttonStyle(.chip)
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 3)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 10))
    }
}

// MARK: The middle

private struct Stage: View {
    let model: RedactModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(model.isLight ? Color(hex: 0xDDD0D5) : Color(hex: 0x190D14))
            if model.picture != nil { Holder(view: model.sheetView, image: model.picture, over: over) }
            if let t = model.pictureTrouble { Label(t, systemImage: "exclamationmark.triangle").font(.system(size: 13)).padding(12).background(.black.opacity(0.6), in: .rect(cornerRadius: 10)).frame(maxWidth: 420) } else if model.isPicturing {
                ProgressView().controlSize(.small).padding(8).background(.black.opacity(0.4), in: .circle).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(12)
            }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge))
        .overlay(alignment: .bottom) {
            if model.mode == .result, model.picture != nil {
                Text(model.count == 1 ? "This is how it will look. Nothing is saved yet." : "This is how page \(model.page + 1) will look. Looked at \(model.looked.count) of \(model.count). Nothing is saved yet.")
                    .font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 5).background(.black.opacity(0.65), in: .capsule).padding(8).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var over: PageView.Over {
        let p = model.page
        return .init(marks: model.editor.marks(on: p), picked: model.picked, hits: model.side == .find ? model.hits[p, default: []].filter { !model.isMarked(p, $0.places) }.flatMap(\.places) : [],
                     suggestions: model.side == .suggestions ? model.openSuggestions.filter { $0.page == p }.flatMap(\.places) : [],
                     isWhite: model.editor.state.style.isWhite, isWords: model.tool == .words, isOn: model.mode == .mark)
    }
    private struct Holder: NSViewRepresentable {
        let view: PageView
        let image: CGImage?
        let over: PageView.Over
        func makeNSView(context: Context) -> PageView { view }
        func updateNSView(_ v: PageView, context: Context) { v.sheet.over = over; v.image = image }
    }
}

// MARK: The right side

private struct SidePanel: View {
    @Bindable var model: RedactModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                ForEach(RedactModel.Side.allCases, id: \.self) { s in
                    let n = s == .suggestions ? model.openSuggestions.count : s == .marks ? model.marks.count : 0, on = model.side == s
                    Button { model.side = s } label: {
                        Text(s.rawValue + (n > 0 ? " \(n)" : "")).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize().frame(maxWidth: .infinity).frame(height: 28)
                            .background(.white.opacity(on ? 0.28 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 9))
            switch model.side {
            case .find: FindPane(model: model)
            case .suggestions: SuggestionPane(model: model)
            case .marks: MarksPane(model: model)
            }
        }
        .padding(12).frame(maxHeight: .infinity, alignment: .top)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
        .accessibilityElement(children: .contain).accessibilityLabel("Find, suggestions and marks")
    }
}

private func note(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }

private struct WideButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, _ action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.chip) }
}
/// Rows of a fixed height, so that nothing depends on whether a scroll bar is there.
private struct Rows<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { ScrollView { LazyVStack(alignment: .leading, spacing: 5, content: content).frame(width: 268) }.scrollIndicators(.never) }
}
/// Goes to a place; beside it one or two small buttons.
private struct PlaceRow: View {
    struct Side: Identifiable { let symbol, help: String; var on = false; let run: () -> Void; var id: String { symbol } }
    let title: String, sub: String
    var isOn = false, isDone = false
    let go: () -> Void
    let sides: [Side]
    var body: some View {
        HStack(spacing: 2) {
            Button(action: go) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    Text(sub).font(.system(size: 11)).foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isDone { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.redact.bright).frame(width: 26).accessibilityLabel("marked") }
            ForEach(sides) { s in
                Button(action: s.run) { Image(systemName: s.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(s.on ? Palette.redact.bright : .white).frame(width: 27, height: 30).background(.white.opacity(s.on ? 0.2 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(s.help).accessibilityLabel("\(s.help): \(title)").accessibilityAddTraits(s.on ? .isSelected : [])
            }
        }
        .padding(.leading, 10).padding(.trailing, 5)
        .background(.white.opacity(isOn ? 0.24 : 0.08), in: .rect(cornerRadius: 9))
    }
}

private struct FindPane: View {
    @Bindable var model: RedactModel
    @FocusState private var isWriting: Bool
    var body: some View {
        let all = model.allHits, open = model.openHits.count, isEmpty = model.term.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(alignment: .leading, spacing: 10) {
            TextField("A name, a number, a street…", text: $model.term).textFieldStyle(.roundedBorder).focused($isWriting).accessibilityLabel("Words to find")
                .onSubmit { if let h = model.openHits.first { model.show(h.page, h.places) } }
            Toggle("Whole words only", isOn: $model.isWhole).toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
            if isEmpty {
                note("Finds every place on all pages, also in scanned ones. Capital letters and accents do not matter.")
                note("Reading by machine can miss a word. Look at each page yourself.")
            } else {
                Text(count(all.count)).font(.system(size: 13, weight: .semibold))
                if open > 0 { WideButton(open == 1 ? "Mark It" : "Mark All \(open)") { Command.markFound.run(model) }.help("⌘↩") }
                Rows {
                    ForEach(Array(all.prefix(2_000).enumerated()), id: \.offset) { _, h in
                        let done = model.isMarked(h.page, h.places)
                        PlaceRow(title: h.context, sub: "Page \(h.page + 1)", isDone: done, go: { model.show(h.page, h.places) }, sides: done ? [] : [.init(symbol: "plus.rectangle.fill", help: "Mark") { model.markHits([h]) }])
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .onAppear { if model.wantsFind > 0 { isWriting = true } }
        .onChange(of: model.wantsFind) { isWriting = true }
    }
    private func count(_ n: Int) -> String {
        if !model.unreadable.isEmpty, !model.isReading { return n == 0 ? "Not found on the pages that were read" : "\(n) place\(n == 1 ? "" : "s") on the pages that were read" }
        let more = model.isSearching || model.left > 0 ? " so far" : ""
        return n == 0 ? (more.isEmpty ? "Not found" : "Nothing\(more)") : "\(n) place\(n == 1 ? "" : "s")\(more)"
    }
}

extension Suggestion.Kind {
    var many: String {
        switch self {
        case .email: "Email addresses"
        case .phone: "Phone numbers"
        case .bank: "Bank accounts"
        case .card: "Card numbers"
        case .birth: "Dates of birth"
        case .web: "Web addresses"
        case .face: "Faces"
        case .code: "Codes such as QR"
        }
    }
    var one: String { self == .face ? "Face" : self == .code ? "Code" : "" }
}

private struct SuggestionPane: View {
    let model: RedactModel
    var body: some View {
        let open = model.openSuggestions, kinds = Suggestion.Kind.allCases.filter { k in open.contains { $0.kind == k } }
        VStack(alignment: .leading, spacing: 10) {
            note("These may be private. The app can be wrong, and it misses things. Nothing is marked before you say so.")
            if open.isEmpty { Text(model.left > 0 ? "Nothing so far" : model.unreadable.isEmpty ? "No suggestions left" : "None on the pages that were read").font(.system(size: 13, weight: .semibold)) } else {
                if kinds.count > 1 { WideButton("Mark All \(open.count)") { Command.markSuggested.run(model) } }
                Rows {
                    ForEach(kinds, id: \.self) { k in
                        let mine = open.filter { $0.kind == k }
                        HStack {
                            Text("\(k.many) (\(mine.count))").font(.system(size: 12, weight: .semibold)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            if mine.count > 1 { Button("Mark All") { model.accept(mine) }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.redact.bright).accessibilityLabel("Mark all: \(k.many)") }
                        }
                        .frame(height: 26)
                        ForEach(mine.prefix(1_000)) { s in
                            PlaceRow(title: s.text.isEmpty ? k.one : s.text, sub: "Page \(s.page + 1)", go: { model.show(s.page, s.places) },
                                     sides: [.init(symbol: "plus.rectangle.fill", help: "Mark") { model.accept([s]) }, .init(symbol: "xmark", help: "Leave it") { model.decline([s]) }])
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct MarksPane: View {
    let model: RedactModel
    var body: some View {
        let style = model.editor.state.style
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { look("Black", .black, !style.isWhite); look("White", .white, style.isWhite) }
            TextField("Words on the boxes, or nothing", text: Binding { style.label } set: { t in model.edit("Words on Boxes", key: "label") { $0.style.label = String(t.prefix(Limits.label)) } })
                .textFieldStyle(.roundedBorder).accessibilityLabel("Words on the boxes")
            Divider().overlay(Tone.edge)
            if model.marks.isEmpty {
                Text("Nothing marked yet").font(.system(size: 13, weight: .semibold))
                note("Draw a box on the page, or pick words with ⌘T. Click a mark to move it, to pull its corners, or to delete it with ⌫.")
            } else {
                Rows {
                    ForEach(model.marks) { m in
                        let t = model.text(m), sort = m.origin == .box ? "Box" : m.origin == .suggestion(.face) ? "Face" : m.origin == .suggestion(.code) ? "Code" : "Words"
                        PlaceRow(title: t.isEmpty ? sort : t, sub: m.isOnEveryPage ? "Every page" : "Page \(m.page + 1)", isOn: model.picked == m.id, go: { model.show(m) },
                                 sides: (model.count > 1 ? [.init(symbol: "square.stack", help: m.isOnEveryPage ? "Only on this page" : "The same place on every page", on: m.isOnEveryPage) { model.setEverywhere(m.id, !m.isOnEveryPage) }] : []) + [.init(symbol: "xmark", help: "Delete") { model.delete(m.id) }])
                    }
                }
                note("The length of a box can hint at a short name. A larger box helps.")
            }
            Spacer(minLength: 0)
        }
    }
    private func look(_ name: String, _ c: Command, _ on: Bool) -> some View {
        Button { c.run(model) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(c == .black ? .black : .white).frame(width: 26, height: 12).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.gray))
                Text(name).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 34).background(.white.opacity(on ? 0.32 : 0.1), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(on ? 0.6 : 0))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(name) boxes").accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Saving

private struct SaveView: View {
    @Bindable var model: RedactModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let info = model.info, formats = info.map(Options.formats) ?? [.pdf], unseen = model.count - model.looked.count, unread = model.left + model.unreadable.count
        VStack(alignment: .leading, spacing: 15) {
            Text(model.marks.isEmpty ? "Save without hidden parts" : "Save without the marked parts").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            if formats.count > 1 { row("Format") { Picker("Format", selection: $model.options.format) { ForEach(formats, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden() } }
            if info?.kind == .pdf { row("Sharpness") { Picker("Sharpness", selection: $model.options.quality) { Text("Small file").tag(Options.Quality.small); Text("Good").tag(Options.Quality.good); Text("Best").tag(Options.Quality.best) }.pickerStyle(.segmented).labelsHidden() } }
            if model.options.format == .pdf { Toggle("What is left can be searched and copied", isOn: $model.options.isSearchable).toggleStyle(.switch).controlSize(.small).font(.system(size: 13)) }
            if model.marks.isEmpty { warning("Nothing is marked. Only what one does not see is left out.") }
            if unseen > 0 { warning(unseen == model.count ? "You have not looked at the result yet. Look at every page before you give the file away." : "\(unseen) of \(model.count) finished pages were not looked at yet.") }
            if unread > 0 { warning("\(unread) page\(unread == 1 ? " was" : "s were") not read. Words you searched for may still be there.") }
            note(model.options.format == .pdf ? "Every page becomes a picture, so nothing can hide in it. Words are a little less sharp than before." : "The picture is written anew, without place, time, camera or a small preview.")
            if let h = info?.hidden, !h.isEmpty { note("This file also holds things one does not see: \(h.joined(separator: ", ")). All of that is left out.") }
            HStack {
                if unseen > 0 { Button("Show the Result") { dismiss(); model.mode = .result }.buttonStyle(.chip) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Save…") {
                    dismiss()
                    // The save panel needs this sheet to be gone
                    Task { while model.window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(30)) }; await model.save() }
                }
                .buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 480)
    }
    private func row(_ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) { Text(name).font(.system(size: 13)).foregroundStyle(Tone.secondary).frame(width: 72, alignment: .leading); control(); Spacer(minLength: 0) }
    }
}
private func warning(_ t: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
        Text(t).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SavingView: View {
    let model: RedactModel
    var body: some View {
        let (title, done, of): (String, Int, Int) = switch model.stage {
        case .making(let n, let all)?: ("Making the new file", n, all * 2)
        case .checking(let n, let all)?: ("Opening it again and checking", all + n, all * 2)
        case nil: ("Reading the marked pages", 0, 1)
        }
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 18, weight: .light))
            ProgressView(value: Double(done), total: Double(max(1, of))).accessibilityLabel(title)
            HStack { note("The original is not touched."); Spacer(); Button("Stop") { model.stopSaving() }.buttonStyle(.chip).keyboardShortcut(.cancelAction) }
        }
        .padding(22).frame(width: 420).interactiveDismissDisabled()
    }
}

private struct DoneView: View {
    let model: RedactModel
    let report: Report
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let isPDF = report.url.pathExtension.lowercased() == "pdf"
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.shield.fill").font(.system(size: 34)).foregroundStyle(Palette.redact.bright).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved and checked").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
                    Text("\(report.url.lastPathComponent), \(ByteCountFormatter.string(fromByteCount: Int64(report.bytes), countStyle: .file))").font(.system(size: 12)).foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            ForEach(report.left.prefix(4), id: \.text) { l in
                HStack {
                    warning("“\(short(l.text))” can still be read on page \(l.pages.prefix(6).map { "\($0 + 1)" }.joined(separator: ", "))\(l.pages.count > 6 ? " and more" : "").")
                    Spacer()
                    Button("Show") { dismiss(); model.mode = .mark; model.side = .find; model.term = l.text; model.go(l.pages[0]) }.buttonStyle(.chip)
                }
            }
            if report.left.count > 4 { warning("\(report.left.count - 4) more removed words can still be read elsewhere.") }
            if report.isCut { warning("More words were removed than the app looks for elsewhere. It looked for 500 of them.") }
            if !report.inName.isEmpty { warning("The name of the new file has a removed word in it: “\(short(report.inName[0]))”.") }
            if !report.unread.isEmpty { warning("The text inside page \(report.unread.prefix(6).map { "\($0 + 1)" }.joined(separator: ", ")) of the original could not be read. It is not in the new file, but it could not be looked for either.") }
            Text("This was checked").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                if report.boxes == 0 { tick("The new file was opened again from the disk. Nothing was marked.") } else {
                tick("The new file was opened again from the disk. \(report.boxes == 1 ? "The marked place holds" : "All \(report.boxes) marked places hold") only a box.")
                tick("Reading the pages by machine found no removed word in a marked place.")
                }
                tick(isPDF ? "Every part of the file is known: a picture of each page\(report.isSearchable ? " and the words one can see on it" : ""). No notes, forms, attachments, scripts, links, layers, title, author or earlier versions." : "Every part of the file is known: only the picture. No place, camera, date or small preview.")
            }
            Text("Only you can check this").font(.system(size: 13, weight: .semibold))
            note("Whether everything private was marked: look at each page before you give the file away. What is left can still tell who is meant. The original still holds everything, so do not send that one.")
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([report.url]) }.buttonStyle(.chip)
                Button("Open") { NSWorkspace.shared.open(report.url) }.buttonStyle(.chip)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 540)
    }
    private func short(_ t: String) -> String { t.count > 40 ? t.prefix(40) + "…" : t }
    private func tick(_ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.redact.bright).accessibilityHidden(true)
            Text(t).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

import AppKit
import ClipCore
import ClipStore
import Observation
import SwiftUI

/// The two tabs of the open panel.
enum PanelTab: String, CaseIterable {
    case history = "History", stack = "Stack"
}

/// The list in the open panel: search, the filter row and pages of 50 rows. One per opening.
/// Search runs on the in-memory index; until it is built the list shows the most recent rows.
@Observable
final class HistoryModel {
    nonisolated static let pageSize = 50
    /// The first page fills the visible list and no more, so the first frame lays out fewer rows.
    nonisolated static let firstPageSize = 12

    var query = "" {
        didSet { if query != oldValue { reload() } }
    }
    var filter: Filter = .all {
        didSet { if filter != oldValue { reload() } }
    }
    var tab: PanelTab = .history {
        didSet { if tab != .history { previewing = false } }
    }
    /// Space widens the panel to show the selected item large.
    var previewing = false {
        didSet { if previewing != oldValue { onPreviewChange(previewing) } }
    }
    /// The Stack tab.
    let stack: StackModel
    private(set) var rows: [Item] = []
    var selection: Int64?
    /// "Paste from other apps" is not set to always allow (PLAN 3.3).
    let notRecorded: Bool
    /// The shortcut that opens the panel, for the header; nil when cleared.
    let shortcut: String?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let index: SearchIndex
    /// Every id search found, in order; nil while the index is not ready and rows come straight from the store.
    @ObservationIgnored private var ids: [Int64]?
    @ObservationIgnored private var fetched = 0
    @ObservationIgnored private var exhausted = false

    /// Paste (plain text when true), copy without pasting, show in Finder, close, and a key press.
    @ObservationIgnored var onPaste: (Item, Bool) -> Void = { _, _ in }
    @ObservationIgnored var onCopy: (Item) -> Void = { _ in }
    @ObservationIgnored var onReveal: (Item) -> Void = { _ in }
    @ObservationIgnored var onClose: () -> Void = {}
    @ObservationIgnored var onActivity: () -> Void = {}
    /// After an item is deleted from the history.
    @ObservationIgnored var onDelete: (Int64) -> Void = { _ in }
    /// The preview opened (true) or closed, so the panel can widen or narrow.
    @ObservationIgnored var onPreviewChange: (Bool) -> Void = { _ in }
    /// ⌘, opens Settings.
    @ObservationIgnored var onSettings: () -> Void = {}

    init(store: Store, index: SearchIndex, notRecorded: Bool, shortcut: String?, stack: StackModel) {
        self.stack = stack
        self.store = store
        self.index = index
        self.notRecorded = notRecorded
        self.shortcut = shortcut
        reload()
    }

    var selected: Item? { rows.first { $0.id == selection } }

    /// From the start, keeping the selection when `keeping` is still listed, else the row at its place.
    func reload(keeping: Int64? = nil) {
        let place = keeping.flatMap { id in rows.firstIndex { $0.id == id } }
        ids = index.isReady ? index.search(query, filter: filter) : nil
        rows = []
        fetched = 0
        exhausted = false
        // Enough rows to reach the old place, so a delete or pin further down keeps the list where it was.
        loadMore(max(Self.firstPageSize, (place ?? 0) + 1))
        if let keeping, rows.contains(where: { $0.id == keeping }) {
            selection = keeping
        } else if let place, !rows.isEmpty {
            selection = rows[min(place, rows.count - 1)].id
        } else {
            selection = rows.first?.id
        }
        if selection == nil { previewing = false }
    }

    func loadMore(_ size: Int = pageSize) {
        guard !exhausted else { return }
        if let ids {
            let slice = Array(ids.dropFirst(fetched).prefix(size))
            fetched += slice.count
            exhausted = fetched >= ids.count
            rows += (try? store.items(ids: slice)) ?? []
        } else {
            // The filter runs in SQL, so a page is never empty while older matches remain.
            let kinds = filter == .all ? nil : Kind.allCases.filter(filter.admits)
            let page = (try? store.items(limit: size, offset: fetched, kinds: kinds)) ?? []
            fetched += page.count
            exhausted = page.count < size
            rows += page
        }
    }

    // MARK: Keys

    /// ⌘1 to ⌘9 by key position, so they work whatever the layout types there.
    private static let numberKeys: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// True when the key was ours; the rest go to the search field.
    func handle(_ event: NSEvent) -> Bool {
        onActivity()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command), option = flags.contains(.option)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53 {
            onClose()
            return true
        }
        if command, key == "," {
            onSettings()
            return true
        }
        if tab == .stack { return stack.handle(event) }
        // Space previews. With text in the search field it types a space instead, so a search can have several words.
        if event.keyCode == 49, flags.intersection([.command, .option, .control, .shift]).isEmpty, previewing || query.isEmpty {
            previewing = previewing ? false : selected != nil
            return true
        }
        switch event.keyCode {
        case 126: move(-1)
        case 125: move(1)
        case 36, 76:
            guard let item = selected else { return true }
            if command { if item.kind == .file { onReveal(item) } } else { paste(item, plain: option) }
        case 51 where command: deleteSelected()
        default:
            guard command else { return false }
            if let n = Self.numberKeys.firstIndex(of: event.keyCode) {
                if n < rows.count { paste(rows[n], plain: option) }
            } else if key == "p" {
                togglePin()
            } else if key == "c" {
                if let item = selected { onCopy(item) }
            } else if let action = Self.editing[key ?? ""] {
                // The app has no Edit menu, so the search field's own commands are sent from here.
                NSApp.sendAction(action, to: nil, from: nil)
            } else {
                return false
            }
        }
        return true
    }

    /// While previewing the search field is hidden, so other keys are taken rather than beep.
    func handlePreviewing(_ event: NSEvent) -> Bool {
        handle(event) || previewing
    }

    private static let editing: [String: Selector] = [
        "a": #selector(NSText.selectAll(_:)), "x": #selector(NSText.cut(_:)),
        "v": #selector(NSText.paste(_:)), "z": Selector(("undo:")),
    ]

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == selection } ?? -1
        let next = min(max(at + delta, 0), rows.count - 1)
        selection = rows[next].id
        if next >= rows.count - 5 { loadMore() }
    }

    /// Paste as plain text does nothing for an image: it has no text. A file that has moved or been deleted cannot be pasted;
    /// that is checked off the main thread, as a sleeping disk or a lost network volume can take seconds to answer.
    func paste(_ item: Item, plain: Bool) {
        guard !(plain && item.kind == .image) else { return }
        guard item.kind == .file else { return onPaste(item, plain) }
        let store = store
        Task {
            let missing = await Task.detached(priority: .userInitiated) { FileCheck.isMissing(item, in: store) }.value
            if !missing { onPaste(item, plain) }
        }
    }

    /// A click selects; a double click pastes.
    func click(_ item: Item) {
        if selection == item.id, NSApp.currentEvent?.clickCount == 2 { paste(item, plain: false) } else { selection = item.id }
    }

    func togglePin() {
        guard var item = selected else { return }
        item.pinned.toggle()
        guard (try? store.setPinned(item.id, item.pinned)) != nil else { return }
        index.upsert(Ranker.Entry(item, appName: item.source.flatMap(AppNames.shared.name)))
        reload(keeping: item.id)
    }

    func deleteSelected() {
        guard let item = selected, (try? store.delete([item.id])) != nil else { return }
        index.remove([item.id])
        onDelete(item.id)
        reload(keeping: item.id)
    }

    // MARK: Rows

    static func meta(_ item: Item) -> String {
        var parts = [item.kind.label]
        if item.kind == .image { parts.append(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)) }
        if let name = item.source.flatMap(AppNames.shared.name) { parts.append(name) }
        parts.append(Age.text(item.lastUsed))
        return parts.joined(separator: " · ")
    }

    func previewContent(of item: Item) async -> PreviewContent {
        let store = store
        return await Task.detached(priority: .userInitiated) { PreviewContent.read(item, from: store) }.value
    }

    /// The 72 px thumbnail, read and unsealed off the main thread.
    func thumbnail(of item: Item) async -> Data? {
        let store = store
        return await Task.detached(priority: .userInitiated) { store.thumbnail(of: item, pixels: 72) }.value
    }
}

// MARK: Views

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// Marks one thing only: what the next paste will be.
    static let lime = Color(hex: 0xC8F53C)
    static let ink = Color(hex: 0x0E0F12)
    static let grey = Color(hex: 0xA1A1A6)
    static let lightGrey = Color(hex: 0xE5E5EA)
    static let field = Color(hex: 0x1C1C1E)
    static let key = Color(hex: 0x2C2C2E)
    static let selectedRow = Color(hex: 0x262628)
}

struct HistoryView: View {
    @Bindable var model: HistoryModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.tab == .history, model.previewing, let item = model.selected {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        list
                        Text("Pick another item and the preview follows. Arrow keys do the same.")
                            .font(.system(size: 12)).foregroundStyle(Color.grey)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.top, 10)
                    }
                    .frame(width: 300)
                    PreviewPane(model: model, item: item)
                }
                .padding(.top, 8)
                footer
            } else if model.tab == .history {
                search.padding(.top, 8)
                filters.padding(.top, 10)
                if model.notRecorded {
                    Text("Copying is not being recorded")
                        .font(.system(size: 12)).foregroundStyle(Color.grey)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.top, 8)
                }
                list.padding(.top, 8)
                footer
            } else {
                StackView(model: model.stack)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .foregroundStyle(.white)
        .onAppear { searching = true }
        .onChange(of: model.tab) { _, tab in searching = tab == .history }
        .onChange(of: model.previewing) { _, previewing in searching = !previewing }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 16) {
                ForEach(PanelTab.allCases, id: \.self) { tab in
                    let on = model.tab == tab
                    Button { model.tab = tab } label: {
                        Text(tab.rawValue).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? Color.white : Color.grey)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer()
            if model.tab == .stack {
                if model.stack.controller.isOn {
                    Text(model.stack.controller.machine.countLabel).fontWeight(.semibold)
                } else if let shortcut = model.stack.shortcut {
                    KeyCap(shortcut)
                }
            } else if model.previewing {
                Hint(key: "Space", label: "Close preview").foregroundStyle(Color.grey)
            } else if let shortcut = model.shortcut {
                KeyCap(shortcut)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 4)
        .frame(height: 34)
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.grey)
            TextField("Search the history", text: $model.query,
                      prompt: Text("Search everything you have copied").foregroundStyle(Color.grey))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($searching)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color.field, in: RoundedRectangle(cornerRadius: 12))
    }

    private var filters: some View {
        HStack(spacing: 6) {
            ForEach(Filter.allCases, id: \.self) { filter in
                let on = model.filter == filter
                Button { model.filter = filter } label: {
                    Text(filter.label)
                        .font(.system(size: 13))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .foregroundStyle(on ? Color.ink : Color.lightGrey)
                        .background(on ? Color.white : Color.field, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { n, item in
                        HistoryRow(item: item, number: n < 9 ? n + 1 : nil, selected: item.id == model.selection, model: model)
                            .id(item.id)
                            .onAppear { if n == model.rows.count - 1 { model.loadMore() } }
                    }
                }
            }
            .scrollIndicators(.never)
            .overlay {
                if model.rows.isEmpty {
                    Text(model.query.isEmpty && model.filter == .all ? "Nothing copied yet." : "Nothing copied matches that.")
                        .font(.system(size: 14)).foregroundStyle(Color.grey)
                }
            }
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 18) {
            Hint(key: "↩", label: "Paste")
            Hint(key: "⌥↩", label: "Paste as plain text").opacity(model.selected?.kind == .image ? 0.4 : 1)
            Hint(key: "⌘P", label: model.selected?.pinned == true ? "Unpin" : "Pin")
            Hint(key: "⌘⌫", label: "Delete")
            if !model.previewing, model.query.isEmpty, model.selected != nil { Hint(key: "Space", label: "Preview") }
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.grey)
        .padding(.horizontal, 6)
        .frame(height: 30)
    }
}

struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.lightGrey)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(Color.key, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct Hint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            KeyCap(key)
            Text(label)
        }
    }
}

struct HistoryRow: View {
    let item: Item
    let number: Int?
    let selected: Bool
    let model: HistoryModel
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            glyph.frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 14)).lineLimit(1)
                Text(HistoryModel.meta(item)).font(.system(size: 12)).foregroundStyle(Color.grey).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.pinned {
                Image(systemName: "pin").font(.system(size: 12)).foregroundStyle(Color.grey).accessibilityLabel("Pinned")
            }
            if selected {
                Text("↩").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.ink)
                    .frame(minWidth: 34, minHeight: 22).background(Color.lime, in: RoundedRectangle(cornerRadius: 6))
            } else if let number {
                Text("⌘\(number)").font(.system(size: 12)).foregroundStyle(Color.grey)
                    .frame(minWidth: 34, minHeight: 22).background(Color.field, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(selected ? Color.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture { model.click(item) }
        .task(id: item.id) {
            guard item.kind == .image, thumbnail == nil else { return }
            thumbnail = await model.thumbnail(of: item).flatMap(NSImage.init(data:))
        }
    }

    private var glyph: some View { KindGlyph(item: item, thumbnail: thumbnail) }
}

/// A 36 pt thumbnail, or a glyph for the kind.
struct KindGlyph: View {
    let item: Item
    var thumbnail: NSImage?

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 8)
        switch item.kind {
        case .text:
            Text("Aa").font(.system(size: 14, weight: .semibold)).frame(width: 36, height: 36).background(Color.key, in: tile)
        case .richText:
            Text("Aa").font(.system(size: 15, weight: .heavy)).italic().underline()
                .frame(width: 36, height: 36).background(Color.key, in: tile)
        case .image:
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill).frame(width: 36, height: 36).clipShape(tile)
            } else {
                Image(systemName: "photo").font(.system(size: 15)).frame(width: 36, height: 36).background(Color.key, in: tile)
            }
        case .file:
            Image(systemName: "doc").font(.system(size: 15)).frame(width: 36, height: 36).background(Color.key, in: tile)
        case .link:
            Image(systemName: "link").font(.system(size: 15)).frame(width: 36, height: 36).background(Color.key, in: tile)
        case .colour:
            let colour = Colour(parsing: item.title)
            tile.fill(colour.map { Color(.sRGB, red: Double($0.red) / 255, green: Double($0.green) / 255, blue: Double($0.blue) / 255, opacity: $0.alpha) } ?? .clear)
                .overlay(tile.strokeBorder(Color(hex: 0x3A3A3C), lineWidth: 1))
        }
    }
}

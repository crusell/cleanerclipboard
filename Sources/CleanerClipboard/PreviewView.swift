import AppKit
import ClipCore
import ClipStore
import ImageIO
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// What the preview shows of one item, read and unsealed off the main thread.
nonisolated struct PreviewContent: Sendable {
    enum Body: Sendable {
        /// The image scaled down to what the pane can show, and its type ("PNG").
        case image(PreviewImage?, type: String)
        /// The files, and whether any of them has moved or been deleted.
        case files([URL], missing: Bool, kind: String?, size: Int?)
        /// Up to `PreviewContent.shownText` characters, with counts over the whole text.
        case text(String, characters: Int, words: Int)
        case none
    }

    /// Text beyond this is not drawn; the counts still cover all of it.
    static let shownText = 20_000
    /// The longest side of a preview image, in pixels: the pane is about 560 pt wide.
    static let imagePixels = 1_200

    var body: Body

    static func read(_ item: Item, from store: Store) -> PreviewContent {
        switch item.kind {
        case .image:
            let reps = (try? store.representations(of: item.id)) ?? []
            guard let rep = reps.first(where: { $0.type == TypeFilter.png }) ?? reps.first(where: { $0.type == TypeFilter.tiff }) else {
                return PreviewContent(body: .none)
            }
            return PreviewContent(body: .image(PreviewImage(rep.data, maxPixels: imagePixels), type: rep.type == TypeFilter.png ? "PNG" : "TIFF"))
        case .file:
            let urls = FileCheck.urls(item, in: store)
            let missing = urls.isEmpty || urls.contains { !FileManager.default.fileExists(atPath: $0.path) }
            let values = urls.count == 1 ? try? urls[0].resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .isDirectoryKey]) : nil
            return PreviewContent(body: .files(urls, missing: missing, kind: values?.localizedTypeDescription,
                                               size: values?.isDirectory == true ? nil : values?.fileSize))
        case .text, .richText, .link, .colour:
            let text = (try? store.plainText(of: item.id)) ?? item.plainText ?? item.title
            let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
            return PreviewContent(body: .text(String(text.prefix(shownText)), characters: text.count, words: words))
        }
    }
}

/// A copied image decoded and scaled down off the main thread, so drawing it neither stalls nor holds a full-size bitmap.
nonisolated struct PreviewImage: @unchecked Sendable {
    /// Immutable once made.
    let image: CGImage

    init?(_ data: Data, maxPixels: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary)
        else { return nil }
        self.image = image
    }
}

/// Copied files are references: the file may have moved or been deleted since.
nonisolated enum FileCheck {
    static func urls(_ item: Item, in store: Store) -> [URL] {
        let paths = (try? store.plainText(of: item.id)) ?? item.plainText ?? ""
        return paths.split(separator: "\n").map { URL(filePath: String($0)) }
    }

    /// True when a file item can no longer be pasted.
    static func isMissing(_ item: Item, in store: Store) -> Bool {
        guard item.kind == .file else { return false }
        let urls = urls(item, in: store)
        return urls.isEmpty || urls.contains { !FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// The right half of the widened panel: the item drawn large, what it is, and the actions that suit it.
struct PreviewPane: View {
    let model: HistoryModel
    let item: Item
    @State private var content: PreviewContent?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            media.frame(height: 300).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 8))
            Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1).padding(.top, 14)
            Text(meta).font(.system(size: 13)).foregroundStyle(Color.grey).lineLimit(1).padding(.top, 4)
            if let note {
                Text(note).font(.system(size: 13)).foregroundStyle(Color.grey).lineLimit(2).padding(.top, 2)
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.field, in: RoundedRectangle(cornerRadius: 16))
        .task(id: item.id) {
            content = nil
            content = await model.previewContent(of: item)
        }
    }

    private var missing: Bool {
        if case .files(_, let missing, _, _) = content?.body { return missing }
        return false
    }

    @ViewBuilder private var media: some View {
        switch (item.kind, content?.body) {
        case (_, .image(let image, _)?):
            ZStack {
                Color.black
                if let image { Image(decorative: image.image, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            }
        case (_, .files(let urls, let missing, _, _)?):
            if missing || urls.isEmpty {
                ZStack {
                    Color.black
                    VStack(spacing: 8) {
                        Image(systemName: "questionmark.folder").font(.system(size: 34))
                        Text("Moved or deleted").font(.system(size: 14))
                    }
                    .foregroundStyle(Color.grey)
                }
            } else {
                QuickLookView(url: urls[0]).background(Color.black)
            }
        case (.colour, _):
            let colour = Colour(parsing: item.title)
            Rectangle().fill(colour.map { Color(.sRGB, red: Double($0.red) / 255, green: Double($0.green) / 255, blue: Double($0.blue) / 255, opacity: $0.alpha) } ?? .black)
        case (_, .text(let text, _, _)?):
            ScrollView {
                Text(text).font(.system(size: 18)).lineSpacing(9).textSelection(.disabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(EdgeInsets(top: 20, leading: 22, bottom: 20, trailing: 22))
            }
            .scrollIndicators(.never)
            .background(Color.black)
        default:
            Color.black
        }
    }

    private var title: String {
        switch item.kind {
        case .text, .richText, .link: item.kind.label
        default: item.title
        }
    }

    private var copied: String {
        let age = Age.text(item.created)
        guard let app = item.source.flatMap(AppNames.shared.name) else { return "copied \(age)" }
        return "copied from \(app) \(age)"
    }

    private var meta: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
        switch content?.body {
        case .image(_, let type)?:
            return [type, size, copied].joined(separator: " · ")
        case .files(let urls, _, let kind, let fileSize)?:
            let what = urls.count > 1 ? "\(urls.count) files" : kind ?? "File"
            return ([what] + [fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }].compactMap { $0 } + [copied])
                .joined(separator: " · ")
        case .text(_, let characters, let words)?:
            if item.kind == .link, let host = URL(string: item.title)?.host() { return [host, copied].joined(separator: " · ") }
            if item.kind == .colour { return ["Colour", copied].joined(separator: " · ") }
            let counts = "\(characters.formatted()) \(characters == 1 ? "character" : "characters") · \(words.formatted()) \(words == 1 ? "word" : "words")"
            return [counts, copied].joined(separator: " · ")
        default:
            return [item.kind.label, copied].joined(separator: " · ")
        }
    }

    private var note: String? {
        guard case .files(let urls, let missing, _, _)? = content?.body else { return nil }
        if missing { return "This file has been moved or deleted, so it cannot be pasted." }
        let folders = urls[0].deletingLastPathComponent().pathComponents.filter { $0 != "/" }.suffix(2)
        return folders.joined(separator: " › ") + ". Pastes the file itself."
    }

    private var actions: some View {
        HStack(spacing: 8) {
            ActionButton(label: "Paste", key: "↩", prominent: true) { model.paste(item, plain: false) }
                .disabled(missing)
            switch item.kind {
            case .image:
                ActionButton(label: "Copy again", key: "⌘C") { model.onCopy(item) }
            case .file:
                ActionButton(label: "Show in Finder", key: "⌘↩") { model.onReveal(item) }.disabled(missing)
            default:
                ActionButton(label: "Paste as plain text", key: "⌥↩") { model.paste(item, plain: true) }
            }
            ActionButton(label: item.pinned ? "Unpin" : "Pin", key: "⌘P") { model.togglePin() }
            ActionButton(label: "Delete", key: "⌘⌫") { model.deleteSelected() }
            Spacer(minLength: 0)
        }
    }
}

private struct ActionButton: View {
    let label: String
    let key: String
    var prominent = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label)
                Text(key).opacity(0.7)
            }
            .font(.system(size: 13, weight: prominent ? .bold : .regular))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .foregroundStyle(prominent ? Color.ink : Color.lightGrey)
            .background(prominent ? Color.lime : Color.key, in: RoundedRectangle(cornerRadius: 8))
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

/// A file drawn by Quick Look.
private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

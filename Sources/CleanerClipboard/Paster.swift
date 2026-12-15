import AppKit
import Carbon.HIToolbox
import ClipCore
import ClipStore

/// Puts an item back on the pasteboard and presses ⌘V in the app in front. Every write carries our marker
/// type, so the watcher does not record it again. The pasteboard keeps the item afterwards, as a copy would.
final class Paster {
    let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    /// Every stored representation. Each file of a copy of several files gets its own pasteboard item.
    func write(_ representations: [Representation]) {
        let files = representations.filter { $0.type == TypeFilter.fileURL }
        let rest = representations.filter { $0.type != TypeFilter.fileURL }
        var items = files.map { file in
            let item = NSPasteboardItem()
            item.setData(file.data, forType: .fileURL)
            return item
        }
        if items.isEmpty { items = [NSPasteboardItem()] }
        for rep in rest { items[0].setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type)) }
        items[0].setData(Data(), forType: NSPasteboard.PasteboardType(TypeFilter.ownMarker))
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    /// Paste as plain text: only the string.
    func write(text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(TypeFilter.ownMarker))
    }

    /// Placeholder text, as plain text and as rich text with a bold headline. No marker: it is a copy like
    /// any other, so it is kept in the history.
    func write(placeholder text: PlaceholderText) {
        let rich = NSMutableAttributedString()
        let body = NSFont(name: "Helvetica Neue", size: 13) ?? .systemFont(ofSize: 13)
        let bold = NSFont(name: "Helvetica Neue Bold", size: 20) ?? .boldSystemFont(ofSize: 20)
        if let headline = text.headline {
            rich.append(NSAttributedString(string: headline, attributes: [.font: bold]))
        }
        for paragraph in text.paragraphs {
            if rich.length > 0 { rich.append(NSAttributedString(string: "\n\n", attributes: [.font: body])) }
            rich.append(NSAttributedString(string: paragraph, attributes: [.font: body]))
        }
        pasteboard.clearContents()
        pasteboard.setString(text.plain, forType: .string)
        if let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length)) { pasteboard.setData(rtf, forType: .rtf) }
    }

    /// Posts ⌘V key down and up to the session. Needs Accessibility access; false without it.
    @discardableResult
    func pressPaste() -> Bool {
        guard !Bench.pretendsUntrusted, AXIsProcessTrusted() else { return false }
        let key = CGKeyCode(Self.keyCode(for: "v") ?? kVK_ANSI_V)
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return false }
            // Exactly ⌘: an ⌥ or ⇧ still held from ⌥↩ must not turn this into another command.
            event.flags = .maskCommand
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }

    /// The key that types `character` in the current keyboard layout, so ⌘V works with other layouts.
    /// Layouts that type no Latin letters fall back to the layout used for shortcuts.
    static func keyCode(for character: String) -> Int? {
        // Each source is copied only when reached, so none is left unreleased by the early return.
        for copy in [TISCopyCurrentKeyboardLayoutInputSource, TISCopyCurrentASCIICapableKeyboardLayoutInputSource] {
            guard let source = copy()?.takeRetainedValue(),
                  let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
            guard let bytes = CFDataGetBytePtr(data) else { continue }
            let found: Int? = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
                for code in 0..<128 {
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
                    if status == noErr, length == 1, String(utf16CodeUnits: chars, count: 1) == character { return code }
                }
                return nil
            }
            if let found { return found }
        }
        return nil
    }
}

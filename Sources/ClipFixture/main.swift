// Copies on request, for `CleanerClipboard --bench-capture`, and has a paste target that reports what was pasted into
// it, for `--bench-paste`.
//   --pasteboard <name>   copies to (and pastes from) this named pasteboard instead of the general one
//   --commands            takes one command per line: text, rtf, image, file, link, concealed, line <text>, report, quit
//   --window              shows the window with the paste target
// `report` prints {"pasted": the last pasted text, "pastes": [[{"type", "sha256"}] for each paste]}.
import AppKit
import CryptoKit

alarm(300)  // never outlives a crashed benchmark
let arguments = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(arguments.contains("--window") ? .regular : .prohibited)

let pasteboard: NSPasteboard = arguments.firstIndex(of: "--pasteboard").flatMap { i in
    i + 1 < arguments.count ? NSPasteboard(name: NSPasteboard.Name(arguments[i + 1])) : nil
} ?? .general

let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 480, height: 120),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.title = "ClipFixture"

/// Takes ⌘V and records every type and the hash of its bytes, so a benchmark can compare them with what it stored.
final class PasteTarget: NSView {
    var pastes: [[[String: String]]] = []
    var text = ""

    override var acceptsFirstResponder: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v" else {
            return super.performKeyEquivalent(with: event)
        }
        paste(nil)
        return true
    }

    @objc func paste(_ sender: Any?) {
        var entries: [[String: String]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                entries.append(["type": type.rawValue, "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()])
            }
        }
        pastes.append(entries)
        text = pasteboard.string(forType: .string) ?? ""
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        (text as NSString).draw(at: NSPoint(x: 8, y: 8), withAttributes: [.foregroundColor: NSColor.textColor])
    }
}

let target = PasteTarget(frame: NSRect(x: 20, y: 40, width: 440, height: 40))
window.contentView?.addSubview(target)

/// About 10 MB of noise as an uncompressed TIFF, so nothing compresses it away.
func bigTIFF() -> Data {
    let side = 1_620
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32)!
    var generator = SystemRandomNumberGenerator()
    let bytes = rep.bitmapData!
    for i in stride(from: 0, to: side * side * 4, by: 8) {
        withUnsafeBytes(of: generator.next() as UInt64) { (bytes + i).update(from: $0.bindMemory(to: UInt8.self).baseAddress!, count: 8) }
    }
    return rep.tiffRepresentation!
}

func copy(_ command: String) {
    let stamp = UUID().uuidString  // every copy differs, so none is a duplicate of the last run
    pasteboard.clearContents()
    switch command {
    case "text":
        pasteboard.setString("Fixture text \(stamp)", forType: .string)
    case "rtf":
        let rich = NSAttributedString(string: "Fixture rich text \(stamp)", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        pasteboard.setData(rich.rtf(from: NSRange(location: 0, length: rich.length)), forType: .rtf)
        pasteboard.setString(rich.string, forType: .string)
    case "image":
        pasteboard.setData(bigTIFF(), forType: .tiff)
    case "file":
        let url = FileManager.default.temporaryDirectory.appending(path: "ClipFixture \(stamp).txt")
        try? Data("fixture".utf8).write(to: url)
        pasteboard.writeObjects([url as NSURL])
    case "link":
        let url = URL(string: "https://example.com/\(stamp)")!
        pasteboard.writeObjects([url as NSURL])
    case "concealed":
        pasteboard.setString("Fixture secret \(stamp)", forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    case _ where command.hasPrefix("line "):
        pasteboard.setString(String(command.dropFirst(5)), forType: .string)
    case "report":
        let data = try! JSONSerialization.data(withJSONObject: ["pasted": target.text, "pastes": target.pastes])
        print(String(decoding: data, as: UTF8.self))
        fflush(stdout)
    default:
        exit(0)
    }
}

if arguments.contains("--commands") {
    Thread.detachNewThread {
        while let line = readLine() { DispatchQueue.main.async { copy(line) } }
        exit(0)
    }
}
if arguments.contains("--window") {
    DispatchQueue.main.async {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(target)
        app.activate()
    }
}
app.run()

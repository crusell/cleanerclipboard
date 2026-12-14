// Copies on request, for `CleanerClipboard --bench-capture`, and has a text field that reports what was pasted into it.
//   --pasteboard <name>   copies to this named pasteboard instead of the general one
//   --commands            takes one command per line: text, rtf, image, file, link, concealed, report, quit
//   --window              shows the window with the text field
import AppKit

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
let field = NSTextField(frame: NSRect(x: 20, y: 40, width: 440, height: 40))
window.contentView?.addSubview(field)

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
    case "report":
        let data = try! JSONSerialization.data(withJSONObject: ["pasted": field.stringValue])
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
        app.activate()
    }
}
app.run()

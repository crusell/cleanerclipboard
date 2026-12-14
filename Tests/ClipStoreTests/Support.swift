import ClipCore
@testable import ClipStore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A throwaway folder; removed when the value is released.
final class TempFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "ClipStoreTests-\(UUID().uuidString)")
    var store: URL { url.appending(path: "CleanerClipboard") }
    deinit { try? FileManager.default.removeItem(at: url) }
}

let fixedKey = Data(repeating: 7, count: 32)

func text(_ s: String, source: String? = "com.example.editor") -> Capture {
    Capture(representations: [Representation(type: TypeFilter.plainText, data: Data(s.utf8))], source: source)
}

func added(_ insertion: Store.Insertion) -> Item? {
    if case .added(let item) = insertion { item } else { nil }
}

/// An image of noise in the given format, so it does not compress away.
func image(width: Int, height: Int, type: UTType = .png) -> Data {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    var generator = SystemRandomNumberGenerator()
    bytes.withUnsafeMutableBytes { raw in
        for i in stride(from: 0, to: raw.count - 7, by: 8) { raw.storeBytes(of: generator.next() as UInt64, toByteOffset: i, as: UInt64.self) }
    }
    let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}

/// Every byte of every file under the folder.
func allBytes(under folder: URL) throws -> [Data] {
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
    return try files.filter { !$0.hasDirectoryPath }.map { try Data(contentsOf: $0) }
}

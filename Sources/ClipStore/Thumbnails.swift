import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Small images for the rows, made once just after an image is stored.
enum Thumbnails {
    /// A 36 pt thumbnail on 1x and 2x displays.
    static let sizes = [72, 144]

    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// The image with its longest side at most `maxPixel`, in HEIC (or PNG when asked).
    static func make(_ data: Data, maxPixel: Int, type: UTType = .heic) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = thumbnail(source, maxPixel: maxPixel) else { return nil }
        return encode(image, type: type)
    }

    /// Thumbnails at each of `sizes`, decoding the image once: the smaller ones are scaled from the largest.
    static func make(_ data: Data) -> [Int: Data] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let largest = thumbnail(source, maxPixel: sizes.max()!) else { return [:] }
        var out: [Int: Data] = [:]
        for px in sizes {
            let scale = min(1, Double(px) / Double(max(largest.width, largest.height)))
            let width = max(1, Int((Double(largest.width) * scale).rounded())), height = max(1, Int((Double(largest.height) * scale).rounded()))
            var image = largest
            if scale < 1, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.interpolationQuality = .high
                context.draw(largest, in: CGRect(x: 0, y: 0, width: width, height: height))
                image = context.makeImage() ?? largest
            }
            out[px] = encode(image, type: .heic)
        }
        return out
    }

    private static func thumbnail(_ source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encode(_ image: CGImage, type: UTType) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

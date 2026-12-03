import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Image work for progress photos. Nothing here touches the main actor, so callers can run it detached.
nonisolated enum PhotoProcessing {
    /// Downscales to at most `maxPixels` on the long side, applying the EXIF orientation, and re-encodes as JPEG.
    /// Nil if the data isn't an image. Never upscales.
    static func prepare(_ data: Data, maxPixels: Int = 1600, quality: CGFloat = 0.82) -> Data? {
        guard let image = thumbnail(data, maxPixels: maxPixels) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// A decoded image no larger than `maxPixels` on its long side, ready to draw.
    static func decoded(_ data: Data, maxPixels: Int) -> UIImage? {
        thumbnail(data, maxPixels: maxPixels).map { UIImage(cgImage: $0) }
    }

    /// The oriented, downscaled, fully decoded image. Never larger than the original.
    private static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        // A multi-image file (HEIF) can have a primary image that isn't the first one.
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(maxPixels, max(width, height))),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }
}

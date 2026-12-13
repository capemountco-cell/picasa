import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Stores full-resolution images and videos as files in Application Support and
/// serves downsampled thumbnails from a memory cache.
final class ImageStore {
    static let shared = ImageStore()

    let directory: URL
    private let thumbCache = NSCache<NSString, UIImage>()
    private let fm = FileManager.default

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("Picasa/Media", isDirectory: true)
        }
        try? fm.createDirectory(at: self.directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        var dir = self.directory
        try? dir.setResourceValues(values)
        thumbCache.countLimit = 400
    }

    func url(for file: String) -> URL { directory.appendingPathComponent(file) }

    func exists(_ file: String) -> Bool { fm.fileExists(atPath: url(for: file).path) }

    /// Writes JPEG data and returns the new file name.
    @discardableResult
    func saveJPEG(_ image: UIImage, quality: CGFloat = 0.92) throws -> String {
        guard let data = image.jpegData(compressionQuality: quality) else { throw StoreError.encodingFailed }
        return try save(data: data, ext: "jpg")
    }

    @discardableResult
    func save(data: Data, ext: String) throws -> String {
        let name = "\(UUID().uuidString).\(ext)"
        try data.write(to: url(for: name), options: .atomic)
        return name
    }

    func data(for file: String) -> Data? { try? Data(contentsOf: url(for: file)) }

    func image(for file: String) -> UIImage? {
        guard let data = data(for: file) else { return nil }
        return UIImage(data: data)
    }

    /// Downsampled image whose longest side is at most `maxPixel`.
    func thumbnail(for file: String, maxPixel: CGFloat = 600) -> UIImage? {
        let key = "\(file)#\(Int(maxPixel))" as NSString
        if let hit = thumbCache.object(forKey: key) { return hit }
        guard let image = Self.downsample(url: url(for: file), maxPixel: maxPixel) else { return nil }
        thumbCache.setObject(image, forKey: key)
        return image
    }

    func delete(_ file: String?) {
        guard let file, !file.isEmpty else { return }
        try? fm.removeItem(at: url(for: file))
        thumbCache.removeAllObjects()
    }

    /// Total bytes used by the media folder.
    func usedBytes() -> Int64 {
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return items.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    static func downsample(url: URL, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    static func downsample(data: Data, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    private static func downsample(source: CGImageSource, maxPixel: CGFloat) -> UIImage? {
        let opts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts) else { return nil }
        return UIImage(cgImage: cg)
    }

    enum StoreError: Error { case encodingFailed }
}

extension UIImage {
    /// Redraws the image so `imageOrientation` is `.up` and the scale is 1.
    func normalizedUp() -> UIImage {
        if imageOrientation == .up, scale == 1 { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: pixelSize))
        }
    }

    /// Scales down (never up) so the longest side is at most `maxDimension` pixels.
    func resized(maxDimension: CGFloat) -> UIImage {
        let w = size.width * scale, h = size.height * scale
        let longest = max(w, h)
        guard longest > maxDimension, longest > 0 else { return normalizedUp() }
        let factor = maxDimension / longest
        let target = CGSize(width: (w * factor).rounded(), height: (h * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    var pixelSize: CGSize { CGSize(width: size.width * scale, height: size.height * scale) }
}

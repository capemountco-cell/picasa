import UIKit
import Vision

/// Finds faces in photos to make round avatars for tagged people.
enum FaceCropper {
    /// Normalized face rectangles (origin top-left), left to right.
    static func faces(in image: UIImage) -> [CGRect] {
        let up = image.normalizedUp()
        guard let cg = up.cgImage else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        return (request.results ?? [])
            .map { CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
            .sorted { $0.minX < $1.minX }
    }

    /// Square crop around a normalized face rect, padded so the whole head shows.
    static func crop(_ image: UIImage, face: CGRect, size: CGFloat = 256) -> UIImage? {
        let up = image.normalizedUp()
        let w = up.pixelSize.width, h = up.pixelSize.height
        let side = max(face.width * w, face.height * h) * 1.9
        let cx = face.midX * w, cy = face.midY * h
        var rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        rect = rect.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard rect.width > 8, let cg = up.cgImage?.cropping(to: rect.integral) else { return nil }
        return UIImage(cgImage: cg).resized(maxDimension: size)
    }

    /// Saves an avatar for the `index`-th face in the photo (if any) and returns its file.
    static func avatar(from photo: PhotoItem, index: Int) -> String? {
        guard let image = ImageStore.shared.thumbnail(for: photo.currentFile, maxPixel: 1400) else { return nil }
        let found = faces(in: image)
        guard !found.isEmpty else { return nil }
        let face = found[min(max(0, index), found.count - 1)]
        guard let crop = crop(image, face: face) else { return nil }
        return try? ImageStore.shared.saveJPEG(crop, quality: 0.85)
    }
}

import CoreImage
import UIKit
import Vision

/// Finds the edges of a printed photo in an image.
enum RectangleDetector {
    /// Detects the most prominent rectangle. Returns a normalized, top-left-origin quad.
    static func detect(in image: CIImage, orientation: CGImagePropertyOrientation = .up,
                       minimumSize: Float = 0.2) -> (quad: Quad, confidence: Float)? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = minimumSize
        request.quadratureTolerance = 28
        request.minimumConfidence = 0.6
        request.maximumObservations = 1
        let handler = VNImageRequestHandler(ciImage: image, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let r = request.results?.first else { return nil }
        let quad = Quad(visionTopLeft: r.topLeft, topRight: r.topRight, bottomRight: r.bottomRight, bottomLeft: r.bottomLeft)
        guard quad.isConvex, quad.area > 0.04 else { return nil }
        return (quad, r.confidence)
    }

    static func detect(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> Quad? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.2
        request.quadratureTolerance = 28
        request.minimumConfidence = 0.65
        request.maximumObservations = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        try? handler.perform([request])
        guard let r = request.results?.first else { return nil }
        let quad = Quad(visionTopLeft: r.topLeft, topRight: r.topRight, bottomRight: r.bottomRight, bottomLeft: r.bottomLeft)
        return quad.isConvex ? quad : nil
    }
}

/// Merges several shots of the same print into one clean copy without glare.
///
/// Each shot is flattened, scaled to the first shot's size and aligned with a
/// translational registration. Glare is the brightest, least-saturated part of a
/// shot and moves when the phone moves, so for pixels that are glare in the base
/// shot we take the darkest value across all shots; elsewhere the base is kept.
enum GlareMerger {
    static func merge(_ shots: [CIImage], align: Bool = true, processor: ImageProcessor = .shared) -> CIImage? {
        guard let base = shots.first else { return nil }
        let extent = base.extent
        guard shots.count > 1 else { return base }

        var aligned: [CIImage] = [base]
        for shot in shots.dropFirst() {
            let sx = extent.width / max(1, shot.extent.width)
            let sy = extent.height / max(1, shot.extent.height)
            var s = shot.transformed(by: CGAffineTransform(translationX: -shot.extent.minX, y: -shot.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            if align, let t = translation(from: s, to: base) {
                s = s.transformed(by: t)
            }
            aligned.append(s.clampedToExtent().cropped(to: extent))
        }

        var darkest = aligned[0]
        for s in aligned.dropFirst() {
            darkest = s.applyingFilter("CIDarkenBlendMode", parameters: [kCIInputBackgroundImageKey: darkest])
        }
        let mask = glareMask(base)
        return darkest
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
            .cropped(to: extent)
    }

    /// White where the image is near-white (specular glare), black elsewhere, softly feathered.
    static func glareMask(_ image: CIImage, threshold: CGFloat = 0.82) -> CIImage {
        let gain: CGFloat = 10
        let w = gain
        return image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.299 * w, y: 0.587 * w, z: 0.114 * w, w: 0),
                "inputGVector": CIVector(x: 0.299 * w, y: 0.587 * w, z: 0.114 * w, w: 0),
                "inputBVector": CIVector(x: 0.299 * w, y: 0.587 * w, z: 0.114 * w, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: -threshold * gain, y: -threshold * gain, z: -threshold * gain, w: 0),
            ])
            .applyingFilter("CIColorClamp")
            .clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(2, image.extent.width / 250)])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(2, image.extent.width / 200)])
            .cropped(to: image.extent)
    }

    /// Fraction of the image covered by glare (0...1).
    static func glareCoverage(_ image: CIImage, processor: ImageProcessor = .shared) -> Double {
        let m = glareMask(image)
        return Double(processor.averageColor(m)[0])
    }

    private static func translation(from moving: CIImage, to reference: CIImage) -> CGAffineTransform? {
        let request = VNTranslationalImageRegistrationRequest(targetedCIImage: moving, options: [:])
        let handler = VNImageRequestHandler(ciImage: reference, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let obs = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        let t = obs.alignmentTransform
        // Ignore implausible jumps (alignment failure).
        if abs(t.tx) > reference.extent.width * 0.15 || abs(t.ty) > reference.extent.height * 0.15 { return nil }
        return t
    }
}

/// Turns a captured camera frame into a cropped, flattened scan.
enum ScanPipeline {
    struct Result {
        let image: UIImage
        let quad: Quad
        let detected: Bool
    }

    /// Detects the photo edges (or uses `hint`), flattens and returns the crop.
    static func process(_ photo: UIImage, hint: Quad? = nil, autoCrop: Bool = true,
                        processor: ImageProcessor = .shared) -> Result {
        let up = photo.normalizedUp()
        guard let ci = ImageProcessor.ciImage(up) else { return Result(image: up, quad: .full, detected: false) }
        guard autoCrop else { return Result(image: up, quad: .full, detected: false) }
        var quad: Quad? = RectangleDetector.detect(in: ci)?.quad
        var detected = quad != nil
        if quad == nil, let hint, hint.area > 0.05 {
            quad = hint
            detected = true
        }
        guard let q = quad else { return Result(image: up, quad: .full, detected: false) }
        let flat = processor.perspectiveCorrect(ci, quad: q)
        let image = processor.render(flat) ?? up
        return Result(image: image, quad: q, detected: detected)
    }

    /// Crops `photo` with a user-adjusted quad.
    static func crop(_ photo: UIImage, quad: Quad, processor: ImageProcessor = .shared) -> UIImage {
        let up = photo.normalizedUp()
        guard let ci = ImageProcessor.ciImage(up) else { return up }
        return processor.render(processor.perspectiveCorrect(ci, quad: quad)) ?? up
    }

    /// Glare-free merge of several shots of the same print.
    static func mergeGlareFree(_ shots: [UIImage], processor: ImageProcessor = .shared) -> Result? {
        var flattened: [CIImage] = []
        var firstQuad: Quad = .full
        var detected = false
        for (i, shot) in shots.enumerated() {
            let up = shot.normalizedUp().resized(maxDimension: 3000)
            guard let ci = ImageProcessor.ciImage(up) else { continue }
            if let found = RectangleDetector.detect(in: ci) {
                if i == 0 { firstQuad = found.quad; detected = true }
                flattened.append(processor.perspectiveCorrect(ci, quad: found.quad))
            } else if i == 0 {
                flattened.append(ci)
            }
        }
        guard let merged = GlareMerger.merge(flattened, processor: processor),
              let image = processor.render(merged) else { return nil }
        return Result(image: image, quad: firstQuad, detected: detected)
    }
}

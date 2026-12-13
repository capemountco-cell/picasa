import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Manual light & colour adjustments. Every value is 0 when untouched.
struct Adjustments: Equatable, Codable {
    var exposure: Double = 0     // -1...1
    var contrast: Double = 0     // -1...1
    var saturation: Double = 0   // -1...1
    var warmth: Double = 0       // -1...1
    var highlights: Double = 0   // -1...0 (recover)
    var shadows: Double = 0      // -1...1
    var fadedColor: Double = 0   // 0...1 (bring back faded colour)
    var sharpness: Double = 0    // 0...1

    var isIdentity: Bool { self == Adjustments() }
}

/// Finishing looks offered after colorizing (chips under the photo).
enum ColorPalette: String, CaseIterable, Identifiable {
    case natural, vivid, brilliant, bold, warm
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// On-device photo processing with Core Image. Used for instant tools and as the
/// offline fallback for the AI tools.
final class ImageProcessor {
    static let shared = ImageProcessor()

    let context: CIContext

    init() {
        context = CIContext(options: [.cacheIntermediates: false,
                                      .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    }

    // MARK: Rendering

    func render(_ image: CIImage) -> UIImage? {
        let extent = image.extent.integral
        guard !extent.isInfinite, extent.width > 0, extent.height > 0,
              let cg = context.createCGImage(image, from: extent, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func ciImage(_ image: UIImage) -> CIImage? {
        let up = image.normalizedUp()
        if let cg = up.cgImage { return CIImage(cgImage: cg) }
        return CIImage(image: up)
    }

    /// Average colour of an image as RGBA in 0...1.
    func averageColor(_ image: CIImage, in rect: CGRect? = nil) -> [Float] {
        let region = rect ?? image.extent
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: region)])
        var px = [Float](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }

    func averageLuminance(_ image: CIImage) -> Double {
        let c = averageColor(image)
        return Double(0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2])
    }

    /// Reads one pixel (RGBA 0...1). Used by tests and the glare detector.
    func pixel(_ image: CIImage, at point: CGPoint) -> [Float] {
        var px = [Float](repeating: 0, count: 4)
        let shifted = image.transformed(by: CGAffineTransform(translationX: -point.x, y: -point.y))
        context.render(shifted, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }

    // MARK: Adjustments

    func apply(_ a: Adjustments, to input: CIImage) -> CIImage {
        guard !a.isIdentity else { return input }
        var img = input
        if a.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure * 1.5])
        }
        if a.highlights != 0 || a.shadows != 0 {
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + min(0, a.highlights) * 0.8,
                "inputShadowAmount": a.shadows,
            ])
        }
        if a.contrast != 0 || a.saturation != 0 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + a.contrast * 0.5,
                kCIInputSaturationKey: max(0, 1 + a.saturation),
                kCIInputBrightnessKey: 0,
            ])
        }
        if a.fadedColor > 0 {
            img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": a.fadedColor * 0.9])
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + a.fadedColor * 0.15, kCIInputSaturationKey: 1 + a.fadedColor * 0.2, kCIInputBrightnessKey: 0,
            ])
        }
        if a.warmth != 0 {
            img = warmth(img, amount: a.warmth)
        }
        if a.sharpness > 0 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness * 0.8, kCIInputRadiusKey: 1.6])
        }
        return img.cropped(to: input.extent)
    }

    /// Positive values warm the image (more red, less blue).
    func warmth(_ image: CIImage, amount: Double) -> CIImage {
        let k = CGFloat(amount) * 0.12
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + k, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 + k * 0.25, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - k, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    func palette(_ palette: ColorPalette, on image: CIImage) -> CIImage {
        var a = Adjustments()
        switch palette {
        case .natural: return image
        case .vivid: a.fadedColor = 0.7; a.saturation = 0.1
        case .brilliant: a.exposure = 0.08; a.contrast = 0.12; a.fadedColor = 0.4
        case .bold: a.saturation = 0.35; a.contrast = 0.25
        case .warm: a.warmth = 0.6; a.fadedColor = 0.2
        }
        return apply(a, to: image)
    }

    // MARK: Tools

    func denoise(_ image: CIImage) -> CIImage {
        image.clampedToExtent()
            .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.025, "inputSharpness": 0.45])
            .cropped(to: image.extent)
    }

    func sharpen(_ image: CIImage, amount: Double = 0.6) -> CIImage {
        let radius = max(1.5, min(image.extent.width, image.extent.height) / 900)
        return image.clampedToExtent()
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: radius * 1.6, kCIInputIntensityKey: amount])
            .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: amount * 0.5])
            .cropped(to: image.extent)
    }

    /// Brightens dark scans: lifts shadows and exposure based on how dark the photo is.
    func lighten(_ image: CIImage) -> CIImage {
        let luma = averageLuminance(image)
        let ev = max(0, min(1.2, (0.5 - luma) * 2.4))
        var out = image
        if ev > 0.02 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
        out = out.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputHighlightAmount": 0.85, "inputShadowAmount": 0.55])
        out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.2])
        return out.cropped(to: image.extent)
    }

    /// Core Image's own auto-enhance (levels, contrast, vibrance), red-eye off.
    func autoAdjust(_ image: CIImage) -> CIImage {
        var out = image
        for filter in image.autoAdjustmentFilters(options: [.redEye: false]) {
            filter.setValue(out, forKey: kCIInputImageKey)
            if let o = filter.outputImage { out = o }
        }
        return out.cropped(to: image.extent)
    }

    /// One-tap on-device enhance: auto levels, clean grain, crisp details.
    func enhance(_ image: CIImage) -> CIImage {
        sharpen(denoise(autoAdjust(image)), amount: 0.5)
    }

    /// Removes thin scratches, dust and hairline cracks.
    ///
    /// A morphological closing (removes thin dark lines) followed by an opening
    /// (removes thin bright lines) gives a "clean" reference. Only pixels that
    /// differ strongly from that reference — the defects — are replaced, so
    /// the rest of the photo keeps its original detail.
    func descratch(_ input: CIImage, threshold: Double = 0.06) -> CIImage {
        let extent = input.extent
        let clamped = input.clampedToExtent()
        let r = max(1.5, min(extent.width, extent.height) / 700)
        let closed = clamped
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: r])
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
        let clean = closed
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: r])
            .applyingFilter("CIMedianFilter")
        let diff = clamped.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: clean])
        let gain: CGFloat = 14
        let bias = -CGFloat(threshold) * gain
        let mask = diff
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain / 3, y: gain / 3, z: gain / 3, w: 0),
                "inputGVector": CIVector(x: gain / 3, y: gain / 3, z: gain / 3, w: 0),
                "inputBVector": CIVector(x: gain / 3, y: gain / 3, z: gain / 3, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 1.0])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.8])
        return clean
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clamped, kCIInputMaskImageKey: mask])
            .cropped(to: extent)
    }

    /// High-quality on-device upscale (Lanczos + gentle sharpening).
    func upscale(_ image: CIImage, factor: CGFloat = 2) -> CIImage {
        let scaled = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: factor, kCIInputAspectRatioKey: 1])
        return sharpen(scaled, amount: 0.35)
    }

    /// Full on-device restoration pipeline (used when the AI service is unreachable).
    func restore(_ image: CIImage) -> CIImage {
        enhance(descratch(image))
    }

    func grayscale(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIPhotoEffectMono")
    }

    // MARK: Geometry

    /// Flattens the photo inside `quad` (normalized, origin top-left).
    func perspectiveCorrect(_ image: CIImage, quad: Quad) -> CIImage {
        let e = image.extent
        func ci(_ p: CGPoint) -> CIVector {
            CIVector(x: e.minX + p.x * e.width, y: e.minY + (1 - p.y) * e.height)
        }
        if quad == .full { return image }
        let out = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": ci(quad.topLeft),
            "inputTopRight": ci(quad.topRight),
            "inputBottomRight": ci(quad.bottomRight),
            "inputBottomLeft": ci(quad.bottomLeft),
        ])
        return out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
    }

    func rotate(_ image: UIImage, clockwise: Bool = true) -> UIImage {
        let up = image.normalizedUp()
        guard let ci = Self.ciImage(up) else { return up }
        let oriented = ci.oriented(clockwise ? .right : .left)
        let moved = oriented.transformed(by: CGAffineTransform(translationX: -oriented.extent.minX, y: -oriented.extent.minY))
        return render(moved) ?? up
    }
}

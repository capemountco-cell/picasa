import CoreImage
import XCTest
@testable import Picasa

final class ImageProcessingTests: XCTestCase {
    let p = ImageProcessor.shared

    private func solid(_ gray: CGFloat, size: CGFloat = 200) -> CIImage {
        CIImage(color: CIColor(red: gray, green: gray, blue: gray)).cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    private func patch(_ gray: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: gray, green: gray, blue: gray)).cropped(to: rect)
    }

    func testIdentityAdjustmentsReturnSameImage() {
        let img = solid(0.5)
        let out = p.apply(Adjustments(), to: img)
        XCTAssertEqual(p.pixel(out, at: CGPoint(x: 10, y: 10))[0], p.pixel(img, at: CGPoint(x: 10, y: 10))[0], accuracy: 0.01)
        XCTAssertTrue(Adjustments().isIdentity)
    }

    func testExposureBrightens() {
        var a = Adjustments()
        a.exposure = 0.5
        let out = p.apply(a, to: solid(0.3))
        XCTAssertGreaterThan(p.pixel(out, at: CGPoint(x: 50, y: 50))[0], 0.35)
        XCTAssertEqual(out.extent, solid(0.3).extent)
    }

    func testWarmthShiftsRedAndBlue() {
        let out = p.warmth(solid(0.5), amount: 1)
        let px = p.pixel(out, at: CGPoint(x: 20, y: 20))
        XCTAssertGreaterThan(px[0], px[2], "warmer means more red than blue")
    }

    func testDescratchRemovesThinBrightLine() {
        let base = solid(0.4)
        let scratched = patch(1.0, CGRect(x: 100, y: 0, width: 1, height: 200)).composited(over: base)
        XCTAssertGreaterThan(p.pixel(scratched, at: CGPoint(x: 100, y: 100))[0], 0.9)
        let healed = p.descratch(scratched)
        XCTAssertLessThan(p.pixel(healed, at: CGPoint(x: 100, y: 100))[0], 0.6)
        // Untouched areas stay the same.
        XCTAssertEqual(p.pixel(healed, at: CGPoint(x: 30, y: 30))[0], 0.4, accuracy: 0.05)
        XCTAssertEqual(healed.extent, base.extent)
    }

    func testDescratchRemovesThinDarkCrack() {
        let base = solid(0.7)
        let cracked = patch(0.05, CGRect(x: 0, y: 80, width: 200, height: 1)).composited(over: base)
        let healed = p.descratch(cracked)
        XCTAssertGreaterThan(p.pixel(healed, at: CGPoint(x: 120, y: 80))[0], 0.5)
    }

    func testGlareMergerTakesCleanPixelsFromOtherShot() {
        let shot1 = patch(1.0, CGRect(x: 40, y: 40, width: 40, height: 40)).composited(over: solid(0.35))
        let shot2 = patch(1.0, CGRect(x: 130, y: 130, width: 40, height: 40)).composited(over: solid(0.35))
        let merged = GlareMerger.merge([shot1, shot2], align: false)!
        XCTAssertLessThan(p.pixel(merged, at: CGPoint(x: 60, y: 60))[0], 0.5, "glare in shot 1 replaced from shot 2")
        XCTAssertEqual(p.pixel(merged, at: CGPoint(x: 10, y: 10))[0], 0.35, accuracy: 0.05)
        XCTAssertEqual(merged.extent, shot1.extent)
    }

    func testGlareMaskCoverage() {
        XCTAssertLessThan(GlareMerger.glareCoverage(solid(0.3)), 0.01)
        XCTAssertGreaterThan(GlareMerger.glareCoverage(solid(0.98)), 0.9)
    }

    func testGlareMergerHandlesSingleShot() {
        let one = solid(0.5)
        XCTAssertEqual(GlareMerger.merge([one])?.extent, one.extent)
        XCTAssertNil(GlareMerger.merge([]))
    }

    func testPerspectiveCorrectCropsToQuad() {
        let img = solid(0.5, size: 400)
        let q = Quad(topLeft: CGPoint(x: 0.25, y: 0.25), topRight: CGPoint(x: 0.75, y: 0.25),
                     bottomRight: CGPoint(x: 0.75, y: 0.75), bottomLeft: CGPoint(x: 0.25, y: 0.75))
        let out = p.perspectiveCorrect(img, quad: q)
        XCTAssertEqual(out.extent.width, 200, accuracy: 2)
        XCTAssertEqual(out.extent.height, 200, accuracy: 2)
        XCTAssertEqual(out.extent.origin, .zero)
    }

    func testLightenBrightensDarkPhoto() {
        let dark = solid(0.12)
        XCTAssertGreaterThan(p.averageLuminance(p.lighten(dark)), p.averageLuminance(dark) + 0.05)
    }

    func testUpscaleDoublesSize() {
        let out = p.upscale(solid(0.5, size: 100), factor: 2)
        XCTAssertEqual(out.extent.width, 200, accuracy: 1)
    }

    func testNaturalPaletteIsUnchanged() {
        let img = solid(0.5)
        XCTAssertEqual(p.palette(.natural, on: img).extent, img.extent)
        let bold = p.palette(.bold, on: img)
        XCTAssertEqual(bold.extent, img.extent)
    }

    func testRenderAndRotate() {
        let ui = p.render(patch(0.5, CGRect(x: 0, y: 0, width: 120, height: 60)))!
        XCTAssertEqual(ui.pixelSize, CGSize(width: 120, height: 60))
        let rotated = p.rotate(ui)
        XCTAssertEqual(rotated.pixelSize, CGSize(width: 60, height: 120))
    }

    func testResizedNeverUpscales() {
        let ui = p.render(solid(0.5, size: 100))!
        XCTAssertEqual(ui.resized(maxDimension: 50).pixelSize, CGSize(width: 50, height: 50))
        XCTAssertEqual(ui.resized(maxDimension: 500).pixelSize, CGSize(width: 100, height: 100))
    }

    func testScanPipelineWithoutAutoCropKeepsImage() {
        let ui = p.render(solid(0.5, size: 100))!
        let r = ScanPipeline.process(ui, autoCrop: false)
        XCTAssertEqual(r.quad, .full)
        XCTAssertFalse(r.detected)
        XCTAssertEqual(r.image.pixelSize, ui.pixelSize)
    }

    func testScanPipelineUsesHintWhenNothingDetected() {
        let ui = p.render(solid(0.5, size: 400))!
        let hint = Quad(topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.6, y: 0.1),
                        bottomRight: CGPoint(x: 0.6, y: 0.6), bottomLeft: CGPoint(x: 0.1, y: 0.6))
        let r = ScanPipeline.process(ui, hint: hint)
        XCTAssertTrue(r.detected)
        XCTAssertEqual(r.image.pixelSize.width, 200, accuracy: 3)
    }
}

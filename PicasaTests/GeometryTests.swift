import XCTest
@testable import Picasa

final class GeometryTests: XCTestCase {
    func testOrderedSortsCornersRegardlessOfInputOrder() {
        let pts = [CGPoint(x: 0.9, y: 0.85), CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.12, y: 0.9), CGPoint(x: 0.88, y: 0.12)]
        let q = Quad.ordered(from: pts)
        XCTAssertEqual(q.topLeft, CGPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(q.topRight, CGPoint(x: 0.88, y: 0.12))
        XCTAssertEqual(q.bottomRight, CGPoint(x: 0.9, y: 0.85))
        XCTAssertEqual(q.bottomLeft, CGPoint(x: 0.12, y: 0.9))
    }

    func testVisionCoordinatesAreFlipped() {
        // Vision: origin bottom-left. A print in the top half of the frame.
        let q = Quad(visionTopLeft: CGPoint(x: 0.2, y: 0.9), topRight: CGPoint(x: 0.8, y: 0.9),
                     bottomRight: CGPoint(x: 0.8, y: 0.6), bottomLeft: CGPoint(x: 0.2, y: 0.6))
        XCTAssertEqual(q.topLeft.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(q.topLeft.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(q.bottomRight.y, 0.4, accuracy: 1e-9)
    }

    func testAreaOfFullQuadIsOne() {
        XCTAssertEqual(Quad.full.area, 1, accuracy: 1e-9)
        XCTAssertEqual(Quad.inset.area, 0.84 * 0.84, accuracy: 1e-9)
    }

    func testConvexity() {
        XCTAssertTrue(Quad.full.isConvex)
        let bowtie = Quad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 1, y: 1),
                          bottomRight: CGPoint(x: 1, y: 0), bottomLeft: CGPoint(x: 0, y: 1))
        XCTAssertFalse(bowtie.isConvex)
    }

    func testOutputSizeUsesAverageEdges() {
        let q = Quad(topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.6, y: 0.1),
                     bottomRight: CGPoint(x: 0.6, y: 0.9), bottomLeft: CGPoint(x: 0.1, y: 0.9))
        let size = q.outputSize(for: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(size.width, 500)
        XCTAssertEqual(size.height, 800)
    }

    func testMaxCornerDistance() {
        var moved = Quad.full
        moved.bottomRight = CGPoint(x: 0.7, y: 0.6)
        XCTAssertEqual(Quad.full.maxCornerDistance(to: moved), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Quad.full.maxCornerDistance(to: .full), 0)
    }

    func testRotateClockwiseTwiceMirrorsPoints() {
        let q = Quad(topLeft: CGPoint(x: 0.1, y: 0.2), topRight: CGPoint(x: 0.7, y: 0.2),
                     bottomRight: CGPoint(x: 0.7, y: 0.9), bottomLeft: CGPoint(x: 0.1, y: 0.9))
        let r = q.rotatedClockwise().rotatedClockwise()
        XCTAssertEqual(r.topLeft.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.topLeft.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r.area, q.area, accuracy: 1e-9)
    }

    func testClampedKeepsPointsInUnitSquare() {
        let q = Quad(topLeft: CGPoint(x: -0.2, y: -1), topRight: CGPoint(x: 1.5, y: 0),
                     bottomRight: CGPoint(x: 1, y: 2), bottomLeft: CGPoint(x: 0, y: 1)).clamped()
        for p in q.points {
            XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y))
        }
    }

    func testAspectFillMapping() {
        // 1000×2000 image filling a 500×500 view: scale 0.5 → 500×1000, cropped 250 top and bottom.
        let p = PreviewMapping.aspectFill(CGPoint(x: 0.5, y: 0.5), imageSize: CGSize(width: 1000, height: 2000),
                                          viewSize: CGSize(width: 500, height: 500))
        XCTAssertEqual(p, CGPoint(x: 250, y: 250))
        let top = PreviewMapping.aspectFill(CGPoint(x: 0, y: 0.25), imageSize: CGSize(width: 1000, height: 2000),
                                            viewSize: CGSize(width: 500, height: 500))
        XCTAssertEqual(top, CGPoint(x: 0, y: 0))
    }

    func testAspectFitRectCentersImage() {
        let r = PreviewMapping.aspectFitRect(imageSize: CGSize(width: 400, height: 200), in: CGSize(width: 200, height: 200))
        XCTAssertEqual(r, CGRect(x: 0, y: 50, width: 200, height: 100))
        let p = PreviewMapping.aspectFit(CGPoint(x: 1, y: 1), imageSize: CGSize(width: 400, height: 200), viewSize: CGSize(width: 200, height: 200))
        XCTAssertEqual(p, CGPoint(x: 200, y: 150))
    }
}

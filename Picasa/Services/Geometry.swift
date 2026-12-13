import CoreGraphics
import Foundation

/// A quadrilateral in normalized image coordinates (0...1, origin top-left, y down).
struct Quad: Equatable, Codable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    static let full = Quad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 1, y: 0),
                           bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))

    /// A slightly inset default used when no photo edge is found.
    static let inset = Quad(topLeft: CGPoint(x: 0.08, y: 0.08), topRight: CGPoint(x: 0.92, y: 0.08),
                            bottomRight: CGPoint(x: 0.92, y: 0.92), bottomLeft: CGPoint(x: 0.08, y: 0.92))

    var points: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// Builds a quad from Vision's normalized corners (origin bottom-left).
    init(visionTopLeft tl: CGPoint, topRight tr: CGPoint, bottomRight br: CGPoint, bottomLeft bl: CGPoint) {
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
        self = Quad.ordered(from: [flip(tl), flip(tr), flip(br), flip(bl)])
    }

    /// Orders four arbitrary points into TL, TR, BR, BL.
    static func ordered(from pts: [CGPoint]) -> Quad {
        precondition(pts.count == 4, "a quad needs four points")
        // TL has the smallest x+y, BR the largest; TR the largest x-y, BL the smallest.
        let tl = pts.min { $0.x + $0.y < $1.x + $1.y }!
        let br = pts.max { $0.x + $0.y < $1.x + $1.y }!
        let rest = pts.filter { $0 != tl && $0 != br }
        if rest.count == 2 {
            let tr = rest.max { $0.x - $0.y < $1.x - $1.y }!
            let bl = rest.min { $0.x - $0.y < $1.x - $1.y }!
            return Quad(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl)
        }
        let tr = pts.max { $0.x - $0.y < $1.x - $1.y }!
        let bl = pts.min { $0.x - $0.y < $1.x - $1.y }!
        return Quad(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl)
    }

    /// Area in normalized units (shoelace formula).
    var area: CGFloat {
        let p = points
        var sum: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Largest distance between corresponding corners.
    func maxCornerDistance(to other: Quad) -> CGFloat {
        zip(points, other.points).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
    }

    var isConvex: Bool {
        let p = points
        var sign: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) < 1e-9 { return false }
            if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
        }
        return true
    }

    /// Corner points in pixel space for an image of `size` (origin top-left).
    func pixelPoints(in size: CGSize) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
    }

    /// Size of the flattened output, from average opposite edge lengths.
    func outputSize(for imageSize: CGSize) -> CGSize {
        let p = pixelPoints(in: imageSize)
        func d(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        let width = (d(p[0], p[1]) + d(p[3], p[2])) / 2
        let height = (d(p[0], p[3]) + d(p[1], p[2])) / 2
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// Clamps all corners into the unit square.
    func clamped() -> Quad {
        func c(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }
        return Quad(topLeft: c(topLeft), topRight: c(topRight), bottomRight: c(bottomRight), bottomLeft: c(bottomLeft))
    }

    /// The same quad after rotating the image 90° clockwise.
    func rotatedClockwise() -> Quad {
        func r(_ p: CGPoint) -> CGPoint { CGPoint(x: 1 - p.y, y: p.x) }
        return Quad.ordered(from: points.map(r))
    }
}

enum PreviewMapping {
    /// Maps a normalized point of an upright image shown with aspect-fill into view coordinates.
    static func aspectFill(_ p: CGPoint, imageSize: CGSize, viewSize: CGSize) -> CGPoint {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = max(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let drawn = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let offset = CGPoint(x: (viewSize.width - drawn.width) / 2, y: (viewSize.height - drawn.height) / 2)
        return CGPoint(x: p.x * drawn.width + offset.x, y: p.y * drawn.height + offset.y)
    }

    /// Maps a normalized point of an image shown with aspect-fit into view coordinates.
    static func aspectFit(_ p: CGPoint, imageSize: CGSize, viewSize: CGSize) -> CGPoint {
        let rect = aspectFitRect(imageSize: imageSize, in: viewSize)
        return CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
    }

    static func aspectFitRect(imageSize: CGSize, in viewSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (viewSize.width - size.width) / 2, y: (viewSize.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

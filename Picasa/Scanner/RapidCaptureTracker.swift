import CoreGraphics
import Foundation

/// A tiny grayscale signature of a camera frame (e.g. 16×16 luminance, 0...1).
/// Used to tell when a *new* print has been laid down in the same spot.
struct FrameFingerprint: Equatable {
    var values: [Float]

    /// Mean absolute difference (0...1). Returns 1 when sizes differ.
    func distance(to other: FrameFingerprint) -> Float {
        guard values.count == other.values.count, !values.isEmpty else { return 1 }
        var sum: Float = 0
        for i in values.indices { sum += abs(values[i] - other.values[i]) }
        return sum / Float(values.count)
    }
}

/// Decides when Rapid Capture should fire, frame by frame.
///
/// 1. **Searching**: wait for a photo-shaped rectangle.
/// 2. **Settling**: the rectangle and the frame content must hold still for `stableDuration`.
/// 3. **Capture**: fires once.
/// 4. **Waiting for next**: nothing fires until the scene clearly changes — the
///    print is removed (no rectangle for `goneDuration`), the rectangle moves a lot,
///    or the content changes (a new print placed on top of the stack).
///
/// This lets someone flip through a pile of prints without touching the phone.
final class RapidCaptureTracker {
    enum Phase: Equatable {
        case searching
        case settling(since: TimeInterval)
        case waitingForNext
    }

    struct Settings {
        var stableDuration: TimeInterval = 0.45
        var goneDuration: TimeInterval = 0.25
        var minArea: CGFloat = 0.06
        var stillCornerTolerance: CGFloat = 0.025
        var stillContentTolerance: Float = 0.035
        var movedCornerThreshold: CGFloat = 0.12
        var newContentThreshold: Float = 0.09
    }

    private(set) var phase: Phase = .searching
    let settings: Settings

    private var lastQuad: Quad?
    private var lastPrint: FrameFingerprint?
    private var capturedQuad: Quad?
    private var capturedPrint: FrameFingerprint?
    private var missingSince: TimeInterval?

    init(settings: Settings = Settings()) {
        self.settings = settings
    }

    /// Progress (0...1) of the current settle, for the on-screen ring.
    func settleProgress(at time: TimeInterval) -> Double {
        if case .settling(let since) = phase {
            return min(1, max(0, (time - since) / settings.stableDuration))
        }
        return 0
    }

    func reset() {
        phase = .searching
        lastQuad = nil
        lastPrint = nil
        capturedQuad = nil
        capturedPrint = nil
        missingSince = nil
    }

    /// Feed one analysed frame. Returns `true` exactly when a capture should fire.
    func update(quad: Quad?, fingerprint: FrameFingerprint?, at time: TimeInterval) -> Bool {
        let usable = quad.flatMap { $0.area >= settings.minArea && $0.isConvex ? $0 : nil }

        switch phase {
        case .waitingForNext:
            if sceneChanged(quad: usable, fingerprint: fingerprint, at: time) {
                capturedQuad = nil
                capturedPrint = nil
                phase = .searching
                return update(quad: quad, fingerprint: fingerprint, at: time)
            }
            return false

        case .searching:
            guard let q = usable else { remember(nil, fingerprint); return false }
            phase = .settling(since: time)
            remember(q, fingerprint)
            return false

        case .settling(let since):
            guard let q = usable else {
                phase = .searching
                remember(nil, fingerprint)
                return false
            }
            if !isStill(q, fingerprint) {
                phase = .settling(since: time)
                remember(q, fingerprint)
                return false
            }
            remember(q, fingerprint)
            if time - since >= settings.stableDuration {
                capturedQuad = q
                capturedPrint = fingerprint
                missingSince = nil
                phase = .waitingForNext
                return true
            }
            return false
        }
    }

    private func remember(_ q: Quad?, _ f: FrameFingerprint?) {
        lastQuad = q
        if let f { lastPrint = f }
    }

    private func isStill(_ q: Quad, _ f: FrameFingerprint?) -> Bool {
        if let last = lastQuad, q.maxCornerDistance(to: last) > settings.stillCornerTolerance { return false }
        if let f, let lp = lastPrint, f.distance(to: lp) > settings.stillContentTolerance { return false }
        return true
    }

    private func sceneChanged(quad: Quad?, fingerprint: FrameFingerprint?, at time: TimeInterval) -> Bool {
        guard let q = quad else {
            if missingSince == nil { missingSince = time }
            return time - (missingSince ?? time) >= settings.goneDuration
        }
        missingSince = nil
        if let cq = capturedQuad, q.maxCornerDistance(to: cq) > settings.movedCornerThreshold { return true }
        if let f = fingerprint, let cp = capturedPrint, f.distance(to: cp) > settings.newContentThreshold { return true }
        return false
    }
}

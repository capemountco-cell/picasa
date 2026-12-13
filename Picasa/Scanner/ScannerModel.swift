import Combine
import SwiftData
import SwiftUI
import UIKit

/// Drives the scanner: Rapid Capture, glare-free multi-shot and single shots.
@MainActor
final class ScannerModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case rapid, glareFree, single
        var id: String { rawValue }
        var label: String {
            switch self {
            case .rapid: return "Rapid"
            case .glareFree: return "Glare-free"
            case .single: return "Single"
            }
        }
        var hint: String {
            switch self {
            case .rapid: return "Lay photos down one after another — each one is captured automatically"
            case .glareFree: return "Tap the shutter, then slowly tilt your phone as the dots fill"
            case .single: return "Hold your phone above the photo and tap the shutter"
            }
        }
    }

    struct ReviewItem: Identifiable {
        let id = UUID()
        var original: UIImage
        var result: UIImage
        var quad: Quad
        var source: PhotoSource
    }

    @Published var mode: Mode = .rapid { didSet { modeChanged() } }
    @Published var rapidRunning = true { didSet { camera.rapidEnabled = mode == .rapid && rapidRunning } }
    @Published private(set) var capturedCount = 0
    @Published private(set) var processingCount = 0
    @Published private(set) var recent: [UIImage] = []
    @Published private(set) var glareShot: Int?
    @Published private(set) var isBusy = false
    @Published var review: ReviewItem?
    @Published var flash = false
    @Published var toast: String?

    let camera = CameraController()
    let batchID = UUID()
    private(set) var batchAlbum: Album?
    private var context: ModelContext?
    private var inFlight = 0
    private var cameraSink: AnyCancellable?

    var glareShotCount: Int {
        let n = UserDefaults.standard.integer(forKey: SettingsKey.glareShots)
        return n == 0 ? 5 : min(max(n, 3), 7)
    }

    init() {
        // Re-render the scanner when the camera's live state (edges, settle ring, torch) changes.
        cameraSink = camera.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        camera.onAutoCapture = { [weak self] in
            Task { @MainActor in self?.rapidCapture() }
        }
    }

    func attach(_ context: ModelContext) {
        self.context = context
    }

    func start() {
        camera.start()
        modeChanged()
    }

    func stop() {
        camera.rapidEnabled = false
        camera.stop()
    }

    private func modeChanged() {
        camera.rapidEnabled = mode == .rapid && rapidRunning
    }

    // MARK: Rapid Capture

    private func rapidCapture() {
        guard mode == .rapid, rapidRunning, inFlight < 3 else { return }
        let hint = camera.quad
        inFlight += 1
        processingCount += 1
        blink()
        Task {
            let photo = await camera.capture(fast: true)
            inFlight -= 1
            guard let photo else {
                processingCount -= 1
                return
            }
            await store(photo, hint: hint, source: .rapid)
        }
    }

    /// Manual shutter in Rapid mode (for prints the edge finder misses).
    func manualRapidShot() {
        let hint = camera.quad
        processingCount += 1
        blink()
        Task {
            guard let photo = await camera.capture(fast: true) else {
                processingCount -= 1
                return
            }
            await store(photo, hint: hint, source: .rapid)
        }
    }

    private func store(_ photo: UIImage, hint: Quad?, source: PhotoSource) async {
        let autoCrop = SettingsKey.bool(SettingsKey.autoCrop, default: true)
        let result = await Task.detached(priority: .userInitiated) {
            ScanPipeline.process(photo.resized(maxDimension: 4032), hint: hint, autoCrop: autoCrop)
        }.value
        processingCount -= 1
        guard let context else { return }
        do {
            let album = source == .rapid ? ensureBatchAlbum(context) : nil
            try LibraryService.addScan(result.image, source: source, context: context, batchID: batchID, album: album)
            capturedCount += 1
            pushRecent(result.image)
            haptic(.success)
        } catch {
            toast = "Couldn't save that scan."
        }
    }

    private func ensureBatchAlbum(_ context: ModelContext) -> Album? {
        guard SettingsKey.bool(SettingsKey.rapidToAlbum, default: true) else { return nil }
        if let batchAlbum { return batchAlbum }
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        let album = Album(name: "Scan session · \(f.string(from: .now))")
        context.insert(album)
        batchAlbum = album
        return album
    }

    // MARK: Single & glare-free

    func shutter() {
        switch mode {
        case .rapid: manualRapidShot()
        case .single: singleShot()
        case .glareFree: glareFreeShots()
        }
    }

    private func singleShot() {
        guard !isBusy else { return }
        isBusy = true
        let hint = camera.quad
        blink()
        Task {
            defer { isBusy = false }
            guard let photo = await camera.capture(fast: false) else { return }
            let autoCrop = SettingsKey.bool(SettingsKey.autoCrop, default: true)
            let result = await Task.detached(priority: .userInitiated) {
                (photo.normalizedUp(), ScanPipeline.process(photo, hint: hint, autoCrop: autoCrop))
            }.value
            review = ReviewItem(original: result.0, result: result.1.image, quad: result.1.quad, source: .single)
        }
    }

    private func glareFreeShots() {
        guard !isBusy else { return }
        isBusy = true
        let count = glareShotCount
        Task {
            var shots: [UIImage] = []
            for i in 0..<count {
                glareShot = i
                blink()
                if let s = await camera.capture(fast: true) { shots.append(s) }
                haptic(.light)
                if i < count - 1 { try? await Task.sleep(nanoseconds: 450_000_000) }
            }
            glareShot = nil
            guard !shots.isEmpty else {
                isBusy = false
                toast = "Couldn't take the shots. Try again."
                return
            }
            let merged = await Task.detached(priority: .userInitiated) { () -> (UIImage, ScanPipeline.Result?) in
                (shots[0].normalizedUp(), ScanPipeline.mergeGlareFree(shots))
            }.value
            isBusy = false
            if let r = merged.1 {
                review = ReviewItem(original: merged.0, result: r.image, quad: r.quad, source: .glareFree)
            } else {
                toast = "Couldn't merge the shots. Try again."
            }
        }
    }

    func keepReview(_ item: ReviewItem) {
        guard let context else { return }
        do {
            try LibraryService.addScan(item.result, source: item.source, context: context, batchID: batchID)
            capturedCount += 1
            pushRecent(item.result)
            haptic(.success)
        } catch {
            toast = "Couldn't save that scan."
        }
        review = nil
    }

    // MARK: Import

    func importImages(_ images: [UIImage]) async {
        guard let context, !images.isEmpty else { return }
        isBusy = true
        let autoCrop = SettingsKey.bool(SettingsKey.autoCrop, default: true)
        for img in images {
            let result = await Task.detached(priority: .userInitiated) {
                ScanPipeline.process(img.resized(maxDimension: 4032), autoCrop: autoCrop)
            }.value
            // Only use the crop when the found edge is a clear, sizeable print.
            let final = result.detected && result.quad.area > 0.2 && result.quad.area < 0.97 ? result.image : img.normalizedUp()
            if (try? LibraryService.addScan(final, source: .imported, context: context, batchID: batchID)) != nil {
                capturedCount += 1
                pushRecent(final)
            }
        }
        isBusy = false
        toast = "Imported \(images.count) photo\(images.count == 1 ? "" : "s")"
    }

    // MARK: Feedback

    private func pushRecent(_ image: UIImage) {
        let thumb = image.resized(maxDimension: 200)
        recent.insert(thumb, at: 0)
        if recent.count > 3 { recent.removeLast() }
    }

    private func blink() {
        flash = true
        Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            flash = false
        }
    }

    private func haptic(_ kind: Haptic) {
        guard SettingsKey.bool(SettingsKey.haptics, default: true) else { return }
        switch kind {
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private enum Haptic { case success, light }
}

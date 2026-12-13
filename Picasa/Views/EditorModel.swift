import SwiftData
import SwiftUI
import UIKit

/// Every tool in the editor's tool row.
enum EditorTool: String, CaseIterable, Identifiable {
    case totalRestore, colorize, descratch, enhance, upscale, animate
    case denoise, sharpen, lighten, adjust, crop, rotate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .totalRestore: return "Total Restore"
        case .colorize: return "Colorize"
        case .descratch: return "Descratch"
        case .enhance: return "Enhance"
        case .upscale: return "Upscale 4×"
        case .animate: return "Animate"
        case .denoise: return "Denoise"
        case .sharpen: return "Sharpen"
        case .lighten: return "Lighten"
        case .adjust: return "Adjust"
        case .crop: return "Crop"
        case .rotate: return "Rotate"
        }
    }

    var shortTitle: String {
        switch self {
        case .totalRestore: return "Restore"
        case .upscale: return "Upscale"
        default: return title
        }
    }

    var subtitle: String {
        switch self {
        case .totalRestore: return "Repair damage, fading and blur in one tap"
        case .colorize: return "Bring natural colour to black & white photos"
        case .descratch: return "Remove scratches, cracks, dust and stains"
        case .enhance: return "Sharpen faces and fine detail"
        case .upscale: return "Increase resolution up to 4×"
        case .animate: return "Bring faces gently to life"
        case .denoise: return "Clean up film grain"
        case .sharpen: return "Crisper edges and detail"
        case .lighten: return "Fix dark, under-exposed prints"
        case .adjust: return "Light, colour and detail sliders"
        case .crop: return "Adjust the corners"
        case .rotate: return "Turn 90°"
        }
    }

    var verb: String {
        switch self {
        case .totalRestore: return "restore"
        case .colorize: return "colorize"
        case .descratch: return "repair"
        case .enhance: return "enhance"
        case .upscale: return "upscale"
        case .animate: return "animate"
        default: return "edit"
        }
    }

    var icon: String {
        switch self {
        case .totalRestore: return "wand.and.stars"
        case .colorize: return "paintpalette"
        case .descratch: return "bandage"
        case .enhance: return "face.smiling"
        case .upscale: return "arrow.up.left.and.arrow.down.right"
        case .animate: return "play.circle"
        case .denoise: return "circle.dotted"
        case .sharpen: return "rhombus"
        case .lighten: return "sun.max"
        case .adjust: return "slider.horizontal.3"
        case .crop: return "crop"
        case .rotate: return "rotate.right"
        }
    }

    var isAI: Bool { [.totalRestore, .colorize, .descratch, .enhance, .upscale, .animate].contains(self) }

    var gradient: [Color] {
        switch self {
        case .totalRestore: return [Color(hex: 0x7A3448), Color(hex: 0x2B1720)]
        case .colorize: return [Color(hex: 0x3F6E7A), Color(hex: 0x1B2A33)]
        case .descratch: return [Color(hex: 0x6B5B47), Color(hex: 0x2A231C)]
        case .enhance: return [Color(hex: 0x4F4A86), Color(hex: 0x1E1B34)]
        case .animate: return [Color(hex: 0xA3485F), Color(hex: 0x3A1622)]
        default: return [Color(hex: 0x3A3A44), Color(hex: 0x16161B)]
        }
    }

    /// Server tool and provider used for AI tools.
    var aiTool: AITool? {
        switch self {
        case .totalRestore: return .restore
        case .colorize: return .colorize
        case .descratch: return .descratch
        case .enhance: return .enhance
        case .upscale: return .upscale
        default: return nil
        }
    }

    static let toolRow: [EditorTool] = [.totalRestore, .colorize, .descratch, .enhance, .upscale, .animate,
                                         .lighten, .denoise, .sharpen, .adjust, .crop, .rotate]
}

struct EditStep: Identifiable {
    let id = UUID()
    let label: String
    let image: UIImage
}

@MainActor
final class EditorModel: ObservableObject {
    struct Busy: Equatable {
        var title: String
        var detail: String
        var startedAt = Date()
    }

    let photo: PhotoItem
    let base: UIImage
    @Published private(set) var steps: [EditStep] = []
    /// Index into `steps` of the shown version; -1 shows `base`.
    @Published var index = -1
    @Published private(set) var busy: Busy?
    @Published var errorMessage: String?
    @Published var notice: String?

    /// Colorized result before a palette was applied.
    @Published private(set) var paletteSource: UIImage?
    @Published var palette: ColorPalette = .natural
    @Published private(set) var palettePreviews: [ColorPalette: UIImage] = [:]

    @Published var adjustments = Adjustments()
    @Published private(set) var adjustPreview: UIImage?
    @Published var animationURL: URL?

    private var task: Task<Void, Never>?
    private let api: PicasaAPI
    private let processor = ImageProcessor.shared
    private var adjustSource: CIImage?
    private var adjustTask: Task<Void, Never>?

    init(photo: PhotoItem, api: PicasaAPI = .shared) {
        self.photo = photo
        self.api = api
        self.base = ImageStore.shared.image(for: photo.currentFile)?.normalizedUp()
            ?? UIImage(systemName: "photo")!
        if let anim = photo.animationFile { animationURL = ImageStore.shared.url(for: anim) }
    }

    var working: UIImage { index >= 0 && index < steps.count ? steps[index].image : base }
    var hasChanges: Bool { index >= 0 }

    func push(_ image: UIImage, label: String) {
        if index < steps.count - 1 { steps.removeSubrange((index + 1)...) }
        steps.append(EditStep(label: label, image: image))
        index = steps.count - 1
    }

    func cancel() {
        task?.cancel()
        task = nil
        busy = nil
    }

    // MARK: Tools

    func run(_ tool: EditorTool) {
        guard busy == nil else { return }
        errorMessage = nil
        paletteSource = nil
        switch tool {
        case .denoise: local("Denoise") { self.processor.denoise($0) }
        case .sharpen: local("Sharpen") { self.processor.sharpen($0) }
        case .lighten: local("Lighten") { self.processor.lighten($0) }
        case .rotate:
            push(processor.rotate(working), label: "Rotate")
        case .animate: animate()
        case .adjust, .crop: break // handled by the view (panels)
        default:
            if let ai = tool.aiTool { runAI(tool, ai) }
        }
    }

    private func local(_ label: String, _ op: @escaping (CIImage) -> CIImage) {
        let source = working
        busy = Busy(title: label, detail: "On your iPhone")
        task = Task {
            let out = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let ci = ImageProcessor.ciImage(source) else { return nil }
                return ImageProcessor.shared.render(op(ci))
            }.value
            busy = nil
            if let out { push(out, label: label) } else { errorMessage = "Couldn't apply \(label.lowercased())." }
        }
    }

    private func runAI(_ tool: EditorTool, _ ai: AITool) {
        let source = working
        busy = Busy(title: tool.title, detail: "Working with \(ai.provider)… this can take up to a minute")
        task = Task {
            do {
                var result: UIImage
                do {
                    result = try await api.runImageTool(ai, image: source)
                } catch let firstError where tool == .colorize && !(firstError is CancellationError) {
                    // Second opinion: OpenAI restore + colour.
                    busy = Busy(title: tool.title, detail: "Trying OpenAI…")
                    result = try await api.runImageTool(.restoreColor, image: source)
                }
                try Task.checkCancellation()
                busy = nil
                if tool == .colorize { setPaletteSource(result) }
                push(result, label: tool.shortTitle)
            } catch is CancellationError {
                busy = nil
            } catch {
                if Task.isCancelled { busy = nil; return }
                if let fallback = await localFallback(tool, source) {
                    busy = nil
                    push(fallback, label: tool.shortTitle)
                    notice = "Done on your iPhone — AI was unavailable (\(error.localizedDescription))"
                } else {
                    busy = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func localFallback(_ tool: EditorTool, _ source: UIImage) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let ci = ImageProcessor.ciImage(source) else { return nil }
            let p = ImageProcessor.shared
            switch tool {
            case .totalRestore: return p.render(p.restore(ci))
            case .descratch: return p.render(p.descratch(ci))
            case .enhance: return p.render(p.enhance(ci))
            case .upscale: return p.render(p.upscale(ci, factor: 2))
            default: return nil
            }
        }.value
    }

    // MARK: Palette

    private func setPaletteSource(_ image: UIImage) {
        paletteSource = image
        palette = .natural
        palettePreviews = [:]
        let thumb = image.resized(maxDimension: 180)
        Task.detached(priority: .utility) {
            var out: [ColorPalette: UIImage] = [:]
            if let ci = ImageProcessor.ciImage(thumb) {
                for p in ColorPalette.allCases { out[p] = ImageProcessor.shared.render(ImageProcessor.shared.palette(p, on: ci)) }
            }
            await MainActor.run { self.palettePreviews = out }
        }
    }

    func applyPalette(_ p: ColorPalette) {
        guard let src = paletteSource, p != palette else { return }
        palette = p
        let label = "Colorize · \(p.label)"
        Task {
            let out = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let ci = ImageProcessor.ciImage(src) else { return nil }
                return ImageProcessor.shared.render(ImageProcessor.shared.palette(p, on: ci))
            }.value
            guard let out else { return }
            // Replace the colorize step rather than stacking palettes.
            if index >= 0, steps[index].label.hasPrefix("Colorize") {
                steps[index] = EditStep(label: label, image: out)
                objectWillChange.send()
            } else {
                push(out, label: label)
            }
        }
    }

    // MARK: Adjust

    func beginAdjust() {
        adjustments = Adjustments()
        adjustSource = ImageProcessor.ciImage(working.resized(maxDimension: 1400))
        adjustPreview = working.resized(maxDimension: 1400)
    }

    func updateAdjustPreview() {
        guard let src = adjustSource else { return }
        let a = adjustments
        adjustTask?.cancel()
        adjustTask = Task {
            let out = await Task.detached(priority: .userInitiated) {
                ImageProcessor.shared.render(ImageProcessor.shared.apply(a, to: src))
            }.value
            if !Task.isCancelled, let out { adjustPreview = out }
        }
    }

    func commitAdjust() {
        let a = adjustments
        adjustPreview = nil
        adjustSource = nil
        guard !a.isIdentity else { return }
        local("Adjust") { ImageProcessor.shared.apply(a, to: $0) }
    }

    func cancelAdjust() {
        adjustPreview = nil
        adjustSource = nil
    }

    // MARK: Animate

    private func animate() {
        let source = working
        busy = Busy(title: "Animate", detail: "Bringing your photo to life with Replicate… usually 1–3 minutes")
        task = Task {
            do {
                let job = try await api.animate(image: source)
                let url = try await api.waitForJob(job, timeout: 600, interval: 4)
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let context = photo.modelContext else { throw APIError.badResponse }
                try LibraryService.attachAnimation(data, to: photo, context: context)
                busy = nil
                if let file = photo.animationFile { animationURL = ImageStore.shared.url(for: file) }
                notice = "Animation saved with this photo"
            } catch is CancellationError {
                busy = nil
            } catch {
                busy = nil
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: Save

    func save(context: ModelContext) throws {
        guard hasChanges else { return }
        try LibraryService.saveVersion(working, to: photo, context: context)
    }
}

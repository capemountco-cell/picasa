import AVKit
import SwiftData
import SwiftUI

/// Dark editing studio: before/after slider, AI and on-device tools, versions, save & share.
struct EditorView: View {
    let initialTool: EditorTool?
    @StateObject private var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var showAdjust = false
    @State private var showCrop = false
    @State private var showAnimation = false
    @State private var share: ShareItem?
    @State private var confirmDiscard = false

    init(photo: PhotoItem, initialTool: EditorTool? = nil) {
        self.initialTool = initialTool
        _model = StateObject(wrappedValue: EditorModel(photo: photo))
    }

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                imageArea
                    .frame(maxHeight: .infinity)
                if showAdjust {
                    AdjustPanel(model: model) {
                        model.commitAdjust()
                        showAdjust = false
                    } onCancel: {
                        model.cancelAdjust()
                        showAdjust = false
                    }
                    .transition(.move(edge: .bottom))
                } else {
                    bottomPanel
                }
            }
            if let busy = model.busy {
                ProcessingOverlay(busy: busy) { model.cancel() }
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showAdjust)
        .onAppear {
            if let t = initialTool { trigger(t) }
        }
        .alert("Couldn't finish", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog("Discard your edits?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard edits", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .sheet(item: $share) { ActivityView(items: $0.items) }
        .fullScreenCover(isPresented: $showCrop) {
            CornerAdjustView(image: model.working, quad: .full) { q in
                showCrop = false
                if q != .full { model.push(ScanPipeline.crop(model.working, quad: q), label: "Crop") }
            } onCancel: { showCrop = false }
        }
        .sheet(isPresented: $showAnimation) {
            if let url = model.animationURL { AnimationPlayerSheet(url: url) }
        }
        .onChange(of: model.animationURL) { _, url in
            if url != nil && model.busy == nil { showAnimation = true }
        }
    }

    private func trigger(_ tool: EditorTool) {
        switch tool {
        case .adjust:
            model.beginAdjust()
            showAdjust = true
        case .crop:
            showCrop = true
        default:
            model.run(tool)
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark", tint: .white, background: Theme.panelHigh) {
                if model.hasChanges { confirmDiscard = true } else { dismiss() }
            }
            .accessibilityLabel("Close editor")
            Spacer()
            Text(model.index >= 0 ? model.steps[model.index].label : "Edit")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer()
            Button {
                do {
                    try model.save(context: context)
                    dismiss()
                } catch {
                    model.errorMessage = "Couldn't save this version."
                }
            } label: {
                Text("Save")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Capsule().fill(model.hasChanges ? Theme.rose : Theme.panelHigh))
            }
            .disabled(!model.hasChanges)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: Image

    @ViewBuilder
    private var imageArea: some View {
        ZStack {
            if showAdjust, let preview = model.adjustPreview {
                Image(uiImage: preview).resizable().scaledToFit()
            } else if model.hasChanges {
                BeforeAfterSlider(before: model.base, after: model.working)
            } else {
                Image(uiImage: model.base).resizable().scaledToFit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            if let notice = model.notice {
                ToastView(text: notice)
                    .padding(.top, 8)
                    .task {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        model.notice = nil
                    }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.animationURL != nil {
                Button {
                    showAnimation = true
                } label: {
                    Label("Play animation", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(Capsule().fill(Theme.rose))
                }
                .padding(24)
            }
        }
    }

    // MARK: Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            if !model.palettePreviews.isEmpty && model.index >= 0 && model.steps[model.index].label.hasPrefix("Colorize") {
                paletteRow
            } else if !model.steps.isEmpty {
                versionsRow
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(EditorTool.toolRow) { tool in
                        ToolButton(tool: tool) { trigger(tool) }
                    }
                }
                .padding(.horizontal, 12)
            }
            HStack(spacing: 12) {
                Button {
                    PhotoLibraryExporter.save(image: model.working) { ok in
                        model.notice = ok ? "Saved to Photos" : "Allow photo access in Settings to save"
                    }
                } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                    .buttonStyle(PillButtonStyle(background: Theme.panelHigh))
                Button {
                    share = ShareItem(items: [model.working])
                } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Theme.radiusL, topTrailingRadius: Theme.radiusL)
                .fill(Theme.panel)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var versionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                versionChip(label: "Original", image: model.base, selected: model.index == -1) { model.index = -1 }
                ForEach(Array(model.steps.enumerated()), id: \.element.id) { i, step in
                    versionChip(label: "V\(i + 1)", image: step.image, selected: model.index == i) { model.index = i }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var paletteRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(ColorPalette.allCases) { p in
                    versionChip(label: p.label, image: model.palettePreviews[p], selected: model.palette == p) {
                        model.applyPalette(p)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func versionChip(label: String, image: UIImage?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Group {
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.panelHigh }
                }
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.roseBright : .clear, lineWidth: 3))
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? .white : .white.opacity(0.65))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ToolButton: View {
    let tool: EditorTool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tool.icon)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panelHigh))
                    if tool.isAI {
                        Image(systemName: "sparkle")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Theme.rose))
                            .offset(x: 4, y: -4)
                    }
                }
                Text(tool.shortTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(width: 68)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.title + (tool.isAI ? ", AI" : ""))
    }
}

/// Drag the rose handle to compare the original (left) and the edit (right).
struct BeforeAfterSlider: View {
    let before: UIImage
    let after: UIImage
    @State private var position: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            let rect = PreviewMapping.aspectFitRect(imageSize: after.size, in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: after)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                Image(uiImage: before)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: rect.width * position)
                    }
                    .offset(x: rect.minX, y: rect.minY)
                // Divider + handle
                Rectangle()
                    .fill(.white)
                    .frame(width: 2, height: rect.height)
                    .offset(x: rect.minX + rect.width * position - 1, y: rect.minY)
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.rose))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .offset(x: rect.minX + rect.width * position - 20, y: rect.midY - 20)
                label("Before").offset(x: rect.minX + 10, y: rect.maxY - 38)
                label("After").offset(x: rect.maxX - 64, y: rect.maxY - 38)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard rect.width > 0 else { return }
                position = min(1, max(0, (v.location.x - rect.minX) / rect.width))
            })
            .accessibilityElement()
            .accessibilityLabel("Before and after comparison")
            .accessibilityValue("\(Int(position * 100)) percent original")
            .accessibilityAdjustableAction { dir in
                position = dir == .increment ? min(1, position + 0.1) : max(0, position - 0.1)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.55)))
    }
}

/// Shown while a tool runs: scanning light over the photo, status and cancel.
struct ProcessingOverlay: View {
    let busy: EditorModel.Busy
    var onCancel: () -> Void
    @State private var sweep = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 6).frame(width: 72, height: 72)
                    Circle()
                        .trim(from: 0, to: 0.3)
                        .stroke(Theme.roseBright, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .frame(width: 72, height: 72)
                        .rotationEffect(.degrees(sweep ? 360 : 0))
                        .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: sweep)
                    Image(systemName: "sparkles").font(.system(size: 24)).foregroundStyle(.white)
                }
                Text(busy.title).font(Theme.title(20)).foregroundStyle(.white)
                Text(busy.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                TimelineView(.periodic(from: busy.startedAt, by: 1)) { ctx in
                    Text("\(Int(ctx.date.timeIntervalSince(busy.startedAt)))s")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                }
                Button("Cancel", action: onCancel)
                    .buttonStyle(PillButtonStyle(foreground: .white, bordered: true))
                    .frame(width: 160)
            }
            .padding(28)
            .frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: Theme.radiusL).fill(Theme.panel))
        }
        .onAppear { sweep = true }
    }
}

/// Sliders for light, colour and detail.
struct AdjustPanel: View {
    @ObservedObject var model: EditorModel
    var onDone: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Cancel", action: onCancel).foregroundStyle(.white.opacity(0.8)).frame(minHeight: 44)
                Spacer()
                Button("Reset") {
                    model.adjustments = Adjustments()
                    model.updateAdjustPreview()
                }
                .foregroundStyle(.white.opacity(0.8)).frame(minHeight: 44)
                Spacer()
                Button("Done", action: onDone).fontWeight(.bold).foregroundStyle(Theme.roseBright).frame(minHeight: 44)
            }
            .padding(.horizontal, 20)
            ScrollView {
                VStack(spacing: 4) {
                    slider("Faded colour", \.fadedColor, 0...1)
                    slider("Exposure", \.exposure, -1...1)
                    slider("Shadows", \.shadows, -1...1)
                    slider("Highlights", \.highlights, -1...0)
                    slider("Contrast", \.contrast, -1...1)
                    slider("Saturation", \.saturation, -1...1)
                    slider("Warmth", \.warmth, -1...1)
                    slider("Sharpness", \.sharpness, 0...1)
                }
                .padding(.horizontal, 20)
            }
            .frame(maxHeight: 300)
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Theme.radiusL, topTrailingRadius: Theme.radiusL)
                .fill(Theme.panel)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func slider(_ label: String, _ key: WritableKeyPath<Adjustments, Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                Spacer()
                Text(String(format: "%+.0f", model.adjustments[keyPath: key] * 100))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
            Slider(value: Binding(get: { model.adjustments[keyPath: key] },
                                  set: { model.adjustments[keyPath: key] = $0; model.updateAdjustPreview() }),
                   in: range)
                .tint(Theme.roseBright)
                .accessibilityLabel(label)
        }
        .frame(minHeight: 52)
    }
}

/// Plays a saved animation on loop, with save and share.
struct AnimationPlayerSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var share: ShareItem?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let player {
                    VideoPlayer(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusM))
                        .padding(.horizontal, 16)
                }
                if let notice { Text(notice).font(.system(size: 14)).foregroundStyle(.white.opacity(0.8)) }
                HStack(spacing: 12) {
                    Button {
                        PhotoLibraryExporter.saveVideo(at: url) { ok in notice = ok ? "Saved to Photos" : "Allow photo access to save" }
                    } label: { Label("Save video", systemImage: "square.and.arrow.down") }
                        .buttonStyle(PillButtonStyle(background: Theme.panelHigh))
                    Button { share = ShareItem(items: [url]) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 16)
            .background(Theme.ink.ignoresSafeArea())
            .navigationTitle("Animation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $share) { ActivityView(items: $0.items) }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            let item = AVPlayerItem(url: url)
            let q = AVQueuePlayer()
            looper = AVPlayerLooper(player: q, templateItem: item)
            q.isMuted = true
            q.play()
            player = q
        }
        .onDisappear { player?.pause() }
    }
}

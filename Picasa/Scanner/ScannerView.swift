import PhotosUI
import SwiftData
import SwiftUI

/// Full-screen scanner. Rapid Capture is the default for working through a pile of prints.
struct ScannerView: View {
    var initialMode: ScannerModel.Mode = .rapid
    var onFinish: (Album?) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = ScannerModel()
    @State private var pickerItems: [PhotosPickerItem] = []

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            cameraLayer
            VStack(spacing: 0) {
                topBar
                Spacer()
                hintAndStatus
                bottomControls
            }
            if model.flash {
                Color.white.opacity(0.35).ignoresSafeArea().allowsHitTesting(false)
            }
            if model.isBusy && model.glareShot == nil {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .padding(28)
                    .background(RoundedRectangle(cornerRadius: 20).fill(.black.opacity(0.6)))
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear {
            model.attach(context)
            model.mode = initialMode
            model.start()
        }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.start() } else if phase == .background { model.stop() }
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var images: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        images.append(img)
                    }
                }
                pickerItems = []
                await model.importImages(images)
            }
        }
        .fullScreenCover(item: $model.review) { item in
            ScanReviewView(item: item, onKeep: { model.keepReview($0) }, onRetake: { model.review = nil })
        }
        .overlay(alignment: .top) {
            if let toast = model.toast {
                ToastView(text: toast)
                    .padding(.top, 70)
                    .task {
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        model.toast = nil
                    }
            }
        }
    }

    // MARK: Camera

    @ViewBuilder
    private var cameraLayer: some View {
        switch model.camera.status {
        case .denied:
            permissionMessage(title: "Camera access is off",
                              text: "Turn on camera access for Picasa in Settings to scan photos. You can still import photos you already have.",
                              showSettings: true)
        case .unavailable:
            permissionMessage(title: "No camera available",
                              text: "This device has no camera. Use Import to add photos from your library.",
                              showSettings: false)
        default:
            GeometryReader { geo in
                ZStack {
                    CameraPreview(session: model.camera.session)
                    QuadOverlay(quad: model.camera.quad, frameSize: model.camera.frameSize, viewSize: geo.size,
                                progress: model.mode == .rapid ? model.camera.settleProgress : 0)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func permissionMessage(title: String, text: String, showSettings: Bool) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill").font(.system(size: 40)).foregroundStyle(Theme.roseBright)
            Text(title).font(Theme.title(22)).foregroundStyle(.white)
            Text(text).font(Theme.body(15)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            if showSettings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
                .frame(maxWidth: 220)
            }
        }
        .padding(32)
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark", tint: .white, background: .black.opacity(0.45)) {
                onFinish(model.batchAlbum)
            }
            .accessibilityLabel("Close scanner")
            Spacer()
            if model.capturedCount > 0 || model.processingCount > 0 {
                HStack(spacing: 6) {
                    if model.processingCount > 0 { ProgressView().controlSize(.mini).tint(.white) }
                    Text("\(model.capturedCount) scanned")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(Theme.rose))
                .accessibilityLabel("\(model.capturedCount) photos scanned")
            }
            Spacer()
            CircleIconButton(systemName: model.camera.torchOn ? "bolt.fill" : "bolt.slash.fill",
                             tint: model.camera.torchOn ? .yellow : .white, background: .black.opacity(0.45)) {
                model.camera.torchOn.toggle()
            }
            .accessibilityLabel(model.camera.torchOn ? "Turn flash off" : "Turn flash on")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var hintAndStatus: some View {
        VStack(spacing: 10) {
            if let shot = model.glareShot {
                HStack(spacing: 8) {
                    ForEach(0..<model.glareShotCount, id: \.self) { i in
                        Circle()
                            .fill(i <= shot ? Theme.roseBright : .white.opacity(0.35))
                            .frame(width: 12, height: 12)
                    }
                }
                Text(shot == 0 ? "Hold still…" : "Slowly tilt your phone")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(model.mode == .rapid && !model.rapidRunning ? "Rapid Capture paused" : model.mode.hint)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.black.opacity(0.5)))
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            modePicker
            HStack(alignment: .center) {
                recentStack
                    .frame(width: 72, alignment: .leading)
                Spacer()
                shutterButton
                Spacer()
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 200, matching: .images) {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 22))
                        Text("Import").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 60)
                }
                .accessibilityLabel("Import from photo library")
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 14)
        .padding(.bottom, 22)
        .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var modePicker: some View {
        HStack(spacing: 6) {
            ForEach(ScannerModel.Mode.allCases) { m in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { model.mode = m }
                } label: {
                    Text(m.label.uppercased())
                        .font(.system(size: 13, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(model.mode == m ? Theme.inkText : .white.opacity(0.85))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(model.mode == m ? Theme.cream : .clear))
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
            }
        }
        .padding(4)
        .background(Capsule().fill(.white.opacity(0.12)))
    }

    private var shutterButton: some View {
        HStack(spacing: 18) {
            if model.mode == .rapid {
                Button {
                    model.rapidRunning.toggle()
                } label: {
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                        if model.rapidRunning {
                            RoundedRectangle(cornerRadius: 6).fill(Theme.roseBright).frame(width: 28, height: 28)
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 28)).foregroundStyle(Theme.roseBright)
                        }
                    }
                }
                .accessibilityLabel(model.rapidRunning ? "Pause Rapid Capture" : "Resume Rapid Capture")
            } else {
                Button {
                    model.shutter()
                } label: {
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                        Circle().fill(.white).frame(width: 62, height: 62)
                    }
                }
                .disabled(model.isBusy)
                .accessibilityLabel(model.mode == .glareFree ? "Start glare-free scan" : "Take photo")
            }
        }
    }

    private var recentStack: some View {
        Button {
            onFinish(model.batchAlbum)
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    ForEach(Array(model.recent.enumerated().reversed()), id: \.offset) { i, img in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2))
                            .rotationEffect(.degrees(Double(i) * -7))
                    }
                }
                .frame(width: 60, height: 60)
                if model.capturedCount > 0 {
                    Text("Done")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.rose))
                        .offset(x: 10, y: -8)
                }
            }
        }
        .disabled(model.recent.isEmpty)
        .opacity(model.recent.isEmpty ? 0 : 1)
        .accessibilityLabel("Finish scanning")
    }
}

/// Draws the detected print edges and the Rapid Capture settle ring.
struct QuadOverlay: View {
    let quad: Quad?
    let frameSize: CGSize
    let viewSize: CGSize
    let progress: Double

    var body: some View {
        ZStack {
            if let quad {
                let pts = quad.points.map { PreviewMapping.aspectFill($0, imageSize: frameSize, viewSize: viewSize) }
                Path { p in
                    p.addLines(pts)
                    p.closeSubpath()
                }
                .fill(Theme.rose.opacity(0.18))
                Path { p in
                    p.addLines(pts)
                    p.closeSubpath()
                }
                .stroke(Theme.roseBright, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                if progress > 0 {
                    let c = CGPoint(x: pts.map(\.x).reduce(0, +) / 4, y: pts.map(\.y).reduce(0, +) / 4)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 64, height: 64)
                        .position(c)
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: quad)
        .allowsHitTesting(false)
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Capsule().fill(Theme.ink.opacity(0.92)))
            .shadow(radius: 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

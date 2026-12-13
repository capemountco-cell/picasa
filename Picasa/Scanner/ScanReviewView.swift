import SwiftUI

/// Review a single or glare-free scan: rotate, fix the corners, keep or retake.
struct ScanReviewView: View {
    @State var item: ScannerModel.ReviewItem
    var onKeep: (ScannerModel.ReviewItem) -> Void
    var onRetake: () -> Void

    @State private var adjusting = false

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    CircleIconButton(systemName: "chevron.left", tint: .white, background: Theme.panelHigh) { onRetake() }
                        .accessibilityLabel("Retake")
                    Spacer()
                    Text(item.source == .glareFree ? "Glare-free scan" : "Scan")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Image(uiImage: item.result)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                    .padding(24)
                    .frame(maxHeight: .infinity)

                HStack(spacing: 0) {
                    toolButton("rotate.right", "Rotate") {
                        item.result = ImageProcessor.shared.rotate(item.result)
                        item.original = ImageProcessor.shared.rotate(item.original)
                        item.quad = item.quad.rotatedClockwise()
                    }
                    toolButton("crop", "Adjust corners") { adjusting = true }
                    toolButton("trash", "Retake") { onRetake() }
                }
                .padding(.horizontal, 12)

                Button {
                    onKeep(item)
                } label: {
                    Label("Keep scan", systemImage: "checkmark")
                }
                .buttonStyle(PillButtonStyle())
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $adjusting) {
            CornerAdjustView(image: item.original, quad: item.quad) { newQuad in
                item.quad = newQuad
                item.result = ScanPipeline.crop(item.original, quad: newQuad)
                adjusting = false
            } onCancel: {
                adjusting = false
            }
        }
    }

    private func toolButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20))
                Text(label).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.plain)
    }
}

/// Drag the four corners to the edges of the print.
struct CornerAdjustView: View {
    let image: UIImage
    @State var quad: Quad
    var onDone: (Quad) -> Void
    var onCancel: () -> Void

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel", action: onCancel)
                        .foregroundStyle(.white)
                        .frame(minWidth: 60, minHeight: 44)
                    Spacer()
                    Text("Adjust corners").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Button("Done") { onDone(quad.clamped()) }
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.roseBright)
                        .frame(minWidth: 60, minHeight: 44)
                }
                .padding(.horizontal, 12)

                GeometryReader { geo in
                    let size = image.pixelSize
                    let rect = PreviewMapping.aspectFitRect(imageSize: size, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                        let pts = quad.points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
                        Path { p in
                            p.addLines(pts)
                            p.closeSubpath()
                        }
                        .stroke(Theme.roseBright, lineWidth: 2.5)
                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .fill(.white)
                                .overlay(Circle().strokeBorder(Theme.rose, lineWidth: 3))
                                .frame(width: 28, height: 28)
                                .frame(width: 48, height: 48)
                                .contentShape(Rectangle())
                                .position(pts[i])
                                .gesture(DragGesture().onChanged { v in
                                    let nx = (v.location.x - rect.minX) / rect.width
                                    let ny = (v.location.y - rect.minY) / rect.height
                                    let p = CGPoint(x: min(max(nx, 0), 1), y: min(max(ny, 0), 1))
                                    switch i {
                                    case 0: quad.topLeft = p
                                    case 1: quad.topRight = p
                                    case 2: quad.bottomRight = p
                                    default: quad.bottomLeft = p
                                    }
                                })
                                .accessibilityLabel(["Top left", "Top right", "Bottom right", "Bottom left"][i] + " corner")
                        }
                    }
                }
                .padding(20)

                Button("Reset to full photo") { quad = .full }
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(minHeight: 44)
                    .padding(.bottom, 12)
            }
        }
        .preferredColorScheme(.dark)
    }
}

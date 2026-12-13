import PhotosUI
import SwiftData
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.modelContext) private var context
    @Query(sort: \PhotoItem.createdAt, order: .reverse) private var photos: [PhotoItem]
    @Query private var albums: [Album]
    @Query private var people: [Person]

    @State private var chooserTool: EditorTool?
    @State private var importTool: EditorTool?
    @State private var importItem: PhotosPickerItem?

    private let featured: [EditorTool] = [.totalRestore, .colorize, .descratch, .enhance, .animate, .upscale]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ScreenHeader(title: "Picasa", subtitle: "Scan, restore and keep every memory") {
                        HStack(spacing: 10) {
                            CircleIconButton(systemName: "gearshape") { router.showSettings = true }
                                .accessibilityLabel("Settings")
                        }
                    }
                    HStack {
                        CloudStatusPill()
                        Spacer()
                        Text("\(photos.count) photos · \(albums.count) albums · \(people.count) people")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.mutedText)
                    }
                    .padding(.horizontal, 20)

                    RapidHeroCard(recent: Array(photos.prefix(3))) { mode in
                        router.scannerMode = mode
                    }
                    .padding(.horizontal, 20)

                    Text("Restore & bring to life")
                        .font(Theme.title(22))
                        .foregroundStyle(Theme.inkText)
                        .padding(.horizontal, 20)
                        .padding(.top, 4)

                    VStack(spacing: 14) {
                        ForEach(featured) { tool in
                            ToolCard(tool: tool, sample: photos.first) {
                                startTool(tool)
                            } onCamera: {
                                router.scannerMode = .single
                            } onImport: {
                                importTool = tool
                            }
                        }
                    }
                    .padding(.horizontal, 20)

                    if !photos.isEmpty {
                        HStack {
                            Text("Recently scanned").font(Theme.title(22)).foregroundStyle(Theme.inkText)
                            Spacer()
                            Button("See all") { router.tab = .library }
                                .font(.system(size: 15, weight: .semibold))
                                .frame(minHeight: 44)
                        }
                        .padding(.horizontal, 20)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(photos.prefix(12)) { p in
                                    NavigationLink(value: p) {
                                        StoredImage(file: p.currentFile, maxPixel: 360)
                                            .frame(width: 110, height: 140)
                                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous))
                                            .cardShadow()
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 6)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(Theme.cream.ignoresSafeArea())
            .navigationDestination(for: PhotoItem.self) { PhotoDetailView(photo: $0) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $chooserTool) { tool in
                PhotoChooserSheet(title: "Choose a photo to \(tool.verb)") { photo in
                    chooserTool = nil
                    router.editorRequest = EditorRequest(photo: photo, tool: tool)
                }
            }
            .photosPicker(isPresented: Binding(get: { importTool != nil }, set: { if !$0 && importItem == nil { importTool = nil } }),
                          selection: $importItem, matching: .images)
            .onChange(of: importItem) { _, item in
                guard let item else { return }
                let tool = importTool
                Task {
                    defer {
                        importItem = nil
                        importTool = nil
                    }
                    guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
                          let photo = try? LibraryService.addScan(img.normalizedUp(), source: .imported, context: context) else { return }
                    router.editorRequest = EditorRequest(photo: photo, tool: tool)
                }
            }
        }
    }

    private func startTool(_ tool: EditorTool) {
        if photos.isEmpty {
            router.scannerMode = .rapid
        } else {
            chooserTool = tool
        }
    }
}

/// Big dark card that launches Rapid Capture.
struct RapidHeroCard: View {
    let recent: [PhotoItem]
    var onStart: (ScannerModel.Mode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("RAPID CAPTURE")
                        .font(.system(size: 12, weight: .heavy))
                        .tracking(1.4)
                        .foregroundStyle(Theme.roseBright)
                    Text("A whole shoebox\nin minutes.")
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Lay prints down one after another. Each is captured, cropped and saved automatically.")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                PrintStack(photos: recent)
                    .frame(width: 96, height: 120)
            }
            Button {
                onStart(.rapid)
            } label: {
                Label("Start scanning", systemImage: "viewfinder")
            }
            .buttonStyle(PillButtonStyle())

            HStack(spacing: 10) {
                Button {
                    onStart(.glareFree)
                } label: {
                    Label("Glare-free", systemImage: "sun.max.trianglebadge.exclamationmark")
                }
                .buttonStyle(PillButtonStyle(foreground: .white, bordered: true))
                Button {
                    onStart(.single)
                } label: {
                    Label("Single", systemImage: "camera")
                }
                .buttonStyle(PillButtonStyle(foreground: .white, bordered: true))
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x23202B), Theme.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .cardShadow()
    }
}

/// A little pile of tilted prints (recent scans, or blank paper).
struct PrintStack: View {
    let photos: [PhotoItem]

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let photo = i < photos.count ? photos[i] : nil
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.cream)
                    Group {
                        if let photo {
                            StoredImage(file: photo.currentFile, maxPixel: 240)
                        } else {
                            LinearGradient(colors: [Color(hex: 0x8C7A86), Color(hex: 0x4E4253)], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .padding(EdgeInsets(top: 6, leading: 6, bottom: 16, trailing: 6))
                }
                .frame(width: 78, height: 96)
                .rotationEffect(.degrees([-12, 8, -2][i]))
                .offset(x: CGFloat([-8, 8, 0][i]), y: CGFloat([4, -2, 0][i]))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            }
        }
    }
}

/// Feature card with a before/after split of your latest photo.
struct ToolCard: View {
    let tool: EditorTool
    let sample: PhotoItem?
    var onTap: () -> Void
    var onCamera: () -> Void
    var onImport: () -> Void

    @State private var before: UIImage?
    @State private var after: UIImage?

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                GeometryReader { geo in
                    ZStack {
                        if let before, let after {
                            HStack(spacing: 0) {
                                Image(uiImage: before).resizable().scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .frame(width: geo.size.width / 2, alignment: .leading)
                                    .clipped()
                                Image(uiImage: after).resizable().scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .frame(width: geo.size.width / 2, alignment: .trailing)
                                    .clipped()
                            }
                            Rectangle().fill(.white).frame(width: 2)
                        } else {
                            LinearGradient(colors: tool.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: tool.icon)
                                .font(.system(size: 54, weight: .light))
                                .foregroundStyle(.white.opacity(0.35))
                                .offset(x: geo.size.width * 0.25)
                        }
                    }
                }
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(tool.title).font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                            if tool.isAI {
                                Text("AI").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.rose))
                            }
                        }
                        Text(tool.subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                    }
                    Spacer()
                    smallButton("camera", "Scan a photo", onCamera)
                    smallButton("photo.badge.plus", "Import a photo", onImport)
                }
                .padding(14)
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tool.title). \(tool.subtitle)")
        .task(id: sample?.currentFile) { await loadPreview() }
    }

    private func smallButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white.opacity(0.22)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func loadPreview() async {
        guard let file = sample?.currentFile else {
            before = nil
            after = nil
            return
        }
        let t = tool
        let pair = await Task.detached(priority: .utility) { () -> (UIImage?, UIImage?) in
            guard let img = ImageStore.shared.thumbnail(for: file, maxPixel: 500), let ci = ImageProcessor.ciImage(img) else { return (nil, nil) }
            let p = ImageProcessor.shared
            let aged = ci.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.6])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 0.8, kCIInputSaturationKey: 0.6, kCIInputBrightnessKey: 0.03])
            let beforeCI: CIImage = t == .colorize ? p.grayscale(ci) : aged
            let afterCI: CIImage = t == .colorize ? ci : p.enhance(ci)
            return (p.render(beforeCI), p.render(afterCI))
        }.value
        before = pair.0
        after = pair.1
    }
}

/// Grid sheet for choosing an existing photo.
struct PhotoChooserSheet: View {
    let title: String
    var onPick: (PhotoItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PhotoItem.createdAt, order: .reverse) private var photos: [PhotoItem]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    ForEach(photos) { p in
                        Button { onPick(p) } label: { PhotoCell(photo: p) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
            .background(Theme.cream)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

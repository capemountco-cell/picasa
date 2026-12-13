import PhotosUI
import SwiftData
import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.modelContext) private var context
    @Query(sort: \Album.createdAt, order: .reverse) private var albums: [Album]

    @State private var showNew = false
    @State private var newName = ""
    @State private var showImportLink = false
    @State private var linkText = ""
    @State private var importing: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "Albums", subtitle: "Shareable with one tap") {
                        Menu {
                            Button { showNew = true } label: { Label("New album", systemImage: "plus") }
                            Button { showImportLink = true } label: { Label("Open a shared album link", systemImage: "link") }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Theme.rose))
                        }
                        .accessibilityLabel("Add album")
                    }
                    if albums.isEmpty {
                        EmptyStateView(icon: "rectangle.stack", title: "No albums yet",
                                       message: "Group scans into albums, then share a link anyone can tap to download the whole album.",
                                       actionTitle: "New album") { showNew = true }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                            ForEach(albums) { album in
                                NavigationLink(value: album) { AlbumTile(album: album) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, 20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
            .navigationDestination(for: PhotoItem.self) { PhotoDetailView(photo: $0) }
            .alert("New album", isPresented: $showNew) {
                TextField("Album name", text: $newName)
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    context.insert(Album(name: name.isEmpty ? "Untitled album" : name))
                    try? context.save()
                    CloudSync.shared.kick()
                    newName = ""
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
            .alert("Open shared album", isPresented: $showImportLink) {
                TextField("Paste the link", text: $linkText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Import") { importShared() }
                Button("Cancel", role: .cancel) { linkText = "" }
            } message: {
                Text("Paste a Picasa album link to add its photos and stories to your library.")
            }
            .alert("Couldn't open that album", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
            .overlay {
                if let importing {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(importing).font(.system(size: 15, weight: .semibold))
                    }
                    .padding(28)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusL).fill(.white).cardShadow())
                }
            }
        }
    }

    private func importShared() {
        let text = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        linkText = ""
        guard let url = URL(string: text) ?? URL(string: "https://x/\(text)") else { return }
        importing = "Opening album…"
        Task {
            defer { importing = nil }
            do {
                _ = try await CloudSync.shared.importShared(link: url) { i, n in importing = "Downloading \(i) of \(n)…" }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

struct AlbumTile: View {
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radiusM).fill(Theme.paperLine)
                    .rotationEffect(.degrees(-4)).offset(x: -4, y: 2)
                Color.clear
                    .overlay(StoredImage(file: album.cover?.currentFile, maxPixel: 500))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
                    .overlay {
                        if album.photos.isEmpty {
                            Image(systemName: "photo.on.rectangle").font(.system(size: 30)).foregroundStyle(Theme.mutedText)
                        }
                    }
            }
            .aspectRatio(1, contentMode: .fit)
            .cardShadow()
            .overlay(alignment: .topTrailing) {
                if album.shareURL != nil {
                    Image(systemName: "link")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Theme.rose))
                        .padding(8)
                        .accessibilityLabel("Shared")
                }
            }
            Text(album.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.inkText).lineLimit(1)
            Text("\(album.photos.count) photo\(album.photos.count == 1 ? "" : "s")")
                .font(.system(size: 13)).foregroundStyle(Theme.mutedText)
        }
    }
}

struct AlbumDetailView: View {
    @Bindable var album: Album
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var router: AppRouter

    @State private var showShare = false
    @State private var showAddPhotos = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var confirmDelete = false
    @State private var toast: String?
    @State private var exporting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                HStack(spacing: 10) {
                    Button { showShare = true } label: { Label(album.shareURL == nil ? "Share album" : "Shared link", systemImage: "link") }
                        .buttonStyle(PillButtonStyle())
                    Button { saveAll() } label: {
                        if exporting { ProgressView() } else { Label("Save all", systemImage: "square.and.arrow.down") }
                    }
                    .buttonStyle(PillButtonStyle(background: .white, foreground: Theme.inkText))
                    .disabled(album.photos.isEmpty || exporting)
                }
                .padding(.horizontal, 20)

                if album.photos.isEmpty {
                    EmptyStateView(icon: "photo.badge.plus", title: "This album is empty",
                                   message: "Add photos from your library, or scan straight into it.",
                                   actionTitle: "Add photos") { showAddPhotos = true }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(album.orderedPhotos) { p in
                            NavigationLink(value: p) { PhotoCell(photo: p) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { album.coverPhotoID = p.id; try? context.save() } label: { Label("Make cover", systemImage: "star") }
                                    Button(role: .destructive) {
                                        LibraryService.remove([p], from: album, context: context)
                                    } label: { Label("Remove from album", systemImage: "minus.circle") }
                                }
                        }
                    }
                    .padding(.horizontal, 3)
                }
            }
            .padding(.bottom, 20)
        }
        .background(Theme.cream.ignoresSafeArea())
        .navigationTitle(album.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showAddPhotos = true } label: { Label("Add photos", systemImage: "plus") }
                    Button { renameText = album.name; showRename = true } label: { Label("Rename", systemImage: "pencil") }
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete album", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Album options")
            }
        }
        .sheet(isPresented: $showShare) { AlbumShareSheet(album: album) }
        .sheet(isPresented: $showAddPhotos) {
            MultiPhotoPickerSheet(excluding: Set(album.photos.map(\.id))) { picked in
                LibraryService.add(picked, to: album, context: context)
            }
        }
        .alert("Rename album", isPresented: $showRename) {
            TextField("Album name", text: $renameText)
            Button("Save") {
                let n = renameText.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { album.name = n; album.touch(); try? context.save(); CloudSync.shared.kick() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(album.name)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete album", role: .destructive) {
                LibraryService.delete(album, context: context)
                dismiss()
            }
        } message: { Text("The photos stay in your library. Any shared link stops working.") }
        .overlay(alignment: .top) {
            if let toast {
                ToastView(text: toast).padding(.top, 8).task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    self.toast = nil
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            StoredImage(file: album.cover?.currentFile, maxPixel: 300)
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusS))
            VStack(alignment: .leading, spacing: 4) {
                Text(album.name).font(Theme.title(22)).foregroundStyle(Theme.inkText).lineLimit(2)
                Text("\(album.photos.count) photos · \(album.photos.filter { !$0.story.isEmpty }.count) stories")
                    .font(.system(size: 14)).foregroundStyle(Theme.mutedText)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func saveAll() {
        exporting = true
        let files = album.orderedPhotos.map(\.currentFile)
        Task {
            let images = await Task.detached { files.compactMap { ImageStore.shared.image(for: $0) } }.value
            PhotoLibraryExporter.save(images: images) { n in
                exporting = false
                toast = n > 0 ? "Saved \(n) photos to Photos" : "Allow photo access to save"
            }
        }
    }
}

/// Creates (or shows) the public link anyone can tap to download the whole album as a zip.
struct AlbumShareSheet: View {
    @Bindable var album: Album
    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double = 0
    @State private var working = false
    @State private var errorText: String?
    @State private var share: ShareItem?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(Theme.rose)
                    .frame(width: 80, height: 80)
                    .background(Circle().fill(Theme.roseSoft))
                Text(album.shareURL == nil ? "Share “\(album.name)”" : "Anyone with the link can download")
                    .font(Theme.title(22)).multilineTextAlignment(.center)
                Text("One tap downloads all \(album.photos.count) photos (and their stories) as a single zip. No app or account needed.")
                    .font(Theme.body(15)).foregroundStyle(Theme.mutedText).multilineTextAlignment(.center)

                if working {
                    VStack(spacing: 8) {
                        ProgressView(value: progress).tint(Theme.rose)
                        Text(progress < 1 ? "Uploading photos… \(Int(progress * 100))%" : "Creating link…")
                            .font(.system(size: 14)).foregroundStyle(Theme.mutedText)
                    }
                } else if let link = album.shareURL {
                    Text(link)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.inkText)
                        .lineLimit(2)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: Theme.radiusS).fill(Theme.paper))
                        .textSelection(.enabled)
                    Button {
                        share = ShareItem(items: [shareMessage(link)])
                    } label: { Label("Send link", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PillButtonStyle())
                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = link
                            copied = true
                        } label: { Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc") }
                            .buttonStyle(PillButtonStyle(background: Theme.paper, foreground: Theme.inkText))
                        Button(role: .destructive) { stop() } label: { Label("Stop sharing", systemImage: "link.badge.plus") }
                            .buttonStyle(PillButtonStyle(background: Theme.paper, foreground: Theme.rose))
                    }
                    Text("New photos you add to this album are included automatically.")
                        .font(.system(size: 13)).foregroundStyle(Theme.mutedText)
                } else {
                    Button { create() } label: { Label("Create download link", systemImage: "link") }
                        .buttonStyle(PillButtonStyle())
                        .disabled(album.photos.isEmpty)
                }
                if let errorText {
                    Text(errorText).font(.system(size: 14)).foregroundStyle(Theme.rose).multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding(24)
            .background(Theme.cream.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $share) { ActivityView(items: $0.items) }
        }
        .presentationDetents([.medium, .large])
    }

    private func shareMessage(_ link: String) -> String {
        "Tap to download all \(album.photos.count) photos from “\(album.name)”: \(link)"
    }

    private func create() {
        working = true
        errorText = nil
        Task {
            defer { working = false }
            do {
                _ = try await CloudSync.shared.shareLink(for: album) { p in progress = p }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func stop() {
        Task {
            do { try await CloudSync.shared.stopSharing(album) } catch { errorText = error.localizedDescription }
        }
    }
}

/// Pick an album (or make a new one).
struct AlbumPickerSheet: View {
    var onPick: (Album) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Album.createdAt, order: .reverse) private var albums: [Album]
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New album name", text: $newName)
                        Button("Create") {
                            let name = newName.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            let a = Album(name: name)
                            context.insert(a)
                            onPick(a)
                            dismiss()
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .frame(minHeight: 44)
                }
                Section("Albums") {
                    ForEach(albums) { album in
                        Button {
                            onPick(album)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                StoredImage(file: album.cover?.currentFile, maxPixel: 120)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading) {
                                    Text(album.name).foregroundStyle(Theme.inkText)
                                    Text("\(album.photos.count) photos").font(.caption).foregroundStyle(Theme.mutedText)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Multi-select grid of library photos.
struct MultiPhotoPickerSheet: View {
    var excluding: Set<UUID> = []
    var onDone: ([PhotoItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PhotoItem.createdAt, order: .reverse) private var photos: [PhotoItem]
    @State private var selection = Set<UUID>()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    ForEach(photos.filter { !excluding.contains($0.id) }) { p in
                        Button {
                            if selection.contains(p.id) { selection.remove(p.id) } else { selection.insert(p.id) }
                        } label: { PhotoCell(photo: p, selected: selection.contains(p.id)) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
            .background(Theme.cream)
            .navigationTitle(selection.isEmpty ? "Select photos" : "\(selection.count) selected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onDone(photos.filter { selection.contains($0.id) })
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
    }
}

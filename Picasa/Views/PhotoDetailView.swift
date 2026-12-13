import SwiftData
import SwiftUI

/// One memory: the photo, the story behind it, who's in it and where it lives.
struct PhotoDetailView: View {
    @Bindable var photo: PhotoItem
    @EnvironmentObject private var router: AppRouter
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var dirty = false
    @State private var showPersonPicker = false
    @State private var showAlbumPicker = false
    @State private var showAnimation = false
    @State private var confirmDelete = false
    @State private var share: ShareItem?
    @State private var suggesting = false
    @State private var storyPrompt: String?
    @State private var toast: String?
    @FocusState private var focused: Field?

    enum Field { case title, story, date, place }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                photoCard
                quickTools
                storyCard
                peopleSection
                albumsSection
                versionsSection
                infoSection
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.cream.ignoresSafeArea())
        .navigationTitle(photo.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    photo.isFavorite.toggle()
                    markDirty()
                } label: {
                    Image(systemName: photo.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(photo.isFavorite ? Theme.rose : Theme.inkText)
                }
                .accessibilityLabel(photo.isFavorite ? "Remove from favourites" : "Add to favourites")
                Button {
                    if let img = ImageStore.shared.image(for: photo.currentFile) { share = ShareItem(items: [img]) }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share photo")
                Menu {
                    Button { showAlbumPicker = true } label: { Label("Add to album", systemImage: "rectangle.stack.badge.plus") }
                    Button {
                        if let img = ImageStore.shared.image(for: photo.currentFile) {
                            PhotoLibraryExporter.save(image: img) { ok in toast = ok ? "Saved to Photos" : "Allow photo access to save" }
                        }
                    } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                    Button { router.editorRequest = EditorRequest(photo: photo, tool: .crop) } label: { Label("Crop", systemImage: "crop") }
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
            }
        }
        .onChange(of: focused) { _, f in if f == nil { commit() } }
        .onDisappear { commit() }
        .sheet(isPresented: $showPersonPicker) {
            PersonPickerSheet(photo: photo)
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet { album in
                LibraryService.add([photo], to: album, context: context)
                toast = "Added to \(album.name)"
            }
        }
        .sheet(isPresented: $showAnimation) {
            if let f = photo.animationFile { AnimationPlayerSheet(url: ImageStore.shared.url(for: f)) }
        }
        .sheet(item: $share) { ActivityView(items: $0.items) }
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete from Picasa and the cloud", role: .destructive) {
                LibraryService.delete([photo], context: context)
                dismiss()
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ToastView(text: toast).padding(.top, 8).task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    self.toast = nil
                }
            }
        }
    }

    // MARK: Sections

    private var photoCard: some View {
        StoredImage(file: photo.currentFile, maxPixel: 1600, contentMode: .fit)
            .aspectRatio(photo.aspectRatio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white))
            .cardShadow()
            .overlay(alignment: .bottomTrailing) {
                if photo.animationFile != nil {
                    Button { showAnimation = true } label: {
                        Label("Animated", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(Capsule().fill(Theme.rose))
                    }
                    .padding(18)
                }
            }
            .padding(.top, 8)
    }

    private var quickTools: some View {
        VStack(spacing: 12) {
            Button {
                router.editorRequest = EditorRequest(photo: photo, tool: nil)
            } label: {
                Label("Edit & restore", systemImage: "wand.and.stars")
            }
            .buttonStyle(PillButtonStyle())
            HStack(spacing: 10) {
                quick(.totalRestore)
                quick(.colorize)
                quick(.descratch)
                quick(.animate)
            }
        }
    }

    private func quick(_ tool: EditorTool) -> some View {
        Button {
            router.editorRequest = EditorRequest(photo: photo, tool: tool)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: tool.icon).font(.system(size: 19))
                Text(tool.shortTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Theme.inkText)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: Theme.radiusM).fill(.white))
            .cardShadow()
        }
        .buttonStyle(.plain)
    }

    private var storyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("The story").font(Theme.title(20)).foregroundStyle(Theme.inkText)
                Spacer()
                Button {
                    suggest()
                } label: {
                    HStack(spacing: 6) {
                        if suggesting { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
                        Text("Suggest")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.rose)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(Capsule().fill(Theme.roseSoft))
                }
                .disabled(suggesting)
                .frame(minHeight: 44)
                .accessibilityLabel("Suggest a title and story prompt with AI")
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField("Give it a title", text: $photo.title)
                    .font(Theme.handwriting(24))
                    .foregroundStyle(Theme.inkText)
                    .focused($focused, equals: .title)
                    .onChange(of: photo.title) { _, _ in dirty = true }
                Rectangle().fill(Theme.paperLine).frame(height: 1)
                ZStack(alignment: .topLeading) {
                    if photo.story.isEmpty {
                        Text(storyPrompt ?? "What's the story of this photo?")
                            .font(Theme.handwriting(19))
                            .foregroundStyle(Theme.mutedText.opacity(0.7))
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $photo.story)
                        .font(Theme.handwriting(19))
                        .foregroundStyle(Theme.inkText)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .focused($focused, equals: .story)
                        .onChange(of: photo.story) { _, _ in dirty = true }
                }
                Rectangle().fill(Theme.paperLine).frame(height: 1)
                HStack(spacing: 12) {
                    Image(systemName: "calendar").foregroundStyle(Theme.mutedText)
                    TextField("When? e.g. Summer 1974", text: $photo.dateText)
                        .font(Theme.handwriting(18))
                        .focused($focused, equals: .date)
                        .onChange(of: photo.dateText) { _, _ in dirty = true }
                }
                .frame(minHeight: 44)
                HStack(spacing: 12) {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.mutedText)
                    TextField("Where? e.g. Blockley", text: $photo.place)
                        .font(Theme.handwriting(18))
                        .focused($focused, equals: .place)
                        .onChange(of: photo.place) { _, _ in dirty = true }
                }
                .frame(minHeight: 44)
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous)
                    .fill(Theme.paper)
            )
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous).strokeBorder(Theme.paperLine))
        }
    }

    private var peopleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Who's in this photo").font(Theme.title(20)).foregroundStyle(Theme.inkText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(photo.people.sorted { $0.name < $1.name }) { person in
                        NavigationLink {
                            PersonDetailView(person: person)
                        } label: {
                            VStack(spacing: 6) {
                                PersonAvatar(person: person, size: 60)
                                Text(person.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.inkText).lineLimit(1)
                            }
                            .frame(width: 72)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                LibraryService.untag(person, in: photo, context: context)
                            } label: { Label("Remove from photo", systemImage: "person.crop.circle.badge.minus") }
                        }
                    }
                    Button { showPersonPicker = true } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(Theme.mutedText)
                                .frame(width: 60, height: 60)
                                .background(Circle().fill(.white))
                                .overlay(Circle().strokeBorder(Theme.paperLine, lineWidth: 1.5))
                            Text("Add person").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.mutedText)
                        }
                        .frame(width: 80)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var albumsSection: some View {
        if !photo.albums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("In albums").font(Theme.title(20)).foregroundStyle(Theme.inkText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photo.albums) { album in
                            NavigationLink {
                                AlbumDetailView(album: album)
                            } label: {
                                Label(album.name, systemImage: "rectangle.stack")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.inkText)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 40)
                                    .background(Capsule().fill(.white))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var versionsSection: some View {
        if !photo.versionFiles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Versions").font(Theme.title(20)).foregroundStyle(Theme.inkText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        versionThumb(file: photo.originalFile, label: "Original")
                        ForEach(Array(photo.versionFiles.enumerated()), id: \.offset) { i, f in
                            versionThumb(file: f, label: "V\(i + 1)")
                        }
                    }
                }
                Text("Tap a version to make it the one you see and share. Your original scan is always kept.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.mutedText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func versionThumb(file: String, label: String) -> some View {
        Button {
            LibraryService.revert(photo, toFile: file, context: context)
        } label: {
            VStack(spacing: 4) {
                StoredImage(file: file, maxPixel: 200)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(photo.currentFile == file ? Theme.rose : .clear, lineWidth: 3))
                Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.inkText)
            }
        }
        .buttonStyle(.plain)
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            infoRow("Added", photo.createdAt.formatted(date: .abbreviated, time: .shortened))
            infoRow("Source", photo.source.label)
            infoRow("Size", "\(photo.pixelWidth) × \(photo.pixelHeight)")
            infoRow("Cloud", photo.isBackedUp ? "Backed up" : "Waiting to back up")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusM).fill(.white))
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(Theme.mutedText)
            Spacer()
            Text(v).foregroundStyle(Theme.inkText)
        }
        .font(.system(size: 14))
    }

    // MARK: Actions

    private func markDirty() {
        dirty = true
        commit()
    }

    private func commit() {
        guard dirty else { return }
        dirty = false
        photo.touch()
        try? context.save()
        CloudSync.shared.kick()
    }

    private func suggest() {
        guard let img = ImageStore.shared.thumbnail(for: photo.currentFile, maxPixel: 1024) else { return }
        suggesting = true
        Task {
            defer { suggesting = false }
            do {
                let d = try await PicasaAPI.shared.describe(image: img)
                if photo.title.isEmpty, !d.title.isEmpty { photo.title = d.title }
                if photo.dateText.isEmpty, d.decade.lowercased() != "unknown", !d.decade.isEmpty { photo.dateText = "The \(d.decade)" }
                if !d.storyPrompt.isEmpty { storyPrompt = d.storyPrompt }
                markDirty()
            } catch {
                toast = error.localizedDescription
            }
        }
    }
}

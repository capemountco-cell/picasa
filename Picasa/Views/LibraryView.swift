import SwiftData
import SwiftUI

struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", favorites = "Favourites", stories = "With stories", animated = "Animated", notBackedUp = "Not backed up"
        var id: String { rawValue }
    }

    @EnvironmentObject private var router: AppRouter
    @Environment(\.modelContext) private var context
    @Query(sort: \PhotoItem.createdAt, order: .reverse) private var photos: [PhotoItem]

    @State private var filter: Filter = .all
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    @State private var showAlbumPicker = false
    @State private var confirmDelete = false
    @State private var share: ShareItem?
    @State private var toast: String?

    private var filtered: [PhotoItem] {
        switch filter {
        case .all: return photos
        case .favorites: return photos.filter(\.isFavorite)
        case .stories: return photos.filter { !$0.story.isEmpty }
        case .animated: return photos.filter { $0.animationFile != nil }
        case .notBackedUp: return photos.filter { !$0.isBackedUp }
        }
    }

    private var sections: [(String, [PhotoItem])] {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        var order: [String] = []
        var groups: [String: [PhotoItem]] = [:]
        for p in filtered {
            let key = f.string(from: p.createdAt)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(p)
        }
        return order.map { ($0, groups[$0]!) }
    }

    private var selectedPhotos: [PhotoItem] { photos.filter { selection.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Library", subtitle: "\(photos.count) photos") {
                        if !photos.isEmpty {
                            Button(selecting ? "Done" : "Select") {
                                selecting.toggle()
                                selection.removeAll()
                            }
                            .font(.system(size: 16, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                        }
                    }
                    filterChips
                    if photos.isEmpty {
                        EmptyStateView(icon: "photo.stack", title: "No photos yet",
                                       message: "Scan your first prints with Rapid Capture — a whole pile takes just a few minutes.",
                                       actionTitle: "Start scanning") { router.scannerMode = .rapid }
                    } else if filtered.isEmpty {
                        EmptyStateView(icon: "line.3.horizontal.decrease.circle", title: "Nothing here",
                                       message: "No photos match “\(filter.rawValue)”.")
                    } else {
                        ForEach(sections, id: \.0) { title, items in
                            Text(title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(Theme.inkText)
                                .padding(.horizontal, 20)
                                .padding(.top, 6)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                                ForEach(items) { p in cell(p) }
                            }
                            .padding(.horizontal, 3)
                        }
                    }
                }
                .padding(.bottom, selecting ? 90 : 20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PhotoItem.self) { PhotoDetailView(photo: $0) }
            .overlay(alignment: .bottom) { if selecting { selectionBar } }
            .overlay(alignment: .top) {
                if let toast {
                    ToastView(text: toast).padding(.top, 8).task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        self.toast = nil
                    }
                }
            }
            .sheet(isPresented: $showAlbumPicker) {
                AlbumPickerSheet { album in
                    LibraryService.add(selectedPhotos, to: album, context: context)
                    toast = "Added \(selection.count) to \(album.name)"
                    selecting = false
                    selection.removeAll()
                }
            }
            .sheet(item: $share) { ActivityView(items: $0.items) }
            .confirmationDialog("Delete \(selection.count) photo\(selection.count == 1 ? "" : "s")?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete from Picasa and the cloud", role: .destructive) {
                    LibraryService.delete(selectedPhotos, context: context)
                    selection.removeAll()
                    selecting = false
                }
            } message: {
                Text("This can't be undone. Shared album links will no longer include them.")
            }
        }
    }

    @ViewBuilder
    private func cell(_ p: PhotoItem) -> some View {
        if selecting {
            Button {
                if selection.contains(p.id) { selection.remove(p.id) } else { selection.insert(p.id) }
            } label: {
                PhotoCell(photo: p, selected: selection.contains(p.id))
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: p) { PhotoCell(photo: p) }
                .buttonStyle(.plain)
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    Button {
                        filter = f
                    } label: {
                        Text(f.rawValue)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(filter == f ? .white : Theme.inkText)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(filter == f ? Theme.inkText : .white))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            barButton("rectangle.stack.badge.plus", "Album") { showAlbumPicker = true }
            barButton("square.and.arrow.up", "Share") {
                let images = selectedPhotos.compactMap { ImageStore.shared.image(for: $0.currentFile) }
                share = ShareItem(items: images)
            }
            barButton("square.and.arrow.down", "Save") {
                let images = selectedPhotos.compactMap { ImageStore.shared.image(for: $0.currentFile) }
                PhotoLibraryExporter.save(images: images) { n in toast = n > 0 ? "Saved \(n) to Photos" : "Allow photo access to save" }
            }
            barButton("trash", "Delete", tint: Theme.rose) { confirmDelete = true }
        }
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.5 : 1)
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(RoundedRectangle(cornerRadius: Theme.radiusL).fill(.white).cardShadow())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func barButton(_ icon: String, _ label: String, tint: Color = Theme.inkText, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 19))
                Text(label).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.plain)
    }
}

import SwiftUI

/// Loads a downsampled image from the store off the main thread.
struct StoredImage: View {
    let file: String?
    var maxPixel: CGFloat = 600
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(Theme.paperLine.opacity(0.6))
            }
        }
        .task(id: "\(file ?? "")#\(maxPixel)") {
            guard let file else {
                image = nil
                return
            }
            let px = maxPixel
            image = await Task.detached(priority: .userInitiated) {
                ImageStore.shared.thumbnail(for: file, maxPixel: px)
            }.value
        }
    }
}

/// Square grid cell for a photo.
struct PhotoCell: View {
    let photo: PhotoItem
    var selected: Bool? = nil

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(StoredImage(file: photo.currentFile, maxPixel: 400))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if photo.animationFile != nil { badge("play.fill") }
                    if photo.isFavorite { badge("heart.fill") }
                    if !photo.story.isEmpty { badge("text.quote") }
                }
                .padding(5)
            }
            .overlay(alignment: .topTrailing) {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selected ? Theme.rose : .white)
                        .background(Circle().fill(selected ? .white : .black.opacity(0.2)))
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
    }

    private func badge(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(.black.opacity(0.45)))
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(Theme.rose)
                .frame(width: 84, height: 84)
                .background(Circle().fill(Theme.roseSoft))
            Text(title).font(Theme.title(20)).foregroundStyle(Theme.inkText)
            Text(message)
                .font(Theme.body(15))
                .foregroundStyle(Theme.mutedText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PillButtonStyle())
                    .frame(maxWidth: 240)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }
}

/// Round avatar for a person (face crop or initials).
struct PersonAvatar: View {
    let person: Person
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            if let file = person.avatarFile {
                StoredImage(file: file, maxPixel: 200)
            } else {
                Theme.roseSoft
                Text(person.initials)
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(Theme.rose)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
        .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
    }
}

/// Screen header in the large bold style of the reference designs.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.display(34)).foregroundStyle(Theme.inkText)
                if let subtitle {
                    Text(subtitle).font(Theme.body(15)).foregroundStyle(Theme.mutedText)
                }
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Cloud status line ("All 124 photos backed up").
struct CloudStatusPill: View {
    @ObservedObject var cloud = CloudSync.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(cloud.lastError != nil ? Theme.rose : Theme.mutedText)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(.white))
        .cardShadow()
    }

    private var icon: String {
        if !cloud.enabled { return "icloud.slash" }
        if cloud.lastError != nil { return "exclamationmark.icloud" }
        if cloud.pendingCount > 0 { return "arrow.triangle.2.circlepath.icloud" }
        return "checkmark.icloud"
    }

    private var text: String {
        if !cloud.enabled { return "Cloud backup off" }
        if cloud.pendingCount > 0 { return "Backing up \(cloud.pendingCount)…" }
        if cloud.lastError != nil { return "Backup paused" }
        return cloud.backedUpCount == 0 ? "Cloud ready" : "\(cloud.backedUpCount) backed up"
    }
}

/// Simple share-sheet wrapper for files and links.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let items: [Any]
}

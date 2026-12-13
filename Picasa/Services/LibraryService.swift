import Foundation
import Photos
import SwiftData
import UIKit

/// User preferences (also bound with @AppStorage in Settings).
enum SettingsKey {
    static let autoCrop = "settings.autoCrop"
    static let rapidToAlbum = "settings.rapidToAlbum"
    static let saveToPhotos = "settings.saveToPhotos"
    static let glareShots = "settings.glareShots"
    static let haptics = "settings.haptics"
    static let onboardingDone = "onboarding.done"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

/// Creates, edits and deletes photos (files + database rows) in one place.
@MainActor
enum LibraryService {
    @discardableResult
    static func addScan(_ image: UIImage, source: PhotoSource, context: ModelContext,
                        batchID: UUID? = nil, album: Album? = nil) throws -> PhotoItem {
        let file = try ImageStore.shared.saveJPEG(image)
        let size = image.pixelSize
        let item = PhotoItem(file: file, source: source, width: Int(size.width), height: Int(size.height), batchID: batchID)
        context.insert(item)
        if let album {
            album.photos.append(item)
            album.touch()
        }
        try context.save()
        if SettingsKey.bool(SettingsKey.saveToPhotos, default: false) {
            PhotoLibraryExporter.save(image: image)
        }
        CloudSync.shared.kick()
        return item
    }

    /// Saves an edited version as the photo's current image (keeping the original and history).
    static func saveVersion(_ image: UIImage, to photo: PhotoItem, context: ModelContext) throws {
        let file = try ImageStore.shared.saveJPEG(image)
        photo.versionFiles.append(file)
        photo.currentFile = file
        photo.pixelWidth = Int(image.pixelSize.width)
        photo.pixelHeight = Int(image.pixelSize.height)
        photo.touch()
        try context.save()
        CloudSync.shared.kick()
    }

    /// Makes an earlier version (or the original) current again.
    static func revert(_ photo: PhotoItem, toFile file: String, context: ModelContext) {
        guard let img = ImageStore.shared.image(for: file) else { return }
        photo.currentFile = file
        photo.pixelWidth = Int(img.pixelSize.width)
        photo.pixelHeight = Int(img.pixelSize.height)
        photo.touch()
        try? context.save()
        CloudSync.shared.kick()
    }

    static func attachAnimation(_ data: Data, to photo: PhotoItem, context: ModelContext) throws {
        let file = try ImageStore.shared.save(data: data, ext: "mp4")
        ImageStore.shared.delete(photo.animationFile)
        photo.animationFile = file
        photo.updatedAt = .now
        try context.save()
    }

    static func delete(_ photos: [PhotoItem], context: ModelContext) {
        for photo in photos {
            let files = [photo.originalFile] + photo.versionFiles + [photo.animationFile].compactMap { $0 }
            for f in Set(files) { ImageStore.shared.delete(f) }
            for album in photo.albums { album.touch() }
            CloudSync.shared.notePhotoDeleted(photo.id)
            context.delete(photo)
        }
        try? context.save()
        CloudSync.shared.refreshCounts()
    }

    static func delete(_ album: Album, context: ModelContext) {
        CloudSync.shared.noteAlbumDeleted(album.id)
        context.delete(album)
        try? context.save()
    }

    static func add(_ photos: [PhotoItem], to album: Album, context: ModelContext) {
        for p in photos where !album.photos.contains(where: { $0.id == p.id }) {
            album.photos.append(p)
        }
        album.touch()
        try? context.save()
        CloudSync.shared.kick()
    }

    static func remove(_ photos: [PhotoItem], from album: Album, context: ModelContext) {
        let ids = Set(photos.map(\.id))
        album.photos.removeAll { ids.contains($0.id) }
        album.touch()
        try? context.save()
        CloudSync.shared.kick()
    }

    static func tag(_ person: Person, in photo: PhotoItem, context: ModelContext) {
        guard !photo.people.contains(where: { $0.id == person.id }) else { return }
        photo.people.append(person)
        photo.touch()
        if person.avatarFile == nil { person.avatarFile = FaceCropper.avatar(from: photo, index: photo.people.count - 1) }
        try? context.save()
        CloudSync.shared.kick()
    }

    static func untag(_ person: Person, in photo: PhotoItem, context: ModelContext) {
        photo.people.removeAll { $0.id == person.id }
        photo.touch()
        try? context.save()
        CloudSync.shared.kick()
    }
}

/// Saves images and videos to the system photo library.
enum PhotoLibraryExporter {
    static func save(image: UIImage, completion: ((Bool) -> Void)? = nil) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }, completionHandler: { ok, _ in DispatchQueue.main.async { completion?(ok) } })
        }
    }

    static func save(images: [UIImage], completion: @escaping (Int) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(0) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                for img in images { PHAssetChangeRequest.creationRequestForAsset(from: img) }
            }, completionHandler: { ok, _ in DispatchQueue.main.async { completion(ok ? images.count : 0) } })
        }
    }

    static func saveVideo(at url: URL, completion: ((Bool) -> Void)? = nil) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }, completionHandler: { ok, _ in DispatchQueue.main.async { completion?(ok) } })
        }
    }
}

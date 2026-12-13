import Foundation
import SwiftData

/// How a photo entered the library.
enum PhotoSource: String, Codable, CaseIterable {
    case rapid, glareFree, single, imported, cloud, shared

    var label: String {
        switch self {
        case .rapid: return "Rapid capture"
        case .glareFree: return "Glare-free scan"
        case .single: return "Scan"
        case .imported: return "Imported"
        case .cloud: return "Restored from cloud"
        case .shared: return "Shared album"
        }
    }
}

@Model
final class PhotoItem {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var updatedAt: Date
    /// File name (in ImageStore) of the untouched scan.
    var originalFile: String
    /// File name of the version currently shown.
    var currentFile: String
    /// Saved edits, oldest first (file names). The original is not included.
    var versionFiles: [String]
    /// AI animation (mp4) file name, if any.
    var animationFile: String?
    var title: String
    var story: String
    var dateText: String
    var place: String
    var isFavorite: Bool
    var sourceRaw: String
    var pixelWidth: Int
    var pixelHeight: Int
    /// Bumped whenever something the cloud keeps changes; compared with `cloudSyncedRevision`.
    var revision: Int
    var cloudSyncedRevision: Int
    /// Which local file was last uploaded (so metadata-only changes skip re-uploading the image).
    var cloudUploadedFile: String?
    /// The batch (rapid-capture session) the photo was scanned in.
    var batchID: UUID?

    @Relationship(inverse: \Album.photos) var albums: [Album] = []
    @Relationship(inverse: \Person.photos) var people: [Person] = []

    init(id: UUID = UUID(),
         file: String,
         source: PhotoSource,
         width: Int,
         height: Int,
         createdAt: Date = .now,
         batchID: UUID? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.originalFile = file
        self.currentFile = file
        self.versionFiles = []
        self.animationFile = nil
        self.title = ""
        self.story = ""
        self.dateText = ""
        self.place = ""
        self.isFavorite = false
        self.sourceRaw = source.rawValue
        self.pixelWidth = width
        self.pixelHeight = height
        self.revision = 1
        self.cloudSyncedRevision = 0
        self.cloudUploadedFile = nil
        self.batchID = batchID
    }

    var source: PhotoSource { PhotoSource(rawValue: sourceRaw) ?? .imported }
    var isBackedUp: Bool { cloudSyncedRevision >= revision }
    var aspectRatio: CGFloat { pixelHeight > 0 ? CGFloat(pixelWidth) / CGFloat(pixelHeight) : 0.75 }
    var displayTitle: String { title.isEmpty ? (dateText.isEmpty ? "Untitled memory" : dateText) : title }

    /// Marks metadata or image as changed so cloud sync picks it up.
    func touch() {
        revision += 1
        updatedAt = .now
    }
}

@Model
final class Album {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var shareURL: String?
    var coverPhotoID: UUID?
    var revision: Int
    var cloudSyncedRevision: Int
    @Relationship(deleteRule: .nullify) var photos: [PhotoItem] = []

    init(id: UUID = UUID(), name: String, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.shareURL = nil
        self.coverPhotoID = nil
        self.revision = 1
        self.cloudSyncedRevision = 0
    }

    /// Photos in a stable order (oldest scan first, like a physical album).
    var orderedPhotos: [PhotoItem] { photos.sorted { $0.createdAt < $1.createdAt } }

    var cover: PhotoItem? {
        if let id = coverPhotoID, let p = photos.first(where: { $0.id == id }) { return p }
        return orderedPhotos.first
    }

    func touch() {
        revision += 1
        updatedAt = .now
    }
}

@Model
final class Person {
    @Attribute(.unique) var id: UUID
    var name: String
    var relation: String
    var avatarFile: String?
    var createdAt: Date
    @Relationship(deleteRule: .nullify) var photos: [PhotoItem] = []

    init(id: UUID = UUID(), name: String, relation: String = "") {
        self.id = id
        self.name = name
        self.relation = relation
        self.avatarFile = nil
        self.createdAt = .now
    }

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

enum PicasaSchema {
    static let models: [any PersistentModel.Type] = [PhotoItem.self, Album.self, Person.self]

    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        if inMemory {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [config])
        }
        // Make sure Application Support exists on first launch so the store is
        // created on disk (and never silently falls back to memory).
        let dir = URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = ModelConfiguration(schema: schema, url: dir.appending(path: "Picasa.store"))
        return try ModelContainer(for: schema, configurations: [config])
    }
}

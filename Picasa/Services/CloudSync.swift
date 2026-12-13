import Foundation
import SwiftData
import UIKit

/// Keeps every photo and album backed up to the Picasa cloud (Supabase Storage),
/// and creates public one-tap download links for albums.
@MainActor
final class CloudSync: ObservableObject {
    static let shared = CloudSync()

    @Published var enabled: Bool {
        didSet {
            if !Self.isRunningTests { UserDefaults.standard.set(enabled, forKey: Keys.enabled) }
            if enabled { kick() }
        }
    }
    @Published private(set) var account: PicasaAPI.Account?
    @Published private(set) var isSyncing = false
    @Published private(set) var pendingCount = 0
    @Published private(set) var backedUpCount = 0
    @Published private(set) var lastError: String?
    @Published private(set) var lastSyncedAt: Date?

    private let api: PicasaAPI
    private var container: ModelContainer?
    private var kickTask: Task<Void, Never>?
    private var runningTask: Task<Void, Never>?
    private var pending: PendingDeletes

    private enum Keys {
        static let enabled = "picasa.cloud.enabled"
        static let account = "picasa.cloud.account"
        static let deletes = "picasa.cloud.pendingDeletes"
    }

    static var isRunningTests: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    struct PendingDeletes: Codable, Equatable {
        var photos: [UUID] = []
        var albums: [UUID] = []
        var isEmpty: Bool { photos.isEmpty && albums.isEmpty }
    }

    init(api: PicasaAPI = .shared) {
        self.api = api
        // Never touch the real backend from unit tests (the test host launches the app).
        self.enabled = Self.isRunningTests ? false : (UserDefaults.standard.object(forKey: Keys.enabled) as? Bool ?? true)
        if let data = Keychain.get(Keys.account), let acct = try? JSONDecoder().decode(PicasaAPI.Account.self, from: data) {
            self.account = acct
        }
        if let data = UserDefaults.standard.data(forKey: Keys.deletes),
           let p = try? JSONDecoder().decode(PendingDeletes.self, from: data) {
            pending = p
        } else {
            pending = PendingDeletes()
        }
    }

    func attach(_ container: ModelContainer) {
        self.container = container
        refreshCounts()
        kick()
    }

    private var context: ModelContext? { container?.mainContext }

    // MARK: Account

    func ensureAccount() async throws -> PicasaAPI.Account {
        if let account { return account }
        let acct = try await api.register()
        setAccount(acct)
        return acct
    }

    private func setAccount(_ acct: PicasaAPI.Account?) {
        account = acct
        if let acct, let data = try? JSONEncoder().encode(acct) {
            Keychain.set(data, for: Keys.account)
        } else {
            Keychain.delete(Keys.account)
        }
    }

    // MARK: Change notifications

    func notePhotoDeleted(_ id: UUID) {
        pending.photos.append(id)
        savePending()
        kick()
    }

    func noteAlbumDeleted(_ id: UUID) {
        pending.albums.append(id)
        savePending()
        kick()
    }

    private func savePending() {
        if let data = try? JSONEncoder().encode(pending) { UserDefaults.standard.set(data, forKey: Keys.deletes) }
    }

    /// Schedules a sync shortly (debounced so bursts of scans upload together).
    func kick(after delay: TimeInterval = 1.5) {
        refreshCounts()
        guard enabled else { return }
        kickTask?.cancel()
        kickTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func refreshCounts() {
        guard let context else { return }
        let all = (try? context.fetch(FetchDescriptor<PhotoItem>())) ?? []
        backedUpCount = all.filter(\.isBackedUp).count
        pendingCount = all.count - backedUpCount
    }

    // MARK: Sync

    func syncNow() async {
        if let runningTask {
            await runningTask.value
            return
        }
        let task = Task { await self.performSync() }
        runningTask = task
        await task.value
        runningTask = nil
    }

    private func performSync() async {
        guard enabled, let context else { return }
        isSyncing = true
        defer {
            isSyncing = false
            refreshCounts()
        }
        do {
            let acct = try await ensureAccount()

            // Deletions first.
            for id in pending.photos {
                try await api.deletePhoto(acct, photoID: id)
                pending.photos.removeAll { $0 == id }
                savePending()
            }
            for id in pending.albums {
                try await api.deleteAlbum(acct, albumID: id)
                pending.albums.removeAll { $0 == id }
                savePending()
            }

            // Photos.
            var round = 0
            while round < 200 {
                round += 1
                let dirty = try context.fetch(FetchDescriptor<PhotoItem>(sortBy: [SortDescriptor(\.createdAt)]))
                    .filter { !$0.isBackedUp }
                guard let photo = dirty.first else { break }
                try await upload(photo, account: acct)
                refreshCounts()
            }

            // Albums.
            let albums = try context.fetch(FetchDescriptor<Album>()).filter { $0.cloudSyncedRevision < $0.revision }
            for album in albums {
                try await uploadAlbum(album, account: acct)
            }
            lastError = nil
            lastSyncedAt = .now
        } catch {
            lastError = error.localizedDescription
            // Retry later with a longer delay.
            kick(after: 30)
        }
    }

    private func upload(_ photo: PhotoItem, account: PicasaAPI.Account) async throws {
        let targetRevision = photo.revision
        let file = photo.currentFile
        var jpeg: Data?
        if photo.cloudUploadedFile != file {
            let url = ImageStore.shared.url(for: file)
            jpeg = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
                return img.resized(maxDimension: Config.cloudMaxDimension).jpegData(compressionQuality: 0.9)
            }.value
            if jpeg == nil {
                // The file is gone; nothing to upload. Mark as synced so we don't loop.
                photo.cloudSyncedRevision = targetRevision
                return
            }
        }
        try await api.uploadPhoto(account, photoID: photo.id, imageJPEG: jpeg, meta: Self.meta(for: photo))
        photo.cloudUploadedFile = file
        photo.cloudSyncedRevision = targetRevision
        try? context?.save()
    }

    static func meta(for photo: PhotoItem) -> [String: Any] {
        [
            "title": photo.title,
            "story": photo.story,
            "date_text": photo.dateText,
            "place": photo.place,
            "is_favorite": photo.isFavorite,
            "people": photo.people.map(\.name).sorted(),
            "created_at": ISO8601DateFormatter().string(from: photo.createdAt),
        ]
    }

    private func uploadAlbum(_ album: Album, account: PicasaAPI.Account) async throws {
        let target = album.revision
        try await api.upsertAlbum(account, albumID: album.id, name: album.name, photoIDs: album.orderedPhotos.map(\.id))
        album.cloudSyncedRevision = target
        try? context?.save()
    }

    // MARK: Sharing

    /// Uploads the album (and any of its photos not yet backed up), then returns its public download link.
    func shareLink(for album: Album, progress: @escaping (Double) -> Void) async throws -> URL {
        let acct = try await ensureAccount()
        let photos = album.orderedPhotos
        let total = max(1, photos.count)
        var done = photos.filter(\.isBackedUp).count
        progress(Double(done) / Double(total))
        for photo in photos where !photo.isBackedUp {
            try await upload(photo, account: acct)
            done += 1
            progress(Double(done) / Double(total))
        }
        try await uploadAlbum(album, account: acct)
        let url = try await api.shareAlbum(acct, albumID: album.id)
        album.shareURL = url.absoluteString
        try? context?.save()
        refreshCounts()
        return url
    }

    func stopSharing(_ album: Album) async throws {
        let acct = try await ensureAccount()
        try await api.unshareAlbum(acct, albumID: album.id)
        album.shareURL = nil
        try? context?.save()
    }

    // MARK: Restore

    /// Switches to the account in `recoveryCode` and downloads everything not on this phone.
    func restore(recoveryCode: String, progress: @escaping (Int, Int) -> Void) async throws -> Int {
        guard let acct = PicasaAPI.Account.parse(recoveryCode: recoveryCode) else {
            throw APIError.server(code: "bad_account", status: 400)
        }
        let library = try await api.library(acct) // validates the code before we switch
        setAccount(acct)
        return try await importLibrary(library, progress: progress)
    }

    /// Re-downloads anything in this account's cloud that's missing locally.
    func restoreMissing(progress: @escaping (Int, Int) -> Void) async throws -> Int {
        let acct = try await ensureAccount()
        return try await importLibrary(try await api.library(acct), progress: progress)
    }

    private func importLibrary(_ library: (photos: [PicasaAPI.CloudPhoto], albums: [PicasaAPI.CloudAlbum]),
                               progress: @escaping (Int, Int) -> Void) async throws -> Int {
        guard let context else { return 0 }
        let existing = Set(((try? context.fetch(FetchDescriptor<PhotoItem>())) ?? []).map(\.id))
        let missing = library.photos.filter { !existing.contains($0.id) }
        var imported = 0
        var byID: [UUID: PhotoItem] = [:]
        for (i, cp) in missing.enumerated() {
            progress(i, missing.count)
            guard let url = cp.url, let fetched = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: fetched.0),
                  let file = try? ImageStore.shared.save(data: fetched.0, ext: "jpg") else { continue }
            let item = PhotoItem(id: cp.id, file: file, source: .cloud,
                                 width: Int(image.pixelSize.width), height: Int(image.pixelSize.height),
                                 createdAt: cp.createdAt ?? .now)
            apply(cp, to: item, context: context)
            item.cloudUploadedFile = file
            item.cloudSyncedRevision = item.revision
            context.insert(item)
            byID[cp.id] = item
            imported += 1
        }
        progress(missing.count, missing.count)

        let allPhotos = (try? context.fetch(FetchDescriptor<PhotoItem>())) ?? []
        for p in allPhotos { byID[p.id] = p }
        let localAlbums = (try? context.fetch(FetchDescriptor<Album>())) ?? []
        for ca in library.albums {
            let album = localAlbums.first { $0.id == ca.id } ?? {
                let a = Album(id: ca.id, name: ca.name)
                context.insert(a)
                return a
            }()
            album.name = ca.name
            album.shareURL = ca.shareURL?.absoluteString
            for pid in ca.photoIDs {
                if let p = byID[pid], !album.photos.contains(where: { $0.id == pid }) { album.photos.append(p) }
            }
            album.cloudSyncedRevision = album.revision
        }
        try? context.save()
        refreshCounts()
        return imported
    }

    private func apply(_ cp: PicasaAPI.CloudPhoto, to item: PhotoItem, context: ModelContext) {
        item.title = cp.title
        item.story = cp.story
        item.dateText = cp.dateText
        item.place = cp.place
        item.isFavorite = cp.isFavorite
        let people = (try? context.fetch(FetchDescriptor<Person>())) ?? []
        for name in cp.people where !name.isEmpty {
            if let person = people.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                item.people.append(person)
            } else {
                let person = Person(name: name)
                context.insert(person)
                item.people.append(person)
            }
        }
    }

    /// Imports a shared album from someone's link into this library.
    func importShared(link: URL, progress: @escaping (Int, Int) -> Void) async throws -> Album? {
        guard let context else { return nil }
        let shared = try await api.sharedAlbum(link: link)
        let album = Album(name: shared.name)
        context.insert(album)
        for (i, cp) in shared.photos.enumerated() {
            progress(i, shared.photos.count)
            guard let url = cp.url, let fetched = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: fetched.0),
                  let file = try? ImageStore.shared.save(data: fetched.0, ext: "jpg") else { continue }
            let item = PhotoItem(file: file, source: .shared, width: Int(image.pixelSize.width), height: Int(image.pixelSize.height))
            apply(cp, to: item, context: context)
            context.insert(item)
            album.photos.append(item)
        }
        progress(shared.photos.count, shared.photos.count)
        try? context.save()
        kick()
        return album
    }
}

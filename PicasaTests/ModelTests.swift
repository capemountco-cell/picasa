import SwiftData
import XCTest
@testable import Picasa

@MainActor
final class ModelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try PicasaSchema.makeContainer(inMemory: true)
    }

    private func image(_ w: CGFloat = 80, _ h: CGFloat = 60) -> UIImage {
        ImageProcessor.shared.render(CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: w, height: h)))!
    }

    func testAddScanStoresFileAndRow() throws {
        let item = try LibraryService.addScan(image(), source: .rapid, context: context)
        XCTAssertTrue(ImageStore.shared.exists(item.currentFile))
        XCTAssertEqual(item.pixelWidth, 80)
        XCTAssertEqual(item.source, .rapid)
        XCTAssertFalse(item.isBackedUp)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PhotoItem>()).count, 1)
    }

    func testAddScanIntoAlbum() throws {
        let album = Album(name: "Shoebox")
        context.insert(album)
        let a = try LibraryService.addScan(image(), source: .rapid, context: context, album: album)
        let b = try LibraryService.addScan(image(), source: .rapid, context: context, album: album)
        XCTAssertEqual(album.photos.count, 2)
        XCTAssertEqual(Set(album.orderedPhotos.map(\.id)), Set([a.id, b.id]))
        XCTAssertEqual(a.albums.first?.id, album.id)
    }

    func testSaveVersionKeepsOriginal() throws {
        let item = try LibraryService.addScan(image(), source: .single, context: context)
        let original = item.originalFile
        let rev = item.revision
        try LibraryService.saveVersion(image(160, 120), to: item, context: context)
        XCTAssertEqual(item.originalFile, original)
        XCTAssertNotEqual(item.currentFile, original)
        XCTAssertEqual(item.versionFiles.count, 1)
        XCTAssertEqual(item.pixelWidth, 160)
        XCTAssertGreaterThan(item.revision, rev)
        LibraryService.revert(item, toFile: original, context: context)
        XCTAssertEqual(item.currentFile, original)
        XCTAssertEqual(item.pixelWidth, 80)
    }

    func testTouchMarksForBackup() {
        let item = PhotoItem(file: "x.jpg", source: .imported, width: 1, height: 1)
        item.cloudSyncedRevision = item.revision
        XCTAssertTrue(item.isBackedUp)
        item.touch()
        XCTAssertFalse(item.isBackedUp)
    }

    func testTaggingPeople() throws {
        let item = try LibraryService.addScan(image(), source: .single, context: context)
        let person = Person(name: "Grace Hopper", relation: "Great aunt")
        context.insert(person)
        LibraryService.tag(person, in: item, context: context)
        LibraryService.tag(person, in: item, context: context) // idempotent
        XCTAssertEqual(item.people.count, 1)
        XCTAssertEqual(person.photos.count, 1)
        XCTAssertEqual(person.initials, "GH")
        LibraryService.untag(person, in: item, context: context)
        XCTAssertTrue(item.people.isEmpty)
    }

    func testDeleteRemovesFilesAndRows() throws {
        let item = try LibraryService.addScan(image(), source: .single, context: context)
        let file = item.currentFile
        LibraryService.delete([item], context: context)
        XCTAssertFalse(ImageStore.shared.exists(file))
        XCTAssertEqual(try context.fetch(FetchDescriptor<PhotoItem>()).count, 0)
    }

    func testCloudMetaIncludesStoryAndPeople() throws {
        let item = try LibraryService.addScan(image(), source: .single, context: context)
        item.title = "Trout day"
        item.story = "Me and Joe"
        let p = Person(name: "Joe")
        context.insert(p)
        item.people.append(p)
        let meta = CloudSync.meta(for: item)
        XCTAssertEqual(meta["title"] as? String, "Trout day")
        XCTAssertEqual(meta["story"] as? String, "Me and Joe")
        XCTAssertEqual(meta["people"] as? [String], ["Joe"])
        XCTAssertNotNil(meta["created_at"] as? String)
    }

    func testAlbumCoverPrefersChosenPhoto() throws {
        let album = Album(name: "A")
        context.insert(album)
        _ = try LibraryService.addScan(image(), source: .rapid, context: context, album: album)
        let second = try LibraryService.addScan(image(), source: .rapid, context: context, album: album)
        album.coverPhotoID = second.id
        XCTAssertEqual(album.cover?.id, second.id)
    }

    func testImageStoreRoundTripAndThumbnail() throws {
        let store = ImageStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let file = try store.saveJPEG(image(400, 200))
        XCTAssertNotNil(store.image(for: file))
        let thumb = store.thumbnail(for: file, maxPixel: 100)
        XCTAssertEqual(thumb?.pixelSize.width, 100)
        store.delete(file)
        XCTAssertFalse(store.exists(file))
    }
}

import XCTest
@testable import Picasa

/// Serves canned responses so the API client can be tested without a network.
final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var lastBody: [String: Any]?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                data.append(buf, count: n)
            }
            stream.close()
            Self.lastBody = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        } else if let body = request.httpBody {
            Self.lastBody = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        }
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class APITests: XCTestCase {
    private var api: PicasaAPI!

    override func setUp() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        api = PicasaAPI(endpoint: URL(string: "https://example.test/functions/v1/picasa-api")!, anonKey: "anon-key",
                        session: URLSession(configuration: cfg))
        MockURLProtocol.handler = nil
        MockURLProtocol.lastBody = nil
    }

    private func respond(_ status: Int, _ json: [String: Any]) {
        MockURLProtocol.handler = { _ in (status, try! JSONSerialization.data(withJSONObject: json)) }
    }

    private var sampleImage: UIImage {
        ImageProcessor.shared.render(CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48)))!
    }

    func testRequestCarriesAnonKeyHeaders() throws {
        let req = try api.makeRequest(["action": "health"])
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer anon-key")
        XCTAssertEqual(req.value(forHTTPHeaderField: "apikey"), "anon-key")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testHealth() async throws {
        respond(200, ["ok": true, "openai": true, "replicate": false])
        let h = try await api.health()
        XCTAssertEqual(h, PicasaAPI.Health(openAI: true, replicate: false))
    }

    func testProcessSendsToolAndParsesInlineImage() async throws {
        let png = sampleImage.pngData()!
        respond(200, ["status": "succeeded", "image_base64": png.base64EncodedString()])
        let result = try await api.process(.restore, image: sampleImage)
        XCTAssertEqual(result, .image(png))
        XCTAssertEqual(MockURLProtocol.lastBody?["action"] as? String, "process")
        XCTAssertEqual(MockURLProtocol.lastBody?["tool"] as? String, "restore")
        XCTAssertNotNil(MockURLProtocol.lastBody?["image_base64"] as? String)
        XCTAssertEqual(MockURLProtocol.lastBody?["device_id"] as? String, DeviceIdentity.id)
    }

    func testParseResultVariants() throws {
        XCTAssertEqual(try PicasaAPI.parseResult(["status": "succeeded", "output_url": "https://r.test/a.png"]),
                       .url(URL(string: "https://r.test/a.png")!))
        XCTAssertEqual(try PicasaAPI.parseResult(["status": "processing", "job_id": "abc"]), .job("abc"))
        XCTAssertThrowsError(try PicasaAPI.parseResult(["status": "failed", "error": "boom"]))
        XCTAssertThrowsError(try PicasaAPI.parseResult([:]))
    }

    func testServerErrorsMapToFriendlyMessages() async {
        respond(429, ["error": "daily_limit"])
        do {
            _ = try await api.process(.colorize, image: sampleImage)
            XCTFail("expected an error")
        } catch let e as APIError {
            XCTAssertEqual(e, .server(code: "daily_limit", status: 429))
            XCTAssertTrue(e.localizedDescription.contains("limit"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testJobPollingUntilSuccess() async throws {
        var calls = 0
        MockURLProtocol.handler = { _ in
            calls += 1
            let body: [String: Any] = calls < 3 ? ["status": "processing"] : ["status": "succeeded", "output_url": "https://r.test/v.mp4"]
            return (200, try! JSONSerialization.data(withJSONObject: body))
        }
        let url = try await api.waitForJob("11111111-2222-3333-4444-555555555555", timeout: 10, interval: 0.01)
        XCTAssertEqual(url.absoluteString, "https://r.test/v.mp4")
        XCTAssertEqual(calls, 3)
    }

    func testJobFailureSurfaces() async {
        respond(200, ["status": "failed", "error": "nsfw"])
        do {
            _ = try await api.waitForJob("x", timeout: 5, interval: 0.01)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? APIError, .server(code: "nsfw", status: 200))
        }
    }

    func testRecoveryCodeRoundTrip() {
        let acct = PicasaAPI.Account(id: "0f8fad5b-d9cb-469f-a165-70867728950e", secret: "abcdefghjkmnpqrstuvwxyz23456")
        XCTAssertEqual(acct.recoveryCode, "PICASA-0f8fad5b-d9cb-469f-a165-70867728950e-abcdefghjkmnpqrstuvwxyz23456")
        XCTAssertEqual(PicasaAPI.Account.parse(recoveryCode: "  " + acct.recoveryCode + "\n"), acct)
        XCTAssertNil(PicasaAPI.Account.parse(recoveryCode: "PICASA-nope"))
        XCTAssertNil(PicasaAPI.Account.parse(recoveryCode: "0f8fad5b-d9cb-469f-a165-70867728950e-abcdefghjkmnpqrstuvwxyz23456"))
        XCTAssertNil(PicasaAPI.Account.parse(recoveryCode: "PICASA-0f8fad5b-d9cb-469f-a165-70867728950e-short"))
    }

    func testCloudUploadSendsAccountAndMeta() async throws {
        respond(200, ["ok": true])
        let acct = PicasaAPI.Account(id: "0f8fad5b-d9cb-469f-a165-70867728950e", secret: "abcdefghjkmnpqrstuvwxyz23456")
        let id = UUID()
        try await api.uploadPhoto(acct, photoID: id, imageJPEG: Data([0xFF, 0xD8, 0xFF]), meta: ["title": "Beach"])
        let body = MockURLProtocol.lastBody
        XCTAssertEqual(body?["action"] as? String, "photo_upload")
        XCTAssertEqual(body?["account_id"] as? String, acct.id)
        XCTAssertEqual(body?["secret"] as? String, acct.secret)
        XCTAssertEqual(body?["photo_id"] as? String, id.uuidString.lowercased())
        XCTAssertEqual((body?["meta"] as? [String: Any])?["title"] as? String, "Beach")
        XCTAssertEqual(body?["image_base64"] as? String, Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
    }

    func testShareAlbumReturnsLink() async throws {
        respond(200, ["share_code": "abcd2345efgh", "url": "https://x.supabase.co/functions/v1/picasa-share/abcd2345efgh"])
        let acct = PicasaAPI.Account(id: "0f8fad5b-d9cb-469f-a165-70867728950e", secret: "abcdefghjkmnpqrstuvwxyz23456")
        let url = try await api.shareAlbum(acct, albumID: UUID())
        XCTAssertEqual(url.lastPathComponent, "abcd2345efgh")
    }

    func testSharedAlbumLinkParsing() {
        let base = URL(string: "https://x.supabase.co/functions/v1/picasa-share")!
        let link = URL(string: "https://x.supabase.co/functions/v1/picasa-share/abcd2345efgh")!
        XCTAssertEqual(PicasaAPI.sharedAlbumJSONURL(from: link, base: base)?.absoluteString,
                       "https://x.supabase.co/functions/v1/picasa-share/abcd2345efgh.json")
        let zip = URL(string: "https://x.supabase.co/functions/v1/picasa-share/abcd2345efgh.zip")!
        XCTAssertEqual(PicasaAPI.sharedAlbumJSONURL(from: zip, base: base)?.lastPathComponent, "abcd2345efgh.json")
        XCTAssertNil(PicasaAPI.sharedAlbumJSONURL(from: URL(string: "https://x/abc")!, base: base))
        XCTAssertNil(PicasaAPI.sharedAlbumJSONURL(from: URL(string: "https://x/abc$def!ghi")!, base: base))
    }

    func testParseCloudPhoto() {
        let p = PicasaAPI.parseCloudPhoto([
            "id": "0f8fad5b-d9cb-469f-a165-70867728950e", "url": "https://s.test/1.jpg", "title": "T", "story": "S",
            "date_text": "1974", "place": "Rome", "people": ["Ann"], "is_favorite": true,
            "created_at": "2026-12-01T10:00:00.123Z",
        ])
        XCTAssertEqual(p?.title, "T")
        XCTAssertEqual(p?.people, ["Ann"])
        XCTAssertEqual(p?.isFavorite, true)
        XCTAssertNotNil(p?.createdAt)
        XCTAssertNil(PicasaAPI.parseCloudPhoto(["id": "not-a-uuid"]))
    }

    func testEncodeForUploadDownscales() {
        let big = ImageProcessor.shared.render(CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 3000, height: 1500)))!
        let b64 = PicasaAPI.encodeForUpload(big, maxDimension: 1000)!
        let decoded = UIImage(data: Data(base64Encoded: b64)!)!
        XCTAssertEqual(decoded.pixelSize.width, 1000)
    }
}

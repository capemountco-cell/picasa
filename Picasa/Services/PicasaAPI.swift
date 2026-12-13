import Foundation
import UIKit

/// AI tools that run on the server (OpenAI or Replicate).
enum AITool: String, CaseIterable, Identifiable {
    case restore          // OpenAI: one-tap total restore
    case restoreColor = "restore_color" // OpenAI: restore + colorize
    case colorize         // Replicate DDColor
    case descratch        // Replicate "Bringing Old Photos Back to Life"
    case enhance          // Replicate CodeFormer (faces + detail)
    case upscale          // Replicate Real-ESRGAN

    var id: String { rawValue }

    var provider: String {
        switch self {
        case .restore, .restoreColor: return "OpenAI"
        default: return "Replicate"
        }
    }
}

enum APIError: LocalizedError, Equatable {
    case server(code: String, status: Int)
    case badResponse
    case timedOut
    case offline

    var errorDescription: String? {
        switch self {
        case .server(let code, _):
            switch code {
            case "daily_limit": return "You've reached today's AI limit. It resets tomorrow; on-device tools still work."
            case "openai_not_configured", "replicate_not_configured": return "The AI service isn't configured yet."
            case "openai_busy": return "The AI service is busy. Please try again in a moment."
            case "replicate_out_of_credit": return "The AI service is out of credit. On-device tools still work."
            case "blocked_by_safety": return "The AI service declined this photo."
            case "bad_account": return "Cloud account not recognised. Check your recovery code."
            case "library_full": return "Your cloud library is full."
            case "album_not_synced": return "This album hasn't finished uploading yet."
            default: return "Something went wrong (\(code))."
            }
        case .badResponse: return "Unexpected response from the server."
        case .timedOut: return "This is taking longer than expected. Please try again."
        case .offline: return "You're offline. Connect to the internet to use AI and cloud features."
        }
    }
}

/// Result of an AI image tool.
enum AIResult: Equatable {
    case image(Data)
    case url(URL)
    case job(String)
}

/// Client for the `picasa-api` Supabase Edge Function. All provider keys stay on the server.
final class PicasaAPI {
    static let shared = PicasaAPI()

    let endpoint: URL
    let anonKey: String
    let session: URLSession

    init(endpoint: URL = Config.apiURL, anonKey: String = Config.anonKey, session: URLSession? = nil) {
        self.endpoint = endpoint
        self.anonKey = anonKey
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 120
            cfg.timeoutIntervalForResource = 300
            cfg.waitsForConnectivity = false
            self.session = URLSession(configuration: cfg)
        }
    }

    // MARK: Transport

    func makeRequest(_ body: [String: Any]) throws -> URLRequest {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    func call(_ body: [String: Any]) async throws -> [String: Any] {
        let req = try makeRequest(body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let e as URLError {
            if e.code == .timedOut { throw APIError.timedOut }
            if [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed].contains(e.code) {
                throw APIError.offline
            }
            throw e
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let code = (json?["error"] as? String) ?? (json?["message"] as? String) ?? "http_\(status)"
            throw APIError.server(code: code, status: status)
        }
        guard let json else { throw APIError.badResponse }
        return json
    }

    // MARK: Health

    struct Health: Equatable { let openAI: Bool; let replicate: Bool }

    func health() async throws -> Health {
        let j = try await call(["action": "health"])
        return Health(openAI: j["openai"] as? Bool ?? false, replicate: j["replicate"] as? Bool ?? false)
    }

    // MARK: AI

    static func encodeForUpload(_ image: UIImage, maxDimension: CGFloat = Config.aiMaxDimension, quality: CGFloat = 0.9) -> String? {
        image.resized(maxDimension: maxDimension).jpegData(compressionQuality: quality)?.base64EncodedString()
    }

    static func parseResult(_ j: [String: Any]) throws -> AIResult {
        let status = j["status"] as? String
        if status == "failed" { throw APIError.server(code: (j["error"] as? String) ?? "failed", status: 200) }
        if let b64 = j["image_base64"] as? String, let data = Data(base64Encoded: b64) { return .image(data) }
        if let s = j["output_url"] as? String, let url = URL(string: s) { return .url(url) }
        if let job = j["job_id"] as? String, status == "processing" || status == "starting" { return .job(job) }
        throw APIError.badResponse
    }

    func process(_ tool: AITool, image: UIImage, options: [String: Any] = [:]) async throws -> AIResult {
        guard let b64 = Self.encodeForUpload(image) else { throw APIError.badResponse }
        let j = try await call(["action": "process", "device_id": DeviceIdentity.id, "tool": tool.rawValue,
                                "image_base64": b64, "options": options])
        return try Self.parseResult(j)
    }

    func animate(image: UIImage, prompt: String? = nil) async throws -> String {
        guard let b64 = Self.encodeForUpload(image, maxDimension: 1600) else { throw APIError.badResponse }
        let ratio = image.size.width >= image.size.height ? "4:3" : "3:4"
        var body: [String: Any] = ["action": "animate", "device_id": DeviceIdentity.id, "image_base64": b64,
                                   "options": ["aspect": ratio]]
        if let prompt, !prompt.isEmpty { body["prompt"] = prompt }
        let j = try await call(body)
        guard case .job(let id) = try Self.parseResult(j) else { throw APIError.badResponse }
        return id
    }

    enum JobState: Equatable { case processing, succeeded(URL), failed(String) }

    func status(job: String) async throws -> JobState {
        let j = try await call(["action": "status", "device_id": DeviceIdentity.id, "job_id": job])
        switch j["status"] as? String {
        case "succeeded":
            guard let s = j["output_url"] as? String, let url = URL(string: s) else { return .failed("no_output") }
            return .succeeded(url)
        case "failed": return .failed((j["error"] as? String) ?? "failed")
        default: return .processing
        }
    }

    /// Polls a job until it finishes or `timeout` passes.
    func waitForJob(_ job: String, timeout: TimeInterval, interval: TimeInterval = 2.5,
                    progress: ((TimeInterval) -> Void)? = nil) async throws -> URL {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            try Task.checkCancellation()
            switch try await status(job: job) {
            case .succeeded(let url): return url
            case .failed(let reason): throw APIError.server(code: reason, status: 200)
            case .processing:
                progress?(Date().timeIntervalSince(start))
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
        throw APIError.timedOut
    }

    /// Runs a tool end to end and returns the finished image.
    func runImageTool(_ tool: AITool, image: UIImage, options: [String: Any] = [:]) async throws -> UIImage {
        var result = try await process(tool, image: image, options: options)
        if case .job(let id) = result { result = .url(try await waitForJob(id, timeout: 240)) }
        switch result {
        case .image(let data):
            guard let img = UIImage(data: data) else { throw APIError.badResponse }
            return img
        case .url(let url):
            let (data, _) = try await session.data(from: url)
            guard let img = UIImage(data: data) else { throw APIError.badResponse }
            return img
        case .job:
            throw APIError.badResponse
        }
    }

    struct Description: Equatable { let title: String; let decade: String; let storyPrompt: String; let peopleCount: Int }

    func describe(image: UIImage) async throws -> Description {
        guard let b64 = Self.encodeForUpload(image, maxDimension: 1024, quality: 0.8) else { throw APIError.badResponse }
        let j = try await call(["action": "describe", "device_id": DeviceIdentity.id, "image_base64": b64])
        return Description(title: j["title"] as? String ?? "",
                           decade: j["decade"] as? String ?? "unknown",
                           storyPrompt: j["story_prompt"] as? String ?? "",
                           peopleCount: j["people_count"] as? Int ?? 0)
    }

    // MARK: Cloud library

    struct Account: Codable, Equatable {
        let id: String
        let secret: String

        /// Human-shareable recovery code: "PICASA-<account>-<secret>".
        var recoveryCode: String { "PICASA-\(id)-\(secret)" }

        static func parse(recoveryCode raw: String) -> Account? {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard code.uppercased().hasPrefix("PICASA-") else { return nil }
            let body = String(code.dropFirst(7))
            // UUID is 36 chars, then "-", then the secret.
            guard body.count > 37 else { return nil }
            let id = String(body.prefix(36)).lowercased()
            let rest = body.dropFirst(36)
            guard rest.first == "-", UUID(uuidString: id) != nil else { return nil }
            let secret = String(rest.dropFirst())
            guard secret.count >= 20 else { return nil }
            return Account(id: id, secret: secret)
        }
    }

    func register() async throws -> Account {
        let j = try await call(["action": "register"])
        guard let id = j["account_id"] as? String, let secret = j["secret"] as? String else { throw APIError.badResponse }
        return Account(id: id, secret: secret)
    }

    private func authed(_ account: Account, _ body: [String: Any]) -> [String: Any] {
        var b = body
        b["account_id"] = account.id
        b["secret"] = account.secret
        return b
    }

    func uploadPhoto(_ account: Account, photoID: UUID, imageJPEG: Data?, meta: [String: Any]) async throws {
        var body: [String: Any] = ["action": "photo_upload", "photo_id": photoID.uuidString.lowercased(), "meta": meta]
        if let imageJPEG { body["image_base64"] = imageJPEG.base64EncodedString() }
        _ = try await call(authed(account, body))
    }

    func deletePhoto(_ account: Account, photoID: UUID) async throws {
        _ = try await call(authed(account, ["action": "photo_delete", "photo_id": photoID.uuidString.lowercased()]))
    }

    func upsertAlbum(_ account: Account, albumID: UUID, name: String, photoIDs: [UUID]) async throws {
        _ = try await call(authed(account, ["action": "album_upsert", "album_id": albumID.uuidString.lowercased(),
                                            "name": name, "photo_ids": photoIDs.map { $0.uuidString.lowercased() }]))
    }

    func deleteAlbum(_ account: Account, albumID: UUID) async throws {
        _ = try await call(authed(account, ["action": "album_delete", "album_id": albumID.uuidString.lowercased()]))
    }

    func shareAlbum(_ account: Account, albumID: UUID) async throws -> URL {
        let j = try await call(authed(account, ["action": "album_share", "album_id": albumID.uuidString.lowercased()]))
        guard let s = j["url"] as? String, let url = URL(string: s) else { throw APIError.badResponse }
        return url
    }

    func unshareAlbum(_ account: Account, albumID: UUID) async throws {
        _ = try await call(authed(account, ["action": "album_unshare", "album_id": albumID.uuidString.lowercased()]))
    }

    struct CloudPhoto: Equatable {
        let id: UUID
        let url: URL?
        let title, story, dateText, place: String
        let people: [String]
        let isFavorite: Bool
        let createdAt: Date?
    }

    struct CloudAlbum: Equatable {
        let id: UUID
        let name: String
        let photoIDs: [UUID]
        let shareURL: URL?
    }

    static func parseCloudPhoto(_ p: [String: Any]) -> CloudPhoto? {
        guard let idString = p["id"] as? String, let id = UUID(uuidString: idString) else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let created = (p["created_at"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        return CloudPhoto(id: id,
                          url: (p["url"] as? String).flatMap(URL.init(string:)),
                          title: p["title"] as? String ?? "",
                          story: p["story"] as? String ?? "",
                          dateText: p["date_text"] as? String ?? "",
                          place: p["place"] as? String ?? "",
                          people: p["people"] as? [String] ?? [],
                          isFavorite: p["is_favorite"] as? Bool ?? false,
                          createdAt: created)
    }

    func library(_ account: Account) async throws -> (photos: [CloudPhoto], albums: [CloudAlbum]) {
        let j = try await call(authed(account, ["action": "library"]))
        let photos = (j["photos"] as? [[String: Any]] ?? []).compactMap(Self.parseCloudPhoto)
        let albums: [CloudAlbum] = (j["albums"] as? [[String: Any]] ?? []).compactMap { a in
            guard let s = a["id"] as? String, let id = UUID(uuidString: s) else { return nil }
            return CloudAlbum(id: id, name: a["name"] as? String ?? "Album",
                              photoIDs: (a["photo_ids"] as? [String] ?? []).compactMap(UUID.init(uuidString:)),
                              shareURL: (a["share_url"] as? String).flatMap(URL.init(string:)))
        }
        return (photos, albums)
    }

    /// Reads a shared album (anyone's) from its public link.
    func sharedAlbum(link: URL) async throws -> (name: String, photos: [CloudPhoto]) {
        guard let jsonURL = Self.sharedAlbumJSONURL(from: link) else { throw APIError.server(code: "bad_link", status: 400) }
        let (data, response) = try await session.data(from: jsonURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.server(code: "album_not_found", status: 404)
        }
        let photos = (j["photos"] as? [[String: Any]] ?? []).compactMap(Self.parseCloudPhoto)
        return (j["name"] as? String ?? "Shared album", photos)
    }

    /// Accepts ".../picasa-share/<code>", "<code>.zip" or a bare code.
    static func sharedAlbumJSONURL(from link: URL, base: URL = Config.shareBaseURL) -> URL? {
        var last = link.lastPathComponent
        if last.isEmpty || last == "/" { last = link.absoluteString }
        for ext in [".zip", ".json"] where last.hasSuffix(ext) { last = String(last.dropLast(ext.count)) }
        let code = last.lowercased()
        guard code.count >= 8, code.count <= 32, code.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return base.appendingPathComponent("\(code).json")
    }
}

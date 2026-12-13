import Foundation

/// Backend configuration. The anon key is a *publishable* key (safe to ship);
/// the OpenAI and Replicate keys live only in Supabase secrets.
enum Config {
    static let supabaseURL = URL(string: "https://qxicmbqqyedtggaowvrr.supabase.co")!
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InF4aWNtYnFxeWVkdGdnYW93dnJyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQxNTM1MDAsImV4cCI6MjEwOTcyOTUwMH0.-Maqm6RtG8nLqHyNa1OPo1kE5yQbgYOwlYatvZsHeV0"

    static var apiURL: URL { supabaseURL.appendingPathComponent("functions/v1/picasa-api") }
    static var shareBaseURL: URL { supabaseURL.appendingPathComponent("functions/v1/picasa-share") }

    /// Long edge, in pixels, of images sent to AI tools.
    static let aiMaxDimension: CGFloat = 2048
    /// Long edge, in pixels, of images backed up to the cloud.
    static let cloudMaxDimension: CGFloat = 3072
}

/// A random, per-install identifier used only for AI rate limiting.
enum DeviceIdentity {
    private static let key = "picasa.deviceID"

    static var id: String {
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}

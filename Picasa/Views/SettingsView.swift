import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var cloud = CloudSync.shared

    @AppStorage(SettingsKey.autoCrop) private var autoCrop = true
    @AppStorage(SettingsKey.rapidToAlbum) private var rapidToAlbum = true
    @AppStorage(SettingsKey.saveToPhotos) private var saveToPhotos = false
    @AppStorage(SettingsKey.glareShots) private var glareShots = 5
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = true

    @State private var health: PicasaAPI.Health?
    @State private var healthError: String?
    @State private var showCode = false
    @State private var restoreCode = ""
    @State private var showRestore = false
    @State private var restoring: String?
    @State private var message: String?
    @State private var storage: String = "…"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Back up to the cloud", isOn: $cloud.enabled).tint(Theme.rose)
                    HStack {
                        Text("Status")
                        Spacer()
                        Text(statusText).foregroundStyle(Theme.mutedText)
                    }
                    if let err = cloud.lastError {
                        Text(err).font(.footnote).foregroundStyle(Theme.rose)
                    }
                    Button("Back up now") { Task { await cloud.syncNow() } }
                        .disabled(!cloud.enabled || cloud.isSyncing)
                    if cloud.account != nil {
                        Button(showCode ? "Hide recovery code" : "Show recovery code") { showCode.toggle() }
                        if showCode, let code = cloud.account?.recoveryCode {
                            Text(code).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            Button("Copy recovery code") {
                                UIPasteboard.general.string = code
                                message = "Recovery code copied. Keep it somewhere safe."
                            }
                        }
                        Button("Download anything missing from the cloud") { restoreMissing() }
                    }
                    Button("Restore with a recovery code") { showRestore = true }
                } header: {
                    Text("Cloud library")
                } footer: {
                    Text("Your photos, stories and albums are stored privately. Keep your recovery code to restore them on a new iPhone.")
                }

                Section("Scanning") {
                    Toggle("Auto-crop & straighten", isOn: $autoCrop).tint(Theme.rose)
                    Toggle("Put each Rapid Capture session in an album", isOn: $rapidToAlbum).tint(Theme.rose)
                    Toggle("Also save scans to Photos", isOn: $saveToPhotos).tint(Theme.rose)
                    Stepper("Glare-free shots: \(glareShots)", value: $glareShots, in: 3...7)
                    Toggle("Haptic feedback", isOn: $haptics).tint(Theme.rose)
                }

                Section {
                    HStack {
                        Text("OpenAI")
                        Spacer()
                        statusLabel(health?.openAI)
                    }
                    HStack {
                        Text("Replicate")
                        Spacer()
                        statusLabel(health?.replicate)
                    }
                    if let healthError { Text(healthError).font(.footnote).foregroundStyle(Theme.rose) }
                    Button("Check again") { checkHealth() }
                } header: {
                    Text("AI services")
                } footer: {
                    Text("Restore and story suggestions use OpenAI; colorize, descratch, face enhance, upscale and animation use Replicate. Keys stay on Picasa's server. Denoise, sharpen, lighten and adjustments run on your iPhone.")
                }

                Section("Storage") {
                    HStack {
                        Text("On this iPhone")
                        Spacer()
                        Text(storage).foregroundStyle(Theme.mutedText)
                    }
                    Button("Show the introduction again") {
                        dismiss()
                        onboardingDone = false
                    }
                }

                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                            .foregroundStyle(Theme.mutedText)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                checkHealth()
                let bytes = await Task.detached { ImageStore.shared.usedBytes() }.value
                storage = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            }
            .alert("Restore your library", isPresented: $showRestore) {
                TextField("PICASA-…", text: $restoreCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("Restore") { restore() }
                Button("Cancel", role: .cancel) { restoreCode = "" }
            } message: {
                Text("Paste the recovery code from your other iPhone. Photos already here are kept.")
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .overlay {
                if let restoring {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(restoring).font(.system(size: 15, weight: .semibold))
                    }
                    .padding(28)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusL).fill(.white).cardShadow())
                }
            }
        }
    }

    private var statusText: String {
        if !cloud.enabled { return "Off" }
        if cloud.isSyncing { return "Backing up \(cloud.pendingCount) left…" }
        if cloud.pendingCount > 0 { return "\(cloud.pendingCount) waiting" }
        return "All \(cloud.backedUpCount) backed up"
    }

    @ViewBuilder
    private func statusLabel(_ ok: Bool?) -> some View {
        switch ok {
        case .some(true): Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
        case .some(false): Label("Not configured", systemImage: "xmark.circle.fill").foregroundStyle(Theme.rose)
        case .none: ProgressView()
        }
    }

    private func checkHealth() {
        health = nil
        healthError = nil
        Task {
            do { health = try await PicasaAPI.shared.health() } catch {
                healthError = error.localizedDescription
                health = PicasaAPI.Health(openAI: false, replicate: false)
            }
        }
    }

    private func restore() {
        let code = restoreCode
        restoreCode = ""
        restoring = "Connecting…"
        Task {
            defer { restoring = nil }
            do {
                let n = try await cloud.restore(recoveryCode: code) { i, total in restoring = "Downloading \(i) of \(total)…" }
                message = n == 0 ? "Everything is already on this iPhone." : "Restored \(n) photo\(n == 1 ? "" : "s")."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func restoreMissing() {
        restoring = "Checking the cloud…"
        Task {
            defer { restoring = nil }
            do {
                let n = try await cloud.restoreMissing { i, total in restoring = "Downloading \(i) of \(total)…" }
                message = n == 0 ? "Everything is already on this iPhone." : "Downloaded \(n) photo\(n == 1 ? "" : "s")."
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

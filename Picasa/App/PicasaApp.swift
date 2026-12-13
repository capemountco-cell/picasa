import SwiftData
import SwiftUI

@main
struct PicasaApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try PicasaSchema.makeContainer()
        } catch {
            // A damaged store must not brick the app: fall back to memory and say so in Settings.
            container = try! PicasaSchema.makeContainer(inMemory: true)
        }
    }

    var body: some Scene {
        WindowGroup {
            AppGate()
                .onAppear { CloudSync.shared.attach(container) }
        }
        .modelContainer(container)
    }
}

/// Shows onboarding once, then the main app.
struct AppGate: View {
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if onboardingDone {
                RootView()
            } else {
                OnboardingView { onboardingDone = true }
            }
        }
        .preferredColorScheme(.light)
        .tint(Theme.rose)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { CloudSync.shared.kick(after: 0.5) }
        }
    }
}

enum AppTab: Hashable { case home, library, albums, people }

/// Shared navigation/presentation state.
@MainActor
final class AppRouter: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var scannerMode: ScannerModel.Mode?
    @Published var editorRequest: EditorRequest?
    @Published var showSettings = false
}

struct EditorRequest: Identifiable {
    let id = UUID()
    let photo: PhotoItem
    var tool: EditorTool?
}

struct RootView: View {
    @StateObject private var router = AppRouter()

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch router.tab {
                case .home: HomeView()
                case .library: LibraryView()
                case .albums: AlbumsView()
                case .people: PeopleView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 64) }

            PicasaTabBar(selection: $router.tab) {
                router.scannerMode = .rapid
            }
        }
        .ignoresSafeArea(.keyboard)
        .environmentObject(router)
        .fullScreenCover(item: Binding(
            get: { router.scannerMode.map { ScannerLaunch(mode: $0) } },
            set: { router.scannerMode = $0?.mode }
        )) { launch in
            ScannerView(initialMode: launch.mode) { _ in
                router.scannerMode = nil
                router.tab = .library
            }
        }
        .fullScreenCover(item: $router.editorRequest) { req in
            EditorView(photo: req.photo, initialTool: req.tool)
        }
        .sheet(isPresented: $router.showSettings) {
            SettingsView()
        }
    }
}

private struct ScannerLaunch: Identifiable {
    let mode: ScannerModel.Mode
    var id: String { mode.rawValue }
}

/// Bottom bar with a raised rose Scan button in the middle.
struct PicasaTabBar: View {
    @Binding var selection: AppTab
    var onScan: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            item(.home, "house", "house.fill", "Home")
            item(.library, "photo.on.rectangle", "photo.on.rectangle.fill", "Library")
            Button(action: onScan) {
                ZStack {
                    Circle().fill(Theme.rose).frame(width: 60, height: 60)
                        .shadow(color: Theme.rose.opacity(0.45), radius: 10, y: 4)
                    Image(systemName: "viewfinder").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                }
                .offset(y: -14)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Scan photos")
            item(.albums, "rectangle.stack", "rectangle.stack.fill", "Albums")
            item(.people, "person.2", "person.2.fill", "People")
        }
        .padding(.horizontal, 8)
        .frame(height: 64)
        .background(
            Rectangle()
                .fill(.white)
                .shadow(color: .black.opacity(0.06), radius: 10, y: -2)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func item(_ tab: AppTab, _ icon: String, _ selectedIcon: String, _ label: String) -> some View {
        Button {
            selection = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: selection == tab ? selectedIcon : icon).font(.system(size: 20))
                Text(label).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(selection == tab ? Theme.rose : Theme.mutedText)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == tab ? .isSelected : [])
    }
}

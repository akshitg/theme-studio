import SwiftUI

@main
struct ThemeStudioApp: App {
    @State private var savedThemes: [ThemeManifest] = LocalThemeStore.shared.loadAll()

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack {
                    ThemeComposerView { newTheme in
                        savedThemes.insert(newTheme, at: 0)
                    }
                }
                .tabItem {
                    Label("Create", systemImage: "sparkles")
                }

                NavigationStack {
                    ThemeLibraryView(themes: $savedThemes)
                }
                .tabItem {
                    Label("Library", systemImage: "square.grid.2x2.fill")
                }

                NavigationStack {
                    SettingsView()
                }
                .tabItem {
                    Label("Quota & Key", systemImage: "key.fill")
                }
            }
            .tint(.orange)
            .onOpenURL { url in
                if url.scheme == "themestudio", url.host == "wallpaper-done" {
                    NotificationCenter.default.post(name: .themeStudioWallpaperApplied, object: nil)
                }
            }
        }
    }
}

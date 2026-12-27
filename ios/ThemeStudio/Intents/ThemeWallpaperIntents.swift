import AppIntents
import Foundation
import UIKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let themeStudioWallpaperApplied = Notification.Name("com.themestudio.wallpaperApplied")
}

enum ThemeIntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
    case noActiveTheme
    case wallpaperMissing

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noActiveTheme:
            return "No active Theme Studio theme found. Open Theme Studio and select a theme first."
        case .wallpaperMissing:
            return "The active theme's wallpaper image could not be found on this device."
        }
    }
}

/// Exposes the active Theme Studio Lock Screen wallpaper to Apple Shortcuts
/// so users can apply Lock & Home Screen wallpapers in 1 tap.
struct GetActiveLockWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Active Lock Screen Wallpaper"
    static let description = IntentDescription(
        "Returns the Lock Screen wallpaper image from your currently active Theme Studio theme."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let active = LocalThemeStore.shared.loadActiveTheme() else {
            throw ThemeIntentError.noActiveTheme
        }
        guard let url = LocalThemeStore.shared.localAssetURL(
            themeID: active.themeID,
            filename: active.slots.lockScreen.filename
        ), let data = try? Data(contentsOf: url) else {
            throw ThemeIntentError.wallpaperMissing
        }
        let file = IntentFile(
            data: data,
            filename: "\(active.themeID)_lock_screen.png",
            type: .png
        )
        return .result(value: file)
    }
}

/// Exposes the active Theme Studio Home Screen wallpaper to Apple Shortcuts.
struct GetActiveHomeWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Active Home Screen Wallpaper"
    static let description = IntentDescription(
        "Returns the Home Screen wallpaper image from your currently active Theme Studio theme."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let active = LocalThemeStore.shared.loadActiveTheme() else {
            throw ThemeIntentError.noActiveTheme
        }
        guard let url = LocalThemeStore.shared.localAssetURL(
            themeID: active.themeID,
            filename: active.slots.homeScreen.filename
        ), let data = try? Data(contentsOf: url) else {
            throw ThemeIntentError.wallpaperMissing
        }
        let file = IntentFile(
            data: data,
            filename: "\(active.themeID)_home_screen.png",
            type: .png
        )
        return .result(value: file)
    }
}

struct ThemeStudioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetActiveLockWallpaperIntent(),
            phrases: [
                "Get Lock Screen wallpaper from \(.applicationName)",
                "Fetch active theme wallpaper from \(.applicationName)",
            ],
            shortTitle: "Lock Wallpaper",
            systemImageName: "lock.iphone"
        )
        AppShortcut(
            intent: GetActiveHomeWallpaperIntent(),
            phrases: [
                "Get Home Screen wallpaper from \(.applicationName)",
            ],
            shortTitle: "Home Wallpaper",
            systemImageName: "apps.iphone"
        )
    }
}

/// Launches the user's one-time companion Apple Shortcut and automatically returns
/// to Theme Studio via `x-callback-url` (`themestudio://wallpaper-done`).
enum WallpaperShortcutLauncher {
    static let defaultShortcutName = "Apply Theme Studio"

    @MainActor
    static func runCompanionShortcut(named shortcutName: String = defaultShortcutName) {
        let encodedName = shortcutName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? shortcutName
        let callbackSuccess = "themestudio://wallpaper-done"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let callbackCancel = "themestudio://wallpaper-cancel"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        let urlString = "shortcuts://x-callback-url/run-shortcut?name=\(encodedName)&x-success=\(callbackSuccess)&x-cancel=\(callbackCancel)"
        if let url = URL(string: urlString) {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    static func openShortcutsApp() {
        if let url = URL(string: "shortcuts://create-shortcut") {
            UIApplication.shared.open(url)
        }
    }
}

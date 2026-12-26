import Foundation
import WidgetKit

/// Persists themes and active theme state inside the shared App Group container so
/// the Main App, WidgetKit Extension, and Share Extension stay in sync.
final class LocalThemeStore: Sendable {
    static let appGroupID = "group.com.themestudio.shared"
    static let shared = LocalThemeStore()

    var containerURL: URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) {
            return groupURL
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var themesRootURL: URL {
        let dir = containerURL.appendingPathComponent("Themes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var inboxURL: URL {
        let dir = containerURL.appendingPathComponent("ShareInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func themeDirectory(for themeID: String) -> URL {
        let dir = themesRootURL.appendingPathComponent(themeID, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func save(_ manifest: ThemeManifest) throws {
        let dir = themeDirectory(for: manifest.themeID)
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    }

    func loadAll() -> [ThemeManifest] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: themesRootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries.compactMap { folder in
            let file = folder.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(ThemeManifest.self, from: data)
        }
    }

    func setActiveTheme(_ manifest: ThemeManifest) throws {
        let activeFile = containerURL.appendingPathComponent("active_theme.json")
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: activeFile, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func loadActiveTheme() -> ThemeManifest? {
        let activeFile = containerURL.appendingPathComponent("active_theme.json")
        guard let data = try? Data(contentsOf: activeFile) else { return nil }
        return try? JSONDecoder().decode(ThemeManifest.self, from: data)
    }

    func localAssetURL(themeID: String, filename: String?) -> URL? {
        guard let filename else { return nil }
        let url = themeDirectory(for: themeID).appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

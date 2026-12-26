import Foundation
import SwiftUI

enum SlotSource: String, Codable, CaseIterable, Sendable {
    case ai
    case userUpload = "user_upload"
    case derived
}

enum SlotName: String, Codable, CaseIterable, Sendable {
    case lockScreen = "lock_screen"
    case homeScreen = "home_screen"
    case iconPack = "icon_pack"
    case ringtone
}

enum ThemeStatus: String, Codable, Sendable {
    case queued, planning, generating, ready, failed
}

enum WidgetStyle: String, Codable, Sendable {
    case glassDark = "glass_dark"
    case glassLight = "glass_light"
    case solidTint = "solid_tint"
    case minimal
}

struct ThemePalette: Codable, Hashable, Sendable {
    var primary: String
    var accent: String
    var surface: String
    var textOnSurface: String
    var widgetStyle: WidgetStyle

    enum CodingKeys: String, CodingKey {
        case primary, accent, surface
        case textOnSurface = "text_on_surface"
        case widgetStyle = "widget_style"
    }

    static let `default` = ThemePalette(
        primary: "#E87A3E",
        accent: "#38BDF8",
        surface: "#111524",
        textOnSurface: "#F8FAFC",
        widgetStyle: .glassDark
    )
}

struct WallpaperSlot: Codable, Hashable, Sendable {
    var source: SlotSource
    var assetURL: String?
    var filename: String?
    var promptUsed: String?
    var clockContrast: String = "light"
    var locked: Bool = false

    enum CodingKeys: String, CodingKey {
        case source, filename, locked
        case assetURL = "asset_url"
        case promptUsed = "prompt_used"
        case clockContrast = "clock_contrast"
    }
}

struct AppIconEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String { appID }
    var appID: String
    var displayName: String
    var urlScheme: String
    var glyphHint: String
    var assetURL: String?
    var filename: String?

    enum CodingKeys: String, CodingKey {
        case filename
        case appID = "app_id"
        case displayName = "display_name"
        case urlScheme = "url_scheme"
        case glyphHint = "glyph_hint"
        case assetURL = "asset_url"
    }
}

struct IconPackSlot: Codable, Hashable, Sendable {
    var source: SlotSource
    var stylePrompt: String?
    var spriteSheetURL: String?
    var profileURL: String?
    var icons: [AppIconEntry] = []
    var locked: Bool = false

    enum CodingKeys: String, CodingKey {
        case source, icons, locked
        case stylePrompt = "style_prompt"
        case spriteSheetURL = "sprite_sheet_url"
        case profileURL = "profile_url"
    }
}

struct RingtoneSlot: Codable, Hashable, Sendable {
    var source: SlotSource
    var audioPrompt: String?
    var bpm: Int?
    var mood: String?
    var durationSec: Double?
    var ringtoneURL: String?
    var ringtoneFilename: String?
    var alertToneURL: String?
    var alertToneFilename: String?
    var locked: Bool = false

    enum CodingKeys: String, CodingKey {
        case source, bpm, mood, locked
        case audioPrompt = "audio_prompt"
        case durationSec = "duration_sec"
        case ringtoneURL = "ringtone_url"
        case ringtoneFilename = "ringtone_filename"
        case alertToneURL = "alert_tone_url"
        case alertToneFilename = "alert_tone_filename"
    }
}

struct ReferenceLink: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    var provider: String
    var title: String
    var url: String
    var summary: String?
}

struct ThemeSlots: Codable, Hashable, Sendable {
    var lockScreen: WallpaperSlot
    var homeScreen: WallpaperSlot
    var iconPack: IconPackSlot
    var ringtone: RingtoneSlot

    enum CodingKeys: String, CodingKey {
        case ringtone
        case lockScreen = "lock_screen"
        case homeScreen = "home_screen"
        case iconPack = "icon_pack"
    }
}

struct ThemeManifest: Codable, Identifiable, Hashable, Sendable {
    var id: String { themeID }
    var themeID: String
    var title: String
    var description: String = ""
    var status: ThemeStatus = .ready
    var prompt: String?
    var billingMode: String = "managed"
    var containsUserMedia: Bool = false
    var isShareable: Bool = true
    var deviceWidth: Int = 1290
    var deviceHeight: Int = 2796
    var palette: ThemePalette
    var slots: ThemeSlots
    var references: [ReferenceLink] = []
    var error: String?

    enum CodingKeys: String, CodingKey {
        case title, description, status, prompt, palette, slots, references, error
        case themeID = "theme_id"
        case billingMode = "billing_mode"
        case containsUserMedia = "contains_user_media"
        case isShareable = "is_shareable"
        case deviceWidth = "device_width"
        case deviceHeight = "device_height"
    }
}

struct AccountQuota: Codable, Sendable {
    let userID: String
    let creditsRemaining: Int
    let freeStarterCredits: Int
    let activeMode: String
    let byokConfigured: Bool

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case creditsRemaining = "credits_remaining"
        case freeStarterCredits = "free_starter_credits"
        case activeMode = "active_mode"
        case byokConfigured = "byok_configured"
    }
}

enum DefaultAppCatalog {
    static let essentials: [AppIconEntry] = [
        .init(appID: "com.apple.mobilephone", displayName: "Phone", urlScheme: "tel://", glyphHint: "phone.fill"),
        .init(appID: "com.apple.MobileSMS", displayName: "Messages", urlScheme: "sms://", glyphHint: "message.fill"),
        .init(appID: "com.apple.mobilesafari", displayName: "Safari", urlScheme: "x-web-search://", glyphHint: "safari.fill"),
        .init(appID: "com.apple.camera", displayName: "Camera", urlScheme: "camera://", glyphHint: "camera.fill"),
        .init(appID: "com.apple.mobileslideshow", displayName: "Photos", urlScheme: "photos-redirect://", glyphHint: "photo.fill"),
        .init(appID: "com.apple.mobilemail", displayName: "Mail", urlScheme: "message://", glyphHint: "envelope.fill"),
        .init(appID: "com.apple.mobilenotes", displayName: "Notes", urlScheme: "mobilenotes://", glyphHint: "note.text"),
        .init(appID: "com.apple.mobilecal", displayName: "Calendar", urlScheme: "calshow://", glyphHint: "calendar"),
        .init(appID: "com.apple.Maps", displayName: "Maps", urlScheme: "maps://", glyphHint: "map.fill"),
        .init(appID: "com.apple.weather", displayName: "Weather", urlScheme: "weather://", glyphHint: "cloud.sun.fill"),
        .init(appID: "com.apple.Preferences", displayName: "Settings", urlScheme: "App-Prefs://", glyphHint: "gearshape.fill"),
        .init(appID: "com.apple.mobiletimer", displayName: "Clock", urlScheme: "clock-alarm://", glyphHint: "clock.fill"),
        .init(appID: "com.spotify.client", displayName: "Spotify", urlScheme: "spotify://", glyphHint: "music.note"),
        .init(appID: "com.google.ios.youtube", displayName: "YouTube", urlScheme: "youtube://", glyphHint: "play.rectangle.fill"),
        .init(appID: "com.burbn.instagram", displayName: "Instagram", urlScheme: "instagram://", glyphHint: "camera.aperture"),
        .init(appID: "net.whatsapp.WhatsApp", displayName: "WhatsApp", urlScheme: "whatsapp://", glyphHint: "bubble.left.and.bubble.right.fill"),
    ]
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

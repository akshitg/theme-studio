import UIKit
import XCTest
@testable import ThemeStudio

final class ThemeStudioTests: XCTestCase {

    func testThemeManifestAndAccountQuotaCodableRoundTrip() throws {
        let json = """
        {
          "theme_id": "thm_test_001",
          "title": "Rainy Tokyo Jazz",
          "description": "Warm neon jazz ambience",
          "status": "ready",
          "prompt": "Rainy 1980s Tokyo jazz cafe",
          "billing_mode": "byok",
          "contains_user_media": true,
          "is_shareable": false,
          "device_width": 1290,
          "device_height": 2796,
          "palette": {
            "primary": "#E87A3E",
            "accent": "#38BDF8",
            "surface": "#111524",
            "text_on_surface": "#F8FAFC",
            "widget_style": "glass_dark"
          },
          "slots": {
            "lock_screen": { "source": "user_upload", "filename": "lock_screen.png", "clock_contrast": "light", "locked": false },
            "home_screen": { "source": "derived", "filename": "home_screen.png", "clock_contrast": "light", "locked": false },
            "icon_pack": { "source": "ai", "icons": [], "locked": false },
            "ringtone": { "source": "ai", "duration_sec": 24.5, "ringtone_filename": "ringtone.m4a", "locked": false }
          },
          "references": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ThemeManifest.self, from: json)
        XCTAssertEqual(decoded.themeID, "thm_test_001")
        XCTAssertEqual(decoded.billingMode, "byok")
        XCTAssertTrue(decoded.containsUserMedia)
        XCTAssertFalse(decoded.isShareable)
        XCTAssertEqual(decoded.slots.lockScreen.source, .userUpload)
        XCTAssertEqual(decoded.slots.homeScreen.source, .derived)
        XCTAssertEqual(decoded.slots.ringtone.durationSec, 24.5)

        let quotaJSON = """
        {
          "user_id": "ios_user_1",
          "credits_remaining": 3,
          "free_starter_credits": 3,
          "active_mode": "managed",
          "byok_configured": false
        }
        """.data(using: .utf8)!
        let quota = try JSONDecoder().decode(AccountQuota.self, from: quotaJSON)
        XCTAssertEqual(quota.creditsRemaining, 3)
        XCTAssertFalse(quota.byokConfigured)
    }

    @MainActor
    func testMobileConfigUsesFixedPayloadIdentifierForInPlaceReplacement() throws {
        let installer = MobileConfigInstaller()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThemeStudioTests_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        func buildPlist(themeID: String, title: String, color: UIColor) throws -> [String: Any] {
            let dir = tempRoot.appendingPathComponent(themeID, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let img = makeSolidImage(color: color, size: CGSize(width: 64, height: 64))
            try img.pngData()!.write(to: dir.appendingPathComponent("icon_phone.png"))

            let manifest = ThemeManifest(
                themeID: themeID,
                title: title,
                palette: .default,
                slots: ThemeSlots(
                    lockScreen: WallpaperSlot(source: .ai),
                    homeScreen: WallpaperSlot(source: .ai),
                    iconPack: IconPackSlot(
                        source: .ai,
                        icons: [
                            AppIconEntry(
                                appID: "com.apple.mobilephone",
                                displayName: "Phone",
                                urlScheme: "tel://",
                                glyphHint: "phone.fill",
                                filename: "icon_phone.png"
                            )
                        ]
                    ),
                    ringtone: RingtoneSlot(source: .ai)
                )
            )
            let data = try installer.buildProfileData(manifest: manifest, themeDir: dir)
            let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
            return try XCTUnwrap(obj as? [String: Any])
        }

        let plistA = try buildPlist(themeID: "thm_a", title: "Theme A", color: .systemOrange)
        let plistB = try buildPlist(themeID: "thm_b", title: "Theme B", color: .systemBlue)

        XCTAssertEqual(plistA["PayloadIdentifier"] as? String, MobileConfigInstaller.activeProfileIdentifier)
        XCTAssertEqual(plistB["PayloadIdentifier"] as? String, MobileConfigInstaller.activeProfileIdentifier)
        XCTAssertEqual(plistA["PayloadUUID"] as? String, plistB["PayloadUUID"] as? String)

        let clipsA = try XCTUnwrap(plistA["PayloadContent"] as? [[String: Any]])
        let clipsB = try XCTUnwrap(plistB["PayloadContent"] as? [[String: Any]])
        XCTAssertEqual(clipsA.count, 1)
        XCTAssertEqual(clipsA[0]["PayloadIdentifier"] as? String, clipsB[0]["PayloadIdentifier"] as? String)
        XCTAssertEqual(clipsA[0]["PayloadUUID"] as? String, clipsB[0]["PayloadUUID"] as? String)
        XCTAssertNotEqual(clipsA[0]["Icon"] as? Data, clipsB[0]["Icon"] as? Data)
    }

    func testImageProcessorContrastPaletteAndIconRendering() {
        let processor = ImageProcessor()

        let darkSource = makeSolidImage(color: UIColor(red: 0.05, green: 0.07, blue: 0.14, alpha: 1), size: CGSize(width: 200, height: 300))
        let darkPrepared = processor.prepareLockScreenWallpaper(darkSource, targetSize: CGSize(width: 300, height: 600))
        XCTAssertEqual(darkPrepared.clockContrast, "light")
        XCTAssertEqual(Int(darkPrepared.image.size.width), 300)
        XCTAssertEqual(Int(darkPrepared.image.size.height), 600)

        let lightSource = makeSolidImage(color: UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1), size: CGSize(width: 200, height: 300))
        let lightPrepared = processor.prepareLockScreenWallpaper(lightSource, targetSize: CGSize(width: 300, height: 600))
        XCTAssertEqual(lightPrepared.clockContrast, "dark")

        let palette = processor.extractPalette(from: darkSource)
        XCTAssertEqual(palette.widgetStyle, .glassDark)
        XCTAssertTrue(palette.primary.hasPrefix("#"))

        let homeDerived = processor.deriveHomeScreenWallpaper(from: darkPrepared.image, tintHex: palette.surface)
        XCTAssertEqual(Int(homeDerived.size.width), 300)

        let renderedIcon = processor.renderIcon(symbolName: "phone.fill", palette: palette, backgroundTexture: nil)
        XCTAssertEqual(Int(renderedIcon.size.width), 512)
        XCTAssertEqual(Int(renderedIcon.size.height), 512)
    }

    func testAudioTrimmerEnforcesIOS26DurationCap() {
        XCTAssertLessThanOrEqual(AudioTrimmer.maxRingtoneDuration, 29.5)
        XCTAssertGreaterThan(AudioTrimmer.maxRingtoneDuration, 0)
    }

    func testLocalThemeStoreSaveAndLoadActiveTheme() throws {
        let themeID = "thm_unit_\(UUID().uuidString.prefix(8).lowercased())"
        let manifest = ThemeManifest(
            themeID: themeID,
            title: "Unit Test Theme",
            palette: .default,
            slots: ThemeSlots(
                lockScreen: WallpaperSlot(source: .ai),
                homeScreen: WallpaperSlot(source: .ai),
                iconPack: IconPackSlot(source: .ai),
                ringtone: RingtoneSlot(source: .ai)
            )
        )
        try LocalThemeStore.shared.save(manifest)
        try LocalThemeStore.shared.setActiveTheme(manifest)

        let loadedActive = LocalThemeStore.shared.loadActiveTheme()
        XCTAssertEqual(loadedActive?.themeID, themeID)
        XCTAssertEqual(loadedActive?.title, "Unit Test Theme")
    }

    private func makeSolidImage(color: UIColor, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }
}

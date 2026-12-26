import Photos
import SwiftUI
import UIKit

/// Handles native iOS 26 Share Sheet ("Use as Ringtone") handoff and Photos wallpaper saving.
enum RingtoneAndWallpaperExporter {

    /// Present the native iOS Share Sheet for a <= 29.5s .m4a file.
    /// On iOS 26+, users tap "Use as Ringtone" directly inside the Share Sheet without GarageBand.
    @MainActor
    static func presentRingtoneShareSheet(fileURL: URL) {
        let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
            return
        }
        var presenter = root
        while let next = presenter.presentedViewController {
            presenter = next
        }
        presenter.present(activityVC, animated: true)
    }

    /// Save Lock Screen and/or Home Screen wallpapers to the user's Photos library.
    static func saveWallpapersToPhotos(_ images: [UIImage]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(
                domain: "ThemeStudio",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Photos permission is required to save wallpapers."]
            )
        }

        try await PHPhotoLibrary.shared().performChanges {
            for image in images {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
        }
    }
}

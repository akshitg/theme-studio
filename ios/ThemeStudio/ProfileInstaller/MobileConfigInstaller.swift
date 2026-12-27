import CryptoKit
import Foundation
import Network
import UIKit

/// Generates an Apple Configuration Profile (.mobileconfig) locally on-device and serves it
/// momentarily over 127.0.0.1 so Safari prompts iOS Settings to install or update the icon pack in one batch.
///
/// Uses a fixed top-level `PayloadIdentifier` (`com.themestudio.active-icon-pack`) and deterministic
/// per-app Web Clip UUIDs so switching themes replaces the previous 16 icons in place instead of duplicating them.
@MainActor
final class MobileConfigInstaller {
    static let activeProfileIdentifier = "com.themestudio.active-icon-pack"
    private var listener: NWListener?

    func buildProfileData(manifest: ThemeManifest, themeDir: URL) throws -> Data {
        var payloads: [[String: Any]] = []

        for icon in manifest.slots.iconPack.icons {
            guard let filename = icon.filename else { continue }
            let iconURL = themeDir.appendingPathComponent(filename)
            guard let iconBytes = try? Data(contentsOf: iconURL) else { continue }

            let clipIdentifier = "com.themestudio.webclip.\(icon.appID)"
            payloads.append([
                "FullScreen": false,
                "Icon": iconBytes,
                "IgnoreManifestScope": true,
                "IsRemovable": true,
                "Label": icon.displayName,
                "PayloadDescription": "Custom \(manifest.title) icon for \(icon.displayName)",
                "PayloadDisplayName": "\(icon.displayName) (\(manifest.title))",
                "PayloadIdentifier": clipIdentifier,
                "PayloadOrganization": "Theme Studio",
                "PayloadType": "com.apple.webClip.managed",
                "PayloadUUID": Self.deterministicUUID(for: clipIdentifier),
                "PayloadVersion": 1,
                "Precomposed": true,
                "TargetApplicationBundleIdentifier": icon.appID,
                "URL": icon.urlScheme,
            ])
        }

        let profile: [String: Any] = [
            "PayloadContent": payloads,
            "PayloadDescription": "Installs or updates your active Theme Studio icon pack to '\(manifest.title)' (\(payloads.count) icons, replaces previous Theme Studio icons in place).",
            "PayloadDisplayName": "Theme Studio Icons — \(manifest.title)",
            "PayloadIdentifier": Self.activeProfileIdentifier,
            "PayloadOrganization": "Theme Studio",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": Self.deterministicUUID(for: Self.activeProfileIdentifier),
            "PayloadVersion": 1,
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    /// Launches Safari to download a .mobileconfig either from the backend URL or a local loopback server.
    func installIconPack(manifest: ThemeManifest, themeDir: URL) throws {
        if let remote = manifest.slots.iconPack.profileURL, let url = URL(string: remote), !manifest.containsUserMedia {
            UIApplication.shared.open(url)
            return
        }

        let profileData = try buildProfileData(manifest: manifest, themeDir: themeDir)
        startLoopbackServer(serving: profileData, filename: "themestudio_active_icons.mobileconfig")
    }

    /// Deterministic RFC-4122-formatted UUID derived from a stable identifier string.
    private static func deterministicUUID(for identifier: String) -> String {
        let digest = Array(SHA256.hash(data: Data(identifier.utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = uuid_t(
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: uuid).uuidString
    }

    private func startLoopbackServer(serving data: Data, filename: String) {
        listener?.cancel()
        do {
            let newListener = try NWListener(using: .tcp, on: .any)
            self.listener = newListener

            newListener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = newListener.port?.rawValue {
                    Task { @MainActor in
                        if let url = URL(string: "http://127.0.0.1:\(port)/\(filename)") {
                            UIApplication.shared.open(url)
                        }
                    }
                    // Shut down the ephemeral local server after Safari fetches the profile.
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(45))
                        self?.listener?.cancel()
                        self?.listener = nil
                    }
                }
            }

            newListener.newConnectionHandler = { connection in
                connection.start(queue: .global(qos: .userInitiated))
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                    let header =
                        "HTTP/1.1 200 OK\r\n" +
                        "Content-Type: application/x-apple-aspen-config\r\n" +
                        "Content-Disposition: attachment; filename=\"\(filename)\"\r\n" +
                        "Content-Length: \(data.count)\r\n" +
                        "Connection: close\r\n\r\n"
                    var response = Data(header.utf8)
                    response.append(data)
                    connection.send(content: response, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }

            newListener.start(queue: .global(qos: .userInitiated))
        } catch {
            listener = nil
        }
    }
}

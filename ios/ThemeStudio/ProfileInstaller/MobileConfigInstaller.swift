import Foundation
import Network
import UIKit

/// Generates an Apple Configuration Profile (.mobileconfig) locally on-device and serves it
/// momentarily over 127.0.0.1 so Safari prompts iOS Settings to install the icon pack in one batch.
@MainActor
final class MobileConfigInstaller {
    private var listener: NWListener?

    func buildProfileData(manifest: ThemeManifest, themeDir: URL) throws -> Data {
        var payloads: [[String: Any]] = []

        for icon in manifest.slots.iconPack.icons {
            guard let filename = icon.filename else { continue }
            let iconURL = themeDir.appendingPathComponent(filename)
            guard let iconBytes = try? Data(contentsOf: iconURL) else { continue }

            payloads.append([
                "FullScreen": false,
                "Icon": iconBytes,
                "IgnoreManifestScope": true,
                "IsRemovable": true,
                "Label": icon.displayName,
                "PayloadDescription": "Custom \(manifest.title) icon for \(icon.displayName)",
                "PayloadDisplayName": "\(icon.displayName) (\(manifest.title))",
                "PayloadIdentifier": "com.themestudio.webclip.\(manifest.themeID).\(icon.appID)",
                "PayloadOrganization": "Theme Studio",
                "PayloadType": "com.apple.webClip.managed",
                "PayloadUUID": UUID().uuidString,
                "PayloadVersion": 1,
                "Precomposed": true,
                "TargetApplicationBundleIdentifier": icon.appID,
                "URL": icon.urlScheme,
            ])
        }

        let profile: [String: Any] = [
            "PayloadContent": payloads,
            "PayloadDescription": "Installs the '\(manifest.title)' Home Screen icon pack (\(payloads.count) icons).",
            "PayloadDisplayName": "\(manifest.title) Icon Pack",
            "PayloadIdentifier": "com.themestudio.profile.\(manifest.themeID)",
            "PayloadOrganization": "Theme Studio",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": UUID().uuidString,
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
        startLoopbackServer(serving: profileData, filename: "\(manifest.themeID)_icons.mobileconfig")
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

import UIKit
import UniformTypeIdentifiers

/// Share Extension enabling users to send photos, videos, or audio files directly from
/// Photos, Files, or Voice Memos into Theme Studio's shared App Group inbox.
final class ShareViewController: UIViewController {
    private let appGroupID = "group.com.themestudio.shared"

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task {
            await importSharedItems()
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func importSharedItems() async {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            return
        }
        let inbox = container.appendingPathComponent("ShareInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

        let supportedTypes: [UTType] = [.image, .audio, .movie]
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []

        for item in items {
            for provider in item.attachments ?? [] {
                for type in supportedTypes where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    if let url = try? await loadURL(from: provider, typeIdentifier: type.identifier) {
                        let dest = inbox.appendingPathComponent("\(UUID().uuidString)_\(url.lastPathComponent)")
                        try? FileManager.default.copyItem(at: url, to: dest)
                        break
                    }
                }
            }
        }
    }

    private func loadURL(from provider: NSItemProvider, typeIdentifier: String) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.copyItem(at: url, to: copy)
                continuation.resume(returning: copy)
            }
        }
    }
}

import Foundation

struct CreateThemePayload {
    var prompt: String?
    var lockScreenData: Data?
    var homeScreenData: Data?
    var iconTextureData: Data?
    var audioData: Data?
    var audioFilename: String = "upload.m4a"
    var audioTrimStart: Double = 0
    var audioTrimDuration: Double?
    var useSearchGrounding: Bool = true
    var useYouTubeInspiration: Bool = true
}

enum ThemeAPIError: LocalizedError {
    case insufficientCredits(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .insufficientCredits(let msg): return msg
        case .serverError(let msg): return msg
        }
    }
}

/// Networking client for the Theme Studio FastAPI backend with automatic X-User-ID
/// and optional ephemeral X-Gemini-API-Key (BYOK) header injection.
final class ThemeAPIClient: Sendable {
    let baseURL: URL

    init(baseURL: URL = URL(string: "http://127.0.0.1:8000")!) {
        self.baseURL = baseURL
    }

    private func attachAuthHeaders(to request: inout URLRequest, explicitAPIKey: String? = nil) {
        request.setValue(KeychainStore.shared.userID, forHTTPHeaderField: "X-User-ID")
        if let key = explicitAPIKey ?? KeychainStore.shared.activeBYOKKey, !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Gemini-API-Key")
        }
    }

    func fetchQuota() async throws -> AccountQuota {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/account/quota"))
        attachAuthHeaders(to: &request)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ThemeAPIError.serverError("Could not load quota status.")
        }
        return try JSONDecoder().decode(AccountQuota.self, from: data)
    }

    func verifyAPIKey(_ key: String) async throws -> (valid: Bool, message: String) {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/account/verify-key"))
        request.httpMethod = "POST"
        attachAuthHeaders(to: &request, explicitAPIKey: key)
        let (data, _) = try await URLSession.shared.data(for: request)
        struct VerifyResponse: Decodable {
            let valid: Bool
            let message: String
        }
        let decoded = try JSONDecoder().decode(VerifyResponse.self, from: data)
        return (decoded.valid, decoded.message)
    }

    func redeemCredits(productID: String, transactionID: String) async throws -> Int {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/account/credits/redeem"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        attachAuthHeaders(to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "product_id": productID,
            "transaction_id": transactionID,
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ThemeAPIError.serverError("Could not redeem StoreKit credits.")
        }
        struct RedeemResponse: Decodable { let credits_remaining: Int }
        return try JSONDecoder().decode(RedeemResponse.self, from: data).credits_remaining
    }

    func createTheme(_ payload: CreateThemePayload) async throws -> ThemeManifest {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/themes"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180
        attachAuthHeaders(to: &request)

        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        func appendFile(_ field: String, filename: String, mime: String, data: Data) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n".data(using: .utf8)!)
        }

        if let prompt = payload.prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appendField("prompt", prompt)
        }
        appendField("use_search_grounding", payload.useSearchGrounding ? "true" : "false")
        appendField("use_youtube_inspiration", payload.useYouTubeInspiration ? "true" : "false")
        appendField("audio_trim_start", String(format: "%.2f", payload.audioTrimStart))
        if let dur = payload.audioTrimDuration {
            appendField("audio_trim_duration", String(format: "%.2f", dur))
        }
        appendField("sync", "true")

        if let lock = payload.lockScreenData {
            appendFile("lock_screen_file", filename: "lock.jpg", mime: "image/jpeg", data: lock)
        }
        if let home = payload.homeScreenData {
            appendFile("home_screen_file", filename: "home.jpg", mime: "image/jpeg", data: home)
        }
        if let tex = payload.iconTextureData {
            appendFile("icon_texture_file", filename: "texture.jpg", mime: "image/jpeg", data: tex)
        }
        if let audio = payload.audioData {
            appendFile("audio_file", filename: payload.audioFilename, mime: "audio/mp4", data: audio)
        }

        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ThemeAPIError.serverError("Invalid server response.")
        }
        if http.statusCode == 402 {
            throw ThemeAPIError.insufficientCredits(
                "You're out of managed AI credits. Top up in Settings or add your own Gemini API key (BYOK)."
            )
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Backend request failed"
            throw ThemeAPIError.serverError(msg)
        }
        return try JSONDecoder().decode(ThemeManifest.self, from: data)
    }

    func regenerateSlot(themeID: String, slot: SlotName, promptOverride: String? = nil) async throws -> ThemeManifest {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/themes/\(themeID)/slots/\(slot.rawValue)/regenerate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        attachAuthHeaders(to: &request)
        var body: [String: Any] = ["use_search_grounding": true]
        if let promptOverride { body["prompt_override"] = promptOverride }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ThemeAPIError.serverError("Invalid server response.")
        }
        if http.statusCode == 402 {
            throw ThemeAPIError.insufficientCredits(
                "Out of managed AI credits. Top up or add your own Gemini API key in Settings."
            )
        }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeAPIError.serverError("Slot regeneration failed.")
        }
        return try JSONDecoder().decode(ThemeManifest.self, from: data)
    }

    /// Downloads all theme assets locally into the shared App Group directory so the theme works offline & in WidgetKit.
    func downloadAssets(for manifest: ThemeManifest, into directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var targets: [(String, String)] = []
        if let url = manifest.slots.lockScreen.assetURL, let name = manifest.slots.lockScreen.filename {
            targets.append((url, name))
        }
        if let url = manifest.slots.homeScreen.assetURL, let name = manifest.slots.homeScreen.filename {
            targets.append((url, name))
        }
        if let url = manifest.slots.ringtone.ringtoneURL, let name = manifest.slots.ringtone.ringtoneFilename {
            targets.append((url, name))
        }
        if let url = manifest.slots.ringtone.alertToneURL, let name = manifest.slots.ringtone.alertToneFilename {
            targets.append((url, name))
        }
        for icon in manifest.slots.iconPack.icons {
            if let url = icon.assetURL, let name = icon.filename {
                targets.append((url, name))
            }
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (urlString, filename) in targets {
                guard let url = URL(string: urlString) else { continue }
                group.addTask {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
                }
            }
            try await group.waitForAll()
        }
    }
}

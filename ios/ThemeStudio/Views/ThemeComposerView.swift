import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum SlotMode: String, CaseIterable {
    case ai = "AI"
    case upload = "My Upload"
}

struct ThemeComposerView: View {
    let onThemeCreated: (ThemeManifest) -> Void

    @AppStorage("com.themestudio.backend_url") private var backendURLString: String = "http://127.0.0.1:8000"
    @State private var prompt: String = ""
    @State private var useSearchGrounding: Bool = true
    @State private var useYouTubeInspiration: Bool = true

    // Per-slot mode switches (supports Prompt-Only, Upload-Only, and Hybrid in one screen)
    @State private var lockMode: SlotMode = .ai
    @State private var homeMode: SlotMode = .ai
    @State private var iconMode: SlotMode = .ai
    @State private var ringtoneMode: SlotMode = .ai

    // User-uploaded media state
    @State private var lockPickerItem: PhotosPickerItem?
    @State private var homePickerItem: PhotosPickerItem?
    @State private var iconPickerItem: PhotosPickerItem?
    @State private var videoAudioPickerItem: PhotosPickerItem?
    @State private var showAudioFileImporter = false

    @State private var lockImage: UIImage?
    @State private var homeImage: UIImage?
    @State private var iconTextureImage: UIImage?
    @State private var uploadedAudioURL: URL?
    @State private var trimStart: Double = 0
    @State private var trimDuration: Double = 24
    @State private var fadeEnabled: Bool = true

    // Execution & quota state
    @State private var isBuilding = false
    @State private var statusMessage = ""
    @State private var errorMessage: String?
    @State private var createdTheme: ThemeManifest?
    @State private var quota: AccountQuota?
    @State private var showQuotaSheet = false

    private let imageProcessor = ImageProcessor()
    private let audioTrimmer = AudioTrimmer()

    private var hasAnyUpload: Bool {
        lockImage != nil || homeImage != nil || iconTextureImage != nil || uploadedAudioURL != nil
    }

    private var needsBackendAI: Bool {
        let lockNeedsAI = (lockMode == .ai && lockImage == nil)
        let homeNeedsAI = (homeMode == .ai && homeImage == nil && lockImage == nil)
        let iconNeedsAI = (iconMode == .ai && iconTextureImage == nil)
        let ringNeedsAI = (ringtoneMode == .ai && uploadedAudioURL == nil)
        return lockNeedsAI || homeNeedsAI || iconNeedsAI || ringNeedsAI
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                promptSection
                slotsSection
                if hasAnyUpload {
                    privacyBanner
                }
                buildButton
            }
            .padding()
        }
        .navigationTitle("Theme Studio")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showQuotaSheet = true
                } label: {
                    if KeychainStore.shared.isBYOKEnabled {
                        Label("BYOK", systemImage: "key.fill")
                            .font(.caption.weight(.semibold))
                    } else if let quota {
                        Label("\(quota.creditsRemaining)", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                    } else {
                        Image(systemName: "key")
                    }
                }
            }
        }
        .sheet(isPresented: $showQuotaSheet, onDismiss: {
            Task { await refreshQuota() }
        }) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showQuotaSheet = false }
                        }
                    }
            }
        }
        .task { await refreshQuota() }
        .navigationDestination(item: $createdTheme) { manifest in
            ThemePreviewView(manifest: manifest, backendBaseURL: URL(string: backendURLString) ?? URL(string: "http://127.0.0.1:8000")!)
        }
        .fileImporter(
            isPresented: $showAudioFileImporter,
            allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                copyImportedAudio(from: url)
            }
        }
        .onChange(of: lockPickerItem) { _, item in loadImage(from: item) { lockImage = $0; lockMode = .upload } }
        .onChange(of: homePickerItem) { _, item in loadImage(from: item) { homeImage = $0; homeMode = .upload } }
        .onChange(of: iconPickerItem) { _, item in loadImage(from: item) { iconTextureImage = $0; iconMode = .upload } }
        .onChange(of: videoAudioPickerItem) { _, item in loadVideoAudio(from: item) }
        .alert("Could Not Create Theme", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Describe Your Theme")
                .font(.headline)

            TextField(
                "e.g. Rainy 1980s Tokyo jazz cafe, warm amber neon…",
                text: $prompt,
                axis: .vertical
            )
            .lineLimit(2...4)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 12) {
                Toggle("Google Search", isOn: $useSearchGrounding)
                    .toggleStyle(.button)
                    .controlSize(.small)
                Toggle("YouTube Mood", isOn: $useYouTubeInspiration)
                    .toggleStyle(.button)
                    .controlSize(.small)
            }
            .font(.caption)
        }
    }

    private var slotsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Theme Slots (Mix AI & Your Uploads)")
                .font(.headline)

            // 1. Lock Screen
            slotCard(title: "Lock Screen Wallpaper", icon: "lock.iphone", mode: $lockMode) {
                if lockMode == .upload {
                    let hasLock = lockImage != nil
                    PhotosPicker(selection: $lockPickerItem, matching: .images) {
                        Label(hasLock ? "Change Uploaded Photo" : "Choose Photo from Library", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    if let lockImage {
                        Image(uiImage: lockImage)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 110)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                } else {
                    Text("Gemini designs a portrait wallpaper with clean clock contrast.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 2. Home Screen
            slotCard(title: "Home Screen Wallpaper", icon: "apps.iphone", mode: $homeMode) {
                if homeMode == .upload {
                    let hasHome = homeImage != nil
                    PhotosPicker(selection: $homePickerItem, matching: .images) {
                        Label(hasHome ? "Change Home Photo" : "Choose Home Photo", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text(lockImage != nil ? "Auto-derived blurred & tinted pair from your Lock Screen photo." : "AI-paired calmer backdrop for crisp icon legibility.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 3. Icon Pack
            slotCard(title: "Icon Pack (16 Core Apps)", icon: "square.grid.3x3.fill", mode: $iconMode) {
                if iconMode == .upload {
                    let hasTexture = iconTextureImage != nil
                    PhotosPicker(selection: $iconPickerItem, matching: .images) {
                        Label(hasTexture ? "Change Texture" : "Upload Icon Background Texture", systemImage: "paintbrush.pointed")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text("Cohesive icon sheet generated to match your palette, installable via .mobileconfig.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 4. Ringtone
            slotCard(title: "Ringtone & Alert Tone", icon: "music.note", mode: $ringtoneMode) {
                if ringtoneMode == .upload {
                    HStack {
                        Button {
                            showAudioFileImporter = true
                        } label: {
                            Label("Audio File", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        PhotosPicker(selection: $videoAudioPickerItem, matching: .videos) {
                            Label("From Video", systemImage: "film")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    if let audioURL = uploadedAudioURL {
                        AudioTrimmerView(
                            sourceURL: audioURL,
                            startSeconds: $trimStart,
                            durationSeconds: $trimDuration,
                            fadeEnabled: $fadeEnabled
                        )
                    }
                } else {
                    Text("Original royalty-free Lyria stereo ringtone (≤ 29.5s) ready for iOS 26 Share Sheet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func slotCard<Content: View>(
        title: String,
        icon: String,
        mode: Binding<SlotMode>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("", selection: mode) {
                    ForEach(SlotMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 155)
            }
            content()
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var privacyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
            Text("Personal use only: themes with uploaded photos or audio stay private on your device and cannot be published to shared galleries. Only import media you have rights to use.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private var buildButton: some View {
        VStack(spacing: 8) {
            Button {
                Task { await buildTheme() }
            } label: {
                HStack {
                    if isBuilding {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: needsBackendAI ? "sparkles" : "iphone.gen3")
                    }
                    Text(isBuilding ? statusMessage : (needsBackendAI ? "Generate Theme" : "Build Personal Theme On-Device"))
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isBuilding || (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasAnyUpload))
        }
    }

    private func buildTheme() async {
        isBuilding = true
        defer { isBuilding = false }

        do {
            let manifest: ThemeManifest
            if !needsBackendAI {
                statusMessage = "Building theme locally on-device…"
                manifest = try await buildOfflinePersonalTheme()
            } else {
                statusMessage = "Designing theme with Gemini & Lyria…"
                let client = ThemeAPIClient(baseURL: URL(string: backendURLString) ?? URL(string: "http://127.0.0.1:8000")!)
                let payload = CreateThemePayload(
                    prompt: prompt,
                    lockScreenData: lockImage?.jpegData(compressionQuality: 0.9),
                    homeScreenData: homeImage?.jpegData(compressionQuality: 0.9),
                    iconTextureData: iconTextureImage?.jpegData(compressionQuality: 0.9),
                    audioData: uploadedAudioURL.flatMap { try? Data(contentsOf: $0) },
                    audioFilename: uploadedAudioURL?.lastPathComponent ?? "upload.m4a",
                    audioTrimStart: trimStart,
                    audioTrimDuration: trimDuration,
                    useSearchGrounding: useSearchGrounding,
                    useYouTubeInspiration: useYouTubeInspiration
                )
                manifest = try await client.createTheme(payload)
                statusMessage = "Caching assets locally…"
                let dir = LocalThemeStore.shared.themeDirectory(for: manifest.themeID)
                try await client.downloadAssets(for: manifest, into: dir)
            }

            try LocalThemeStore.shared.save(manifest)
            try LocalThemeStore.shared.setActiveTheme(manifest)
            await refreshQuota()
            onThemeCreated(manifest)
            createdTheme = manifest
        } catch ThemeAPIError.insufficientCredits(let msg) {
            errorMessage = msg
            showQuotaSheet = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshQuota() async {
        let client = ThemeAPIClient(baseURL: URL(string: backendURLString) ?? URL(string: "http://127.0.0.1:8000")!)
        quota = try? await client.fetchQuota()
    }

    /// 100% on-device builder when the user supplies their own photos and audio — zero server calls needed!
    private func buildOfflinePersonalTheme() async throws -> ThemeManifest {
        let themeID = "thm_local_\(UUID().uuidString.prefix(8).lowercased())"
        let dir = LocalThemeStore.shared.themeDirectory(for: themeID)

        let seedImg = lockImage ?? homeImage ?? iconTextureImage ?? UIImage(systemName: "sparkles")!
        let palette = imageProcessor.extractPalette(from: seedImg)

        let (lockFinal, lockContrast) = imageProcessor.prepareLockScreenWallpaper(lockImage ?? seedImg)
        try lockFinal.pngData()?.write(to: dir.appendingPathComponent("lock_screen.png"))

        let homeFinal: UIImage
        let homeSource: SlotSource
        if let uploadedHome = homeImage {
            homeFinal = imageProcessor.prepareLockScreenWallpaper(uploadedHome).image
            homeSource = .userUpload
        } else {
            homeFinal = imageProcessor.deriveHomeScreenWallpaper(from: lockFinal, tintHex: palette.surface)
            homeSource = .derived
        }
        try homeFinal.pngData()?.write(to: dir.appendingPathComponent("home_screen.png"))

        var iconEntries: [AppIconEntry] = []
        for (idx, var app) in DefaultAppCatalog.essentials.enumerated() {
            let rendered = imageProcessor.renderIcon(symbolName: app.glyphHint, palette: palette, backgroundTexture: iconTextureImage)
            let filename = String(format: "icon_%02d.png", idx)
            try rendered.pngData()?.write(to: dir.appendingPathComponent(filename))
            app.filename = filename
            iconEntries.append(app)
        }

        var ringSlot = RingtoneSlot(source: .userUpload)
        if let audioURL = uploadedAudioURL {
            let trimmed = try await audioTrimmer.exportRingtoneAndAlert(
                from: audioURL,
                startSeconds: trimStart,
                durationSeconds: trimDuration,
                fadeEnabled: fadeEnabled,
                outputDirectory: dir
            )
            ringSlot.durationSec = trimmed.durationSeconds
            ringSlot.ringtoneFilename = trimmed.ringtoneURL.lastPathComponent
            ringSlot.alertToneFilename = trimmed.alertToneURL.lastPathComponent
        }

        return ThemeManifest(
            themeID: themeID,
            title: prompt.isEmpty ? "Personal Studio Theme" : String(prompt.prefix(32)),
            description: "Built privately on your iPhone from your personal media.",
            status: .ready,
            prompt: prompt.isEmpty ? nil : prompt,
            containsUserMedia: true,
            isShareable: false,
            palette: palette,
            slots: ThemeSlots(
                lockScreen: WallpaperSlot(source: .userUpload, filename: "lock_screen.png", clockContrast: lockContrast),
                homeScreen: WallpaperSlot(source: homeSource, filename: "home_screen.png", clockContrast: lockContrast),
                iconPack: IconPackSlot(source: iconTextureImage != nil ? .userUpload : .derived, icons: iconEntries),
                ringtone: ringSlot
            )
        )
    }

    private func loadImage(from item: PhotosPickerItem?, completion: @escaping (UIImage) -> Void) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                completion(img)
            }
        }
    }

    private func loadVideoAudio(from item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("video_\(UUID().uuidString).mov")
                try? data.write(to: tmp)
                uploadedAudioURL = tmp
                ringtoneMode = .upload
            }
        }
    }

    private func copyImportedAudio(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
            uploadedAudioURL = dest
            ringtoneMode = .upload
        }
    }
}

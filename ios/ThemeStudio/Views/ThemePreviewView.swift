import AVFoundation
import SwiftUI

struct ThemePreviewView: View {
    @State var manifest: ThemeManifest
    let backendBaseURL: URL

    @State private var previewMode: PreviewTab = .lockScreen
    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlayingRingtone = false
    @State private var toastMessage: String?
    @State private var isRegenerating = false
    @State private var showApplyStepper = false

    private let profileInstaller = MobileConfigInstaller()

    enum PreviewTab: String, CaseIterable {
        case lockScreen = "Lock Screen"
        case homeScreen = "Home Screen"
    }

    private var themeDir: URL {
        LocalThemeStore.shared.themeDirectory(for: manifest.themeID)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Picker("Preview", selection: $previewMode) {
                    ForEach(PreviewTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                phoneMockup

                paletteBar

                applyActionsSection

                if !manifest.references.isEmpty {
                    referencesSection
                }
            }
            .padding()
        }
        .navigationTitle(manifest.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showApplyStepper) {
            ApplyThemeStepperView(
                manifest: manifest,
                themeDir: themeDir,
                onSaveWallpapersFallback: { await saveWallpapers() },
                onInstallIcons: {
                    do {
                        try profileInstaller.installIconPack(manifest: manifest, themeDir: themeDir)
                        showToast("Opening Settings profile installer…")
                    } catch {
                        showToast(error.localizedDescription)
                    }
                }
            )
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 12)
            }
        }
        .onDisappear { audioPlayer?.stop() }
    }

    private var phoneMockup: some View {
        ZStack {
            if let img = loadImage(previewMode == .lockScreen ? manifest.slots.lockScreen.filename : manifest.slots.homeScreen.filename) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [Color(hex: manifest.palette.surface), Color(hex: manifest.palette.primary)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            if previewMode == .lockScreen {
                VStack(spacing: 6) {
                    Text("Saturday, December 26")
                        .font(.subheadline.weight(.medium))
                    Text("9:41")
                        .font(.system(size: 68, weight: .bold, design: .rounded))
                    Spacer()
                }
                .foregroundStyle(manifest.slots.lockScreen.clockContrast == "light" ? .white : .black)
                .padding(.top, 42)
            } else {
                VStack(spacing: 14) {
                    // Live themed widget preview
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest.title.uppercased())
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color(hex: manifest.palette.accent))
                            Text("9:41 AM")
                                .font(.title2.bold())
                                .foregroundStyle(Color(hex: manifest.palette.textOnSurface))
                        }
                        Spacer()
                        Circle()
                            .fill(Color(hex: manifest.palette.primary))
                            .frame(width: 28, height: 28)
                    }
                    .padding(14)
                    .background(Color(hex: manifest.palette.surface).opacity(0.82), in: RoundedRectangle(cornerRadius: 20))

                    // 4x4 Icon Pack preview grid
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        ForEach(manifest.slots.iconPack.icons.prefix(12)) { icon in
                            VStack(spacing: 4) {
                                if let uiImg = loadImage(icon.filename) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color(hex: manifest.palette.primary))
                                        .frame(width: 48, height: 48)
                                }
                                Text(icon.displayName)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer()
                }
                .padding(18)
                .padding(.top, 24)
            }
        }
        .frame(width: 256, height: 520)
        .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .stroke(.primary.opacity(0.22), lineWidth: 4)
        )
        .shadow(radius: 16, y: 8)
    }

    private var paletteBar: some View {
        HStack(spacing: 12) {
            swatch("Surface", manifest.palette.surface)
            swatch("Primary", manifest.palette.primary)
            swatch("Accent", manifest.palette.accent)
            Spacer()
            if manifest.containsUserMedia {
                Label("Private", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.orange.opacity(0.18), in: Capsule())
            }
        }
    }

    private func swatch(_ name: String, _ hex: String) -> some View {
        VStack(spacing: 4) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(.primary.opacity(0.2), lineWidth: 1))
            Text(name).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var applyActionsSection: some View {
        VStack(spacing: 10) {
            // Primary Guided Flow (1-tap Shortcut wallpapers, iOS 26 ringtone, in-place icons, auto widgets)
            Button {
                showApplyStepper = true
            } label: {
                Label("Apply Full Theme (Guided 1-2-3)", systemImage: "wand.and.stars")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)

            // 1. Save Wallpapers to Photos directly
            Button {
                Task { await saveWallpapers() }
            } label: {
                Label("Save Lock & Home Wallpapers to Photos", systemImage: "photo.badge.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            // 2. Install Icon Pack (.mobileconfig)
            Button {
                do {
                    try profileInstaller.installIconPack(manifest: manifest, themeDir: themeDir)
                    showToast("Opening Settings profile installer…")
                } catch {
                    showToast(error.localizedDescription)
                }
            } label: {
                Label("Install \(manifest.slots.iconPack.icons.count) Custom Icons (.mobileconfig)", systemImage: "square.grid.3x3.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            // 3. Preview & Set Ringtone (iOS 26 native Share Sheet)
            if let ringFile = manifest.slots.ringtone.ringtoneFilename,
               let ringURL = LocalThemeStore.shared.localAssetURL(themeID: manifest.themeID, filename: ringFile) {
                HStack(spacing: 10) {
                    Button {
                        toggleAudioPreview(url: ringURL)
                    } label: {
                        Label(isPlayingRingtone ? "Stop" : "Play Ringtone", systemImage: isPlayingRingtone ? "stop.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        RingtoneAndWallpaperExporter.presentRingtoneShareSheet(fileURL: ringURL)
                    } label: {
                        Label("Use as Ringtone", systemImage: "bell.badge.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                }
                Text("On iOS 26+, tap 'Use as Ringtone' directly inside the Share Sheet.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // 4. Activate WidgetKit Widgets
            Button {
                try? LocalThemeStore.shared.setActiveTheme(manifest)
                showToast("Widgets updated to '\(manifest.title)' palette!")
            } label: {
                Label("Apply Theme to Widgets", systemImage: "rectangle.3.group.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            // 5. Regenerate individual AI slot
            if manifest.slots.ringtone.source == .ai {
                Button {
                    Task { await regenerateRingtone() }
                } label: {
                    Label(isRegenerating ? "Regenerating Ringtone…" : "Regenerate Ringtone Only", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                }
                .disabled(isRegenerating)
                .padding(.top, 4)
            }
        }
    }

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Inspiration Sources")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(manifest.references) { ref in
                if let url = URL(string: ref.url) {
                    Link(destination: url) {
                        Label(ref.title, systemImage: ref.provider == "youtube" ? "play.rectangle" : "magnifyingglass")
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadImage(_ filename: String?) -> UIImage? {
        guard let url = LocalThemeStore.shared.localAssetURL(themeID: manifest.themeID, filename: filename) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private func saveWallpapers() async {
        let images = [
            loadImage(manifest.slots.lockScreen.filename),
            loadImage(manifest.slots.homeScreen.filename),
        ].compactMap { $0 }

        guard !images.isEmpty else { return }
        do {
            try await RingtoneAndWallpaperExporter.saveWallpapersToPhotos(images)
            showToast("Saved \(images.count) wallpapers to Photos!")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func toggleAudioPreview(url: URL) {
        if isPlayingRingtone {
            audioPlayer?.stop()
            isPlayingRingtone = false
            return
        }
        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.play()
            audioPlayer = player
            isPlayingRingtone = true
        }
    }

    private func regenerateRingtone() async {
        isRegenerating = true
        defer { isRegenerating = false }
        let client = ThemeAPIClient(baseURL: backendBaseURL)
        if let updated = try? await client.regenerateSlot(themeID: manifest.themeID, slot: .ringtone) {
            try? await client.downloadAssets(for: updated, into: themeDir)
            try? LocalThemeStore.shared.save(updated)
            manifest = updated
            showToast("Generated fresh ringtone!")
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if toastMessage == text { toastMessage = nil }
        }
    }
}

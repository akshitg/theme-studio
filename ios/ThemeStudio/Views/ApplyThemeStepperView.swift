import SwiftUI

/// Guided 3-step sheet minimizing friction to apply a complete iOS theme:
/// 0 taps for Widgets (auto-synced), 1 tap for Wallpapers (AppIntent Shortcut + x-callback-url),
/// 1 tap for Ringtone (iOS 26 Share Sheet), and 1 batch install for Icons (in-place .mobileconfig).
struct ApplyThemeStepperView: View {
    let manifest: ThemeManifest
    let themeDir: URL
    let onSaveWallpapersFallback: () async -> Void
    let onInstallIcons: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("com.themestudio.wallpaper_shortcut_name")
    private var shortcutName: String = WallpaperShortcutLauncher.defaultShortcutName

    @State private var wallpapersDone = false
    @State private var ringtoneDone = false
    @State private var iconsDone = false
    @State private var showShortcutSetup = false

    private var hasRingtone: Bool {
        manifest.slots.ringtone.ringtoneFilename != nil
            && LocalThemeStore.shared.localAssetURL(
                themeID: manifest.themeID,
                filename: manifest.slots.ringtone.ringtoneFilename
            ) != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Step 0: Widgets (automatic, 0 taps)
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Widgets Synced Automatically")
                                .font(.subheadline.weight(.semibold))
                            Text("Your WidgetKit palette is already updated to \(manifest.title).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))

                    // Step 1: Wallpapers (1-tap Shortcut + x-callback-url return)
                    stepCard(
                        number: 1,
                        title: "Apply Lock & Home Wallpapers",
                        subtitle: "Runs your companion Shortcut and bounces right back here.",
                        isDone: wallpapersDone
                    ) {
                        VStack(spacing: 8) {
                            Button {
                                try? LocalThemeStore.shared.setActiveTheme(manifest)
                                WallpaperShortcutLauncher.runCompanionShortcut(named: shortcutName)
                            } label: {
                                Label("Apply Both Wallpapers (1-Tap Shortcut)", systemImage: "bolt.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            HStack {
                                Button {
                                    withAnimation { showShortcutSetup.toggle() }
                                } label: {
                                    Label(showShortcutSetup ? "Hide Shortcut Setup" : "First-Time Shortcut Setup", systemImage: "questionmark.circle")
                                        .font(.caption)
                                }

                                Spacer()

                                Button {
                                    Task {
                                        await onSaveWallpapersFallback()
                                        wallpapersDone = true
                                    }
                                } label: {
                                    Text("Save to Photos Instead")
                                        .font(.caption)
                                }
                            }

                            if showShortcutSetup {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("One-time 20-second setup in Apple Shortcuts:")
                                        .font(.caption.weight(.semibold))
                                    Text("1. Create a Shortcut named \"\(shortcutName)\".")
                                    Text("2. Add action: Theme Studio → Get Active Lock Screen Wallpaper → Set Wallpaper (Lock Screen).")
                                    Text("3. Add action: Theme Studio → Get Active Home Screen Wallpaper → Set Wallpaper (Home Screen).")
                                    Text("4. Turn off \"Show Preview\" on both Set Wallpaper actions.")
                                    Button {
                                        WallpaperShortcutLauncher.openShortcutsApp()
                                    } label: {
                                        Label("Open Apple Shortcuts", systemImage: "arrow.up.forward.app")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .padding(.top, 2)
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    // Step 2: Ringtone (iOS 26 1-tap Share Sheet)
                    if hasRingtone,
                       let ringFile = manifest.slots.ringtone.ringtoneFilename,
                       let ringURL = LocalThemeStore.shared.localAssetURL(themeID: manifest.themeID, filename: ringFile) {
                        stepCard(
                            number: 2,
                            title: "Set Custom Ringtone",
                            subtitle: "Tap \"Use as Ringtone\" directly in the iOS 26 Share Sheet.",
                            isDone: ringtoneDone
                        ) {
                            Button {
                                RingtoneAndWallpaperExporter.presentRingtoneShareSheet(fileURL: ringURL)
                                ringtoneDone = true
                            } label: {
                                Label("Open Share Sheet → Use as Ringtone", systemImage: "bell.badge.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.indigo)
                        }
                    }

                    // Step 3: Icon Pack (in-place .mobileconfig replacement)
                    stepCard(
                        number: hasRingtone ? 3 : 2,
                        title: "Update \(manifest.slots.iconPack.icons.count) App Icons In Place",
                        subtitle: "Replaces your previous Theme Studio icons automatically—no manual cleanup.",
                        isDone: iconsDone
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                onInstallIcons()
                                iconsDone = true
                            } label: {
                                Label("Install Icon Pack (.mobileconfig)", systemImage: "square.grid.3x3.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)

                            Text("Tap Allow in Safari → Settings → General → VPN & Device Management → Install.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Apply Full Theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                try? LocalThemeStore.shared.setActiveTheme(manifest)
            }
            .onReceive(NotificationCenter.default.publisher(for: .themeStudioWallpaperApplied)) { _ in
                withAnimation { wallpapersDone = true }
            }
        }
    }

    private func stepCard<Content: View>(
        number: Int,
        title: String,
        subtitle: String,
        isDone: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isDone ? Color.green : Color.orange)
                        .frame(width: 26, height: 26)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    } else {
                        Text("\(number)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            content()
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

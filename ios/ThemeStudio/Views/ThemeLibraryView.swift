import SwiftUI

struct ThemeLibraryView: View {
    @Binding var themes: [ThemeManifest]
    private let backendBaseURL = URL(string: "http://127.0.0.1:8000")!

    var body: some View {
        Group {
            if themes.isEmpty {
                ContentUnavailableView(
                    "No Themes Yet",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text("Create your first AI, uploaded, or hybrid theme from the Create tab.")
                )
            } else {
                List(themes) { theme in
                    NavigationLink(destination: ThemePreviewView(manifest: theme, backendBaseURL: backendBaseURL)) {
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: theme.palette.surface), Color(hex: theme.palette.primary)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 48, height: 64)
                                .overlay(
                                    Circle()
                                        .fill(Color(hex: theme.palette.accent))
                                        .frame(width: 16, height: 16)
                                )

                            VStack(alignment: .leading, spacing: 4) {
                                Text(theme.title)
                                    .font(.headline)
                                Text(theme.description.isEmpty ? "Custom iOS Theme" : theme.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)

                                HStack(spacing: 6) {
                                    badge(theme.containsUserMedia ? "Private Upload" : "AI Generated",
                                          color: theme.containsUserMedia ? .orange : .indigo)
                                    if let dur = theme.slots.ringtone.durationSec {
                                        badge(String(format: "%.0fs tone", dur), color: .teal)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Library")
        .onAppear {
            themes = LocalThemeStore.shared.loadAll()
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}

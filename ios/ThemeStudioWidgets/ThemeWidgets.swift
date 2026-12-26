import SwiftUI
import WidgetKit

struct ActiveThemeEntry: TimelineEntry {
    let date: Date
    let themeTitle: String
    let palette: ThemePalette
}

struct ThemeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ActiveThemeEntry {
        ActiveThemeEntry(date: .now, themeTitle: "Theme Studio", palette: .default)
    }

    func getSnapshot(in context: Context, completion: @escaping (ActiveThemeEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ActiveThemeEntry>) -> Void) {
        let entry = currentEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> ActiveThemeEntry {
        if let active = LocalThemeStore.shared.loadActiveTheme() {
            return ActiveThemeEntry(date: .now, themeTitle: active.title, palette: active.palette)
        }
        return ActiveThemeEntry(date: .now, themeTitle: "Theme Studio", palette: .default)
    }
}

struct ThemeClockWidgetView: View {
    let entry: ActiveThemeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.themeTitle.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color(hex: entry.palette.accent))
                .lineLimit(1)

            Text(entry.date, style: .time)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(Color(hex: entry.palette.textOnSurface))

            Spacer()

            Text(entry.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color(hex: entry.palette.textOnSurface).opacity(0.8))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [Color(hex: entry.palette.surface), Color(hex: entry.palette.primary).opacity(0.75)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

@main
struct ThemeStudioWidgets: WidgetBundle {
    var body: some Widget {
        ThemeClockWidget()
    }
}

struct ThemeClockWidget: Widget {
    let kind: String = "ThemeClockWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThemeWidgetProvider()) { entry in
            ThemeClockWidgetView(entry: entry)
        }
        .configurationDisplayName("Themed Clock & Date")
        .description("Automatically matches your active Theme Studio palette.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

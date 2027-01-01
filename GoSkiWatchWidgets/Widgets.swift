import GoSkiKit
import SwiftUI
import WidgetKit

@main
struct GoSkiWidgets: WidgetBundle {
    var body: some Widget {
        StartWidget()
        RideWidget()
    }
}

private struct Entry: TimelineEntry {
    let date: Date
    let glance: RideGlance
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, glance: RideGlance()) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, glance: GlanceStore.load().at(.now)))
    }

    /// The app asks for a new timeline when something changes. The only thing to plan for is the app going quiet.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let glance = GlanceStore.load()
        var entries = [Entry(date: .now, glance: glance.at(.now))]
        if let expires = glance.expires, expires > .now { entries.append(Entry(date: expires, glance: glance.at(expires))) }
        completion(Timeline(entries: entries, policy: .never))
    }
}

private struct StartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "start", provider: Provider()) { _ in
            FamilyReader { StartComplication(family: $0) }
                .widgetURL(GlanceStore.startURL)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Start ride")
        .description("Starts recording a ride.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

private struct RideWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ride", provider: Provider()) { entry in
            FamilyReader { RideComplication(glance: entry.glance, family: $0) }
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Ride")
        .description("Your ride time and max speed, or your last ride.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

private struct FamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View { content(family) }
}

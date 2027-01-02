import GoSkiKit
import SwiftUI

/// Group choice, the rider's name and the sharing switch.
struct ShareControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.pro.isPro {
            controls
        } else {
            // Without Pro it can only be stopped.
            if model.settings.isSharing(at: .now) { Button("Stop sharing my location", systemImage: "location.slash") { model.setSharing(false) } }
            ProRow(feature: .groups)
        }
    }

    @ViewBuilder private var controls: some View {
        @Bindable var model = model
        if model.group.groups.count > 1 || (model.settings.groupID == nil && !model.group.groups.isEmpty) {
            Picker("Group", selection: $model.settings.groupID) {
                Text("None").tag(String?.none)
                ForEach(model.group.groups) { Text($0.name).tag(Optional($0.id)) }
            }
        }
        if model.settings.groupID != nil {
            TextField("Your name", text: $model.settings.riderName)
            Toggle(isOn: Binding { model.settings.isSharing(at: .now) } set: { model.setSharing($0) }) {
                Text("Share my location")
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            .disabled(model.settings.riderName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var status: String {
        if model.settings.riderName.trimmingCharacters(in: .whitespaces).isEmpty { return "Add your name first" }
        guard model.settings.isSharing(at: .now) else { return "Off" }
        if model.group.lastSent != nil { return "Your group can see you" }
        return model.recorder.isActive ? "Connecting…" : "Starts with your ride, stops when it ends"
    }
}

struct RiderRow: View {
    @Environment(AppModel.self) private var model
    let rider: Rider
    /// Where this rider is, when known, for distance and direction.
    var from: Coordinate?

    var body: some View {
        let units = model.settings.units
        TimelineView(.periodic(from: .now, by: 5)) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rider.name).font(.headline)
                    if rider.isOverboard {
                        Label(rider.needsHelp ? "Needs help: fell and isn't responding" : "Overboard", systemImage: rider.needsHelp ? "sos" : "lifepreserver").font(.caption.bold()).foregroundStyle(Style.danger)
                    }
                    Text(age(at: context.date)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let from { Text("\(units.distanceText(from.distance(to: rider.coordinate))) \(Angle.compassPoint(from.bearing(to: rider.coordinate)))") }
                    if rider.needsHelp {
                        Link("Show in Maps", destination: rider.coordinate.mapsURL)
                    } else if rider.freshness(at: context.date) == .live { Text(units.speedText(rider.speed)).foregroundStyle(Style.accent) }
                }
                .font(.subheadline.monospacedDigit())
            }
            .opacity(rider.freshness(at: context.date) == .live || rider.isOverboard ? 1 : 0.55)
        }
    }

    private func age(at now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(rider.updated))
        return seconds < 90 ? "Now" : "\(seconds / 60) min ago"
    }
}

/// Keeps riders up to date while a view is showing.
struct GroupPolling: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.task(id: model.settings.groupID) {
            while !Task.isCancelled {
                await model.group.refreshRiders(in: model.settings.groupID)
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }
}

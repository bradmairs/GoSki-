import GoSkiKit
import SwiftUI

extension Spot.Kind {
    var color: Color {
        switch self {
        case .ramp: .blue
        case .fuel: .green
        case .sandbar: .yellow
        case .hazard: Style.danger
        case .other: Style.accent
        }
    }
}

struct SpotIcon: View {
    let kind: Spot.Kind
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.48, weight: .bold)).foregroundStyle(kind == .sandbar ? .black : .white)
            .frame(width: size, height: size)
            .background(kind.color, in: Circle())
            .accessibilityHidden(true)
    }
}

struct SpotForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID

    var body: some View {
        @Bindable var model = model
        Form {
            Group {
                Picker("Type", selection: $model.settings[spot: id].kind) {
                    ForEach(Spot.Kind.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                TextField("Name (optional)", text: $model.settings[spot: id].name)
                Link("Show in Maps", destination: model.settings[spot: id].place.mapsURL)
                Button("Delete spot", systemImage: "trash", role: .destructive) {
                    dismiss()
                    model.settings.spots.removeAll { $0.id == id }
                }
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle(model.settings[spot: id].title)
    }
}

/// Rows for the spot list, used under the phone's map and on its own on the watch.
struct SpotRows: View {
    @Environment(AppModel.self) private var model
    @State private var isLocating = false
    var here: Coordinate?

    var body: some View {
        let spots = model.settings.spots(from: here)
        ForEach(spots) { spot in
            NavigationLink { SpotForm(id: spot.id) } label: {
                HStack {
                    SpotIcon(kind: spot.kind)
                    VStack(alignment: .leading) {
                        Text(spot.title)
                        if let here { Text(model.settings.units.distanceText(here.distance(to: spot.place))).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .onDelete { offsets in
            let gone = offsets.map { spots[$0].id }
            model.settings.spots.removeAll { gone.contains($0.id) }
        }
        ProButton(.spots) {
            isLocating = true
            model.recorder.requestLocationPermission()
            Task {
                do {
                    model.addSpot(at: try await CurrentPlace.find())
                } catch {
                    model.errorMessage = error.localizedDescription
                }
                isLocating = false
            }
        } label: {
            Label(isLocating ? "Finding you…" : "Add one where I am", systemImage: "location.fill")
        }
        .disabled(isLocating)
    }
}

/// The nearest spots during a ride, each with an arrow to it.
struct SpotArrows: View {
    @Environment(AppModel.self) private var model
    let live: LiveSnapshot
    let facing: Double?
    var limit = 20

    var body: some View {
        ForEach(model.settings.spots(from: live.position).prefix(limit)) { spot in
            HStack(spacing: 10) {
                DirectionArrow(bearing: live.bearing(to: spot.place), facing: facing, color: spot.kind.color).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(spot.title).font(.headline).lineLimit(2)
                    if let distance = live.distance(to: spot.place), let bearing = live.bearing(to: spot.place) {
                        Text("\(model.settings.units.distanceText(distance)) \(Angle.compassPoint(bearing))").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: spot.kind.symbol).font(.footnote).foregroundStyle(spot.kind.color)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

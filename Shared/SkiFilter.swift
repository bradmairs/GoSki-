import GoSkiKit
import SwiftUI

/// Narrows a list of rides to one jet ski. Nothing to choose until rides are on more than one.
struct SkiFilterPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var ski: UUID?

    var body: some View {
        let skis = model.settings.skis(riddenIn: model.rides)
        if skis.count > 1 {
            Picker(selection: $ski) {
                Text("All jet skis").tag(UUID?.none)
                ForEach(skis) { Text($0.name).tag(Optional($0.id)) }
            } label: {
                Label("Jet ski", systemImage: "water.waves")
            }
        }
    }
}

extension AppModel {
    /// Rides on one ski, or all of them. Also all once the chosen ski has none left, as there's then no picker to undo it with.
    func rides(on ski: UUID?) -> [RideSummary] {
        let skis = settings.skis(riddenIn: rides)
        return settings.rides(rides, on: skis.count > 1 && skis.contains { $0.id == ski } ? ski : nil)
    }
}

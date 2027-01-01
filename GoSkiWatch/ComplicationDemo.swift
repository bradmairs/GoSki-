import GoSkiKit
import SwiftUI
import WidgetKit

/// The complications side by side, for screenshots: a simulator can't be told to put them on a watch face.
struct ComplicationDemo: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        var live = LiveSnapshot()
        live.elapsed = 1512
        live.topSpeed = 24.6
        let riding = RideGlance(live: live, rides: model.rides, units: model.settings.units, at: .now)
        let idle = RideGlance(live: nil, rides: model.rides, units: model.settings.units, at: .now)
        return ScrollView {
            VStack(spacing: 10) {
                HStack {
                    StartComplication(family: .accessoryCircular).frame(width: 50, height: 50)
                    RideComplication(glance: riding, family: .accessoryCircular).frame(width: 50, height: 50)
                    RideComplication(glance: idle, family: .accessoryCircular).frame(width: 50, height: 50)
                }
                RideComplication(glance: riding, family: .accessoryRectangular)
                RideComplication(glance: idle, family: .accessoryRectangular)
            }
            .padding(.horizontal)
        }
    }
}

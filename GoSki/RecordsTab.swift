import GoSkiKit
import SwiftUI

struct RecordsTab: View {
    @Environment(AppModel.self) private var model
    @State private var ski: UUID?

    var body: some View {
        let units = model.settings.units
        let bests = PersonalBests(model.rides(on: ski), units: units)
        NavigationStack {
            List {
                Group {
                    SkiFilterPicker(ski: $ski)
                    if bests.rideCount > 0 {
                        NavigationLink { SeasonView(ski: ski) } label: { Label("Season totals", systemImage: "calendar") }
                        Section("All time") {
                            LabeledContent("Rides", value: "\(bests.rideCount)")
                            LabeledContent("Distance", value: units.distanceText(bests.totalDistance))
                            LabeledContent("Time on the water", value: Format.duration(bests.totalDuration))
                            LabeledContent("Jumps", value: "\(bests.totalJumps)")
                        }
                        Section("Personal bests") {
                            record("Top speed", "gauge.with.needle", bests.topSpeed) { units.speedText($0.topSpeed) }
                            record("Fastest 10 seconds", "stopwatch", bests.bestTenSeconds) { units.speedText($0.bestTenSeconds) }
                            ForEach(bests.bestLaunches, id: \.target) { best in
                                record("0–\(Int(units.speed(best.target).rounded())) \(units.speedLabel)", "bolt.fill", best.ride) { _ in
                                    String(format: "%.1f s", best.launch.duration)
                                }
                            }
                            record("Longest ride", "point.topleft.down.to.point.bottomright.curvepath", bests.longestRide) { units.distanceText($0.distance) }
                            record("Biggest air", "arrow.up", bests.longestJump) { String(format: "%.1f s", $0.longestJump?.airtime ?? 0) }
                            record("Hardest turn", "arrow.triangle.turn.up.right.diamond", bests.hardestTurn) { String(format: "%.1f g", $0.hardestTurn?.peakLateralG ?? 0) }
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .overlay {
                if bests.rideCount == 0 { ContentUnavailableView("No records yet", systemImage: "trophy", description: Text("Go set some.")) }
            }
            .scrollContentBackground(.hidden)
            .background(OceanBackground())
            .navigationTitle("Records")
            .navigationDestination(for: UUID.self) { RideDetailView(id: $0) }
        }
    }

    @ViewBuilder
    private func record(_ title: String, _ icon: String, _ ride: RideSummary?, value: (RideSummary) -> String) -> some View {
        if let ride {
            NavigationLink(value: ride.id) {
                LabeledContent {
                    VStack(alignment: .trailing) {
                        Text(value(ride)).bold().foregroundStyle(Style.accent)
                        Text(ride.start, format: .dateTime.day().month().year()).font(.caption)
                    }
                } label: {
                    Label(title, systemImage: icon)
                }
            }
        }
    }
}

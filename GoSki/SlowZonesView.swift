import GoSkiKit
import MapKit
import SwiftUI

struct SlowZonesView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.automatic
    /// Waiting to see whether a touch stays put.
    @State private var hold: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    ForEach(model.settings.slowZones) { zone in
                        MapCircle(center: zone.center.location, radius: zone.radius)
                            .foregroundStyle(Style.danger.opacity(0.25))
                            .stroke(Style.danger, lineWidth: 2)
                        Annotation(zone.name, coordinate: zone.center.location) {
                            Text("\(Int(model.settings.units.speed(zone.limit).rounded()))")
                                .font(.headline.bold()).foregroundStyle(.black).fixedSize().padding(8)
                                .background(.white, in: Circle()).overlay(Circle().stroke(Style.danger, lineWidth: 3))
                        }
                    }
                }
                .mapControls { MapUserLocationButton() }
                // A tap is too easy to make by accident while moving the map.
                .simultaneousGesture(
                    // A long press on a map never says where it was, so time the touch here.
                    DragGesture(minimumDistance: 0)
                        .onChanged { touch in
                            if hypot(touch.translation.width, touch.translation.height) > 10 {
                                hold?.cancel()
                            } else if hold == nil {
                                hold = Task {
                                    try? await Task.sleep(for: .seconds(0.5))
                                    if !Task.isCancelled { add(at: touch.startLocation, using: proxy) }
                                }
                            }
                        }
                        .onEnded { _ in
                            hold?.cancel()
                            hold = nil
                        }
                )
                .sensoryFeedback(.success, trigger: model.settings.slowZones.count) { $1 > $0 }
            }
            .frame(maxHeight: .infinity)
            List {
                Section {
                    SlowZoneRows()
                } footer: {
                    Text("Hold on the map to add a zone. These are your own reminders, not official limits. Check local rules and signs.")
                }
                .themedRow()
            }
            .themedList()
            .frame(maxHeight: 320)
        }
        .navigationTitle("Slow zones")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add(at point: CGPoint, using proxy: MapProxy) {
        guard let place = proxy.convert(point, from: .local) else { return }
        model.addSlowZone(at: Coordinate(latitude: place.latitude, longitude: place.longitude))
    }
}

import GoSkiKit
import MapKit
import SwiftUI

struct SlowZonesView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.automatic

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
                                .font(.headline.bold()).foregroundStyle(.black).padding(8)
                                .background(.white, in: Circle()).overlay(Circle().stroke(Style.danger, lineWidth: 3))
                        }
                    }
                }
                .mapControls { MapUserLocationButton() }
                .onTapGesture { point in
                    guard let place = proxy.convert(point, from: .local) else { return }
                    model.addSlowZone(at: Coordinate(latitude: place.latitude, longitude: place.longitude))
                }
            }
            .frame(maxHeight: .infinity)
            List {
                Section {
                    SlowZoneRows()
                } footer: {
                    Text("Tap the map to add a zone. These are your own reminders, not official limits. Check local rules and signs.")
                }
                .themedRow()
            }
            .themedList()
            .frame(maxHeight: 320)
        }
        .navigationTitle("Slow zones")
        .navigationBarTitleDisplayMode(.inline)
    }
}

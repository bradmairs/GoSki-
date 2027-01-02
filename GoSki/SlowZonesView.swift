import GoSkiKit
import MapKit
import SwiftUI

struct SlowZonesView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.automatic
    @State private var showsPro = false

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
                .onMapHold(proxy) { if model.pro.isPro { model.addSlowZone(at: $0) } else { showsPro = true } }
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
        .proSheet(.slowZones, isPresented: $showsPro)
        .navigationTitle("Slow zones")
        .navigationBarTitleDisplayMode(.inline)
    }
}

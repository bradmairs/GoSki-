import GoSkiKit
import MapKit
import SwiftUI

extension View {
    /// Says where on a map a finger was held. A tap is too easy to make by accident while moving the map.
    func onMapHold(_ proxy: MapProxy, perform action: @escaping (Coordinate) -> Void) -> some View {
        modifier(MapHold(proxy: proxy, action: action))
    }
}

private struct MapHold: ViewModifier {
    let proxy: MapProxy
    let action: (Coordinate) -> Void
    /// Waiting to see whether a touch stays put.
    @State private var hold: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            // A long press on a map never says where it was, so time the touch here.
            DragGesture(minimumDistance: 0)
                .onChanged { touch in
                    if hypot(touch.translation.width, touch.translation.height) > 10 {
                        hold?.cancel()
                    } else if hold == nil {
                        hold = Task {
                            try? await Task.sleep(for: .seconds(0.5))
                            guard !Task.isCancelled, let place = proxy.convert(touch.startLocation, from: .local) else { return }
                            action(Coordinate(latitude: place.latitude, longitude: place.longitude))
                        }
                    }
                }
                .onEnded { _ in
                    hold?.cancel()
                    hold = nil
                }
        )
    }
}

/// Ramps, fuel, sandbars and hazards on a map.
struct SpotsView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.automatic
    /// Just added, to say what it is.
    @State private var new: Spot?
    @State private var showsPro = false

    var body: some View {
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    SpotPins(spots: model.settings.spots)
                }
                .mapControls { MapUserLocationButton() }
                .onMapHold(proxy) { if model.pro.isPro { new = model.addSpot(at: $0) } else { showsPro = true } }
                .sensoryFeedback(.success, trigger: model.settings.spots.count) { $1 > $0 }
            }
            .frame(maxHeight: .infinity)
            List {
                Section {
                    SpotRows()
                } footer: {
                    Text("Hold on the map to add a spot. While you ride, your Apple Watch and iPhone show an arrow to each. They're your own notes, not a chart: always look for yourself.")
                }
                .themedRow()
            }
            .themedList()
            .frame(maxHeight: 320)
            .proSheet(.spots, isPresented: $showsPro)
        }
        .navigationTitle("Spots")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $new) { spot in
            NavigationStack {
                SpotForm(id: spot.id)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { new = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

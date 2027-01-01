import GoSkiKit
import SwiftUI

/// Sends where the rider is right now as an Apple Maps link. This is a snapshot: following a rider live needs a server.
struct PositionShareLink: View {
    let position: Coordinate

    var body: some View {
        let time = Date.now.formatted(date: .omitted, time: .shortened)
        ShareLink(item: "I'm out on the jet ski. My position at \(time): \(position.mapsURL.absoluteString)") {
            Label("Send my position", systemImage: "location.circle.fill")
        }
    }
}

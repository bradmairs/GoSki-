import GoSkiKit
import SwiftUI

/// The ride group, on its own or as a page during a ride.
struct GroupList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            // Mates first while riding, settings first otherwise.
            if model.recorder.isActive { riders }
            ShareControls()
            if let problem = model.group.problem { Text(problem).font(.caption).foregroundStyle(.yellow) }
            if model.settings.groupID == nil, model.group.groups.isEmpty {
                Text("Create a group or accept an invitation on an iPhone with your Apple Account. It then shows up here, and works without the phone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.recorder.isActive { riders }
        }
        .task { await model.group.loadGroups() }
        .modifier(GroupPolling())
    }

    @ViewBuilder
    private var riders: some View {
        ForEach(model.group.riders) { RiderRow(rider: $0, from: model.recorder.isActive ? model.recorder.snapshot.position : nil) }
        if model.settings.groupID != nil, model.group.riders.isEmpty {
            Text("Nobody else is sharing right now.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

import CloudKit
import GoSkiKit
import MapKit
import SwiftUI
import UIKit

struct GroupView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.automatic
    @State private var isNaming = false
    @State private var newName = "My ride group"
    @State private var invitation: Invitation?
    @State private var removing: GroupService.Group?
    @State private var isWorking = false

    private struct Invitation: Identifiable {
        let id = UUID()
        let share: CKShare
    }

    private var current: GroupService.Group? { model.group.groups.first { $0.id == model.settings.groupID } }

    var body: some View {
        let riders = model.shownRiders
        VStack(spacing: 0) {
            Map(position: $camera) {
                UserAnnotation()
                ForEach(riders) { rider in
                    Annotation(rider.name, coordinate: rider.coordinate.location) {
                        Image(systemName: rider.needsHelp ? "sos" : rider.isOverboard ? "lifepreserver" : "figure.surfing")
                            .font(.headline).foregroundStyle(.white).padding(8)
                            .background(rider.isOverboard ? Style.danger : Style.violet, in: Circle())
                            .opacity(rider.freshness(at: .now) == .live || rider.isOverboard ? 1 : 0.5)
                    }
                }
            }
            .mapControls { MapUserLocationButton() }
            List {
                SwiftUI.Group {
                    if let problem = model.group.problem {
                        Label(problem, systemImage: "exclamationmark.icloud").foregroundStyle(.yellow)
                    }
                    Section {
                        ShareControls()
                        if let current, current.isOwned {
                            Button(model.pro.isPro ? "Invite or manage people" : "Manage people", systemImage: "person.badge.plus") { invite(current) }.disabled(isWorking)
                        }
                        if model.group.groups.isEmpty, model.pro.isPro {
                            Button("Create a ride group", systemImage: "person.3.fill") { isNaming = true }.disabled(isWorking)
                        }
                    } footer: {
                        Text("Only people you invite can see you, only while sharing is on. It needs a signal. In an emergency, call for help: don't rely on your group seeing an alert.")
                    }
                    if current != nil {
                        Section { AlertSubscriptionToggle() }
                        Section("Out now") {
                            if riders.isEmpty { Text(model.pro.isPro ? "Nobody is sharing right now." : "Nobody needs help right now.").foregroundStyle(.secondary) }
                            ForEach(riders) { RiderRow(rider: $0, from: model.recorder.isActive ? model.recorder.snapshot.position : nil) }
                        }
                    }
                }
                .themedRow()
            }
            .themedList()
            .frame(maxHeight: 400)
        }
        .navigationTitle(current?.name ?? "Ride group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("More", systemImage: "ellipsis.circle") {
                if model.pro.isPro { Button("New group", systemImage: "plus") { isNaming = true } }
                if let current {
                    Button(current.isOwned ? "Delete group" : "Leave group", systemImage: "trash", role: .destructive) { removing = current }
                }
            }
        }
        .alert("Name your group", isPresented: $isNaming) {
            TextField("Group name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { create() }
        }
        .confirmationDialog("Are you sure?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { group in
            Button(group.isOwned ? "Delete for everyone" : "Leave", role: .destructive) { Task { await model.removeGroup(group) } }
        }
        .sheet(item: $invitation) { InvitationSheet(share: $0.share, container: model.group.sharingContainer()).ignoresSafeArea() }
        .task { await model.group.loadGroups() }
        .modifier(GroupPolling())
    }

    private func create() {
        isWorking = true
        Task {
            if let group = await model.group.create(named: newName) {
                model.settings.groupID = group.id
                invite(group)
            }
            isWorking = false
        }
    }

    private func invite(_ group: GroupService.Group) {
        isWorking = true
        Task {
            do {
                invitation = Invitation(share: try await model.group.share(in: group.zone))
            } catch {
                model.errorMessage = "Couldn't open the invitation: \(error.localizedDescription)"
            }
            isWorking = false
        }
    }
}

/// Apple's own sheet for inviting and removing people.
private struct InvitationSheet: UIViewControllerRepresentable {
    let share: CKShare
    let container: CKContainer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: container)
        // Members need to write to share their own position. There is deliberately no "anyone with the link".
        controller.availablePermissions = [.allowPrivate, .allowReadWrite]
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UICloudSharingController, context: Context) {}

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        func itemTitle(for controller: UICloudSharingController) -> String? { controller.share?[CKShare.SystemFieldKey.title] as? String }

        func cloudSharingController(_ controller: UICloudSharingController, failedToSaveShareWithError error: Error) {
            Task { @MainActor in AppModel.shared.errorMessage = "The invitation wasn't saved: \(error.localizedDescription)" }
        }
    }
}

// MARK: - Opening an invitation

final class PhoneDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = PhoneSceneDelegate.self
        return configuration
    }
}

final class PhoneSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let invitation = options.cloudKitShareMetadata { join(invitation) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith invitation: CKShare.Metadata) { join(invitation) }

    private func join(_ invitation: CKShare.Metadata) {
        Task { @MainActor in await AppModel.shared.joinGroup(invitation) }
    }
}

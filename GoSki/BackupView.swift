import GoSkiKit
import SwiftUI

struct BackupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var backup = model.backup
        Form {
            SwiftUI.Group {
                Section {
                    Toggle("Back up to iCloud", isOn: $backup.isOn)
                    if backup.isOn {
                        status
                        Button("Back up now", systemImage: "icloud.and.arrow.up") { backup.backUpNow() }.disabled(backup.work != nil)
                    }
                } footer: {
                    Text("Keeps a copy of your rides, jet skis, slow zones, courses and settings, after each change. Your emergency contact is in it too. It goes to your own iCloud, where only you can see it. A ride you delete leaves the backup as well.")
                }
                Section {
                    ImportButton()
                } footer: {
                    Text("For a new iPhone, or after reinstalling. Adds what's missing here. Rides already on this iPhone stay as they are.")
                }
            }
            .listRowBackground(Color.white.opacity(0.06))
        }
        .scrollContentBackground(.hidden)
        .background(OceanBackground())
        .task {
            // Sending goes on after a backup, so keep what's shown true while it's being looked at.
            while !Task.isCancelled {
                if backup.isOn, backup.work == nil { await backup.checkUploads() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .navigationTitle("iCloud backup")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var status: some View {
        let backup = model.backup
        if let problem = backup.problem {
            Label(problem, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
        } else if backup.uploads.isFull {
            Label("Your iCloud storage is full, so the newest changes haven't been sent.", systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
        } else if backup.work == .backingUp {
            Label("Backing up…", systemImage: "arrow.triangle.2.circlepath.icloud").foregroundStyle(.secondary)
        } else if let time = backup.lastBackup {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backed up \(time, format: .dateTime.day().month().hour().minute())")
                    if backup.uploads.waiting > 0 { Text("Still sending to iCloud").font(.caption).foregroundStyle(.secondary) }
                }
            } icon: { Image(systemName: backup.uploads.waiting > 0 ? "icloud.and.arrow.up" : "checkmark.icloud") }
        }
    }
}

/// Also in an empty logbook, where someone with a new iPhone will look first.
struct ImportButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.backup.work {
        case .looking:
            progress("Looking in iCloud…")
        case .importing(let done, let count):
            progress("Importing ride \(done + 1) of \(count)")
        default:
            Button("Import from iCloud", systemImage: "icloud.and.arrow.down") { model.backup.importNow() }.disabled(model.backup.work != nil)
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shown wherever the rider is when an import finishes.
struct BackupReport: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert("iCloud backup", isPresented: Binding { model.backup.report != nil } set: { if !$0 { model.backup.report = nil } }) {
            Button("OK") {}
        } message: {
            Text(model.backup.report ?? "")
        }
    }
}

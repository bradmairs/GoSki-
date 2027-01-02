import Foundation
import GoSkiKit
import Observation
import UIKit

/// Keeps a copy of rides, jet skis and settings in the rider's iCloud, and brings them back. When they ask, or by itself if they turn that on.
@MainActor
@Observable
final class BackupService {
    enum Work: Equatable { case backingUp, looking, importing(done: Int, of: Int) }

    private(set) var work: Work?
    private(set) var lastBackup = UserDefaults.standard.object(forKey: "lastBackup") as? Date
    private(set) var uploads = CloudFolder.Uploads()
    /// Why the last backup didn't work. It's tried again after the next change.
    private(set) var problem: String?
    /// How an import went, for the rider to read.
    var report: String?

    /// Whether it backs up by itself.
    var isOn = UserDefaults.standard.bool(forKey: "backsUp") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "backsUp")
            problem = nil
            if isOn { backUpNow() } else { waiting?.cancel() }
        }
    }

    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var hasChanged = false

    init(model: AppModel) { self.model = model }

    /// Something worth keeping changed. Several changes together make one backup.
    func changed() {
        guard isOn, !AppModel.isDemo else { return }
        hasChanged = true
        waiting?.cancel()
        waiting = Task {
            // Long enough for a slider to settle, short enough to finish when the watch delivers a ride in the background.
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            backUpNow()
        }
    }

    /// Also catches up on anything missed, such as a ride saved just before the app was closed.
    func opened() {
        guard isOn else { return }
        if lastBackup.map({ Date.now.timeIntervalSince($0) > 3600 }) ?? true { hasChanged = true }
        if hasChanged { changed() } else { Task { await checkUploads() } }
    }

    func backUpNow() {
        // The ride comes first. Saving it asks again.
        guard work == nil, !model.recorder.isActive, !AppModel.isDemo else { return }
        work = .backingUp
        hasChanged = false
        problem = nil
        let info = model.backupInfo, store = model.store, install = Self.install
        let time = UIApplication.shared.beginBackgroundTask(withName: "Backup")
        Task {
            do {
                let folder = try await Self.folder()
                try await Self.save(info, from: store, install: install, to: folder)
                lastBackup = .now
                UserDefaults.standard.set(lastBackup, forKey: "lastBackup")
            } catch {
                hasChanged = true
                problem = Self.words(for: error)
            }
            await checkUploads()
            work = nil
            UIApplication.shared.endBackgroundTask(time)
            // Something changed meanwhile.
            if hasChanged, problem == nil { changed() }
        }
    }

    func importNow() {
        guard work == nil, !AppModel.isDemo else { return }
        guard !model.isBusy else {
            report = "Finish your ride first."
            return
        }
        work = .looking
        let store = model.store, rides = Set(model.rides.map(\.id)), deleted = Set(model.deletedRides)
        Task {
            do {
                let folder = try await Self.folder()
                if let folder = folder as? CloudFolder { _ = try await folder.names(waitingFor: 20) }
                let found = try await Backup.load(from: folder, into: store, having: rides, deleted: deleted) { done, count in
                    await MainActor.run { self.work = .importing(done: done, of: count) }
                }
                model.take(found)
                report = Self.words(for: found)
            } catch {
                // Rides brought back before it stopped are in the store already.
                model.take(Backup.Found())
                report = Self.words(for: error)
            }
            work = nil
            changed()
        }
    }

    func checkUploads() async {
        guard let folder = try? await Self.folder() as? CloudFolder else { return }
        uploads = await folder.uploads()
    }

    private static func words(for error: Error) -> String {
        if let problem = error as? Backup.Problem { return problem.localizedDescription }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return "This iPhone is out of space. Free some up, then try again." }
        return "That didn't work: \(error.localizedDescription)"
    }

    private static func words(for found: Backup.Found) -> String {
        func rides(_ count: Int) -> String { count == 1 ? "1 ride" : "\(count) rides" }
        var parts = [found.added == 0 ? (found.missing + found.unreadable == 0 ? "All the rides in your backup are already here." : "No rides were added.")
                        : "\(rides(found.added)) added to your logbook."]
        if found.info != nil { parts.append("Your jet skis, slow zones, courses and settings are up to date.") }
        if found.missing > 0 { parts.append("\(rides(found.missing)) couldn't be fetched from iCloud. Import again with a better connection.") }
        if found.unreadable > 0 { parts.append("\(rides(found.unreadable)) couldn't be read.") }
        return parts.joined(separator: " ")
    }

    // MARK: Files

    private static func folder() async throws -> BackupFolder {
        #if targetEnvironment(simulator)
        // For testing without an iCloud account.
        if let path = UserDefaults.standard.string(forKey: "backupFolder") { return PlainFolder(URL(filePath: path)) }
        #endif
        return try await CloudFolder.find()
    }

    private nonisolated static func save(_ info: BackupInfo, from store: RideStore, install: String, to folder: BackupFolder) async throws {
        let file = URL.applicationSupportDirectory.appending(path: "backup-ledger.json")
        var ledger = (try? JSONDecoder().decode(Backup.Ledger.self, from: Data(contentsOf: file))) ?? [:]
        // Kept even if it stops part-way, so the next one carries on from there.
        defer {
            try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(ledger).write(to: file, options: .atomic)
        }
        try await Backup.save(info, from: store, install: install, to: folder, ledger: &ledger)
    }

    /// New after a reinstall, and on another iPhone set up from this one. Either must not replace what this one wrote.
    private static var install: String {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: "backupInstall") ?? UUID().uuidString
        defaults.set(id, forKey: "backupInstall")
        return "\(id)-\(UIDevice.current.identifierForVendor?.uuidString ?? "")"
    }
}

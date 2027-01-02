import Foundation
import GoSkiKit

/// The backup in the rider's own iCloud Drive space for this app. It doesn't show in Files, so it can't be half deleted by accident.
/// Files are written here at once; iOS sends them when it can, also after the app has closed.
struct CloudFolder: BackupFolder {
    struct Uploads: Equatable {
        var waiting = 0
        var isFull = false
    }

    private static let container = "iCloud.com.bradmairs.pwctracker"
    let url: URL

    /// Takes a moment the first time, so not on the main thread.
    static func find() async throws -> CloudFolder {
        let found = await Task.detached { () -> URL? in
            guard let root = FileManager.default.url(forUbiquityContainerIdentifier: container) else { return nil }
            let url = root.appending(path: "Backup")
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }.value
        guard let found else { throw Backup.Problem.noICloud }
        return CloudFolder(url: found)
    }

    func names() async throws -> Set<String> { try await names(waitingFor: 0) }

    /// On a new iPhone iCloud needs a while to hear what there is, so an import looks for longer before saying there's nothing.
    func names(waitingFor seconds: Double) async throws -> Set<String> {
        let listed = try await CloudQuery.items(in: url, waitingFor: seconds).map(\.name)
        // What was written a moment ago isn't in the query yet.
        let here = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return Set(listed + here.filter { !$0.hasPrefix(".") })
    }

    func uploads() async -> Uploads {
        let items = (try? await CloudQuery.items(in: url, waitingFor: 0)) ?? []
        // Written so recently that iCloud hasn't noticed: on its way, not there.
        let here = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let unnoticed = Set(here.filter { !$0.hasPrefix(".") }).subtracting(items.map(\.name))
        return Uploads(waiting: items.count { !$0.isUploaded } + unnoticed.count, isFull: items.contains(where: \.isFull))
    }

    func prepare(_ names: [String]) async {
        let url = url
        await Task.detached {
            for name in names { try? FileManager.default.startDownloadingUbiquitousItem(at: url.appending(path: name)) }
        }.value
    }

    func read(_ name: String) async throws -> Data {
        let file = url.appending(path: name)
        try await waitForDownload(of: file)
        return try await Task.detached {
            var problem: NSError?
            var result: Result<Data, Error> = .failure(Backup.Problem.unreachable)
            NSFileCoordinator().coordinate(readingItemAt: file, error: &problem) { url in result = Result { try Data(contentsOf: url) } }
            if let problem { throw problem }
            return try (result.get() as NSData).decompressed(using: .lzfse) as Data
        }.value
    }

    /// Reading a file that isn't here yet would wait for the network for as long as it takes.
    private func waitForDownload(of file: URL) async throws {
        try? FileManager.default.startDownloadingUbiquitousItem(at: file)
        let end = Date.now.addingTimeInterval(45)
        while true {
            // A fresh one each time: the values are kept.
            let values = try? URL(filePath: file.path).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            if let status = values?.ubiquitousItemDownloadingStatus, status != .notDownloaded { return }
            guard Date.now < end else { throw Backup.Problem.unreachable }
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    func write(_ data: Data, to name: String) async throws {
        let file = url.appending(path: name)
        try await Task.detached {
            let small = try (data as NSData).compressed(using: .lzfse) as Data
            var problem: NSError?
            var result: Result<Void, Error> = .success(())
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &problem) { url in
                result = Result { try small.write(to: url, options: .atomic) }
            }
            if let problem { throw problem }
            try result.get()
        }.value
    }

    func remove(_ name: String) async throws {
        let file = url.appending(path: name)
        try await Task.detached {
            var problem: NSError?
            var result: Result<Void, Error> = .success(())
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forDeleting, error: &problem) { url in
                result = Result { try FileManager.default.removeItem(at: url) }
            }
            if let problem { throw problem }
            do { try result.get() } catch CocoaError.fileNoSuchFile {}
        }.value
    }
}

/// Asks iCloud what's in the folder, including files that aren't on this iPhone yet.
@MainActor
private enum CloudQuery {
    struct Item: Sendable {
        let name: String
        let isUploaded: Bool
        let isFull: Bool
    }

    static func items(in folder: URL, waitingFor seconds: Double) async throws -> [Item] {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        guard query.start() else { throw Backup.Problem.unreachable }
        defer { query.stop() }
        let started = Date.now
        while true {
            try await Task.sleep(for: .milliseconds(200))
            let waited = Date.now.timeIntervalSince(started)
            if query.isGathering {
                // Guessing here would mean copying everything again, or telling someone they have no backup.
                guard waited < 30 else { throw Backup.Problem.unreachable }
                continue
            }
            query.disableUpdates()
            let items = query.results.compactMap { ($0 as? NSMetadataItem).flatMap { item(from: $0, in: folder) } }
            query.enableUpdates()
            if !items.isEmpty || waited >= seconds { return items }
        }
    }

    private static func item(from item: NSMetadataItem, in folder: URL) -> Item? {
        guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL,
              url.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent,
              let name = item.value(forAttribute: NSMetadataItemFSNameKey) as? String else { return nil }
        let problem = item.value(forAttribute: NSMetadataUbiquitousItemUploadingErrorKey) as? NSError
        return Item(name: name, isUploaded: item.value(forAttribute: NSMetadataUbiquitousItemIsUploadedKey) as? Bool ?? true,
                    isFull: problem?.code == NSUbiquitousFileNotUploadedDueToQuotaError)
    }
}

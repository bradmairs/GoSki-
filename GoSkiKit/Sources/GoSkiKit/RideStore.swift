import Foundation

extension JSONDecoder {
    /// `decode`, for anything from a file or another device. On its own that can crash on damaged text instead of reporting it,
    /// and a damaged ride would then stop the app from ever opening.
    public func read<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard String(data: data, encoding: .utf8) != nil else { throw CocoaError(.fileReadCorruptFile) }
        return try decode(type, from: data)
    }
}

/// Rides as JSON files: `<id>.ride` holds everything, `<id>.summary` keeps the logbook list fast to load.
public struct RideStore: Sendable {
    public let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    public func rideURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).ride") }
    private func summaryURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).summary") }
    /// The files that hold a ride.
    func files(of id: UUID) -> [URL] { [rideURL(id), summaryURL(id)] }
    private func pastURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).past") }
    private var checkpointURL: URL { directory.appendingPathComponent("unfinished") }

    public func save(_ ride: Ride) throws {
        try Self.encoder().encode(ride).write(to: rideURL(ride.id), options: .atomic)
        do {
            try save(ride.summary)
        } catch {
            // The ride is safe, which is what counts. Better no summary, which gets rebuilt, than an old one.
            try? FileManager.default.removeItem(at: summaryURL(ride.id))
        }
    }

    /// Updates a ride's entry in the logbook list only. Its name, place and outline count from there when the ride is opened,
    /// so they can change without writing the whole ride again.
    public func save(_ summary: RideSummary) throws {
        try Self.encoder().encode(summary).write(to: summaryURL(summary.id), options: .atomic)
    }

    public func load(_ id: UUID) throws -> Ride {
        var ride = try Self.decoder().read(Ride.self, from: Data(contentsOf: rideURL(id)))
        if let data = try? Data(contentsOf: summaryURL(id)), let listed = try? Self.decoder().read(RideSummary.self, from: data) {
            ride.summary.takeListing(from: listed)
        }
        ride.complete()
        return ride
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: rideURL(id))
        try? FileManager.default.removeItem(at: summaryURL(id))
    }

    /// Newest first. Rebuilds any summary that is missing or unreadable from its ride file.
    public func summaries() -> [RideSummary] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "ride" }.compactMap { file in
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { return nil }
            if let data = try? Data(contentsOf: summaryURL(id)),
               let summary = try? Self.decoder().read(RideSummary.self, from: data) { return summary }
            guard let ride = try? load(id) else { return nil }
            try? Self.encoder().encode(ride.summary).write(to: summaryURL(id), options: .atomic)
            return ride.summary
        }.sorted { $0.start > $1.start }
    }

    // MARK: Making room

    /// Rides to clear from a watch: all but the newest, and only those the phone says it has.
    public static func clearable(_ rides: [RideSummary], keeping count: Int, saved: Set<UUID>) -> [UUID] {
        rides.sorted { $0.start > $1.start }.dropFirst(count).map(\.id).filter(saved.contains)
    }

    /// Removes a ride's route but keeps its figures, so records and season totals stay true.
    public func clear(_ summary: RideSummary) throws {
        try Self.encoder().encode(summary).write(to: pastURL(summary.id), options: .atomic)
        try delete(summary.id)
    }

    /// Figures of rides that were cleared. One that's back in full isn't among them.
    public func past() -> [RideSummary] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "past" }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let summary = try? Self.decoder().read(RideSummary.self, from: data),
                  !FileManager.default.fileExists(atPath: rideURL(summary.id).path) else { return nil }
            return summary
        }.sorted { $0.start > $1.start }
    }

    // MARK: Crash recovery

    public func saveCheckpoint(_ checkpoint: Checkpoint) throws {
        try Self.encoder().encode(checkpoint).write(to: checkpointURL, options: .atomic)
    }

    public func clearCheckpoint() { try? FileManager.default.removeItem(at: checkpointURL) }

    /// A ride that was cut off. Nil if there's none, or it was already filed and the app only died before tidying up:
    /// counting it again would double its engine hours.
    public func checkpoint() -> Checkpoint? {
        guard let data = try? Data(contentsOf: checkpointURL) else { return nil }
        // Versions before 6 wrote the ride alone.
        guard let found = (try? Self.decoder().read(Checkpoint.self, from: data))
            ?? (try? Self.decoder().read(Ride.self, from: data)).map(Checkpoint.init(finished:)) else { return nil }
        guard !FileManager.default.fileExists(atPath: rideURL(found.ride.id).path) else {
            clearCheckpoint()
            return nil
        }
        return found
    }

    /// Files an interrupted ride into the logbook and returns it.
    @discardableResult
    public func recoverCheckpoint() -> Ride? {
        guard var ride = checkpoint()?.ride else { return nil }
        ride.complete()
        guard (try? save(ride)) != nil else { return nil }
        clearCheckpoint()
        return ride
    }
}

extension RideSummary {
    /// The logbook's own entry for a ride counts for these, as they can change without writing the whole ride again.
    mutating func takeListing(from listed: RideSummary) {
        title = listed.title
        place = listed.place
        outline = listed.outline
    }
}

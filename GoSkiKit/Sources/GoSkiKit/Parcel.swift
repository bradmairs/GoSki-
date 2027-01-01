import Foundation

/// Splits a ride file into pieces small enough for a watch-to-phone message, which tops out around 65 KB.
public enum Parcel {
    public static func split(_ data: Data, size: Int = 50_000) -> [Data] {
        stride(from: 0, to: data.count, by: size).map { data.subdata(in: $0..<min($0 + size, data.count)) }
    }

    /// Puts pieces back together. Repeats and any order are fine.
    public struct Assembler: Sendable {
        private var pieces: [String: [Int: Data]] = [:]

        public init() {}

        /// Returns the whole file once every piece is in.
        public mutating func add(_ piece: Data, number: Int, of count: Int, id: String) -> Data? {
            guard count > 0, (0..<count).contains(number) else { return nil }
            // A first piece means a fresh start, so nothing from a broken-off send is mixed in.
            if number == 0 { pieces[id] = [:] }
            pieces[id, default: [:]][number] = piece
            guard let all = pieces[id], all.count == count else { return nil }
            pieces[id] = nil
            return (0..<count).reduce(into: Data()) { $0.append(all[$1] ?? Data()) }
        }
    }
}

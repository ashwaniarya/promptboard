import Foundation

public struct RunRepository: Sendable {
    public let runsDirectoryURL: URL

    private var lockFileURL: URL { runsDirectoryURL.appendingPathComponent(".lock") }
    private var seatsFileURL: URL { runsDirectoryURL.appendingPathComponent("seats.json") }

    public init(directoryURL: URL) {
        runsDirectoryURL = directoryURL.appendingPathComponent("Runs", isDirectory: true)
    }

    // Lock-free: every file is written atomically, so a scan never sees a torn run.
    public func list() -> [Run] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: runsDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "seats.json" }
            .compactMap(readRun(at:))
    }

    public func run(id: UUID) throws -> Run {
        guard let run = readRun(at: fileURL(for: id)) else { throw RunError.runNotFound }
        return run
    }

    public func seats() -> SeatRegistry {
        guard let data = try? Data(contentsOf: seatsFileURL),
              let registry = try? CanonicalJSON.makeDecoder().decode(SeatRegistry.self, from: data)
        else { return SeatRegistry() }
        return registry
    }

    public func create(_ makeRun: (inout SeatRegistry, _ liveRuns: [Run]) throws -> Run) throws -> Run {
        try withExclusiveFileLock(at: lockFileURL) {
            var registry = seats()
            let run = try makeRun(&registry, list().filter(\.isLive))
            try write(registry, to: seatsFileURL)
            try write(run, to: fileURL(for: run.id))
            return run
        }
    }

    @discardableResult
    public func update(id: UUID, _ change: (inout Run) throws -> Void) throws -> Run {
        try withExclusiveFileLock(at: lockFileURL) {
            var run = try self.run(id: id)
            try change(&run)
            try write(run, to: fileURL(for: id))
            return run
        }
    }

    private func fileURL(for id: UUID) -> URL {
        runsDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func readRun(at url: URL) -> Run? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CanonicalJSON.makeDecoder().decode(Run.self, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        do {
            try CanonicalJSON.makeEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            throw LibraryRepositoryError.ioFailure(underlying: error)
        }
    }
}

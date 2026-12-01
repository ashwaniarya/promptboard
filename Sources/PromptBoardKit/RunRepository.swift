import Foundation

public struct RunRepository: Sendable {
    public struct Scan: Sendable {
        public var runs: [Run] = []
        public var corrupt: [URL] = []
    }

    public let runsDirectoryURL: URL

    private var lockFileURL: URL { runsDirectoryURL.appendingPathComponent(".lock") }
    private var seatsFileURL: URL { runsDirectoryURL.appendingPathComponent("seats.json") }

    public init(directoryURL: URL) {
        runsDirectoryURL = directoryURL.appendingPathComponent("Runs", isDirectory: true)
    }

    // Lock-free: every file is written atomically, so a scan never sees a torn run.
    public func scan() -> Scan {
        let urls = (try? FileManager.default.contentsOfDirectory(at: runsDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        var result = Scan()
        for url in urls where url.pathExtension == "json" && url.lastPathComponent != "seats.json" {
            if let run = try? readRun(at: url) { result.runs.append(run) } else { result.corrupt.append(url) }
        }
        return result
    }

    public func list() -> [Run] { scan().runs }

    public func run(id: UUID) throws -> Run {
        try readRun(at: fileURL(for: id))
    }

    public func seats() -> SeatRegistry {
        guard let data = try? Data(contentsOf: seatsFileURL),
              let registry = try? CanonicalJSON.makeDecoder().decode(SeatRegistry.self, from: data)
        else { return SeatRegistry() }
        return registry
    }

    public func create(
        _ makeRun: (inout SeatRegistry, _ liveRuns: [Run], _ seatLoad: [Run.Seat: Int]) throws -> Run
    ) throws -> Run {
        try withExclusiveFileLock(at: lockFileURL) {
            var registry = seats()
            let found = scan()
            let liveRuns = found.runs.filter(\.isLive)
            var seatLoad: [Run.Seat: Int] = [:]
            for live in liveRuns { seatLoad[live.seat, default: 0] += 1 }
            // A corrupt run may still be live in some agent: keep its seat occupied when the seat is readable.
            for url in found.corrupt {
                guard let data = try? Data(contentsOf: url),
                      let partial = try? JSONDecoder().decode(PartialRun.self, from: data),
                      partial.status != .ended else { continue }
                seatLoad[partial.seat, default: 0] += 1
            }
            let run = try makeRun(&registry, liveRuns, seatLoad)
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

    private struct PartialRun: Decodable {
        let seat: Run.Seat
        let status: Run.Status?
    }

    private func readRun(at url: URL) throws -> Run {
        guard let data = try? Data(contentsOf: url) else { throw RunError.runNotFound }
        guard let run = try? CanonicalJSON.makeDecoder().decode(Run.self, from: data),
              run.steps.indices.contains(run.currentStep) else { throw RunError.corruptRun }
        return run
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        do {
            try CanonicalJSON.makeEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            throw LibraryRepositoryError.ioFailure(underlying: error)
        }
    }
}

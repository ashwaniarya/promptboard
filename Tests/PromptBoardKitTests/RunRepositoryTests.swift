import Foundation
import Testing
@testable import PromptBoardKit

struct RunRepositoryTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptBoardRunRepoTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeRun(id: UUID = UUID()) -> Run {
        let now = Date(timeIntervalSince1970: 1_000)
        return Run(
            id: id, chainId: UUID(), chainTitle: "ship", folder: "/tmp/p", repoRoot: "/tmp/p",
            seat: .center, seatShare: 1, register: .high, ordinal: 1,
            status: .running, startedAt: now, lastAgentCallAt: now,
            steps: [Run.Step(index: 0, text: "a", origin: .chain, now: now)]
        )
    }

    private func snapshot(of directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                result[url.path] = try Data(contentsOf: url)
            }
        }
        return result
    }

    @Test func runsDirHonoursDataDir() {
        let tmp = temporaryDirectory()
        let repository = RunRepository(directoryURL: tmp)
        let library = LibraryRepository(directoryURL: tmp, syncTargets: .temporary())
        #expect(repository.runsDirectoryURL == tmp.appendingPathComponent("Runs", isDirectory: true))
        #expect(library.runsDirectoryURL == repository.runsDirectoryURL)
        #expect(!repository.runsDirectoryURL.path.hasPrefix(library.libraryURL.path))
    }

    @Test func createWritesRunAndSeats() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        let created = try repository.create { _, _, _ in makeRun() }
        let files = FileManager.default.fileExists(atPath: repository.runsDirectoryURL.appendingPathComponent("\(created.id.uuidString).json").path)
        #expect(files)
        #expect(FileManager.default.fileExists(atPath: repository.runsDirectoryURL.appendingPathComponent("seats.json").path))
        #expect(try repository.run(id: created.id) == created)
    }

    @Test func corruptAndTempFilesAreSkipped() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        let good = try repository.create { _, _, _ in makeRun() }
        try Data("{oops".utf8).write(to: repository.runsDirectoryURL.appendingPathComponent("\(UUID().uuidString).json"))
        try Data("x".utf8).write(to: repository.runsDirectoryURL.appendingPathComponent(".dat.nosync1.tmp"))
        #expect(repository.list() == [good])
    }

    @Test func updateOnCorruptRunThrowsAndKeepsBytes() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        _ = try repository.create { _, _, _ in makeRun() }
        let corruptID = UUID()
        let corruptURL = repository.runsDirectoryURL.appendingPathComponent("\(corruptID.uuidString).json")
        try Data("{oops".utf8).write(to: corruptURL)
        #expect(throws: RunError.corruptRun) { try repository.update(id: corruptID) { _ in } }
        #expect(try Data(contentsOf: corruptURL) == Data("{oops".utf8))
    }

    @Test func outOfRangeCurrentStepIsCorrupt() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        var broken = makeRun()
        broken.currentStep = 5
        _ = try repository.create { _, _, _ in broken }
        #expect(throws: RunError.corruptRun) { try repository.run(id: broken.id) }
        #expect(repository.list().isEmpty)
        #expect(repository.scan().corrupt.map(\.lastPathComponent) == ["\(broken.id.uuidString).json"])
    }

    @Test func concurrentUpdatesNeverLoseWrites() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        let created = try repository.create { _, _, _ in makeRun() }
        DispatchQueue.concurrentPerform(iterations: 50) { _ in
            _ = try? repository.update(id: created.id) { $0.steps[0].passes += 1 }
        }
        #expect(try repository.run(id: created.id).steps[0].passes == 50)
    }

    @Test func throwingChangeWritesNothing() throws {
        let repository = RunRepository(directoryURL: temporaryDirectory())
        let created = try repository.create { _, _, _ in makeRun() }
        #expect(throws: RunError.notWaiting) {
            try repository.update(id: created.id) { run in
                run.currentStep = 5
                throw RunError.notWaiting
            }
        }
        #expect(try repository.run(id: created.id).currentStep == 0)
    }

    @Test func runWritesNeverTouchLibrary() throws {
        let tmp = temporaryDirectory()
        let library = LibraryRepository(directoryURL: tmp, syncTargets: .temporary())
        try library.addPrompt(title: "P", content: "body")
        let before = try snapshot(of: library.libraryURL)
        let repository = RunRepository(directoryURL: tmp)
        let created = try repository.create { _, _, _ in makeRun() }
        for _ in 0..<3 { try repository.update(id: created.id) { $0.steps[0].passes += 1 } }
        #expect(try snapshot(of: library.libraryURL) == before)
    }
}

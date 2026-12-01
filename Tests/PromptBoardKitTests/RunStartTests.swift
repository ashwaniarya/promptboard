import Foundation
import Testing
@testable import PromptBoardKit

struct RunStartTests {
    struct Fixture {
        let directory: URL
        let library: LibraryRepository
        let runs: RunRepository
        let service: RunService
        let prompt: Prompt
        let projectFolder: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PromptBoardRunStartTests-\(UUID().uuidString)", isDirectory: true)
            library = LibraryRepository(directoryURL: directory, syncTargets: .temporary())
            runs = RunRepository(directoryURL: directory)
            service = RunService(library: library, runs: runs)
            prompt = try library.addPrompt(title: "Spec", content: "Write the spec")
            projectFolder = directory.appendingPathComponent("project", isDirectory: true)
            try FileManager.default.createDirectory(at: projectFolder, withIntermediateDirectories: true)
        }

        func addShip(repeatMax: [Int: Int] = [:]) throws -> Chain {
            try library.addChain(
                title: "ship", steps: [.linked(promptID: prompt.id), .custom(text: "review it")], repeatMax: repeatMax
            )
        }

        func snapshotLibrary() throws -> [String: Data] {
            var result: [String: Data] = [:]
            let enumerator = FileManager.default.enumerator(at: library.libraryURL, includingPropertiesForKeys: [.isRegularFileKey])
            while let url = enumerator?.nextObject() as? URL {
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    result[url.path] = try Data(contentsOf: url)
                }
            }
            return result
        }
    }

    @Test func instructionText() {
        #expect(RunService.instruction(forChainTitle: "ship") == "Run the PromptBoard chain \"ship\" with start_run.")
    }

    @Test func nameMatchRules() throws {
        let fixture = try Fixture()
        for title in ["ship", "ship v2", "Review"] { try fixture.library.addChain(title: title, steps: [.custom(text: "x")]) }
        #expect(try fixture.library.chains(matching: "SHIP").map(\.title) == ["ship"])
        #expect(try fixture.library.chains(matching: "shi").count == 2)
        #expect(try fixture.library.chains(matching: "nope").isEmpty)
    }

    @Test func startRunSnapshotsResolvedSteps() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip(repeatMax: [1: 3])
        let started = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path)
        #expect(started.steps == ["Write the spec", "review it"])
        let run = try fixture.runs.run(id: started.runID)
        #expect(run.steps[0].promptID == fixture.prompt.id)
        #expect(run.steps[0].origin == .chain)
        #expect(run.steps[0].status == .running)
        #expect(run.steps[1].repeatMax == 3)
        #expect(run.status == .running)
        #expect(run.currentStep == 0)
    }

    @Test func missingLinkedStepKeepsLaterRepeat() throws {
        let fixture = try Fixture()
        try fixture.library.addChain(
            title: "ship",
            steps: [.linked(promptID: fixture.prompt.id), .linked(promptID: UUID()), .custom(text: "review it")],
            repeatMax: [2: 3]
        )
        let started = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path)
        #expect(started.steps == ["Write the spec", "review it"])
        let run = try fixture.runs.run(id: started.runID)
        #expect(run.steps[1].status == .skipped)
        #expect(run.steps[2].text == "review it")
        #expect(run.steps[2].repeatMax == 3)
        #expect(run.steps[0].repeatMax == nil)
    }

    @Test func saveBackKeepsMissingLinkedSteps() throws {
        let fixture = try Fixture()
        let chain = try fixture.library.addChain(
            title: "ship",
            steps: [.linked(promptID: UUID()), .linked(promptID: fixture.prompt.id), .custom(text: "review it")],
            repeatMax: [0: 4, 2: 3]
        )
        let started = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path)
        #expect(started.steps == ["Write the spec", "review it"])
        let run = try fixture.runs.run(id: started.runID)
        #expect(run.steps[run.currentStep].text == "Write the spec")
        let saved = RunSaveBack.chainSteps(from: run)
        #expect(saved.steps == chain.steps)
        #expect(saved.repeatMax == chain.repeatMax)
        #expect(!RunSaveBack.differs(run, from: chain))
    }

    @Test func corruptRunStillCountsAgainstItsSeat() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let now = Date(timeIntervalSince1970: 1_000)
        let registry = SeatRegistry(seats: Run.Seat.allCases.map { SeatRegistry.Entry(seat: $0, repoRoot: "/r/\($0.rawValue)", lastUsedAt: now) })
        try FileManager.default.createDirectory(at: fixture.runs.runsDirectoryURL, withIntermediateDirectories: true)
        try CanonicalJSON.makeEncoder().encode(registry).write(to: fixture.runs.runsDirectoryURL.appendingPathComponent("seats.json"))
        try Data(#"{"seat":"L","status":"running"}"#.utf8)
            .write(to: fixture.runs.runsDirectoryURL.appendingPathComponent("\(UUID().uuidString).json"))
        let started = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path)
        #expect(started.seat == .left)
    }

    @Test func ambiguousAndMissingNames() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        try fixture.library.addChain(title: "ship v2", steps: [.custom(text: "x")])
        try fixture.library.addChain(title: "ghost", steps: [.linked(promptID: UUID())])
        let folder = fixture.projectFolder.path
        do {
            _ = try fixture.service.startRun(chain: "shi", folder: folder)
            Issue.record("expected ambiguousChain")
        } catch let RunError.ambiguousChain(name, candidates) {
            #expect(name == "shi")
            #expect(Set(candidates.map(\.title)) == ["ship", "ship v2"])
        }
        #expect(throws: RunError.chainNotFound) { try fixture.service.startRun(chain: "nope", folder: folder) }
        #expect(throws: RunError.emptyChain) { try fixture.service.startRun(chain: "ghost", folder: folder) }
    }

    @Test func missingFolderRejected() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let missing = fixture.directory.appendingPathComponent("none").path
        #expect(throws: RunError.folderDoesNotExist) { try fixture.service.startRun(chain: "ship", folder: missing) }
    }

    @Test func relativeFolderRejected() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        #expect(throws: RunError.invalidParams("folder must be an absolute path")) {
            try fixture.service.startRun(chain: "ship", folder: "relative/dir")
        }
    }

    @Test func registerAssignedOnceAtStart() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let folder = fixture.projectFolder.path
        let ids = try (0..<3).map { _ in try fixture.service.startRun(chain: "ship", folder: folder).runID }
        let runs = try ids.map(fixture.runs.run(id:))
        #expect(runs.map(\.register) == [.high, .low, .low])
        #expect(runs[2].badge == 3)
        try fixture.service.endRun(runID: ids[0], outcome: .aborted, note: "stop")
        #expect(try fixture.runs.run(id: ids[1]).register == .low)
    }

    @Test func worktreeRunSharesRepoSeat() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let main = fixture.directory.appendingPathComponent("main")
        let worktreeMeta = main.appendingPathComponent(".git/worktrees/feat")
        try FileManager.default.createDirectory(at: worktreeMeta, withIntermediateDirectories: true)
        try "../..\n".write(to: worktreeMeta.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        let worktree = fixture.directory.appendingPathComponent("wt")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: \(worktreeMeta.path)\n".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)

        let first = try fixture.runs.run(id: fixture.service.startRun(chain: "ship", folder: main.path).runID)
        let second = try fixture.runs.run(id: fixture.service.startRun(chain: "ship", folder: worktree.path).runID)
        #expect(first.seat == second.seat)
        #expect(second.repoRoot == main.resolvingSymlinksInPath().path)
    }

    @Test func deletedChainDoesNotStopRun() throws {
        let fixture = try Fixture()
        let chain = try fixture.addShip()
        let started = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path)
        try fixture.library.deleteChain(id: chain.id)
        try fixture.service.endRun(runID: started.runID, outcome: .aborted, note: "stop")
        let run = try fixture.runs.run(id: started.runID)
        #expect(run.steps.count == 2)
        #expect(run.status == .ended)
    }

    @Test func endRunRules() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let id = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path).runID
        #expect(throws: RunError.invalidParams("end_run aborted requires note")) {
            try fixture.service.endRun(runID: id, outcome: .aborted, note: nil)
        }
        try fixture.service.endRun(runID: id, outcome: .aborted, note: "gave up")
        let run = try fixture.runs.run(id: id)
        #expect(run.outcome == .aborted)
        #expect(run.endNote == "gave up")
        #expect(run.endedAt != nil)
        #expect(throws: RunError.runEnded) { try fixture.service.endRun(runID: id, outcome: .complete, note: nil) }
    }

    @Test func completeRejectedWhileStepsPending() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let id = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path).runID
        #expect(throws: RunError.stepsPending) { try fixture.service.endRun(runID: id, outcome: .complete, note: nil) }
        #expect(try fixture.runs.run(id: id).isLive)
    }

    @Test func startRunNeverWritesLibrary() throws {
        let fixture = try Fixture()
        _ = try fixture.addShip()
        let before = try fixture.snapshotLibrary()
        let id = try fixture.service.startRun(chain: "ship", folder: fixture.projectFolder.path).runID
        try fixture.service.endRun(runID: id, outcome: .aborted, note: "stop")
        #expect(try fixture.snapshotLibrary() == before)
        try fixture.library.updatePrompt(id: fixture.prompt.id, title: "Spec", content: "Changed")
        #expect(try fixture.runs.run(id: id).steps[0].text == "Write the spec")
    }
}

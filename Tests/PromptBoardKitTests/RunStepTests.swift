import Foundation
import Testing
@testable import PromptBoardKit

final class TickingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var ticks = 0
    func next() -> Date {
        lock.withLock {
            defer { ticks += 1 }
            return Date(timeIntervalSince1970: Double(ticks))
        }
    }
}

struct RunStepFixture {
    let directory: URL
    let library: LibraryRepository
    let runs: RunRepository
    let service: RunService
    let projectFolder: URL

    init(now: @escaping @Sendable () -> Date = { Date() }, repeatMax: [Int: Int] = [:]) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptBoardRunStepTests-\(UUID().uuidString)", isDirectory: true)
        library = LibraryRepository(directoryURL: directory, syncTargets: .temporary())
        runs = RunRepository(directoryURL: directory)
        service = RunService(library: library, runs: runs, now: now)
        let spec = try library.addPrompt(title: "Spec", content: "Write the spec")
        try library.addChain(
            title: "ship",
            steps: [.linked(promptID: spec.id), .custom(text: "review it"), .custom(text: "deploy")],
            repeatMax: repeatMax
        )
        projectFolder = directory.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectFolder, withIntermediateDirectories: true)
    }

    func start() throws -> UUID {
        try service.startRun(chain: "ship", folder: projectFolder.path).runID
    }

    func stepID(_ runID: UUID, _ index: Int) throws -> UUID {
        try runs.run(id: runID).steps[index].id
    }
}

struct RunStepTests {
    @Test func walkStepsToFinish() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(try fixture.service.nextStep(runID: id) == .step(id: try fixture.stepID(id, 0), index: 0, text: "Write the spec", version: 1, repeatMax: nil, userNote: nil))
        let second = try fixture.service.markStep(runID: id, step: 0, status: .done, note: "spec written", output: nil, links: [])
        #expect(try second == .step(id: fixture.stepID(id, 1), index: 1, text: "review it", version: 1, repeatMax: nil, userNote: nil))
        _ = try fixture.service.markStep(runID: id, step: 1, status: .done, note: "ok", output: nil, links: [])
        #expect(try fixture.service.markStep(runID: id, step: 2, status: .done, note: "ok", output: nil, links: []) == .finished)
        let run = try fixture.runs.run(id: id)
        #expect(run.status == .ended)
        #expect(run.outcome == .complete)
        #expect(run.steps[0].note == "spec written")
    }

    @Test func noteValidation() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(throws: RunError.invalidParams("mark_step requires note")) {
            try fixture.service.markStep(runID: id, step: 0, status: .done, note: nil, output: nil, links: [])
        }
        #expect(throws: RunError.invalidParams("note too long (max 140)")) {
            try fixture.service.markStep(runID: id, step: 0, status: .done, note: String(repeating: "a", count: 141), output: nil, links: [])
        }
    }

    @Test func inputLimitsRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let tooManyLinks = Array(repeating: "https://a.example", count: 21)
        let longLink = [String(repeating: "x", count: 2049)]
        for (step, links) in [(0, tooManyLinks), (0, longLink), (9, [])] as [(Int, [String])] {
            #expect(throws: (any Error).self) {
                do {
                    _ = try fixture.service.markStep(runID: id, step: step, status: .done, note: "n", output: nil, links: links)
                } catch let error as RunError {
                    #expect(error.isInvalidParams)
                    throw error
                }
            }
        }
    }

    @Test func outputAndLinksStored() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let links = ["/path/spec.md", "https://github.com/x"]
        _ = try fixture.service.markStep(
            runID: id, step: 0, status: .done, note: "ok", output: String(repeating: "a", count: 5000), links: links
        )
        let step = try fixture.runs.run(id: id).steps[0]
        #expect(step.output?.utf8.count == 4096)
        #expect(step.links == links)
    }

    @Test func nonCurrentStepRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(throws: RunError.notCurrentStep(step: 1, current: 0)) {
            try fixture.service.markStep(runID: id, step: 1, status: .done, note: "x", output: nil, links: [])
        }
    }

    @Test func againWithoutRepeatRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(throws: RunError.againWithoutRepeat) {
            try fixture.service.markStep(runID: id, step: 0, status: .again, note: "x", output: nil, links: [])
        }
    }

    @Test func againLoopsUntilMax() throws {
        let fixture = try RunStepFixture(repeatMax: [0: 3])
        let id = try fixture.start()
        for expectedPasses in 1...2 {
            let reply = try fixture.service.markStep(runID: id, step: 0, status: .again, note: "x", output: nil, links: [])
            #expect(try reply == .step(id: fixture.stepID(id, 0), index: 0, text: "Write the spec", version: 1, repeatMax: 3, userNote: nil))
            let step = try fixture.runs.run(id: id).steps[0]
            #expect(step.passes == expectedPasses)
            #expect(step.status == .looping)
        }
        let last = try fixture.service.markStep(runID: id, step: 0, status: .again, note: "x", output: nil, links: [])
        #expect(last == .waiting(reason: "repeat max reached"))
        #expect(try fixture.runs.run(id: id).status == .needsYou)
    }

    @Test func needsYouWaits() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let reply = try fixture.service.markStep(runID: id, step: 0, status: .needsYou, note: "pick one", output: nil, links: [])
        #expect(reply == .waiting(reason: nil))
        #expect(try fixture.service.nextStep(runID: id) == .waiting(reason: nil))
        #expect(try fixture.runs.run(id: id).status == .needsYou)
    }

    @Test func failedPausesNotEnds() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.markStep(runID: id, step: 0, status: .failed, note: "boom", output: nil, links: [])
        let run = try fixture.runs.run(id: id)
        #expect(run.status == .failed)
        #expect(run.steps[0].status == .failed)
        #expect(try fixture.service.nextStep(runID: id) == .waiting(reason: nil))
    }

    @Test func endedRunRejectsCalls() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        try fixture.service.endRun(runID: id, outcome: .aborted, note: "stop")
        #expect(throws: RunError.runEnded) { try fixture.service.nextStep(runID: id) }
        #expect(throws: RunError.runNotFound) { try fixture.service.nextStep(runID: UUID()) }
    }

    @Test func everyCallStampsLastAgentCall() throws {
        let clock = TickingClock()
        let fixture = try RunStepFixture(now: { clock.next() })
        let id = try fixture.start()
        #expect(try fixture.runs.run(id: id).lastAgentCallAt == Date(timeIntervalSince1970: 0))
        _ = try fixture.service.nextStep(runID: id)
        #expect(try fixture.runs.run(id: id).lastAgentCallAt == Date(timeIntervalSince1970: 1))
        _ = try fixture.service.markStep(runID: id, step: 0, status: .done, note: "x", output: nil, links: [])
        #expect(try fixture.runs.run(id: id).lastAgentCallAt == Date(timeIntervalSince1970: 2))
    }

    @Test func concurrentMarkStepAdvancesOnce() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let outcomes = OutcomeBox()
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            do {
                outcomes.add(.success(try fixture.service.markStep(runID: id, step: 0, status: .done, note: "a", output: nil, links: [])))
            } catch {
                outcomes.add(.failure(error))
            }
        }
        let results = outcomes.all
        let advanced = results.filter { if case .success(.step(_, 1, _, _, _, _)) = $0 { true } else { false } }
        let rejected = results.filter {
            if case .failure(let error) = $0, error as? RunError == .notCurrentStep(step: 0, current: 1) { true } else { false }
        }
        #expect(advanced.count == 1)
        #expect(rejected.count == 1)
        let run = try fixture.runs.run(id: id)
        #expect(run.steps[1].status == .running)
        #expect(run.steps[1].note == nil)
    }
}

private final class OutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Result<StepReply, Error>] = []
    func add(_ result: Result<StepReply, Error>) { lock.withLock { stored.append(result) } }
    var all: [Result<StepReply, Error>] { lock.withLock { stored } }
}

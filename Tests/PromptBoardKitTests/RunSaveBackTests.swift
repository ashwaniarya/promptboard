import Foundation
import Testing
@testable import PromptBoardKit

struct RunSaveBackTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func makeRun(chainId: UUID = UUID(), status: Run.Status = .ended, steps: [Run.Step]) -> Run {
        Run(
            id: UUID(), chainId: chainId, chainTitle: "ship", folder: "/tmp/p", repoRoot: "/tmp/p",
            seat: .center, seatShare: 1, register: .high, ordinal: 1,
            status: status, startedAt: now, lastAgentCallAt: now, steps: steps
        )
    }

    private func step(_ index: Int, _ text: String, promptID: UUID? = nil, repeatMax: Int? = nil) -> Run.Step {
        Run.Step(index: index, text: text, origin: .chain, promptID: promptID, repeatMax: repeatMax, now: now)
    }

    @Test func unchangedLinkedStepSavesAsLink() {
        let promptID = UUID()
        let run = makeRun(steps: [step(0, "Write the spec", promptID: promptID)])
        #expect(RunSaveBack.chainSteps(from: run).steps == [.linked(promptID: promptID)])
    }

    @Test func editedLinkedStepSavesAsCustom() {
        var edited = step(0, "Write the short spec", promptID: UUID())
        edited.textEdited = true
        #expect(RunSaveBack.chainSteps(from: makeRun(steps: [edited])).steps == [.custom(text: "Write the short spec")])
    }

    @Test func onlyTextAndRepeatAreSaved() {
        var first = step(0, "a")
        first.note = "done it"
        first.output = "log"
        first.passes = 2
        first.links = ["/x"]
        let second = step(1, "b", repeatMax: 3)
        let result = RunSaveBack.chainSteps(from: makeRun(steps: [first, second]))
        #expect(result.steps == [.custom(text: "a"), .custom(text: "b")])
        #expect(result.repeatMax == [1: 3])
    }

    @Test func untouchedRunDoesNotDiffer() {
        let prompt = Prompt(title: "Spec", content: "Write the spec")
        let chain = Chain(title: "ship", steps: [.linked(promptID: prompt.id), .custom(text: "review it")])
        let run = makeRun(chainId: chain.id, steps: [step(0, "Write the spec", promptID: prompt.id), step(1, "review it")])
        #expect(!RunSaveBack.differs(run, from: chain))
        var changed = run
        changed.steps[1].text = "review it twice"
        #expect(RunSaveBack.differs(changed, from: chain))
    }

    @Test func diffMarksAddedAndRemoved() {
        let chain = Chain(title: "ship", steps: [.custom(text: "A"), .custom(text: "B"), .custom(text: "C")])
        let run = makeRun(chainId: chain.id, steps: [step(0, "A"), step(1, "C"), step(2, "D")])
        #expect(RunSaveBack.diffLines(run, against: chain, prompts: []) == [.same("A"), .removed("B"), .same("C"), .added("D")])
    }

    @Test func diffShowsEditPastFirstLine() {
        let chain = Chain(title: "ship", steps: [.custom(text: "Plan\nkeep it short")])
        let run = makeRun(chainId: chain.id, steps: [step(0, "Plan\nkeep it long")])
        #expect(RunSaveBack.diffLines(run, against: chain, prompts: []) == [.removed("Plan\nkeep it short"), .added("Plan\nkeep it long")])
    }

    @Test func diffLabelsLinkedStepsByTitle() {
        let prompt = Prompt(title: "Spec", content: "Write the spec")
        let chain = Chain(title: "ship", steps: [.linked(promptID: prompt.id), .linked(promptID: UUID())])
        let run = makeRun(chainId: chain.id, steps: [step(0, "Write the spec", promptID: prompt.id)])
        #expect(RunSaveBack.diffLines(run, against: chain, prompts: [prompt]) == [.same("Spec"), .removed("missing")])
    }

    @Test func runningRunCannotSaveBack() {
        let chain = Chain(title: "ship", steps: [.custom(text: "A")])
        let run = makeRun(chainId: chain.id, status: .running, steps: [step(0, "A")])
        #expect(!RunSaveBack.canSaveBack(run, chains: [chain]))
        var ended = run
        ended.status = .ended
        #expect(RunSaveBack.canSaveBack(ended, chains: [chain]))
    }

    @Test func saveBackUnavailableWhenChainDeleted() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptBoardSaveBackTests-\(UUID().uuidString)", isDirectory: true)
        let library = LibraryRepository(directoryURL: directory, syncTargets: .temporary())
        let chain = try library.addChain(title: "ship", steps: [.custom(text: "A")])
        let run = makeRun(chainId: chain.id, steps: [step(0, "A")])
        try library.deleteChain(id: chain.id)

        let remaining = try library.load().items.compactMap { entry -> Chain? in
            if case .chain(let found) = entry { found } else { nil }
        }
        #expect(!RunSaveBack.canSaveBack(run, chains: remaining))
        let steps = RunSaveBack.chainSteps(from: run)
        do {
            try library.updateChain(id: chain.id, title: "ship", steps: steps.steps, repeatMax: steps.repeatMax)
            Issue.record("expected chainNotFound")
        } catch LibraryRepositoryError.chainNotFound {
        }
        let markdownFiles = FileManager.default.enumerator(at: library.promptsDirectoryURL, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "md" } ?? []
        #expect(markdownFiles.isEmpty)
    }
}

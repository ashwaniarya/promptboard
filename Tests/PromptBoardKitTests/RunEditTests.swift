import Foundation
import Testing
@testable import PromptBoardKit

struct RunEditTests {
    private func mark(_ fixture: RunStepFixture, _ id: UUID, step: Int, _ status: MarkStatus, note: String = "n") throws -> StepReply {
        try fixture.service.markStep(runID: id, step: step, status: status, note: note, output: nil, links: [])
    }

    @Test func addAfterCurrentAppends() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let steps = try fixture.service.editSteps(
            runID: id, edits: [.add(at: nil, text: "deploy", repeatMax: nil)], origin: .agent
        )
        #expect(steps.count == 4)
        #expect(steps[3].origin == .agent)
        #expect(steps[3].status == .pending)
        #expect(steps[3].version == 1)
        #expect(steps[3].index == 3)
    }

    @Test func editLimitsEnforced() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        for edit in [StepEdit.update(step: UUID(), version: 1, text: "x", repeatMax: nil), .remove(step: UUID(), version: 1)] {
            #expect(throws: (any Error).self) {
                do { _ = try fixture.service.editSteps(runID: id, edits: [edit], origin: .agent) }
                catch let error as RunError { #expect(error.isInvalidParams); throw error }
            }
        }
        let steps = try fixture.service.editSteps(
            runID: id,
            edits: [.add(at: nil, text: "a", repeatMax: 1), .add(at: nil, text: "b", repeatMax: 500)],
            origin: .agent
        )
        #expect(steps[3].repeatMax == nil)
        #expect(steps[4].repeatMax == 99)
    }

    @Test func addAtOrBeforeCurrentRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try mark(fixture, id, step: 0, .done)
        #expect(throws: RunError.addBeforeCurrent) {
            try fixture.service.editSteps(runID: id, edits: [.add(at: 1, text: "x", repeatMax: nil)], origin: .user)
        }
        let inserted = try fixture.service.editSteps(runID: id, edits: [.add(at: 2, text: "x", repeatMax: nil)], origin: .user)
        #expect(inserted.map(\.text) == ["Write the spec", "review it", "x", "deploy"])
        #expect(inserted.map(\.index) == [0, 1, 2, 3])
    }

    @Test func staleVersionRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 2), version: 1, text: "a", repeatMax: nil)], origin: .user)
        #expect(throws: RunError.stepChanged) {
            try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 2), version: 1, text: "b", repeatMax: nil)], origin: .user)
        }
        #expect(RunError.stepChanged.message == "step changed, reload")
    }

    @Test func editAfterInsertHitsTheStepThatWasRead() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let reviewID = try fixture.stepID(id, 1)
        _ = try fixture.service.editSteps(runID: id, edits: [.add(at: 1, text: "lint", repeatMax: nil)], origin: .user)
        let steps = try fixture.service.editSteps(
            runID: id, edits: [.update(step: reviewID, version: 1, text: "review twice", repeatMax: nil)], origin: .agent
        )
        #expect(steps.map(\.text) == ["Write the spec", "lint", "review twice", "deploy"])
    }

    @Test func removeLockedStepRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(throws: RunError.lockedStepRemoval) {
            try fixture.service.editSteps(runID: id, edits: [.remove(step: try fixture.stepID(id, 0), version: 1)], origin: .user)
        }
        _ = try mark(fixture, id, step: 0, .done)
        #expect(throws: RunError.lockedStepRemoval) {
            try fixture.service.editSteps(runID: id, edits: [.remove(step: try fixture.stepID(id, 0), version: 1)], origin: .user)
        }
        let steps = try fixture.service.editSteps(runID: id, edits: [.remove(step: try fixture.stepID(id, 2), version: 1)], origin: .user)
        #expect(steps.count == 2)
    }

    @Test func editsAreAllOrNothing() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try mark(fixture, id, step: 0, .done)
        #expect(throws: RunError.lockedStepRemoval) {
            try fixture.service.editSteps(
                runID: id,
                edits: [.update(step: try fixture.stepID(id, 2), version: 1, text: "x", repeatMax: nil), .remove(step: try fixture.stepID(id, 0), version: 1)],
                origin: .user
            )
        }
        let step = try fixture.runs.run(id: id).steps[2]
        #expect(step.text == "deploy")
        #expect(step.version == 1)
    }

    @Test func editBeforeFirstNextStepGivesReread() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.editSteps(
            runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 1, text: "Write the short spec", repeatMax: nil)], origin: .user
        )
        #expect(try mark(fixture, id, step: 0, .done, note: "a") == .reread)
    }

    @Test func editRunningStepGivesRereadOnce() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.nextStep(runID: id)
        _ = try fixture.service.editSteps(
            runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 1, text: "Write the short spec", repeatMax: nil)], origin: .user
        )
        #expect(try mark(fixture, id, step: 0, .done, note: "a") == .reread)
        #expect(try fixture.runs.run(id: id).steps[0].status == .running)
        #expect(try mark(fixture, id, step: 0, .done, note: "a") == .step(id: try fixture.stepID(id, 1), index: 1, text: "review it", version: 1, repeatMax: nil, userNote: nil))
    }

    @Test func editingLinkedStepMarksTextEdited() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 1, text: nil, repeatMax: 2)], origin: .user)
        #expect(try fixture.runs.run(id: id).steps[0].textEdited == false)
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 2, text: "Write the short spec", repeatMax: nil)], origin: .user)
        let step = try fixture.runs.run(id: id).steps[0]
        #expect(step.textEdited)
        #expect(step.repeatMax == 2)
        #expect(step.version == 3)
    }

    @Test func updateWithZeroRepeatMaxClearsRepeat() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 1, text: nil, repeatMax: 3)], origin: .user)
        #expect(try fixture.runs.run(id: id).steps[0].repeatMax == 3)
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 0), version: 2, text: nil, repeatMax: 0)], origin: .user)
        #expect(try fixture.runs.run(id: id).steps[0].repeatMax == nil)
    }

    @Test func continueCarriesUserNote() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try mark(fixture, id, step: 0, .needsYou)
        try fixture.service.continueRun(runID: id, note: "use main")
        #expect(try fixture.service.nextStep(runID: id) == .step(id: try fixture.stepID(id, 0), index: 0, text: "Write the spec", version: 1, repeatMax: nil, userNote: "use main"))
        #expect(try fixture.runs.run(id: id).status == .running)
    }

    @Test func retrySkipEnd() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        _ = try mark(fixture, id, step: 0, .failed)
        try fixture.service.retryStep(runID: id)
        guard case .step(_, let retried, _, _, _, _) = try fixture.service.nextStep(runID: id) else {
            Issue.record("expected step")
            return
        }
        #expect(retried == 0)
        _ = try mark(fixture, id, step: 0, .failed)
        try fixture.service.skipStep(runID: id)
        #expect(try fixture.runs.run(id: id).steps[0].status == .skipped)
        guard case .step(_, let next, _, _, _, _) = try fixture.service.nextStep(runID: id) else {
            Issue.record("expected step")
            return
        }
        #expect(next == 1)
        try fixture.service.endRunByUser(runID: id)
        let run = try fixture.runs.run(id: id)
        #expect(run.outcome == .aborted)
        #expect(run.endNote == "ended in PromptBoard")
        try fixture.service.dismissSaveOffer(runID: id)
        #expect(try fixture.runs.run(id: id).saveOfferDismissed)
    }

    @Test func userActionInWrongStateRejected() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        #expect(throws: RunError.notWaiting) { try fixture.service.continueRun(runID: id, note: nil) }
        #expect(throws: RunError.notWaiting) { try fixture.service.retryStep(runID: id) }
        #expect(throws: RunError.notWaiting) { try fixture.service.skipStep(runID: id) }
    }

    @Test func userActionsDoNotStampAgentCall() throws {
        let clock = TickingClock()
        let fixture = try RunStepFixture(now: { clock.next() })
        let id = try fixture.start()
        let before = try fixture.runs.run(id: id).lastAgentCallAt
        try fixture.service.endRunByUser(runID: id)
        #expect(try fixture.runs.run(id: id).lastAgentCallAt == before)
    }

    @Test func editsNeverTouchChainFile() throws {
        let fixture = try RunStepFixture()
        let before = try Data(contentsOf: try #require(chainFileURL(fixture)))
        let id = try fixture.start()
        _ = try fixture.service.editSteps(runID: id, edits: [.add(at: nil, text: "a", repeatMax: nil)], origin: .agent)
        _ = try fixture.service.editSteps(runID: id, edits: [.update(step: try fixture.stepID(id, 1), version: 1, text: "b", repeatMax: nil)], origin: .user)
        _ = try fixture.service.editSteps(runID: id, edits: [.remove(step: try fixture.stepID(id, 3), version: 1)], origin: .user)
        _ = try mark(fixture, id, step: 0, .failed)
        try fixture.service.skipStep(runID: id)
        try fixture.service.endRunByUser(runID: id)
        #expect(try Data(contentsOf: try #require(chainFileURL(fixture))) == before)
    }

    private func chainFileURL(_ fixture: RunStepFixture) -> URL? {
        let enumerator = FileManager.default.enumerator(at: fixture.library.promptsDirectoryURL, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if (try? String(contentsOf: url, encoding: .utf8))?.contains("kind: chain") == true { return url }
        }
        return nil
    }
}

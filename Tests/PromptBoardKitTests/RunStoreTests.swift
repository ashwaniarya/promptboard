import Foundation
import Testing
@testable import PromptBoardKit

@MainActor
struct RunStoreTests {
    private func mark(_ fixture: RunStepFixture, _ id: UUID, _ status: MarkStatus) throws {
        _ = try fixture.service.markStep(runID: id, step: 0, status: status, note: "n", output: nil, links: [])
    }

    @Test func reloadSortsByUrgency() throws {
        let fixture = try RunStepFixture()
        let calm = try fixture.start()
        let waiting = try fixture.start()
        try mark(fixture, waiting, .needsYou)
        let store = RunStore(library: fixture.library)

        store.reload()

        #expect(store.runs.first?.status == .needsYou)
        #expect(store.runs.first?.id == waiting)
        #expect(store.runs.last?.id == calm)
        #expect(RunPresentation.alertCount(in: store.runs) == 1)
    }

    @Test func watcherPicksUpAgentWrite() async throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let store = RunStore(library: fixture.library)
        store.startWatching()

        try mark(fixture, id, .done)

        for _ in 0..<40 where store.runs.first?.steps[0].status != .done {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(store.runs.first?.steps[0].status == .done)
    }

    @Test func onReloadFiresAlertOnce() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let store = RunStore(library: fixture.library)
        var alertCounts: [Int] = []
        store.onReload = { _, alerts in alertCounts.append(alerts.count) }

        try mark(fixture, id, .failed)
        store.reload()
        store.reload()

        #expect(alertCounts == [1])
    }

    @Test func userActionErrorsAreMessages() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let store = RunStore(library: fixture.library)

        #expect(store.continueRun(id, note: nil) == "run is not waiting for you")

        try mark(fixture, id, .needsYou)
        #expect(store.continueRun(id, note: "go on") == nil)
        #expect(store.runs.first?.status == .running)
    }

    @Test func editStepsAsUser() throws {
        let fixture = try RunStepFixture()
        let id = try fixture.start()
        let store = RunStore(library: fixture.library)

        let error = store.editSteps(id, edits: [.add(at: nil, text: "deploy", repeatMax: nil)])

        #expect(error == nil)
        #expect(store.runs.first?.steps.last?.origin == .user)
    }
}

import Foundation
import Testing
@testable import PromptBoardKit

struct RunPresentationTests {
    private let epoch = Date(timeIntervalSince1970: 1_000)

    private func step(_ status: Run.Step.Status, passes: Int = 0, repeatMax: Int? = nil, note: String? = nil, updatedAt: Date? = nil) -> Run.Step {
        var step = Run.Step(index: 0, text: "text", origin: .chain, repeatMax: repeatMax, now: updatedAt ?? epoch)
        step.status = status
        step.passes = passes
        step.note = note
        return step
    }

    private func run(
        _ status: Run.Status, chain: UUID = UUID(), title: String = "ship", folder: String = "/work/app",
        lastCall: Date? = nil, steps: [Run.Step]? = nil, endNote: String? = nil
    ) -> Run {
        Run(
            id: UUID(), chainId: chain, chainTitle: title, folder: folder, repoRoot: folder,
            seat: .center, seatShare: 1, register: .high, ordinal: 1,
            status: status, startedAt: epoch, lastAgentCallAt: lastCall ?? epoch,
            endNote: endNote, steps: steps ?? [step(.running)]
        )
    }

    @Test func stepShapes() {
        #expect(RunPresentation.shape(for: step(.done)) == .hexagon)
        #expect(RunPresentation.shape(for: step(.skipped)) == .hexagon)
        #expect(RunPresentation.shape(for: step(.running)) == .pulsingCircle)
        #expect(RunPresentation.shape(for: step(.looping, passes: 2, repeatMax: 3)) == .repeatPips(filled: 2, total: 3))
        #expect(RunPresentation.shape(for: step(.looping, passes: 2)) == .repeatPips(filled: 2, total: 2))
        #expect(RunPresentation.shape(for: step(.needsYou)) == .amberDiamond)
        #expect(RunPresentation.shape(for: step(.failed)) == .redSquare)
        #expect(RunPresentation.shape(for: step(.pending)) == .hollowRing)
    }

    @Test func runShapeFixedColorsForAlerts() {
        #expect(RunPresentation.shape(for: run(.needsYou)) == .amberDiamond)
        #expect(RunPresentation.shape(for: run(.failed)) == .redSquare)
        #expect(RunPresentation.shape(for: run(.stale)) == .hatchedRing)
        #expect(RunPresentation.shape(for: run(.ended)) == .hexagon)
        #expect(RunPresentation.shape(for: run(.running)) == .pulsingCircle)
    }

    @Test func urgencyOrder() {
        let ended = run(.ended, lastCall: epoch)
        let older = run(.running, lastCall: epoch)
        let failed = run(.failed, lastCall: epoch)
        let needsYou = run(.needsYou, lastCall: epoch)
        let newer = run(.running, lastCall: epoch.addingTimeInterval(60))
        let sorted = RunPresentation.urgencySorted([ended, older, failed, needsYou, newer])
        #expect(sorted.map(\.id) == [needsYou, failed, newer, older, ended].map(\.id))
    }

    @Test func runningCountCountsLiveOnly() {
        let chain = UUID()
        let runs = [run(.running, chain: chain), run(.running, chain: chain), run(.ended, chain: chain), run(.running)]
        #expect(RunPresentation.runningCount(chainID: chain, in: runs) == 2)
    }

    @Test func alertCountSumsNeedsYouAndFailed() {
        #expect(RunPresentation.alertCount(in: [run(.needsYou), run(.failed), run(.running)]) == 2)
    }

    @Test func lastNotePrefersEndNoteThenNewestStepNote() {
        let older = step(.done, note: "first", updatedAt: epoch)
        let newer = step(.done, note: "second", updatedAt: epoch.addingTimeInterval(5))
        #expect(RunPresentation.lastNote(run(.running, steps: [newer, older])) == "second")
        #expect(RunPresentation.lastNote(run(.ended, steps: [older], endNote: "wrapped up")) == "wrapped up")
        #expect(RunPresentation.lastNote(run(.running)) == nil)
    }

    @Test func newAlertsOnlyOnTransition() {
        let before = run(.running)
        var after = before
        after.status = .needsYou
        let alerts = RunAlerts.newAlerts(previous: [before], current: [after])
        #expect(alerts == [RunAlert(runID: after.id, kind: .needsYou, title: "ship needs you", body: "app · ")])
        #expect(RunAlerts.newAlerts(previous: [after], current: [after]).isEmpty)
        let fresh = run(.failed)
        #expect(RunAlerts.newAlerts(previous: [], current: [fresh]).map(\.title) == ["ship failed"])
    }

    @Test func openableLinks() {
        #expect(!RunPresentation.isOpenableLink("javascript:alert(1)"))
        #expect(!RunPresentation.isOpenableLink("ftp://x"))
        #expect(RunPresentation.isOpenableLink("https://example.com"))
        #expect(RunPresentation.isOpenableLink("/tmp"))
    }

    @Test func litPathFromRunSteps() {
        let view = ChainProgressView(runSteps: [step(.done), step(.skipped), step(.running), step(.pending)])
        #expect(view.segments == [.done, .done, .current, .upcoming])
        #expect(view.currentIndex == 2)
    }

    @Test func actionsFollowRunStatus() {
        #expect(RunPresentation.actions(for: run(.needsYou)) == [.continueRun, .end])
        #expect(RunPresentation.actions(for: run(.failed)) == [.retry, .skip, .end])
        #expect(RunPresentation.actions(for: run(.running)) == [.end])
        #expect(RunPresentation.actions(for: run(.stale)) == [.end])
        #expect(RunPresentation.actions(for: run(.ended)) == [])
    }

    @Test func primaryActionOnlyWhenTheRunWaitsForTheUser() {
        #expect(RunPresentation.primaryAction(for: run(.needsYou)) == .continueRun)
        #expect(RunPresentation.primaryAction(for: run(.failed)) == .retry)
        #expect(RunPresentation.primaryAction(for: run(.running)) == nil)
        #expect(RunPresentation.primaryAction(for: run(.ended)) == nil)
    }

    private func tempFile(_ name: String, executable: Bool = false) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        return url
    }

    @Test func webLinksOpenAndOtherSchemesAreRefused() {
        #expect(RunPresentation.linkAction("https://example.com/a") == .openURL(URL(string: "https://example.com/a")!))
        #expect(RunPresentation.linkAction("http://example.com") == .openURL(URL(string: "http://example.com")!))
        #expect(RunPresentation.linkAction("file:///tmp/x.md") == .refuse)
        #expect(RunPresentation.linkAction("javascript:alert(1)") == .refuse)
        #expect(RunPresentation.linkAction("relative/path.md") == .refuse)
    }

    @Test func launchableLocalFilesAreRevealedNeverOpened() throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/x.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let script = try tempFile("run", executable: true)
        let command = try tempFile("go.command")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: command)
        #expect(RunPresentation.linkAction(bundle.path) == .reveal(bundle.resolvingSymlinksInPath()))
        #expect(RunPresentation.linkAction(script.path) == .reveal(script.resolvingSymlinksInPath()))
        #expect(RunPresentation.linkAction(link.path) == .reveal(command.resolvingSymlinksInPath()))
        #expect(RunPresentation.linkAction(bundle.deletingLastPathComponent().path) == .reveal(bundle.deletingLastPathComponent().resolvingSymlinksInPath()))
    }

    @Test func textOpensInTextEditorAndPdfImagesByExactType() throws {
        for name in ["a.py", "a.sh", "a.swift", "a.md", "a.txt", "a.json"] {
            let url = try tempFile(name)
            #expect(RunPresentation.linkAction(url.path) == .openInTextEditor(url.resolvingSymlinksInPath()), "\(name)")
        }
        for name in ["a.pdf", "a.png", "a.jpg", "a.gif", "a.heic"] {
            let url = try tempFile(name)
            #expect(RunPresentation.linkAction(url.path) == .openFile(url.resolvingSymlinksInPath()), "\(name)")
        }
    }

    @Test func activeOrUnknownTypesAreRevealed() throws {
        let names = [
            "a.svg", "a.webloc", "a.terminal", "a.mobileconfig", "a.plist", "a.xml", "a.html", "a.htm", "a.inetloc",
            "a.fileloc", "a.webarchive", "a.command", "a.tool", "a.pkg", "a.dmg", "a.jar", "a.zip", "noextension",
        ]
        for name in names {
            let url = try tempFile(name)
            #expect(RunPresentation.linkAction(url.path) == .reveal(url.resolvingSymlinksInPath()), "\(name)")
        }
    }
}

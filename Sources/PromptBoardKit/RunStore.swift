import Foundation
import Observation

@MainActor
@Observable
public final class RunStore {
    public private(set) var runs: [Run] = []
    public private(set) var corruptRunFiles: [URL] = []
    @ObservationIgnored public var onReload: (([Run], [RunAlert]) -> Void)?

    @ObservationIgnored private let repository: RunRepository
    @ObservationIgnored private let service: RunService
    @ObservationIgnored private var watcher: DirectoryChangeWatcher?
    @ObservationIgnored private var pendingReloadTask: Task<Void, Never>?

    public init(library: LibraryRepository) {
        repository = RunRepository(directoryURL: library.directoryURL)
        service = RunService(library: library, runs: repository)
        let found = repository.scan()
        runs = RunPresentation.urgencySorted(found.runs)
        noteCorrupt(found.corrupt)
    }

    public func reload() {
        let previous = runs
        let found = repository.scan()
        noteCorrupt(found.corrupt)
        let current = RunPresentation.urgencySorted(found.runs)
        guard current != previous else { return }
        runs = current
        onReload?(current, RunAlerts.newAlerts(previous: previous, current: current))
    }

    private func noteCorrupt(_ files: [URL]) {
        let sorted = files.sorted { $0.path < $1.path }
        guard sorted != corruptRunFiles else { return }
        for file in Set(sorted).subtracting(corruptRunFiles) { NSLog("PromptBoard: unreadable run file %@", file.path) }
        corruptRunFiles = sorted
    }

    public func startWatching() {
        guard watcher == nil else { return }
        try? FileManager.default.createDirectory(at: repository.runsDirectoryURL, withIntermediateDirectories: true)
        watcher = DirectoryChangeWatcher(directoryURL: repository.runsDirectoryURL, onChange: { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        })
    }

    public func runningCount(chainID: UUID) -> Int {
        RunPresentation.runningCount(chainID: chainID, in: runs)
    }

    public func continueRun(_ runID: UUID, note: String?) -> String? {
        perform { try service.continueRun(runID: runID, note: note) }
    }

    public func retry(_ runID: UUID) -> String? {
        perform { try service.retryStep(runID: runID) }
    }

    public func skip(_ runID: UUID) -> String? {
        perform { try service.skipStep(runID: runID) }
    }

    public func end(_ runID: UUID) -> String? {
        perform { try service.endRunByUser(runID: runID) }
    }

    public func editSteps(_ runID: UUID, edits: [StepEdit]) -> String? {
        perform { _ = try service.editSteps(runID: runID, edits: edits, origin: .user) }
    }

    public func dismissSaveOffer(_ runID: UUID) -> String? {
        perform { try service.dismissSaveOffer(runID: runID) }
    }

    private func perform(_ action: () throws -> Void) -> String? {
        defer { reload() }
        do {
            try action()
            return nil
        } catch let error as RunError {
            return error.message
        } catch {
            return error.localizedDescription
        }
    }

    private func scheduleReload() {
        pendingReloadTask?.cancel()
        pendingReloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }
}

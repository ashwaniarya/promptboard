import Foundation

public struct RunService: Sendable {
    public struct Started: Equatable, Sendable {
        public let runID: UUID
        public let steps: [String]
        public let seat: Run.Seat
        public let register: Run.Register
    }

    let library: LibraryRepository
    let runs: RunRepository
    let now: @Sendable () -> Date

    public init(library: LibraryRepository, runs: RunRepository, now: @escaping @Sendable () -> Date = { Date() }) {
        self.library = library
        self.runs = runs
        self.now = now
    }

    public static func instruction(forChainTitle title: String) -> String {
        "Run the PromptBoard chain \"\(title)\" with start_run."
    }

    public func startRun(chain name: String, folder: String) throws -> Started {
        guard folder.hasPrefix("/") else { throw RunError.invalidParams("folder must be an absolute path") }
        let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw RunError.folderDoesNotExist
        }
        // One load, taken before the runs lock is held.
        let items = try library.load().items
        let matches = LibraryRepository.chains(matching: name, in: items)
        guard let chain = matches.first else { throw RunError.chainNotFound }
        guard matches.count == 1 else {
            throw RunError.ambiguousChain(name: name, candidates: matches.map { ChainCandidate(title: $0.title, id: $0.id) })
        }
        let prompts = items.compactMap { entry -> Prompt? in
            if case .prompt(let prompt) = entry { prompt } else { nil }
        }
        let startedAt = now()
        var steps: [Run.Step] = []
        for (chainIndex, row) in ChainStepList(chain: chain, prompts: prompts, progressIndex: 0).rows.enumerated() {
            var promptID: UUID?
            if case .linked(let linkedID) = chain.steps[chainIndex] { promptID = linkedID }
            var step = Run.Step(
                index: steps.count, text: "", origin: .chain, promptID: promptID,
                repeatMax: chain.repeatMax[chainIndex], now: startedAt
            )
            // A missing linked prompt rides along as skipped so save back keeps the chain row.
            if case .ready(_, let text) = row { step.text = text } else { step.status = .skipped }
            steps.append(step)
        }
        guard let first = steps.firstIndex(where: { $0.status == .pending }) else { throw RunError.emptyChain }
        steps[first].status = .running
        steps[first].agentReadVersion = steps[first].version

        let repoRoot = RepoRoot.resolve(folder: folderURL).path
        let run = try runs.create { registry, liveRuns in
            var liveRunCount: [Run.Seat: Int] = [:]
            for live in liveRuns { liveRunCount[live.seat, default: 0] += 1 }
            let claim = registry.claim(repoRoot: repoRoot, liveRunCount: liveRunCount, now: startedAt)
            let ordinal = liveRuns.filter { $0.repoRoot == repoRoot }.count + 1
            return Run(
                id: UUID(), chainId: chain.id, chainTitle: chain.title, folder: folder, repoRoot: repoRoot,
                seat: claim.seat, seatShare: claim.share, register: Run.register(forOrdinal: ordinal), ordinal: ordinal,
                status: .running, startedAt: startedAt, lastAgentCallAt: startedAt, currentStep: first, steps: steps
            )
        }
        return Started(runID: run.id, steps: steps.filter { $0.status != .skipped }.map(\.text), seat: run.seat, register: run.register)
    }

    public func endRun(runID: UUID, outcome: Run.Outcome, note: String?) throws {
        if outcome == .aborted, note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            throw RunError.invalidParams("end_run aborted requires note")
        }
        let endedAt = now()
        try runs.update(id: runID) { run in
            guard run.isLive else { throw RunError.runEnded }
            run.status = .ended
            run.outcome = outcome
            run.endedAt = endedAt
            run.endNote = note
        }
    }
}

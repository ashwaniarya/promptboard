import Foundation

public enum StepEdit: Equatable, Sendable {
    case add(at: Int?, text: String, repeatMax: Int?)
    case update(step: UUID, version: Int, text: String?, repeatMax: Int?)
    case remove(step: UUID, version: Int)
}

extension RunService {
    private static func clampedRepeatMax(_ repeatMax: Int?) -> Int? {
        guard let repeatMax, repeatMax >= 2 else { return nil }
        return min(repeatMax, 99)
    }

    public func editSteps(runID: UUID, edits: [StepEdit], origin: Run.Step.Origin) throws -> [Run.Step] {
        let stamp = now()
        return try runs.update(id: runID) { run in
            guard run.isLive else { throw RunError.runEnded }
            if origin == .agent { run.lastAgentCallAt = stamp }
            for edit in edits {
                switch edit {
                case .add(let position, let text, let repeatMax):
                    let insertAt = min(position ?? run.steps.count, run.steps.count)
                    guard insertAt > run.currentStep else { throw RunError.addBeforeCurrent }
                    run.steps.insert(Run.Step(index: insertAt, text: text, origin: origin, repeatMax: Self.clampedRepeatMax(repeatMax), now: stamp), at: insertAt)
                case .update(let step, let version, let text, let repeatMax):
                    let position = try Self.position(of: step, version: version, in: run)
                    if let text, text != run.steps[position].text {
                        run.steps[position].text = text
                        run.steps[position].textEdited = true
                    }
                    if repeatMax == 0 { run.steps[position].repeatMax = nil }
                    else if let repeatMax = Self.clampedRepeatMax(repeatMax) { run.steps[position].repeatMax = repeatMax }
                    run.steps[position].version += 1
                    run.steps[position].updatedAt = stamp
                case .remove(let step, let version):
                    let position = try Self.position(of: step, version: version, in: run)
                    guard position != run.currentStep, ![.done, .running, .looping].contains(run.steps[position].status) else {
                        throw RunError.lockedStepRemoval
                    }
                    run.steps.remove(at: position)
                    if position < run.currentStep { run.currentStep -= 1 }
                }
                for index in run.steps.indices { run.steps[index].index = index }
            }
        }.steps
    }

    public func continueRun(runID: UUID, note: String?) throws {
        try runs.update(id: runID) { run in
            try Self.requireWaiting(run, .needsYou)
            run.status = .running
            let current = run.currentStep
            run.steps[current].userNote = note
            run.steps[current].status = run.steps[current].passes > 0 ? .looping : .running
        }
    }

    public func retryStep(runID: UUID) throws {
        try runs.update(id: runID) { run in
            try Self.requireWaiting(run, .failed)
            run.status = .running
            run.steps[run.currentStep].status = .running
        }
    }

    public func skipStep(runID: UUID) throws {
        let stamp = now()
        try runs.update(id: runID) { run in
            try Self.requireWaiting(run, .failed)
            let current = run.currentStep
            run.steps[current].status = .skipped
            if let next = run.steps.indices.first(where: { $0 > current && run.steps[$0].status == .pending }) {
                run.currentStep = next
                run.steps[next].status = .running
                run.status = .running
            } else {
                run.status = .ended
                run.outcome = .complete
                run.endedAt = stamp
            }
        }
    }

    public func endRunByUser(runID: UUID) throws {
        let stamp = now()
        try runs.update(id: runID) { run in
            guard run.isLive else { throw RunError.runEnded }
            run.status = .ended
            run.outcome = .aborted
            run.endedAt = stamp
            run.endNote = "ended in PromptBoard"
        }
    }

    public func dismissSaveOffer(runID: UUID) throws {
        try runs.update(id: runID) { $0.saveOfferDismissed = true }
    }

    private static func position(of step: UUID, version: Int, in run: Run) throws -> Int {
        guard let position = run.steps.firstIndex(where: { $0.id == step }) else {
            throw RunError.invalidParams("no step \(step.uuidString)")
        }
        guard run.steps[position].version == version else { throw RunError.stepChanged }
        return position
    }

    private static func requireWaiting(_ run: Run, _ expected: Run.Status) throws {
        guard run.isLive else { throw RunError.runEnded }
        guard run.status == expected else { throw RunError.notWaiting }
    }
}

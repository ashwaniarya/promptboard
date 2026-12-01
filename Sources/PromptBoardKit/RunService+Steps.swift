import Foundation

public enum StepReply: Equatable, Sendable {
    case step(id: UUID, index: Int, text: String, version: Int, repeatMax: Int?, userNote: String?)
    case reread
    case waiting(reason: String?)
    case finished
}

public enum MarkStatus: String, Sendable { case done, again, failed, needsYou = "needs_you" }

extension RunService {
    public func nextStep(runID: UUID) throws -> StepReply {
        let stamp = now()
        var reply = StepReply.finished
        try runs.update(id: runID) { run in
            guard run.isLive else { throw RunError.runEnded }
            run.lastAgentCallAt = stamp
            if run.status == .needsYou || run.status == .failed {
                reply = .waiting(reason: nil)
                return
            }
            reply = Self.deliver(&run)
        }
        return reply
    }

    public func markStep(
        runID: UUID, step: Int, status: MarkStatus, note: String?, output: String?, links: [String]
    ) throws -> StepReply {
        guard links.count <= 20, links.allSatisfy({ $0.count <= 2048 }) else {
            throw RunError.invalidParams("links allows at most 20 entries of 2048 characters")
        }
        let stamp = now()
        var reply = StepReply.finished
        try runs.update(id: runID) { run in
            guard run.isLive else { throw RunError.runEnded }
            guard run.steps.indices.contains(step) else { throw RunError.invalidParams("step out of range") }
            run.lastAgentCallAt = stamp
            if run.status == .needsYou || run.status == .failed {
                reply = .waiting(reason: nil)
                return
            }
            let validNote = try RunReport.validatedNote(note)
            guard step == run.currentStep else {
                throw RunError.notCurrentStep(step: step, current: run.currentStep)
            }
            let current = run.currentStep
            if let readVersion = run.steps[current].agentReadVersion, readVersion != run.steps[current].version {
                run.steps[current].agentReadVersion = run.steps[current].version
                reply = .reread
                return
            }
            if status == .again, run.steps[current].repeatMax == nil { throw RunError.againWithoutRepeat }

            run.steps[current].note = validNote
            run.steps[current].output = RunReport.keptOutput(output)
            run.steps[current].links = links
            run.steps[current].updatedAt = stamp
            switch status {
            case .done:
                run.steps[current].status = .done
                if let next = run.steps.indices.first(where: { $0 > current && run.steps[$0].status == .pending }) {
                    run.currentStep = next
                    run.steps[next].status = .running
                    run.steps[next].updatedAt = stamp
                    reply = Self.deliver(&run)
                } else {
                    run.status = .ended
                    run.outcome = .complete
                    run.endedAt = stamp
                    reply = .finished
                }
            case .again:
                run.steps[current].passes += 1
                if run.steps[current].passes >= run.steps[current].repeatMax! {
                    run.steps[current].status = .needsYou
                    run.status = .needsYou
                    reply = .waiting(reason: "repeat max reached")
                } else {
                    run.steps[current].status = .looping
                    reply = Self.deliver(&run)
                }
            case .failed:
                run.steps[current].status = .failed
                run.status = .failed
                reply = .waiting(reason: nil)
            case .needsYou:
                run.steps[current].status = .needsYou
                run.status = .needsYou
                reply = .waiting(reason: nil)
            }
        }
        return reply
    }

    private static func deliver(_ run: inout Run) -> StepReply {
        let current = run.currentStep
        run.steps[current].agentReadVersion = run.steps[current].version
        let step = run.steps[current]
        return .step(id: step.id, index: step.index, text: step.text, version: step.version, repeatMax: step.repeatMax, userNote: step.userNote)
    }
}

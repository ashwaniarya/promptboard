import Foundation

public struct ChainCandidate: Codable, Equatable, Sendable {
    public let title: String
    public let id: UUID

    public init(title: String, id: UUID) {
        self.title = title
        self.id = id
    }
}

public enum RunError: Error, Equatable, Sendable {
    case invalidParams(String)
    case chainNotFound, ambiguousChain(name: String, candidates: [ChainCandidate]), emptyChain, folderDoesNotExist
    case runNotFound, corruptRun, runEnded, stepsPending, notCurrentStep(step: Int, current: Int), againWithoutRepeat
    case stepChanged, lockedStepRemoval, addBeforeCurrent, notWaiting

    public var message: String {
        switch self {
        case .invalidParams(let reason): reason
        case .chainNotFound: "chain not found"
        case .ambiguousChain(let name, let candidates):
            "ambiguous chain \"\(name)\": candidates [\(candidates.map { "\($0.title) (\($0.id.uuidString))" }.joined(separator: ", "))]"
        case .emptyChain: "chain has no steps"
        case .folderDoesNotExist: "folder does not exist"
        case .runNotFound: "run not found"
        case .corruptRun: "run file is corrupt"
        case .runEnded: "run has ended"
        case .stepsPending: "steps are still pending: mark them or end the run as aborted"
        case .notCurrentStep(let step, let current): "step \(step) is not the current step (\(current))"
        case .againWithoutRepeat: "step has no repeat max"
        case .stepChanged: "step changed, reload"
        case .lockedStepRemoval: "cannot remove a done or running step"
        case .addBeforeCurrent: "steps can only be added after the current step"
        case .notWaiting: "run is not waiting for you"
        }
    }

    public var isInvalidParams: Bool {
        if case .invalidParams = self { true } else { false }
    }
}

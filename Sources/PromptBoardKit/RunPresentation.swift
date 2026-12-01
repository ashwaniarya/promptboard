import Foundation
import UniformTypeIdentifiers

public enum RunShape: Equatable, Sendable {
    case hexagon, pulsingCircle, repeatPips(filled: Int, total: Int), amberDiamond, redSquare, hatchedRing, hollowRing
}

public enum RunAction: Equatable, Sendable {
    case continueRun, retry, skip, end
}

public enum LinkAction: Equatable, Sendable {
    case openURL(URL), openFile(URL), reveal(URL), refuse
}

public enum RunPresentation {
    // Links come from the agent: only passive text, pdf and image files open; anything else is revealed.
    public static func linkAction(_ link: String) -> LinkAction {
        if link.hasPrefix("https://") || link.hasPrefix("http://") {
            return URL(string: link).map(LinkAction.openURL) ?? .refuse
        }
        guard link.hasPrefix("/") else { return .refuse }
        let url = URL(fileURLWithPath: link).resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .refuse }
        if isDirectory.boolValue || FileManager.default.isExecutableFile(atPath: url.path) || !isPassive(url) {
            return .reveal(url)
        }
        return .openFile(url)
    }

    public static func actions(for run: Run) -> [RunAction] {
        switch run.status {
        case .needsYou: [.continueRun, .end]
        case .failed: [.retry, .skip, .end]
        case .running, .stale: [.end]
        case .ended: []
        }
    }

    public static func primaryAction(for run: Run) -> RunAction? {
        switch run.status {
        case .needsYou: .continueRun
        case .failed: .retry
        default: nil
        }
    }

    private static func isPassive(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        let passive = type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .image)
        let active = [UTType.script, .executable, .html, .shellScript, .package].contains { type.conforms(to: $0) }
        return passive && !active
    }

    public static func shape(for step: Run.Step) -> RunShape {
        switch step.status {
        case .done, .skipped: .hexagon
        case .running: .pulsingCircle
        case .looping: .repeatPips(filled: step.passes, total: step.repeatMax ?? step.passes)
        case .needsYou: .amberDiamond
        case .failed: .redSquare
        case .pending: .hollowRing
        }
    }

    public static func shape(for run: Run) -> RunShape {
        switch run.status {
        case .needsYou: .amberDiamond
        case .failed: .redSquare
        case .stale: .hatchedRing
        case .ended: .hexagon
        case .running: run.steps.indices.contains(run.currentStep) ? shape(for: run.steps[run.currentStep]) : .pulsingCircle
        }
    }

    public static func urgencySorted(_ runs: [Run]) -> [Run] {
        runs.sorted {
            let (left, right) = (urgencyRank($0.status), urgencyRank($1.status))
            return left != right ? left < right : $0.lastAgentCallAt > $1.lastAgentCallAt
        }
    }

    public static func runningCount(chainID: UUID, in runs: [Run]) -> Int {
        runs.filter { $0.chainId == chainID && $0.isLive }.count
    }

    public static func alertCount(in runs: [Run]) -> Int {
        runs.filter { $0.status == .needsYou || $0.status == .failed }.count
    }

    public static func lastNote(_ run: Run) -> String? {
        if let endNote = run.endNote { return endNote }
        return run.steps.filter { $0.note != nil }.max { $0.updatedAt < $1.updatedAt }?.note
    }

    public static func isOpenableLink(_ link: String) -> Bool {
        link.hasPrefix("https://") || link.hasPrefix("http://") || link.hasPrefix("/")
    }

    private static func urgencyRank(_ status: Run.Status) -> Int {
        switch status {
        case .needsYou: 0
        case .failed: 1
        case .running: 2
        case .stale: 3
        case .ended: 4
        }
    }
}

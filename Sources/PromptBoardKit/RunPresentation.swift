import Foundation
import UniformTypeIdentifiers

public enum RunShape: Equatable, Sendable {
    case hexagon, pulsingCircle, repeatPips(filled: Int, total: Int), amberDiamond, redSquare, hatchedRing, hollowRing
}

public enum RunAction: Equatable, Sendable {
    case continueRun, retry, skip, end
}

public enum LinkAction: Equatable, Sendable {
    case openURL(URL), openFile(URL), openInTextEditor(URL), reveal(URL), refuse
}

public enum RunPresentation {
    private static let revealOnlyExtensions: Set<String> = [
        "terminal", "webloc", "inetloc", "fileloc", "mobileconfig", "svg", "plist", "xml", "html", "htm",
        "webarchive", "command", "tool", "app", "pkg", "dmg", "jar",
    ]
    private static let openableTypeIdentifiers: Set<String> = [
        "com.adobe.pdf", "public.png", "public.jpeg", "com.compuserve.gif", "public.heic",
    ]

    // Links come from the agent: never hand a file to a handler that could execute it.
    public static func linkAction(_ link: String) -> LinkAction {
        if link.hasPrefix("https://") || link.hasPrefix("http://") {
            return URL(string: link).map(LinkAction.openURL) ?? .refuse
        }
        guard link.hasPrefix("/") else { return .refuse }
        let url = URL(fileURLWithPath: link).resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .refuse }
        let pathExtension = url.pathExtension.lowercased()
        if isDirectory.boolValue || FileManager.default.isExecutableFile(atPath: url.path)
            || revealOnlyExtensions.contains(pathExtension) {
            return .reveal(url)
        }
        guard let type = UTType(filenameExtension: pathExtension) else { return .reveal(url) }
        if openableTypeIdentifiers.contains(type.identifier) { return .openFile(url) }
        if type.conforms(to: .text) { return .openInTextEditor(url) }
        return .reveal(url)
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

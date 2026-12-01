import Foundation

public struct RunAlert: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case needsYou, failed }

    public let runID: UUID
    public let kind: Kind
    public let title: String
    public let body: String
}

public enum RunAlerts {
    public static func newAlerts(previous: [Run], current: [Run]) -> [RunAlert] {
        let previousStatus = Dictionary(previous.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
        return current.compactMap { run in
            guard run.status != previousStatus[run.id] else { return nil }
            let kind: RunAlert.Kind
            let suffix: String
            switch run.status {
            case .needsYou: (kind, suffix) = (.needsYou, "needs you")
            case .failed: (kind, suffix) = (.failed, "failed")
            default: return nil
            }
            let folderName = URL(fileURLWithPath: run.folder).lastPathComponent
            return RunAlert(
                runID: run.id, kind: kind, title: "\(run.chainTitle) \(suffix)",
                body: "\(folderName) · \(RunPresentation.lastNote(run) ?? "")"
            )
        }
    }
}

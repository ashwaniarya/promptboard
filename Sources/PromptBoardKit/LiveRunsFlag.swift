import Foundation

public enum LiveRunsFlag {
    public static var isEnabled: Bool {
        (UserDefaults(suiteName: "com.arya.PromptBoard") ?? .standard).bool(forKey: "liveRunsEnabled")
    }
}

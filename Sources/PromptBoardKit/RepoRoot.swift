import Foundation

public enum RepoRoot {
    public static func resolve(folder: URL) -> URL {
        let start = folder.resolvingSymlinksInPath().standardized
        var current = start
        while true {
            let marker = current.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: marker.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return current }
                if let common = commonDirectory(fromGitFile: marker) { return common.deletingLastPathComponent() }
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return start }
            current = parent
        }
    }

    private static func commonDirectory(fromGitFile gitFile: URL) -> URL? {
        guard let text = try? String(contentsOf: gitFile, encoding: .utf8),
              let line = text.split(separator: "\n").first, line.hasPrefix("gitdir:") else { return nil }
        let gitDirectory = URL(
            fileURLWithPath: line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), isDirectory: true
        )
        guard let raw = try? String(contentsOf: gitDirectory.appendingPathComponent("commondir"), encoding: .utf8) else {
            return nil
        }
        let relative = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let common = relative.hasPrefix("/")
            ? URL(fileURLWithPath: relative, isDirectory: true)
            : gitDirectory.appendingPathComponent(relative, isDirectory: true)
        return common.resolvingSymlinksInPath().standardized
    }
}

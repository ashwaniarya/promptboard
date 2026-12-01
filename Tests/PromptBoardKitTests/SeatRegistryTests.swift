import Foundation
import Testing
@testable import PromptBoardKit

struct SeatRegistryTests {
    private func makeDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("SeatRegistryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func filledRegistry(now: Date) -> SeatRegistry {
        var registry = SeatRegistry()
        for name in ["a", "b", "c", "d", "e"] {
            _ = registry.claim(repoRoot: "/repo/\(name)", liveRunCount: [:], now: now)
        }
        return registry
    }

    @Test func symlinkAndWorktreeResolveToMainRoot() throws {
        let tmp = try makeDirectory()
        let main = tmp.appendingPathComponent("main")
        let worktreeMeta = main.appendingPathComponent(".git/worktrees/feat")
        try FileManager.default.createDirectory(at: worktreeMeta, withIntermediateDirectories: true)
        try "../..\n".write(to: worktreeMeta.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: main.appendingPathComponent("Sources"), withIntermediateDirectories: true)

        let worktree = tmp.appendingPathComponent("wt")
        try FileManager.default.createDirectory(at: worktree.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "gitdir: \(worktreeMeta.path)\n".write(
            to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8
        )
        let link = tmp.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: main)

        let expected = main.resolvingSymlinksInPath().path
        #expect(RepoRoot.resolve(folder: worktree.appendingPathComponent("sub")).resolvingSymlinksInPath().path == expected)
        #expect(RepoRoot.resolve(folder: link).resolvingSymlinksInPath().path == expected)
        #expect(RepoRoot.resolve(folder: main.appendingPathComponent("Sources")).resolvingSymlinksInPath().path == expected)
    }

    @Test func folderOutsideGitIsItsOwnRoot() throws {
        let tmp = try makeDirectory()
        let expected = tmp.resolvingSymlinksInPath().path
        #expect(RepoRoot.resolve(folder: tmp).resolvingSymlinksInPath().path == expected)
        let withSlash = URL(fileURLWithPath: tmp.path + "/", isDirectory: true)
        #expect(RepoRoot.resolve(folder: withSlash).resolvingSymlinksInPath().path == expected)
    }

    @Test func firstRootsFillSeatsInOrder() {
        var registry = SeatRegistry()
        let claims = (0..<5).map { registry.claim(repoRoot: "/repo/\($0)", liveRunCount: [:], now: Date()) }
        #expect(claims.map(\.seat) == [.farLeft, .left, .center, .right, .farRight])
        #expect(claims.allSatisfy { $0.share == 1 })
    }

    @Test func knownRootKeepsSeat() {
        var registry = SeatRegistry()
        let first = registry.claim(repoRoot: "/repo/a", liveRunCount: [:], now: Date(timeIntervalSince1970: 1))
        _ = registry.claim(repoRoot: "/repo/b", liveRunCount: [:], now: Date(timeIntervalSince1970: 2))
        let again = registry.claim(repoRoot: "/repo/a", liveRunCount: [:], now: Date(timeIntervalSince1970: 3))
        #expect(again.seat == first.seat)
        #expect(registry.seats.first { $0.repoRoot == "/repo/a" }?.lastUsedAt == Date(timeIntervalSince1970: 3))
    }

    @Test func sixthRootSharesLeastBusySeat() {
        var registry = filledRegistry(now: Date())
        let live: [Run.Seat: Int] = [.farLeft: 2, .left: 1, .center: 1, .right: 0, .farRight: 1]
        let claim = registry.claim(repoRoot: "/repo/f", liveRunCount: live, now: Date())
        #expect(claim.seat == .right)
        #expect(claim.share == 2)
    }

    @Test func liveSeatNeverReassigned() {
        var registry = filledRegistry(now: Date())
        let live: [Run.Seat: Int] = [.farLeft: 2, .left: 1, .center: 1, .right: 0, .farRight: 1]
        _ = registry.claim(repoRoot: "/repo/f", liveRunCount: live, now: Date())
        let owner = registry.claim(repoRoot: "/repo/d", liveRunCount: live, now: Date())
        #expect(owner.seat == .right)
        #expect(owner.share == 1)
    }
}

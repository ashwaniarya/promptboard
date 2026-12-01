import Foundation
import Testing
@testable import PromptBoardKit

private final class Stamps: @unchecked Sendable {
    private let lock = NSLock()
    private var aEndValue: ContinuousClock.Instant?
    private var bStartValue: ContinuousClock.Instant?
    var aEnd: ContinuousClock.Instant? { lock.withLock { aEndValue } }
    var bStart: ContinuousClock.Instant? { lock.withLock { bStartValue } }
    func markAEnd() { lock.withLock { aEndValue = .now } }
    func markBStart() { lock.withLock { bStartValue = .now } }
}

struct FileLockTests {
    private func makeLockURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("FileLockTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(".lock")
    }

    @Test func secondLockerWaitsForFirst() throws {
        let lockURL = makeLockURL()
        let stamps = Stamps()
        let holderEntered = DispatchSemaphore(value: 0)
        let holderDone = DispatchGroup()

        DispatchQueue.global().async(group: holderDone) {
            try? withExclusiveFileLock(at: lockURL) {
                holderEntered.signal()
                Thread.sleep(forTimeInterval: 0.2)
                stamps.markAEnd()
            }
        }
        holderEntered.wait()
        Thread.sleep(forTimeInterval: 0.05)
        try withExclusiveFileLock(at: lockURL) {
            stamps.markBStart()
        }
        holderDone.wait()

        let aEnd = try #require(stamps.aEnd)
        let bStart = try #require(stamps.bStart)
        #expect(bStart >= aEnd)
    }

    @Test func lockTimesOut() {
        let lockURL = makeLockURL()
        let holderEntered = DispatchSemaphore(value: 0)
        let holderDone = DispatchGroup()
        DispatchQueue.global().async(group: holderDone) {
            try? withExclusiveFileLock(at: lockURL) {
                holderEntered.signal()
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        holderEntered.wait()
        do {
            try withExclusiveFileLock(at: lockURL, timeout: .milliseconds(100)) {}
            Issue.record("expected lockTimeout")
        } catch LibraryRepositoryError.lockTimeout(let path) {
            #expect(path == lockURL.path)
        } catch {
            Issue.record("unexpected \(error)")
        }
        holderDone.wait()
    }
}

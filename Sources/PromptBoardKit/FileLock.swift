import Foundation

// Locks a sidecar file (stable inode) because atomic writes replace item files.
func withExclusiveFileLock<T>(at lockFileURL: URL, timeout: Duration = .seconds(5), _ body: () throws -> T) throws -> T {
    do {
        try FileManager.default.createDirectory(
            at: lockFileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
    } catch {
        throw LibraryRepositoryError.ioFailure(underlying: error)
    }
    let lockDescriptor = open(lockFileURL.path, O_CREAT | O_WRONLY | O_CLOEXEC, 0o644)
    guard lockDescriptor >= 0 else {
        throw LibraryRepositoryError.ioFailure(
            underlying: NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        )
    }
    defer { close(lockDescriptor) }

    let deadline = ContinuousClock.now.advanced(by: timeout)
    while flock(lockDescriptor, LOCK_EX | LOCK_NB) != 0 {
        guard errno == EWOULDBLOCK, ContinuousClock.now < deadline else {
            throw LibraryRepositoryError.lockTimeout(path: lockFileURL.path)
        }
        usleep(20_000)
    }
    return try body()
}

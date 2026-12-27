import Darwin
import Foundation

/// Keep the writer lock outside the directory exchanged by Restore. The OS releases the
/// descriptor on quit or crash. Unlinking a live lock file would admit a second writer.
package final class ArchiveProfileLease {
    private let descriptor: Int32

    package init(directory: URL) throws {
        let parent = directory.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let file = parent.appendingPathComponent(".\(directory.lastPathComponent).profile.lock")
        let handle = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK, 0o600)
        guard handle >= 0 else {
            throw errno == EWOULDBLOCK ? ArchiveFailure.changed : ArchiveFailure.unavailable
        }
        descriptor = handle
    }

    deinit { close(descriptor) }
}

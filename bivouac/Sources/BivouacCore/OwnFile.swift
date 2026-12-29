// The one file Bivouac keeps for itself: the remarks on plans. Its place is fixed here; nothing that is read can change it.
import Foundation

/// Several processes may hold it at once: each change reads it again and writes it under one lock, that of its folder.
public struct OwnFile: Sendable {
    let folder: String, name: String
    private let patience: Double
    public init(folder: String = NSHomeDirectory() + "/Library/Application Support/Bivouac", name: String = "remarques.json", patience: Double = 2) {
        (self.folder, self.name, self.patience) = (folder, name, patience)
    }
    var path: String { "\(folder)/\(name)" }

    enum Found: Equatable { case none, data(Data), tooLarge }
    enum Step { case leave, write(Data), setAside(as: String, then: Data) }

    /// Changes when the file does, however it does.
    struct Mark: Equatable, Sendable { var inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int }
    var mark: Mark? {
        var s = stat()
        return lstat(path, &s) == 0 ? Mark(inode: s.st_ino, size: s.st_size, seconds: s.st_mtimespec.tv_sec, nanoseconds: s.st_mtimespec.tv_nsec) : nil
    }

    /// The folder itself, held: what is read and written is in it, whatever takes its name meanwhile. A link in its place is refused.
    private func openFolder() -> Int32 { open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }

    func read(max: Int) throws -> Found {
        let dir = openFolder()
        guard dir >= 0 else { if errno == ENOENT { return .none }; throw FileError.unreadable }
        defer { close(dir) }
        return try read(in: dir, max: max)
    }

    private func read(in dir: Int32, max: Int) throws -> Found {
        // A link is not followed, and a pipe left under this name must not hang the reader.
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { if errno == ENOENT { return .none }; throw FileError.unreadable }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw FileError.unreadable }
        if s.st_size > max { return .tooLarge }
        var out = Data(count: Int(s.st_size)), got = 0
        while got < out.count {
            let n = out.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + got, $0.count - got, off_t(got)) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { throw FileError.unreadable }
            got += n
        }
        return .data(out)
    }

    /// Whole, then in place of the old one: a reader sees one or the other. Only the owner of the account can open it.
    /// Returns the name under which the old one was set aside.
    @discardableResult func change(max: Int, _ step: (Found) throws -> Step) throws -> String? {
        if mkdir(folder, 0o700) != 0, errno != EEXIST { throw FileError.unreadable }
        let lock = openFolder()
        guard lock >= 0 else { throw FileError.unreadable }
        // Closing lets the lock go, a crash too.
        defer { close(lock) }
        let end = Date().addingTimeInterval(patience)
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, Date() < end else { throw FileError.changed }
            usleep(10_000)
        }
        let data: Data, aside: String?
        switch try step(read(in: lock, max: max)) {
        case .leave: return nil
        case .write(let new): (data, aside) = (new, nil)
        case .setAside(let stem, let new): (data, aside) = (new, stem)
        }
        // One name, under the lock: what a killed process leaves is taken away by the next.
        let beside = ".\(name).tmp"
        unlinkat(lock, beside, 0)
        let fd = openat(lock, beside, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FileError.unreadable }
        defer { unlinkat(lock, beside, 0) }
        var at = 0, isWritten = fchmod(fd, 0o600) == 0
        while isWritten, at < data.count {
            let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + at, $0.count - at) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { isWritten = false } else { at += n }
        }
        isWritten = isWritten && fsync(fd) == 0
        guard close(fd) == 0, isWritten else { throw FileError.unreadable }
        var kept: String?
        if let aside {
            for n in 1...100 {
                let other = "\(aside)\(n == 1 ? "" : "-\(n)").json"
                if renameatx_np(lock, name, lock, other, UInt32(RENAME_EXCL)) == 0 { kept = other; break }
                guard errno == EEXIST else { break }
            }
            // Not set aside: not written over either.
            guard kept != nil else { throw FileError.unreadable }
        }
        guard renameat(lock, beside, lock, name) == 0 else { throw FileError.unreadable }
        return kept
    }
}

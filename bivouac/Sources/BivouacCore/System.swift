// The only doors to the disk and to other processes, small enough to be replaced in tests.
import Foundation

public enum FileError: Error, Equatable, Sendable { case missing, unreadable, tooLarge, changed }

public struct FileInfo: Sendable, Equatable {
    public var isDirectory: Bool, size: Int, inode: UInt64, modifiedMs: Double, createdMs: Double
    public init(isDirectory: Bool, size: Int, inode: UInt64, modifiedMs: Double, createdMs: Double) {
        (self.isDirectory, self.size, self.inode, self.modifiedMs, self.createdMs) = (isDirectory, size, inode, modifiedMs, createdMs)
    }
}

public struct FileEntry: Sendable, Equatable {
    public var name: String, isDirectory: Bool, isLink: Bool
    public init(name: String, isDirectory: Bool, isLink: Bool = false) { (self.name, self.isDirectory, self.isLink) = (name, isDirectory, isLink) }
}

public protocol FileAccess: Sendable {
    func info(_ path: String) throws -> FileInfo
    func list(_ path: String) throws -> [FileEntry]
    func read(_ path: String, from: Int, upTo: Int) throws -> Data
    func isExecutable(_ path: String) -> Bool
    /// Where it really is, links followed. nil: nowhere.
    func real(_ path: String) -> String?
    /// In one block, and only over a file that still holds `old`: never creates one.
    func replace(_ path: String, holding old: Data, with new: Data) throws
}

extension FileAccess {
    /// A whole small file: a larger one is an error, never a cut text.
    func whole(_ path: String, max: Int = 1_000_000) throws -> Data {
        let data = try read(path, from: 0, upTo: max + 1)
        if data.count > max { throw FileError.tooLarge }
        return data
    }
}

public enum RunResult: Sendable, Equatable { case ended(code: Int32, output: Data), timedOut, tooMuch, notStarted }

public protocol ProcessAccess: Sendable {
    func run(_ path: String, _ arguments: [String], timeout: Double) async -> RunResult
    /// "/dev/ttys004", or nil: no such process, or no terminal.
    func tty(of pid: Int32) -> String?
    /// When it started, epoch ms, or nil: no such process.
    func startedAt(_ pid: Int32) -> Double?
}

private func fileError() -> FileError { errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable }

public struct Disk: FileAccess {
    public init() {}

    public func info(_ path: String) throws -> FileInfo {
        var s = stat()
        guard stat(path, &s) == 0 else { throw fileError() }
        func ms(_ t: timespec) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6 }
        return FileInfo(isDirectory: s.st_mode & S_IFMT == S_IFDIR, size: Int(s.st_size), inode: s.st_ino, modifiedMs: ms(s.st_mtimespec), createdMs: ms(s.st_birthtimespec))
    }

    public func list(_ path: String) throws -> [FileEntry] {
        guard let dir = opendir(path) else { throw fileError() }
        defer { closedir(dir) }
        var out: [FileEntry] = []
        errno = 0
        while let e = readdir(dir) {
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(Int(e.pointee.d_namlen)), as: UTF8.self) }
            if name != ".", name != ".." { out.append(FileEntry(name: name, isDirectory: e.pointee.d_type == DT_DIR, isLink: e.pointee.d_type == DT_LNK)) }
            errno = 0
        }
        if errno != 0 { throw FileError.unreadable }
        return out
    }

    public func read(_ path: String, from: Int, upTo: Int) throws -> Data {
        // Non-blocking: a pipe left under this name must not hang the reader.
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw fileError() }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw FileError.unreadable }
        var out = Data(count: max(0, min(upTo, Int(s.st_size) - from)))
        var got = 0
        let ok = out.withUnsafeMutableBytes { buffer in
            while got < buffer.count {
                let n = pread(fd, buffer.baseAddress! + got, buffer.count - got, off_t(from + got))
                if n < 0, errno == EINTR { continue }
                if n < 0 { return false }
                if n == 0 { break }
                got += n
            }
            return true
        }
        guard ok else { throw FileError.unreadable }
        return got == out.count ? out : Data(out.prefix(got))
    }

    public func isExecutable(_ path: String) -> Bool { access(path, X_OK) == 0 && (try? info(path).isDirectory) == false }

    public func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    public func replace(_ path: String, holding old: Data, with new: Data) throws {
        var s = stat()
        guard lstat(path, &s) == 0 else { throw fileError() }
        guard s.st_mode & S_IFMT == S_IFREG else { throw FileError.unreadable }
        let folder = (path as NSString).deletingLastPathComponent
        let beside = "\(folder)/.\(UUID().uuidString).tmp"
        let fd = open(beside, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, s.st_mode & 0o777)
        guard fd >= 0 else { throw FileError.unreadable }
        defer { unlink(beside) }
        let written = new.withUnsafeBytes { buffer in
            var at = 0
            while at < buffer.count {
                let n = write(fd, buffer.baseAddress! + at, buffer.count - at)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                at += n
            }
            return true
        }
        guard close(fd) == 0, written else { throw FileError.unreadable }
        // A swap needs both files: a task deleted meanwhile does not come back.
        guard renamex_np(beside, path, UInt32(RENAME_SWAP)) == 0 else { throw fileError() }
        // What stood there was not what was read: put it back.
        if (try? read(beside, from: 0, upTo: old.count + 1)) != old {
            _ = renamex_np(beside, path, UInt32(RENAME_SWAP))
            throw FileError.changed
        }
    }
}

public struct Processes: ProcessAccess {
    public init() {}
    private static let queue = DispatchQueue(label: "bivouac.processes", qos: .utility, attributes: .concurrent)
    static let OUTPUT_MAX = 8_000_000

    public func run(_ path: String, _ arguments: [String], timeout: Double) async -> RunResult {
        await withCheckedContinuation { done in
            Self.queue.async { done.resume(returning: Self.runBlocking(path, arguments, timeout: timeout)) }
        }
    }

    /// The child leads its own group, so that it dies with whatever it started.
    static func runBlocking(_ path: String, _ arguments: [String], timeout: Double) -> RunResult {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return .notStarted }
        let (out, into) = (ends[0], ends[1])
        defer { close(out) }
        _ = fcntl(out, F_SETFL, O_NONBLOCK)
        _ = fcntl(out, F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, into, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var pid: pid_t = 0
        var argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let failed = posix_spawn(&pid, path, &actions, &attributes, &argv, environ)
        close(into)
        guard failed == 0 else { return .notStarted }

        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        func elapsed() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9 }
        var output = Data(), isClosed = false, endedAt: Double?
        var stopped: RunResult?
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            if isClosed { usleep(2_000) } else {
                var p = pollfd(fd: out, events: Int16(POLLIN), revents: 0)
                _ = poll(&p, 1, 50)
            }
            while !isClosed, output.count <= OUTPUT_MAX {
                let n = Darwin.read(out, &chunk, chunk.count)
                if n > 0 { output.append(contentsOf: chunk[0..<n]) } else if n == 0 { isClosed = true } else if errno != EINTR { break }
            }
            if output.count > OUTPUT_MAX { stopped = .tooMuch; break }
            // Seen but not reaped: its number stays its own until the group is killed.
            var info = siginfo_t()
            if endedAt == nil, waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT | WNOHANG) == 0, info.si_pid == pid { endedAt = elapsed() }
            // A grandchild may keep the pipe open: half a second, no more.
            if let endedAt, isClosed || elapsed() - endedAt > 0.5 { break }
            if elapsed() > timeout { stopped = .timedOut; break }
        }
        kill(-pid, SIGKILL)
        kill(pid, SIGKILL)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        if let stopped { return stopped }
        let signal = status & 0x7F
        return .ended(code: signal == 0 ? (status >> 8) & 0xFF : 128 + signal, output: output)
    }

    private func info(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return pid > 0 && sysctl(&name, 4, &info, &size, nil, 0) == 0 && size > 0 && info.kp_proc.p_pid == pid ? info : nil
    }

    public func startedAt(_ pid: Int32) -> Double? {
        guard let p = info(pid)?.kp_proc, Int32(p.p_stat) != SZOMB else { return nil }
        return Double(p.p_starttime.tv_sec) * 1000 + Double(p.p_starttime.tv_usec) / 1000
    }

    public func tty(of pid: Int32) -> String? {
        guard let info = info(pid), info.kp_eproc.e_tdev != -1 else { return nil }
        var buffer = [CChar](repeating: 0, count: 128)
        guard devname_r(info.kp_eproc.e_tdev, S_IFCHR, &buffer, Int32(buffer.count)) != nil else { return nil }
        let device = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return device.hasPrefix("tty") ? "/dev/\(device)" : nil
    }
}

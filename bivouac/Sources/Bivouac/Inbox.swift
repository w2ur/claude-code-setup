// The requests of the sessions. Claude Code runs `Bivouac --demande` beside its own dialog; that helper hands the request
// over a socket of this Mac, open to this user alone, and prints what comes back. No answer, no app: it prints nothing, and the terminal goes on.
import AppKit
import BivouacCore

enum Mailbox {
    static let most = 4_000_000
    static var path: String {
        ProcessInfo.processInfo.environment["BIVOUAC_DEMANDES"] ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Bivouac/demandes.sock").path
    }

    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    static func isMine(_ fd: Int32) -> Bool {
        var uid = uid_t(), gid = gid_t()
        return getpeereid(fd, &uid, &gid) == 0 && uid == getuid()
    }

    /// `limit`: for the whole of it, in seconds.
    static func write(_ data: Data, to fd: Int32, limit: Double = .infinity) -> Bool {
        var rest = data[...]
        let start = Date()
        while !rest.isEmpty {
            guard Date().timeIntervalSince(start) < limit else { return false }
            let n = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            rest = rest.dropFirst(n)
        }
        return true
    }

    /// Up to the end of the stream, or to the zero byte that ends a message. nil: an error, too much, or a message cut short.
    static func readAll(_ fd: Int32, toZero: Bool = false) -> Data? {
        var out = Data(), chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n >= 0, out.count + n <= most else { return nil }
            if n == 0 { return toZero ? nil : out }
            if toZero, let end = chunk[..<n].firstIndex(of: 0) { return out + chunk[..<end] }
            out.append(contentsOf: chunk[..<n])
        }
    }

    /// `Bivouac --demande`. Always ends with 0: a failure here must never be a decision.
    static func ask() -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        // `claude -p` shows no dialog and has nobody to wait for: a scheduled job must not be held.
        if ProcessInfo.processInfo.environment["CLAUDE_CODE_ENTRYPOINT"]?.hasPrefix("sdk") == true { return 0 }
        guard let request = readAll(STDIN_FILENO) else { return 0 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, withAddress(path, { connect(fd, $0, $1) }) == 0, isMine(fd), write(request + [0], to: fd), let answer = readAll(fd, toZero: true) else { return 0 }
        _ = write(answer, to: STDOUT_FILENO)
        return 0
    }
}

/// The icon's side: what is asked now, one request for each session.
@MainActor
final class Inbox {
    var onChange: () -> Void = {}
    private(set) var requests: [Request] = []
    private var lines: [String: Int32] = [:]
    /// Session id → when it was answered from here, until a later reading says where it stands.
    private var answeredAt: [String: Double] = [:]
    var answered: Set<String> { Set(answeredAt.keys) }
    private var listener: Int32 = -1

    var isOpen: Bool { listener >= 0 }

    /// false: sessions are then answered in their terminals.
    @discardableResult func open() -> Bool {
        let path = Mailbox.path, folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Another Bivouac answers there: it keeps it.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(probe) }
        if Mailbox.withAddress(path, { connect(probe, $0, $1) }) == 0 { return false }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0), old = umask(0o177)
        let isBound = fd >= 0 && Mailbox.withAddress(path) { bind(fd, $0, $1) } == 0
        umask(old)
        guard isBound, listen(fd, 16) == 0 else { if fd >= 0 { Darwin.close(fd) }; return false }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        listener = fd
        Thread.detachNewThread { [weak self] in
            while true {
                let line = accept(fd, nil, nil)
                if line < 0 { if errno == EBADF || errno == EINVAL { return }; if errno != EINTR, errno != ECONNABORTED { usleep(200_000) }; continue }
                _ = fcntl(line, F_SETFD, FD_CLOEXEC)
                guard Mailbox.isMine(line) else { Darwin.close(line); continue }
                var one: Int32 = 1, limit = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                // The whole request in five seconds, or none: one that hangs holds a thread, not the others.
                setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(line, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                Thread.detachNewThread {
                    let payload = Mailbox.readAll(line, toZero: true), request = payload.flatMap { requestOf($0, id: UUID().uuidString, now: epochNow()) }, session = payload.flatMap(sessionOf)
                    DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let request { self.take(request, line) } else { Darwin.close(line); if let self, let session { self.forget(session) } } } }
                }
            }
        }
        return true
    }

    func close() {
        guard listener >= 0 else { return }
        Darwin.close(listener)
        listener = -1
        unlink(Mailbox.path)
    }

    /// A session shows one dialog at a time: a new request means the one before is answered.
    private func take(_ request: Request, _ line: Int32) {
        for old in requests where old.sessionId == request.sessionId { drop(old.view.id) }
        answeredAt[request.sessionId] = nil
        requests.append(request)
        lines[request.view.id] = line
        onChange()
    }

    /// It has asked something else, to be answered in its terminal.
    private func forget(_ session: String) {
        guard let old = requests.first(where: { $0.sessionId == session }) else { return }
        drop(old.view.id)
        onChange()
    }

    func drop(_ id: String) {
        requests.removeAll { $0.view.id == id }
        if let line = lines.removeValue(forKey: id) { Darwin.close(line) }
    }

    /// The helper went away: its session was closed.
    private func isGone(_ line: Int32) -> Bool {
        var byte: UInt8 = 0
        let n = recv(line, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return n == 0 || n < 0 && errno != EAGAIN && errno != EINTR
    }

    /// Lets go of what was answered in the terminal, as a new reading shows it.
    func settle(_ sessions: [SessionView]?, readAt: Double?) {
        let over = requests.filter { r in
            lines[r.view.id].map(isGone) ?? true || (sessions != nil && readAt.map { at in isOver(r, session: sessions?.first { $0.id == r.sessionId }, readAt: at) } ?? false)
        }
        over.forEach { drop($0.view.id) }
        if sessions != nil, let readAt { answeredAt = answeredAt.filter { id, at in isStillAnswered(at: at, session: sessions?.first { $0.id == id }, readAt: readAt) } }
    }

    /// Each session that waits, with what it asks.
    func filled(_ sessions: [SessionView]?) -> [SessionView]? {
        sessions?.map { s in
            var s = s
            s.request = s.state == .waits ? requests.first { $0.sessionId == s.id }?.view : nil
            return s
        }
    }

    /// Written away from the main thread: a helper that hangs must not freeze the icon.
    func answer(_ id: String, _ answer: Answer) async -> Sent {
        guard let request = requests.first(where: { $0.view.id == id }), let line = lines[id], !isGone(line) else { drop(id); return .tooLate }
        guard let data = output(request, answer) else { return .unfit }
        requests.removeAll { $0.view.id == id }
        lines[id] = nil
        let isSent = await Task.detached { defer { Darwin.close(line) }; return Mailbox.write(data + [0], to: line, limit: 5) }.value
        if isSent { answeredAt[request.sessionId] = requests.contains { $0.sessionId == request.sessionId } ? nil : epochNow() }
        return isSent ? .sent : .tooLate
    }
}

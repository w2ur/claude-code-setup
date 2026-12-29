import Foundation
@testable import BivouacCore

let NOW = 1_800_000_000_000.0
let SID = "11111111-2222-3333-4444-555555555555"
let OTHER = "99999999-2222-3333-4444-555555555555"

func json(_ any: Any) -> Data { try! JSONSerialization.data(withJSONObject: any) }

/// A disk in memory. Folders exist through their files, or by being named.
final class FakeFiles: FileAccess, @unchecked Sendable {
    struct File { var data: Data, modifiedMs: Double, createdMs: Double, inode: UInt64 }
    private let lock = NSLock()
    private var held: [String: File] = [:]
    var folders: Set<String> = ["/h/.claude/sessions"], broken: Set<String> = [], unreadable: Set<String> = [], executables: Set<String> = ["/h/.local/bin/claude"]
    var reads: [(path: String, from: Int, count: Int)] = []
    /// Runs once, just before a replacement: another program writing at that moment.
    var beforeReplace: (() -> Void)?

    func put(_ path: String, _ data: Data, modified: Double = NOW, created: Double = NOW, inode: UInt64? = nil) {
        lock.withLock { held[path] = File(data: data, modifiedMs: modified, createdMs: created, inode: inode ?? held[path]?.inode ?? UInt64(held.count + 1)) }
    }
    func put(_ path: String, _ text: String, modified: Double = NOW, created: Double = NOW, inode: UInt64? = nil) { put(path, Data(text.utf8), modified: modified, created: created, inode: inode) }
    func remove(_ path: String) { lock.withLock { held[path] = nil } }
    func data(_ path: String) -> Data? { lock.withLock { held[path]?.data } }
    var paths: [String] { lock.withLock { held.keys.sorted() } }

    func info(_ path: String) throws -> FileInfo {
        if broken.contains(path) { throw FileError.unreadable }
        guard let f = lock.withLock({ held[path] }) else {
            guard folders.contains(path) || paths.contains(where: { $0.hasPrefix(path + "/") }) else { throw FileError.missing }
            return FileInfo(isDirectory: true, size: 0, inode: 0, modifiedMs: NOW, createdMs: NOW)
        }
        return FileInfo(isDirectory: false, size: f.data.count, inode: f.inode, modifiedMs: f.modifiedMs, createdMs: f.createdMs)
    }
    func list(_ path: String) throws -> [FileEntry] {
        if broken.contains(path) { throw FileError.unreadable }
        var out: [String: Bool] = [:]
        for p in paths + folders.map({ $0 + "/" }) where p.hasPrefix(path + "/") {
            let rest = p.dropFirst(path.count + 1).split(separator: "/", omittingEmptySubsequences: false)
            if let first = rest.first, !first.isEmpty { out[String(first)] = rest.count > 1 }
        }
        if out.isEmpty, !folders.contains(path) { throw FileError.missing }
        return out.map { FileEntry(name: $0.key, isDirectory: $0.value && links["\(path)/\($0.key)"] == nil, isLink: links["\(path)/\($0.key)"] != nil) }
    }
    func read(_ path: String, from: Int, upTo: Int) throws -> Data {
        if broken.contains(path) || unreadable.contains(path) { throw FileError.unreadable }
        guard let f = lock.withLock({ held[path] }) else { throw FileError.missing }
        let part = Data(f.data.dropFirst(from).prefix(upTo))
        lock.withLock { reads.append((path, from, part.count)) }
        return part
    }
    /// Link → where it leads.
    var links: [String: String] = [:]
    func real(_ path: String) -> String? { links[path] ?? path }
    func isExecutable(_ path: String) -> Bool { executables.contains(path) }
    func replace(_ path: String, holding old: Data, with new: Data) throws {
        beforeReplace?(); beforeReplace = nil
        guard let now = data(path) else { throw FileError.missing }
        if now != old { throw FileError.changed }
        put(path, new)
    }
}

final class FakeProcesses: ProcessAccess, @unchecked Sendable {
    var answer: RunResult
    var ttys: [Int32: String] = [:], started: [Int32: Double] = [:]
    /// The answers after the first, and what happens meanwhile.
    var next: [RunResult] = [], onSecond: (() -> Void)?
    private let lock = NSLock()
    private(set) var runs = 0
    init(_ answer: RunResult) { self.answer = answer }
    convenience init(_ rows: [[String: Any]]) { self.init(.ended(code: 0, output: json(rows))) }
    func run(_ path: String, _ arguments: [String], timeout: Double) async -> RunResult {
        lock.withLock { runs += 1; if runs > 1, !next.isEmpty { answer = next.removeFirst() } }
        if runs == 2 { onSecond?() }
        try? await Task.sleep(for: .milliseconds(20))
        return answer
    }
    func tty(of pid: Int32) -> String? { ttys[pid] }
    func startedAt(_ pid: Int32) -> Double? { started[pid] }
}

func row(_ o: [String: Any] = [:]) -> [String: Any] {
    ["sessionId": SID, "cwd": "/x/Dev", "name": "n", "kind": "interactive", "startedAt": 1].merging(o) { $1 }
}

func reader(_ files: FakeFiles, _ processes: FakeProcesses, now: Double = NOW) -> SessionsReader {
    SessionsReader(home: "/h", files: files, processes: processes, clock: { now })
}

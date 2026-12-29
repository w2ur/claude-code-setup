// `swift test` alone cannot find the test macros with the Command Line Tools: it needs
// -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
import Foundation
import Testing
@testable import BivouacCore

/// The real disk and real processes, in a folder of its own.
@Suite final class System {
    let home = NSTemporaryDirectory() + "bivouac-test-\(UUID().uuidString)"
    init() throws { for f in ["/.local/bin", "/.claude/sessions"] { try FileManager.default.createDirectory(atPath: home + f, withIntermediateDirectories: true) } }
    deinit { try? FileManager.default.removeItem(atPath: home) }

    private func script(_ body: String) throws -> String {
        let path = home + "/.local/bin/claude"
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: URL(filePath: path))
        chmod(path, 0o755)
        return path
    }
    private func isAlive(_ file: String) -> Bool {
        guard let pid = (try? String(contentsOfFile: home + "/" + file, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { Issue.record("no pid"); return true }
        for _ in 0..<50 { if kill(pid, 0) != 0 { return false }; usleep(20_000) }
        return true
    }

    @Test func aHungClaudeIsKilledWithItsChildren() async throws {
        let claude = try script("trap '' TERM\necho $$ > \(home)/one\nsleep 300 &\necho $! > \(home)/two\nwait\nsleep 300")
        let start = Date()
        #expect(await Processes().run(claude, [], timeout: 1) == .timedOut)
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(!isAlive("one") && !isAlive("two"))
    }

    @Test func aHungClaudeMakesTheReadingUnknown() async throws {
        _ = try script("exec sleep 300")
        let r = await SessionsReader(home: home, timeout: 0.5).light()
        #expect(r.sessions == nil && r.overall(now: epochNow()) == .unknown)
    }

    @Test func anAnswerIsReadWholeAndItsCodeKept() async throws {
        let claude = try script("[ \"$1 $2 $3\" = 'agents --json --all' ] || exit 9\nprintf '['; i=0; while [ $i -lt 3000 ]; do printf '{\"sessionId\":\"%s\",\"status\":\"idle\"},' \"aaaaaaaa-$i\"; i=$((i+1)); done; printf '{\"sessionId\":\"z\",\"status\":\"busy\"}]'")
        #expect(await SessionsReader(home: home).light().sessions?.count == 3001)
        #expect(await Processes().run(claude, [], timeout: 5) == .ended(code: 9, output: Data()))
        #expect(await Processes().run(home + "/nothing", [], timeout: 5) == .notStarted)
    }

    @Test func aChildThatKeepsThePipeDoesNotHoldTheReading() async throws {
        let claude = try script("sleep 300 &\necho $! > \(home)/two\nprintf '[]'")
        let start = Date()
        #expect(await Processes().run(claude, [], timeout: 10) == .ended(code: 0, output: Data("[]".utf8)))
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(!isAlive("two"))
    }

    @Test func anEndlessAnswerIsCut() async throws {
        let claude = try script("exec yes")
        #expect(await Processes().run(claude, [], timeout: 20) == .tooMuch)
    }

    @Test func aReplacementNeedsTheFileAndWhatItHeld() throws {
        let disk = Disk(), path = home + "/t.json"
        #expect(throws: FileError.missing) { try disk.replace(path, holding: Data("a".utf8), with: Data("b".utf8)) }
        try Data("a".utf8).write(to: URL(filePath: path))
        chmod(path, 0o600)
        #expect(throws: FileError.changed) { try disk.replace(path, holding: Data("x".utf8), with: Data("b".utf8)) }
        #expect(try disk.whole(path) == Data("a".utf8))
        try disk.replace(path, holding: Data("a".utf8), with: Data("b".utf8))
        #expect(try disk.whole(path) == Data("b".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        #expect(try disk.list(home).map(\.name).sorted() == [".claude", ".local", "t.json"])
    }

    @Test func theDiskTellsAbsentFromUnreadable() throws {
        let disk = Disk(), path = home + "/closed"
        #expect(throws: FileError.missing) { try disk.list(path) }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        chmod(path, 0)
        defer { chmod(path, 0o700) }
        #expect(throws: FileError.unreadable) { try disk.list(path) }
        mkfifo(home + "/pipe", 0o600)
        #expect(throws: FileError.unreadable) { try disk.read(home + "/pipe", from: 0, upTo: 9) }
        try Data("0123456789".utf8).write(to: URL(filePath: home + "/f"))
        #expect(try disk.read(home + "/f", from: 4, upTo: 3) == Data("456".utf8))
        #expect(throws: FileError.tooLarge) { try disk.whole(home + "/f", max: 9) }
    }

    @Test func theStartOfAProcess() throws {
        let before = epochNow(), p = Process()
        p.executableURL = URL(filePath: "/bin/sleep")
        p.arguments = ["30"]
        try p.run()
        #expect(try abs(#require(Processes().startedAt(p.processIdentifier)) - before) < 5_000)
        p.terminate()
        p.waitUntilExit()
        #expect(Processes().startedAt(p.processIdentifier) == nil)
        // Over but not yet reaped by its parent: over.
        var pid: pid_t = 0, argv: [UnsafeMutablePointer<CChar>?] = [strdup("true"), nil], info = siginfo_t()
        defer { free(argv[0]) }
        try #require(posix_spawn(&pid, "/usr/bin/true", nil, nil, &argv, nil) == 0)
        waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT)
        #expect(Processes().startedAt(pid) == nil)
        waitpid(pid, nil, 0)
    }

    @Test func theTerminalOfAProcess() async throws {
        #expect(Processes().tty(of: 1) == nil)
        #expect(Processes().tty(of: 999_999) == nil)
        // `script` gives its child a terminal; `tty` there says which.
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/script")
        p.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "tty > \(home)/tty; echo $$ > \(home)/pid; sleep 30"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        defer { p.terminate() }
        func said(_ f: String) -> String? { (try? String(contentsOfFile: home + "/" + f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
        for _ in 0..<100 where said("pid")?.isEmpty != false { try await Task.sleep(for: .milliseconds(30)) }
        #expect(Processes().tty(of: Int32(said("pid") ?? "") ?? 0) == said("tty"))
    }
}

import Foundation
import Testing
@testable import BivouacCore

struct PreferencesTests {
    private func kept(_ any: Any) -> Preferences { Preferences(saved: json(any), landscape: "namibie", isSilent: true) }

    @Test func untouchedNothingChanges() {
        let p = Preferences(saved: nil, landscape: nil, isSilent: false)
        #expect(p == Preferences() && p.landscape == .bardenas && p.look == .system && p.textSize.factor == 1 && p.isInDock && p.shortcut.words == "⌃⌥B")
        #expect(p.hasAlerts && p.alertTime.seconds == 8 && !p.quiet.isOn && p.claude == nil && p.folders == Folders(projects: "Dev", read: [".claude", "Dev"]))
    }

    @Test func choicesFromBeforeTheWindowAreKept() {
        let old = Preferences(saved: nil, landscape: "namibie", isSilent: true)
        #expect(old.landscape == .namibie && !old.hasAlerts)
        #expect(Preferences(saved: Data("{".utf8), landscape: "namibie", isSilent: true) == old)
        // Once saved, the old ones no longer count.
        #expect(kept([String: Any]()) == Preferences())
    }

    @Test func aChoiceComesBackAsItWas() throws {
        var p = Preferences()
        (p.landscape, p.look, p.textSize, p.isInDock, p.hasAlerts, p.alertTime) = (.namibie, .dark, .larger, false, false, .untilAnswered)
        p.shortcut = Shortcut(code: 49, modifiers: Shortcut.command | Shortcut.shift, key: "Espace")
        (p.quiet, p.claude, p.folders) = (QuietHours(isOn: true, from: 60, to: 90), "/opt/claude", Folders(projects: "Code/moi", read: ["Notes"]))
        #expect(Preferences(saved: try JSONEncoder().encode(p), landscape: nil, isSilent: false) == p)
    }

    @Test func oneNotUnderstoodTakesNoOtherWithIt() {
        let p = kept(["look": "mauve", "textSize": 4, "alertTime": "long", "landscape": "lune", "claude": "claude", "quiet": ["isOn": true, "from": 9_999, "to": 0],
                      "shortcut": ["code": 8, "modifiers": 256, "key": "C"], "folders": ["projects": "../ailleurs", "read": ["/etc", ".ssh", "Notes", "Notes/a", "a//b", "a/../b", ".claude"]]] as [String: Any])
        #expect(p.look == .system && p.textSize == .normal && p.alertTime == .long && p.landscape == .bardenas && p.claude == nil && p.quiet == QuietHours() && p.shortcut == .usual)
        #expect(p.folders == Folders(projects: "Dev", read: ["Notes", ".claude"]))
    }

    @Test func quietHoursGoOverMidnight() {
        func quiet(_ from: Int, _ to: Int, at m: Int, on: Bool = true) -> Bool { QuietHours(isOn: on, from: from, to: to).holds(at: m) }
        #expect(quiet(1380, 480, at: 1380) && quiet(1380, 480, at: 0) && quiet(1380, 480, at: 479) && !quiet(1380, 480, at: 480) && !quiet(1380, 480, at: 1379))
        #expect(quiet(60, 120, at: 60) && !quiet(60, 120, at: 120) && !quiet(60, 120, at: 0))
        #expect(!quiet(60, 60, at: 60) && !quiet(0, 1439, at: 5, on: false))
    }

    @Test func aShortcutLeavesTheOthersTheirKeys() {
        func safe(_ m: UInt32, _ key: String = "B") -> Bool { Shortcut(code: 1, modifiers: m, key: key).isSafe }
        #expect(safe(Shortcut.control | Shortcut.option) && safe(Shortcut.command | Shortcut.shift, "Espace"))
        #expect(!safe(Shortcut.command) && !safe(Shortcut.option | Shortcut.shift) && !safe(0) && !safe(Shortcut.control | Shortcut.option, "") && !safe(Shortcut.control | Shortcut.option, "\u{F704}") && !safe(Shortcut.control | Shortcut.option, " "))
    }

    @Test func foldersStayUnderHomeAndApart() throws {
        func said(_ path: String) -> String? { do { return try folderChosen(path, home: "/h") } catch { return nil } }
        #expect(said("/h/Notes/a") == "Notes/a" && said("/h/.claude") == ".claude")
        for path in ["/h", "/", "/etc", "/hh/a", "/h/.ssh", "/h/a/.b", "/h/.claude/plans"] { #expect(said(path) == nil, "\(path)") }
        var f = Folders.usual
        #expect(f.canRead("Notes") == nil && f.canRead("Devenir") == nil && f.canRead("Dev") != nil && f.canRead("Dev/a") != nil)
        #expect(f.canRead("dev") != nil && f.move(projects: "Code/moi") == nil); #expect(f == Folders(projects: "Code/moi", read: [".claude", "Code/moi"]) && f.canRead("Code") != nil)
        f = Folders(projects: "Dev", read: ["Dev", "Code"]); #expect(f.move(projects: "Code/moi") == nil && f == Folders(projects: "Code/moi", read: ["Dev", "Code"]))
        // Regression of the first review: a folder left the list without a word.
        f = Folders(projects: "Dev", read: ["Dev", "Code/a"]); #expect(f.move(projects: "Code") != nil && f == Folders(projects: "Code", read: ["Dev", "Code/a"]))
        #expect(f.move(projects: "Autre") != nil && f.projects == "Autre" && f.read == ["Dev", "Code/a"] && f.move(projects: "Dev/x") == nil)
        f = Folders(projects: "Dev", read: [".claude"]); #expect(f.move(projects: "Code") != nil && f.read == [".claude"])
        f = .usual; #expect(f.move(projects: "Dev/essais") == nil); #expect(f == Folders(projects: "Dev/essais", read: [".claude", "Dev/essais"]))
    }

    @Test func theCommandChosenIsTheOnlyOne() {
        let there: Set<String> = ["/h/.local/bin/claude", "/usr/local/bin/claude"]
        #expect(claudePath(chosen: nil, home: "/h", isExecutable: there.contains) == "/h/.local/bin/claude")
        #expect(claudePath(chosen: "/opt/claude", home: "/h", isExecutable: there.contains) == nil)
        #expect(isShellSafe("/opt/a-b_c.d/claude") && !isShellSafe("/opt/a b") && !isShellSafe("/opt/a;b") && !isShellSafe("/opt/$a") && !isShellSafe("claude") && !isShellSafe("/opt/a\nb"))
        #expect(claudeVersion(Data("2.1.357 (Claude Code)\n".utf8)) == "2.1.357" && claudeVersion(Data("zsh 5.9".utf8)) == nil && claudeVersion(Data()) == nil)
    }

    @Test func theHookIsReadAsClaudeCodeReadsIt() throws {
        let helper = "/h/Applications/Bivouac.app/Contents/MacOS/Bivouac"
        func state(_ any: Any) -> HookState { hookState(json(any), helper: helper, home: "/h") }
        func with(_ command: String, _ matcher: String? = "*") -> [String: Any] {
            var group: [String: Any] = ["hooks": [["type": "command", "command": command]]]; group["matcher"] = matcher
            return ["hooks": ["PermissionRequest": [["matcher": "Bash", "hooks": [["type": "command", "command": "other"]]], group]]]
        }
        #expect(state(with("$HOME/Applications/Bivouac.app/Contents/MacOS/Bivouac --demande")) == .connected)
        #expect(state(with("\"\(helper)\" --demande", nil)) == .connected && state(with("\(helper) --demande", "Bash")) == .partly)
        #expect(state(with("/elsewhere/Bivouac --demande")) == .absent && state([String: Any]()) == .absent && hookState(nil, helper: helper, home: "/h") == .absent)
        #expect(hookState(Data("{,".utf8), helper: helper, home: "/h") == .unreadable && state(["hooks": ["PermissionRequest": "x"]]) == .unreadable)
        var off = with("\(helper) --demande"); off["disableAllHooks"] = true; #expect(state(off) == .off)
        // The two files written out in INSTALL.md, for a helper installed as it says.
        let page = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../INSTALL.md").standardizedFileURL, encoding: .utf8)
        let files = page.matches(of: /```json\n([^`]*)```/).map { String($0.1) }
        // Two to add the hook, and the second once the hook is taken out.
        #expect(files.map { hookState(Data($0.utf8), helper: helper, home: "/h") } == [.connected, .connected, .absent])
        var second = try #require(jsonObject(Data(files[1].utf8))), hooks = try #require(second["hooks"] as? [String: Any])
        hooks["PermissionRequest"] = nil; second["hooks"] = hooks
        #expect(second as NSDictionary == jsonObject(Data(files[2].utf8)).map { $0 as NSDictionary })
        // What is copied is what is recognised.
        #expect(hookState(Data("{ \(hookSnippet(helper: helper, home: "/h")) }".utf8), helper: helper, home: "/h") == .connected)
    }

    private func hook(_ text: String) -> HookState { hookState(Data(text.utf8), helper: "/h/B", home: "/h") }
    private let HOOK = #""PermissionRequest": [{ "hooks": [{ "type": "command", "command": "/h/B --demande" }] }]"#

    /// Regression: « Branché » was said of a file Claude Code refuses whole. Apple's reader lets a last comma pass.
    @Test func aCommaTooManyIsNotConnected() {
        #expect(hook("{ \"hooks\": { \(HOOK) } }") == .connected)
        for bad in ["{ \"hooks\": { \(HOOK), } }", "{ \"hooks\": { \(HOOK) }, }", "{ \"hooks\": { \(HOOK) }, \"a\": [1, ] }", "{ \"hooks\": { \(HOOK) }, \"a\": [1,\n] }"] { #expect(hook(bad) == .unreadable, "\(bad)") }
        // Text that only looks like it.
        #expect(hook(#"{ "a": ",}", "b\",]": "\\", "c": [{}, [], -1.5e3, null], "hooks": { \#(HOOK) } }"#) == .connected)
    }

    /// Regression: Apple's reader keeps the first of two equal keys, Claude Code the last.
    @Test func aKeyWrittenTwiceIsNotConnected() {
        for bad in ["{ \"hooks\": { \(HOOK) }, \"hooks\": {} }", "{ \"hooks\": { \(HOOK), \"PermissionRequest\": [] } }", #"{ "hooks": { \#(HOOK) }, "\u0068ooks": {} }"#,
                    #"{ "hooks": { "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "/h/B --demande", "command": "other" }] }] } }"#] { #expect(hook(bad) == .unreadable, "\(bad)") }
        // The same key in two places is two keys.
        #expect(hook("{ \"a\": { \"hooks\": 1 }, \"b\": [{ \"x\": 1 }, { \"x\": 1 }], \"hooks\": { \(HOOK) } }") == .connected)
    }

    // MARK: Other folders, in the readers

    @Test func documentsComeFromTheFoldersChosen() async {
        let files = FakeFiles()
        for p in ["/h/Dev/atlas/README.md", "/h/Code/moi/phare/README.md", "/h/Code/moi/phare/data/2020/x.md", "/h/Notes/mer/loin/a.md", "/h/.claude/plans/p.md", "/h/Autre/b.md"] { files.put(p, "# \(p)") }
        let r = DocumentsReader(home: "/h", files: files, clock: { NOW })
        #expect(await r.list("").total == 2)
        await r.use(Folders(projects: "Code/moi", read: ["Code/moi", "Notes"]))
        let all = await r.list("x.md"), recent = await r.list("")
        #expect(all.total == 3 && all.found == 1 && all.unread == [])
        #expect(Set(recent.rows.map(\.id)) == ["Code/moi/phare/README.md", "Notes/mer/loin/a.md"])
        #expect(recent.rows.first { $0.id.hasPrefix("Code") }?.place == "phare" && recent.rows.first { $0.id.hasPrefix("Notes") }?.place == "Notes, mer/loin")
        // The folders let go are closed, even to a page asked for by name.
        for id in ["Dev/atlas/README.md", ".claude/plans/p.md", "Autre/b.md"] { #expect(await r.page(id).text == nil, "\(id)") }
        #expect(await r.page("Notes/mer/loin/a.md").text != nil)
    }

    @Test func aFolderChosenThenGoneIsSaid() async {
        let r = DocumentsReader(home: "/h", files: FakeFiles(), clock: { NOW })
        await r.use(Folders(projects: "Dev", read: ["Dev", "Clé/Notes"]))
        #expect(await r.list("").unread == ["Notes"])
    }

    /// Regression of the first review: listed, and then no page of it would open.
    @Test func aFolderRenamedOrNoLongerOneIsSaid() async {
        let files = FakeFiles()
        files.put("/h/Notes/a.md", "a"); files.links["/h/Notes"] = "/h/notes"; files.put("/h/Cartes", "a file now")
        let r = DocumentsReader(home: "/h", files: files, clock: { NOW })
        await r.use(Folders(projects: "Dev", read: ["Notes", "Cartes"]))
        let all = await r.list("")
        #expect(all.unread == ["Notes", "Cartes"] && all.total == 0)
    }

    @Test func theMemoryStaysWhenItsSettingsAreNotRead() async {
        let files = FakeFiles()
        files.put("/h/.claude/projects/-h-Code-moi-phare/memory/n.md", "# N")
        let r = DocumentsReader(home: "/h", files: files, clock: { NOW })
        await r.use(Folders(projects: "Code/moi", read: ["Notes"]))
        #expect(await r.memory("").notes.map(\.place) == ["phare"])
    }

    @Test func aTaskStartsInTheProjectsFolder() async {
        let files = FakeFiles()
        files.put("/h/.claude/state/tasks/t-1.json", json(["id": "t-1", "text": "x", "who": "owner", "status": "open", "project": "phare", "addedAt": NOW] as [String: Any]))
        files.put("/h/Code/phare/README.md", ""); files.put("/h/Dev/autre/README.md", "")
        let r = sessions(files)
        let before = await r.start("t-1")
        await r.use(claude: nil, projects: "Code")
        let after = await r.start("t-1")
        #expect(before == .none("le dossier de cette tâche n'est pas connu, choisis-le") && after == .session(task: "t-1", folder: "/h/Code/phare"))
    }

    @Test func aCommandChosenThenGoneIsUnknownNotReplaced() async {
        let r = sessions(FakeFiles())
        await r.use(claude: "/opt/claude", projects: "Dev")
        let s = await r.light()
        #expect(s.sessions == nil && s.unknownWhy == "la commande claude choisie est introuvable")
        #expect(await r.claude() == nil)
    }

    private func sessions(_ files: FakeFiles) -> SessionsReader { SessionsReader(home: "/h", files: files, processes: FakeProcesses([]), clock: { NOW }) }
}

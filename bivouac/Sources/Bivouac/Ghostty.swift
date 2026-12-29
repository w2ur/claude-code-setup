// Going to a session's terminal. AppleScript, on its own queue: the first call can wait for a permission.
import AppKit
import BivouacCore

enum Ghostty {
    static let bundle = "com.mitchellh.ghostty"
    private static let queue = DispatchQueue(label: "paris.revah.bivouac.ghostty", qos: .userInitiated)
    /// Attaches just opened: a double click must not open two windows. Only touched on `queue`.
    nonisolated(unsafe) private static var opened: [String: Date] = [:]

    /// nil when it went there, otherwise what to tell the person.
    static func go(to destination: Target, claude: String?) async -> String? {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: work(destination, claude)) }
        }
    }

    private static func work(_ destination: Target, _ claude: String?) -> String? {
        switch destination {
        case .none(let why): return why.prefix(1).uppercased() + why.dropFirst() + "."
        case .terminal(let tty):
            guard isTTY(tty) else { return "Le terminal de cette session n’est pas reconnu." }
            if let refusal = permission() { return refusal }
            return focus(tty)
        case .attach(let id):
            guard isSessionID(id) else { return "L’identifiant de cette session n’est pas reconnu." }
            if let refusal = permission() { return refusal }
            // Already attached somewhere in Ghostty: go there. In another app's terminal, open one here.
            if let tty = ttyAttached(to: id, in: processes()), focus(tty) == nil { return nil }
            if let at = opened[id], Date().timeIntervalSince(at) < 5 { return nil }
            guard let claude, isShellSafe(claude) else { return claudeRefusal(claude) }
            let (_, error) = call("attachin", ["\(claude) attach \(id)", NSHomeDirectory()])
            if error == nil { opened[id] = Date() }
            return error
        }
    }

    private static func claudeRefusal(_ claude: String?) -> String {
        claude == nil ? "La commande claude est introuvable. Son fichier se choisit dans les Réglages de Bivouac." : "Le chemin de la commande claude contient des caractères non pris en charge."
    }

    /// Ghostty hands this text to a shell. Nothing from outside is in it but the task's id, letters, digits and dashes: Claude
    /// reads the task in its file. A login shell, because hooks and tools need the owner's PATH, which an app started by the Dock lacks.
    static func startCommand(claude: String, task: String) -> String? {
        guard isTaskId(task) else { return nil }
        let prompt = "Tâche \(task) de ma liste. Lis son texte dans ~/.claude/state/tasks/\(task).json, dis-moi en deux phrases ce que tu en comprends et par quoi tu proposes de commencer, puis attends ma réponse."
        return "/bin/zsh -lic \"exec \(claude) '\(prompt)'\""
    }

    /// nil when a new session was opened, otherwise what to tell the person.
    static func start(_ start: Start, claude: String?) async -> String? {
        await withCheckedContinuation { done in
            queue.async {
                switch start {
                case .none(let why): done.resume(returning: why.prefix(1).uppercased() + why.dropFirst() + ".")
                case .session(let task, let folder): done.resume(returning: open(task, in: folder, claude))
                }
            }
        }
    }

    private static func open(_ task: String, in folder: String, _ claude: String?) -> String? {
        guard let claude, isShellSafe(claude) else { return claudeRefusal(claude) }
        guard let command = startCommand(claude: claude, task: task) else { return "L’identifiant de cette tâche n’est pas reconnu." }
        if let refusal = permission() { return refusal }
        if let at = opened[task], Date().timeIntervalSince(at) < 5 { return nil }
        let (_, error) = call("attachin", [command, folder])
        if error == nil { opened[task] = Date() }
        return error
    }

    /// Whether this session's terminal is the one in front of the owner. Never asks for the permission, and says no when it cannot tell.
    @MainActor static func isInFront(_ destination: Target) async -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle else { return false }
        return await withCheckedContinuation { done in
            queue.async {
                let tty: String? = switch destination {
                case .terminal(let tty): tty
                case .attach(let id): ttyAttached(to: id, in: processes())
                case .none: nil
                }
                done.resume(returning: tty != nil && permission(asking: false) == nil && call("infront", []).0 == tty)
            }
        }
    }

    private static func focus(_ tty: String) -> String? {
        let (answer, error) = call("goto", [tty])
        if let error { return error }
        return answer == "ok" ? nil : "Aucun terminal Ghostty ouvert pour cette session. Elle tourne peut-être dans une autre app."
    }

    // MARK: Checks

    static func isTTY(_ s: String) -> Bool { s.wholeMatch(of: /\/dev\/ttys[0-9]{3,5}/) != nil }

    /// The eight characters `claude agents` prints, or the whole identifier. Never a piece of a name.
    static func isSessionID(_ s: String) -> Bool { s.wholeMatch(of: /[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?/) != nil }

    /// From the lines of `ps -o tty=,args=`: the terminal that runs `claude attach <id>`.
    static func ttyAttached(to id: String, in lines: [Substring]) -> String? {
        for line in lines {
            let words = line.split(separator: " ")
            guard words.count >= 4, let i = words.firstIndex(of: "attach"), i >= 2, i + 1 < words.count else { continue }
            let other = words[i + 1]
            guard words[i - 1].split(separator: "/").last == "claude", isSessionID(String(other)), other.hasPrefix(id) || id.hasPrefix(other) else { continue }
            let tty = "/dev/" + words[0]
            if isTTY(tty) { return tty }
        }
        return nil
    }

    private static func processes() -> [Substring] {
        let ps = Process(), out = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axww", "-o", "tty=,args="]
        ps.standardOutput = out
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
    }

    // MARK: AppleScript

    /// Asked before any script, so that a script never starts Ghostty nor times out behind the system's question.
    private static func permission(asking: Bool = true) -> String? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else { return message(-600) }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let desc = target.aeDesc else { return message(-600) }
        let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), asking)
        return status == noErr ? nil : message(Int(status))
    }

    static func message(_ code: Int) -> String {
        switch code {
        case -600: "Ghostty n’est pas ouvert."
        case -1743, -1744: "macOS refuse à Bivouac l’accès à Ghostty. À autoriser dans Réglages Système, Confidentialité et sécurité, Automatisation."
        case -1712: "Ghostty n’a pas répondu en 10 secondes."
        default: "Ghostty a refusé la demande (erreur \(code))."
        }
    }

    // Values travel as arguments of a handler, never inside the text of the script.
    private static let script = """
    on goto(wanted)
        with timeout of 10 seconds
            tell application id "\(bundle)"
                set found to (every terminal whose tty is wanted)
                if found is {} then return "absent"
                focus (item 1 of found)
                activate
                return "ok"
            end tell
        end timeout
    end goto
    on infront()
        with timeout of 2 seconds
            tell application id "\(bundle)" to return tty of focused terminal of selected tab of front window
        end timeout
    end infront
    on attachin(theCommand, theFolder)
        with timeout of 10 seconds
            tell application id "\(bundle)"
                set c to new surface configuration
                set command of c to theCommand
                set initial working directory of c to theFolder
                if (count of windows) > 0 then
                    new tab in front window with configuration c
                else
                    new window with configuration c
                end if
                activate
                return "ok"
            end tell
        end timeout
    end attachin
    """

    /// Compiled once: each compilation loads Ghostty's dictionary again. Only touched on `queue`.
    nonisolated(unsafe) private static var compiled = NSAppleScript(source: script)

    private static func call(_ handler: String, _ arguments: [String]) -> (String?, String?) {
        func code(_ s: StaticString) -> UInt32 { s.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } } }
        let list = NSAppleEventDescriptor.list()
        for (i, a) in arguments.enumerated() { list.insert(NSAppleEventDescriptor(string: a), at: i + 1) }
        let event = NSAppleEventDescriptor(eventClass: code("ascr"), eventID: code("psbr"), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: handler), forKeyword: code("snam"))
        event.setParam(list, forKeyword: code("----"))
        var error: NSDictionary?
        var answer = compiled?.executeAppleEvent(event, error: &error)
        // Ghostty was restarted since: the compiled script still points at the old one, and nothing was delivered.
        if let code = error?[NSAppleScript.errorNumber] as? Int, code == -600 || code == -609 {
            error = nil
            compiled = NSAppleScript(source: script)
            answer = compiled?.executeAppleEvent(event, error: &error)
        }
        if let error { return (nil, message(error[NSAppleScript.errorNumber] as? Int ?? 0)) }
        return (answer?.stringValue, nil)
    }
}

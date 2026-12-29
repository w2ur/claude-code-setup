// What the owner chose in the Réglages window. Untouched, everything is as it was before there was one. Pure.
import Foundation

public enum Look: String, Codable, Sendable, CaseIterable { case system, light, dark }
public enum TextSize: String, Codable, Sendable, CaseIterable {
    case normal, large, larger
    public var factor: Double { switch self { case .normal: 1; case .large: 1.15; case .larger: 1.32 } }
}
/// nil seconds: until the session no longer waits.
public enum AlertTime: String, Codable, Sendable, CaseIterable {
    case short, usual, long, untilAnswered
    public var seconds: Int? { switch self { case .short: 5; case .usual: 8; case .long: 15; case .untilAnswered: nil } }
}

/// The keys that show and hide the window, anywhere on this Mac. `modifiers` are Carbon's.
public struct Shortcut: Codable, Sendable, Equatable {
    public static let command: UInt32 = 1 << 8, shift: UInt32 = 1 << 9, option: UInt32 = 1 << 11, control: UInt32 = 1 << 12
    public static let usual = Shortcut(code: 11, modifiers: control | option, key: "B")
    public var code: UInt32, modifiers: UInt32, key: String
    public init(code: UInt32, modifiers: UInt32, key: String) { (self.code, self.modifiers, self.key) = (code, modifiers, key) }

    public var words: String {
        [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")].filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }
    /// It is taken from every other app: one modifier alone would steal ⌘C, or the accents typed with ⌥.
    public var isSafe: Bool {
        modifiers & (Self.control | Self.command) != 0 && modifiers.nonzeroBitCount > 1 && !key.isEmpty && key.count <= 7 && key.unicodeScalars.allSatisfy { !$0.properties.isWhitespace && $0.properties.generalCategory != .control && $0.properties.generalCategory != .privateUse }
    }
}

/// No alert between these two minutes of the day. The tent still lights up.
public struct QuietHours: Codable, Sendable, Equatable {
    public var isOn: Bool, from: Int, to: Int
    public init(isOn: Bool = false, from: Int = 23 * 60, to: Int = 8 * 60) { (self.isOn, self.from, self.to) = (isOn, from, to) }
    /// The same hour twice is no span at all.
    public func holds(at minute: Int) -> Bool {
        guard isOn, from != to else { return false }
        return from < to ? (from..<to).contains(minute) : minute >= from || minute < to
    }
}

/// Folders named from the home folder: « Dev », « Dev/essais ».
public struct Folders: Codable, Sendable, Equatable {
    public static let claude = ".claude", usual = Folders(projects: "Dev", read: [claude, "Dev"])
    /// Where a task's session starts, and what names a project.
    public var projects: String
    /// Where documents are looked for.
    public var read: [String]
    public init(projects: String, read: [String]) { (self.projects, self.read) = (projects, read) }

    /// The projects' folder is read as documents: the new one takes its place there. When it cannot, what is read stays, and why is told.
    public mutating func move(projects new: String) -> String? {
        defer { projects = new }
        var why: String? = "Les documents de ~/\(new) ne sont pas lus : ce dossier n’est pas dans cette liste."
        if new != projects, let i = read.firstIndex(of: projects) {
            why = canRead(new, besides: projects)
            if why == nil { read[i] = new }
        }
        return read.contains { (new + "/").hasPrefix($0 + "/") } ? nil : why
    }

    /// nil: it can be added. Otherwise why not, in French.
    public func canRead(_ folder: String, besides gone: String? = nil) -> String? {
        // The disk takes « Notes » and « notes » for one.
        let new = folder.lowercased()
        for old in read where old != gone {
            let held = old.lowercased()
            if held == new { return "Ce dossier est déjà lu." }
            if new.hasPrefix(held + "/") { return "Ce dossier est déjà lu, dans ~/\(old)." }
            if held.hasPrefix(new + "/") { return "Ce dossier contient ~/\(old), déjà lu. Retire d’abord celui-ci." }
        }
        return nil
    }

    func isValid(_ f: String) -> Bool {
        let parts = f.split(separator: "/", omittingEmptySubsequences: false)
        return f == Self.claude || !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }
    /// What is kept of a choice read back: nothing outside the home folder, nothing hidden, nothing twice.
    var checked: Folders {
        var good = Folders(projects: projects != Self.claude && isValid(projects) ? projects : Self.usual.projects, read: [])
        for f in read where isValid(f) && good.canRead(f) == nil { good.read.append(f) }
        return good
    }
}

/// `path` from the home folder, both real. An error says in French why it cannot be a folder of Bivouac.
public struct Refusal: Error, Equatable { public var why: String; public init(_ why: String) { self.why = why } }
public func folderChosen(_ path: String, home: String) throws(Refusal) -> String {
    guard path.hasPrefix(home + "/") else { throw Refusal(path == home ? "Ton dossier personnel entier est trop grand. Choisis un dossier dedans." : "Bivouac ne lit que des dossiers de ton dossier personnel.") }
    let f = String(path.dropFirst(home.count + 1))
    guard Folders.usual.isValid(f) else { throw Refusal("Bivouac ne lit pas les dossiers cachés, sauf ~/.claude.") }
    return f
}

public struct Preferences: Codable, Sendable, Equatable {
    public var landscape = Landscape.bardenas, look = Look.system, textSize = TextSize.normal
    public var isInDock = true, shortcut = Shortcut.usual
    public var hasAlerts = true, alertTime = AlertTime.usual, quiet = QuietHours()
    /// nil: looked for in the usual places.
    public var claude: String?
    public var folders = Folders.usual
    public init() {}

    /// Each on its own: one that cannot be read is as if it had never been chosen, and takes no other with it.
    public init(from decoder: any Decoder) throws {
        self.init()
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        func read<T: Decodable>(_ key: CodingKeys, _ to: inout T) { if let v = try? c.decode(T.self, forKey: key) { to = v } }
        read(.landscape, &landscape); read(.look, &look); read(.textSize, &textSize); read(.isInDock, &isInDock); read(.shortcut, &shortcut)
        read(.hasAlerts, &hasAlerts); read(.alertTime, &alertTime); read(.quiet, &quiet); read(.folders, &folders)
        claude = (try? c.decodeIfPresent(String.self, forKey: .claude)).flatMap { $0 }.flatMap { $0.hasPrefix("/") ? $0 : nil }
        if !shortcut.isSafe { shortcut = .usual }
        if !((0..<1440).contains(quiet.from) && (0..<1440).contains(quiet.to)) { quiet = QuietHours() }
        folders = folders.checked
    }

    /// `landscape` and `isSilent`: from before the Réglages window.
    public init(saved: Data?, landscape: String?, isSilent: Bool) {
        if let saved, let kept = try? JSONDecoder().decode(Preferences.self, from: saved) { self = kept; return }
        self.init()
        self.landscape = Landscape(saved: landscape)
        hasAlerts = !isSilent
    }
}

// MARK: The claude command

/// The one chosen, and no other in its place; else the first of the usual places. nil: none there.
public func claudePath(chosen: String?, home: String, isExecutable: (String) -> Bool) -> String? {
    (chosen.map { [$0] } ?? ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]).first(where: isExecutable)
}
/// Its path is handed to a shell as it is.
public func isShellSafe(_ path: String) -> Bool { path.hasPrefix("/") && path.wholeMatch(of: /[A-Za-z0-9\/._-]+/) != nil }
/// « 2.1.357 (Claude Code) » → « 2.1.357 ». nil: something else answered.
public func claudeVersion(_ said: Data) -> String? {
    String(decoding: said.prefix(200), as: UTF8.self).firstMatch(of: /^\s*(\d+\.\d+\.\d+\S*) \(Claude Code\)/).map { String($0.1) }
}

// MARK: The hook

/// Whether Claude Code calls the helper beside its dialogs. Only read: Bivouac never writes in those settings. What Claude Code would refuse or read otherwise is `unreadable`, never `connected`.
public enum HookState: Sendable, Equatable { case connected, partly, absent, off, unreadable }

public func hookState(_ settings: Data?, helper: String, home: String) -> HookState {
    guard let settings else { return .absent }
    guard let all = strictJSONObject(settings) else { return .unreadable }
    if all["disableAllHooks"] as? Bool == true { return .off }
    guard let any = (all["hooks"] as? [String: Any])?["PermissionRequest"] else { return .absent }
    guard let groups = any as? [[String: Any]] else { return .unreadable }
    let mine = groups.filter { g in
        (g["hooks"] as? [[String: Any]] ?? []).contains { h in
            h["type"] as? String == "command" && (h["command"] as? String).map { $0.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home).filter { !"\"'\\".contains($0) } } == "\(helper) --demande"
        }
    }
    if mine.isEmpty { return .absent }
    return mine.contains { ["", "*", ".*"].contains($0["matcher"] as? String ?? "") } ? .connected : .partly
}

/// What to put in `~/.claude/settings.json`.
public func hookSnippet(helper: String, home: String) -> String {
    let path = helper.hasPrefix(home + "/") ? "$HOME" + helper.dropFirst(home.count) : helper
    return "\"hooks\": { \"PermissionRequest\": [{ \"matcher\": \"*\", \"hooks\": [{ \"type\": \"command\", \"command\": \"\(path) --demande\", \"timeout\": 86400 }] }] }"
}

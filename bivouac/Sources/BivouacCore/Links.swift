// What a task's text names that can be opened: a web address, a file or a folder of this Mac, a repo.
// The text comes from sessions and is not trusted. A link is only what was found, and where it leads is looked at again at the click:
// a web address over http or https, or something that is there, under the home folder. Nothing is ever run.
import Foundation

/// The owner's account: `w2ur/<name>` in a text is one of his repos.
let GITHUB_OWNER = "w2ur"

/// A piece of a text that leads somewhere. `start` and `end` count UTF-16 units, as the scene does.
public struct TextLink: Codable, Sendable, Equatable {
    public var start: Int, end: Int
    /// An address, or a whole path.
    public var target: String
    public init(start: Int, end: Int, target: String) { (self.start, self.end, self.target) = (start, end, target) }
}

/// What a click on a link does.
public enum Opening: Sendable, Equatable {
    case web(URL)
    /// Opened by its usual app: only kinds that are read, never run.
    case file(String)
    /// Shown from inside, in the Finder.
    case folder(String)
    /// Shown in its folder, in the Finder, and not opened.
    case reveal(String)
}

/// Kinds of file opened by a click. Any other is shown in the Finder: a list of what is dangerous would never be complete.
private let READ_KINDS: Set<String> = ["html", "htm", "md", "markdown", "txt", "text", "log", "csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "pdf", "rtf",
    "png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "svg", "mp4", "mov", "m4v", "mp3", "m4a", "wav", "docx", "xlsx", "pptx", "pages", "numbers", "key", "epub"]

/// What a click on a drawn link leads to, or why nothing is opened, in French.
public enum Followed: Sendable, Equatable { case open(Opening), no(String) }

/// The page says which link it drew and where that one led: a task may have changed since. Nothing it says is opened unless the state says the same.
public func followed(task: String, start: Int, target: String, in tasks: [TaskView]?, home: String, files: any FileAccess) -> Followed {
    guard tasks?.first(where: { $0.id == task })?.links.first(where: { $0.start == start })?.target == target else { return .no("Cette tâche a changé entre-temps : le lien n’a pas été ouvert.") }
    return opening(target, home: home, files: files).map(Followed.open) ?? .no("Ce lien ne mène plus à rien.")
}

/// nil: it leads nowhere that may be opened.
public func opening(_ target: String, home: String, files: any FileAccess) -> Opening? {
    if !target.hasPrefix("/") { return webAddress(target).map(Opening.web) }
    // Its real place, links followed: one that leaves the home folder is not opened.
    guard let root = files.real(home), let path = files.real(target), path.hasPrefix(root + "/"), let info = try? files.info(path) else { return nil }
    let kind = (path as NSString).pathExtension.lowercased()
    // A folder with an extension may be an app, or another package that opens as one.
    if info.isDirectory { return kind.isEmpty ? .folder(path) : .reveal(path) }
    return READ_KINDS.contains(kind) && !files.isExecutable(path) ? .file(path) : .reveal(path)
}

/// http or https, with a host. One that carries a name before an @ is refused: it reads as another site.
func webAddress(_ text: String) -> URL? {
    guard let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host, !host.isEmpty,
          parts.user == nil, parts.password == nil else { return nil }
    return parts.url
}

/// The GitHub page of a repo, from its `.git/config`. nil: none, or another host.
func githubPage(config: String) -> String? {
    var isOrigin = false
    for line in config.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line.hasPrefix("[") { isOrigin = line == "[remote \"origin\"]"; continue }
        if isOrigin, let m = line.wholeMatch(of: /url\s*=\s*(?:https:\/\/(?:[^@\/\s]+@)?github\.com\/|(?:ssh:\/\/)?git@github\.com[:\/])([A-Za-z0-9-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?\/?/) {
            return "https://github.com/\(m.1)/\(m.2)"
        }
    }
    return nil
}

/// Finds the links of the tasks' texts. Made anew at each reading: what it learns of the disk is not kept.
struct LinkFinder {
    let home: String
    /// The projects' folder, whole.
    let projects: String
    let files: any FileAccess
    /// The folders in it, by name.
    private let repos: Set<String>
    /// What may still be asked of the disk, for all the texts of a reading and for the one at hand. A text is made by others: past this it has no more links.
    private let left = Left()
    private final class Left { var inReading = 3000, inText = 0, pages: [String: String?] = [:] }
    static let CHECKS = 60, SPACES = 8, UNITS = 600
    private func ask() -> Bool {
        guard left.inText > 0, left.inReading > 0 else { return false }
        (left.inText, left.inReading) = (left.inText - 1, left.inReading - 1)
        return true
    }

    init(home: String, projects: String, files: any FileAccess) {
        (self.home, self.projects, self.files) = (home, projects, files)
        repos = Set(((try? files.list(projects)) ?? []).filter { $0.isDirectory && !$0.name.hasPrefix(".") }.map(\.name))
    }

    /// In their order, never one over another. `folder`: the task's own, where « docs/plan.md » is looked for.
    func links(in text: String, folder: String?) -> [TextLink] {
        // Its length in units, not in letters: one letter can carry a thousand accents.
        guard text.utf16.count <= Self.UNITS else { return [] }
        left.inText = Self.CHECKS
        var out: [TextLink] = [], at = text.startIndex
        while at < text.endIndex {
            if isStart(at, in: text), let (end, target) = link(text, at, folder) {
                out.append(TextLink(start: at.utf16Offset(in: text), end: end.utf16Offset(in: text), target: target))
                at = end
            } else { at = text.index(after: at) }
        }
        // Desk cuts a text there, in the middle of a word: what touches the cut leads elsewhere than was written.
        if text.utf16.count >= TASK_CUT, let last = out.last, !text.utf16.dropFirst(last.end).contains(where: { $0 == 32 }) { out.removeLast() }
        return out
    }

    private func isStart(_ i: String.Index, in text: String) -> Bool {
        guard i > text.startIndex else { return true }
        let before = text[text.index(before: i)]
        return before.isWhitespace || "([{<«“‘\"'’`*,;:=→".contains(before)
    }

    private func link(_ text: String, _ at: String.Index, _ folder: String?) -> (String.Index, String)? {
        // Most words lead nowhere: they are left by comparing characters. A regular expression for each made a reading last a second.
        let rest = text[at...], word = rest.prefix { !$0.isWhitespace }, head = word.prefix(11).lowercased()
        if head.hasPrefix("http") || head == "github.com/", let m = rest.prefixMatch(of: /(?i)(?:https?:\/\/|github\.com\/)[^\s<>"«»“”`]+/) {
            let found = trimmed(rest[m.range]), hasScheme = found.contains("://")
            guard let url = webAddress(hasScheme ? String(found) : "https://\(found)") else { return nil }
            return (found.endIndex, url.absoluteString)
        }
        if rest.hasPrefix("~/") || rest.hasPrefix(home + "/") {
            return there(rest) { ($0.hasPrefix("~") ? home + $0.dropFirst() : $0) }
        }
        if word.hasPrefix(GITHUB_OWNER + "/"), let m = rest.prefixMatch(of: /([A-Za-z0-9-]+)\/([A-Za-z0-9._-]*[A-Za-z0-9_-])/), isEnd(text[m.range.upperBound...]) {
            return (m.range.upperBound, "https://github.com/\(m.1)/\(m.2)")
        }
        // A path from the task's folder has a slash inside, or « et/ou » apart, it is a word.
        if let folder, word.contains("/"), rest.prefixMatch(of: /[\p{L}\p{N}._-]+\/[\p{L}\p{N}._-]/) != nil, let found = there(word, { "\(folder)/\($0)" }) { return found }
        return repo(text, at)
    }

    /// Without what ends the sentence around it. A closing bracket stays when it was opened inside.
    private func trimmed(_ s: Substring) -> Substring {
        var s = s
        while let last = s.last {
            let isLone = [")": "(", "]": "[", "}": "{"][last].map { open in s.count { $0 == last } > s.count { $0 == open } }
            guard isLone ?? ".,;:!?…»”’'\"*".contains(last) else { break }
            s = s.dropLast()
        }
        return s
    }

    /// The longest beginning that is on the disk: a name may hold a few spaces, and a sentence goes on after it.
    private func there(_ rest: Substring, _ path: (String) -> String) -> (String.Index, String)? {
        var found: (String.Index, String)?, i = rest.startIndex, spaces = 0
        while true {
            if isEnd(rest[i...]), let last = rest[..<i].last, !last.isWhitespace {
                let written = String(rest[..<i])
                for name in Set([written, written.replacing("\\ ", with: " ")]) {
                    let parts = name.split(separator: "/", omittingEmptySubsequences: true)
                    guard parts.count > 1, !parts.contains(".."), parts.last != "." else { continue }
                    let whole = path(name.hasSuffix("/") ? String(name.dropLast()) : name)
                    guard ask() else { return nil }
                    if opening(whole, home: home, files: files) != nil { found = (i, whole) }
                }
            }
            guard i < rest.endIndex else { return found }
            if rest[i].isWhitespace { spaces += 1; if spaces > Self.SPACES { return found } }
            i = rest.index(after: i)
        }
    }

    /// Whether a name may stop here: before a space, or a mark that a space follows, an apostrophe, a line number. « a/b.md » never stops at « a/b ».
    private func isEnd(_ rest: Substring) -> Bool {
        guard let next = rest.first, !next.isWhitespace, !"'’`)]»”\",;".contains(next) else { return true }
        if next == ":", let digit = rest.dropFirst().first, digit.isASCII, digit.isNumber { return true }
        return rest.first { !".,;:!?…)]}>»”\"*`’'".contains($0) }?.isWhitespace ?? true
    }

    /// A project named by its folder. Most are plain words, « cadran » or « jardin »: such a one is a link only after « dépôt » or the like, or between backquotes.
    private func repo(_ text: String, _ at: String.Index) -> (String.Index, String)? {
        var word = text[at...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        while let last = word.last, "._-".contains(last) { word = word.dropLast() }
        let name = String(word), end = word.endIndex
        guard repos.contains(name), isEnd(text[end...]) else { return nil }
        let before = text[..<at], isQuoted = before.last == "`" && text[end...].first == "`"
        guard name.contains("-") || isQuoted || before.suffix(24).firstMatch(of: /(?i)(?:^|[^\p{L}])(?:repo|repository|dépôt|depot|projet|project|dossier|folder)\s+[«"“`]?\s?$/) != nil else { return nil }
        let folder = "\(projects)/\(name)"
        if left.pages[name] == nil {
            guard ask() else { return nil }
            let page = (try? files.whole("\(folder)/.git/config")).flatMap { githubPage(config: String(decoding: $0, as: UTF8.self)) }
            left.pages[name] = .some(page ?? (opening(folder, home: home, files: files) == nil ? nil : folder))
        }
        return (left.pages[name] ?? nil).map { (end, $0) }
    }
}

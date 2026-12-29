// The memory: the notes sessions keep for the next ones, a folder per project, and the links between them. Pure; `Documents.swift` reads the disk.
import Foundation

/// The list of the other notes: the map says the same.
let MEMORY_INDEX = "MEMORY.md", TRANSCRIPT_HEAD = 65_536

/// What a note says of itself, and the notes it names.
struct NoteHead: Sendable, Equatable {
    var name: String?, about: String?, kind: NoteKind?
    var refs: [String]
}

/// « -Users-moi-Dev-atlas »: the folder a session was started from, dashes for slashes. nil: not under the projects' folder, the name cannot be told.
func projectName(_ folder: String, in projects: String = Folders.usual.projects) -> String? {
    let root = "-" + encoded(projects)
    return folder.range(of: root + "-").map { String(folder[$0.upperBound...]) }.flatMap { $0.isEmpty ? nil : $0 } ?? (folder.hasSuffix(root) ? lastPart(projects) : nil)
}

/// As Claude Code names a folder of its own after a path.
private func encoded(_ path: String) -> String {
    String(decoding: path.utf16.map { u in (48...57).contains(u) || (65...90).contains(u) || (97...122).contains(u) ? UInt8(u) : 45 }, as: UTF8.self)
}

/// The last folder of the first `cwd` of a transcript, when it is the one `folder` stands for.
func folderName(in transcript: String, encodedAs folder: String) -> String? {
    guard let m = transcript.firstMatch(of: /"cwd":("(?:[^"\\]|\\.)*")/), let cwd = try? JSONDecoder().decode(String.self, from: Data(m.1.utf8)) else { return nil }
    let last = oneLine(String(cwd.split(separator: "/").last ?? ""))
    return encoded(cwd) == folder && !last.isEmpty ? last : nil
}

/// `_` and `-` are written one for the other in the links between notes.
func noteKey(_ name: String) -> String { folded(name).replacingOccurrences(of: "_", with: "-") }

/// "feedback_far_ideas_2026_12_12.md" → "Far ideas": the kind is told apart, and the day by the date.
func noteTitle(_ name: String) -> String {
    let own = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
    var t = own.replacing(/^(?:feedback|project|reference|user)[-_ ]+/, with: "").replacing(/[-_ ]+/, with: " ")
    t = oneLine(t.replacing(/\ (?:20\d\d \d\d(?: \d\d)?|20\d{6})$/, with: ""))
    let title = t.isEmpty ? oneLine(own) : t
    return title.isEmpty ? "sans titre" : title.prefix(1).uppercased() + title.dropFirst()
}

func noteHead(_ text: String) -> NoteHead {
    let lines = text.drop { $0 == "\u{FEFF}" }.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var said: [String: String] = [:], body = 0
    // A page may open with a rule: a front matter starts with a key.
    if lines.count > 2, lines[0].trimmingCharacters(in: .whitespaces) == "---", lines[1].prefixMatch(of: /[\w-]+[ \t]*:/) != nil, let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        body = end + 1
        func inset(_ line: Substring) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }
        var i = 1
        while i < end {
            let line = lines[i]
            i += 1
            guard let m = line.wholeMatch(of: /\s*([\w-]+)[ \t]*:\s*(.*)/) else { continue }
            let key = String(m.1), isWanted = ["name", "description", "type"].contains(key)
            var v = m.2.trimmingCharacters(in: .whitespaces)
            // « > » and « | »: the text is on the lines below, set in. A long value may go on there too. Those lines are nobody's keys.
            let isBlock = v.wholeMatch(of: /[>|][-+\d]*/) != nil
            guard isBlock || isWanted && !v.isEmpty else { continue }
            let from = i
            while i < end, inset(lines[i]) > inset(line) || lines[i].allSatisfy(\.isWhitespace) { i += 1 }
            guard isWanted, said[key] == nil else { continue }
            v = ((isBlock ? [] : [v]) + lines[from..<i].map(String.init)).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !isBlock, v.count > 1, let q = v.first, q == v.last, q == "\"" || q == "'" { v = String(v.dropFirst().dropLast()).replacingOccurrences(of: q == "'" ? "''" : "\\\"", with: String(q)) }
            said[key] = oneLine(v)
        }
    }
    let refs = noteRefs(lines[min(body, lines.count)...])
    func value(_ key: String) -> String? { said[key].flatMap { $0.isEmpty ? nil : $0 } }
    return NoteHead(name: value("name"), about: value("description"), kind: value("type").flatMap(NoteKind.init), refs: refs)
}

/// The notes a text names, as the page makes them links (`markdown.js`): `[[name]]`, `[[name#part|words]]`, `[words](name.md "title")`.
/// Not in code, not in a comment. `scene/work/links.json` holds the two together.
private func noteRefs(_ lines: ArraySlice<Substring>) -> [String] {
    var fence: String?, isComment = false, refs: [String] = []
    let lastEnd = lines.lastIndex { $0.contains("-->") } ?? -1
    for (at, line) in zip(lines.indices, lines) {
        var words = line
        if isComment {
            guard let end = words.range(of: "-->") else { continue }
            isComment = false
            words = words[end.upperBound...]
        }
        let start = words.drop { $0.isWhitespace || $0 == ">" }
        if let mark = fence {
            let rest = start.trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix(mark), rest.allSatisfy({ $0 == "`" || $0 == "~" }) { fence = nil }
            continue
        }
        // Also in a list or a quote. A line with a backtick after the mark is words with code in them.
        if words.contains("```") || words.contains("~~~"), let m = words.wholeMatch(of: /\s*(?:(?:[-*+]|\d{1,9}[.)])\s+|>\s?)*(`{3,}|~{3,})[^`]*/) { fence = String(m.1); continue }
        guard line.contains("[") || line.contains("<!--") else { continue }
        words = withoutCode(words)
        words.replace(/<!--.*?-->/, with: "")
        // One never closed hides nothing.
        if let open = words.range(of: "<!--"), at < lastEnd { isComment = true; words = words[..<open.lowerBound] }
        refs += words.matches(of: /\[\[([^\[\]|#]+)/).map { m in String(m.1.last == "\\" ? m.1.dropLast() : m.1) }
        refs += words.matches(of: /\]\(<?(?:\.\/)?([^()\/\s?#<>]+)\.md(?:[?#][^()\s<>]*)?>?(?:\s+["'(][^)]*)?\)/.ignoresCase()).map { m in String(m.1).removingPercentEncoding ?? String(m.1) }
    }
    return refs.map { noteKey($0.trimmingCharacters(in: .whitespaces)) }
}

/// Code ends at as many backticks as it began with.
private func withoutCode(_ line: Substring) -> Substring {
    guard line.contains("`") else { return line }
    var out = "", rest = line
    while let open = rest.firstIndex(of: "`") {
        out += rest[..<open]
        let mark = rest[open...].prefix { $0 == "`" }
        var at = mark.endIndex, end: Substring.Index?
        while end == nil, let next = rest[at...].firstIndex(of: "`") {
            let run = rest[next...].prefix { $0 == "`" }
            if run.count == mark.count { end = run.endIndex }
            at = run.endIndex
        }
        if end == nil { out += mark }
        rest = rest[(end ?? mark.endIndex)...]
    }
    return Substring(out + rest)
}

func noteFile(_ id: String, name: String, place: String, modifiedMs: Double, text: String) -> DocumentFile {
    let head = noteHead(text), title = noteTitle(name), nameKey = folded("\(title) \(name) \(head.about ?? "")")
    return DocumentFile(id: id, group: .memory, title: title, place: oneLine(place), modifiedMs: modifiedMs, key: folded("\(place) ") + nameKey + folded(" \(text)"), nameKey: nameKey, note: head)
}

func memoryView(_ files: [DocumentFile], words: String, unread: [String]) -> MemoryView {
    // In one order, whatever the disk says: the map is the same for the same notes.
    let sorted = files.sorted { $0.id < $1.id }
    /// « folder/ » and the name of the file.
    func parts(_ id: String) -> (folder: String, file: String) { let at = id.lastIndex(of: "/").map(id.index(after:)) ?? id.startIndex; return (String(id[..<at]), String(id[at...].dropLast(3))) }
    var named: [String: String] = [:]
    // The name of a file counts before the name its note gives itself.
    for f in sorted { let p = parts(f.id), k = p.folder + noteKey(p.file); named[k] = named[k] ?? f.id }
    for f in sorted { if let n = f.note?.name { let k = parts(f.id).folder + noteKey(n); named[k] = named[k] ?? f.id } }
    let notes = sorted.map { f in
        var seen: Set<String> = [f.id]
        let links = (f.note?.refs ?? []).compactMap { named[parts(f.id).folder + $0] }.filter { seen.insert($0).inserted }
        return MemoryNote(id: f.id, name: f.note?.name, title: f.title, about: f.note?.about, place: f.place, kind: f.note?.kind, modifiedAt: f.modifiedMs, links: links)
    }
    let wanted = folded(oneLine(words)).split(separator: " ").map(String.init)
    let hits = sorted.filter { f in wanted.allSatisfy(f.key.contains) }.sorted { ($1.modifiedMs, $0.id) < ($0.modifiedMs, $1.id) }
    let first = hits.filter { f in wanted.allSatisfy(f.nameKey.contains) }, later = hits.filter { f in !wanted.allSatisfy(f.nameKey.contains) }
    return MemoryView(words: words, notes: notes, found: (first + later).map(\.id), unread: unread)
}

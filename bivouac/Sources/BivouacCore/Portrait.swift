// The owner's portrait and its pending sheets. `/portrait` treats them; here they are only read.
import Foundation

private let SHEET_MAX = 40_000, PORTRAIT_MAX = 100_000
/// First line of a treated copy whose application was cut short.
private let UNDER_WAY = "en cours: "

/// `N. [~] ancien: … | nouveau: … — source`, as the mod reads it. nil: no change understood.
func portraitChange(_ line: String) -> PortraitChange? {
    guard let m = line.wholeMatch(of: /\d+\. \[([+~-])\] (.*)/) else { return nil }
    var text = String(m.2), source: String?
    // The source is after the last dash: a text may carry one of its own.
    if let cut = text.range(of: " — ", options: .backwards) { (source, text) = (String(text[cut.upperBound...]), String(text[..<cut.lowerBound])) }
    text = text.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return nil }
    switch m.1 {
    case "+": return PortraitChange(kind: .adds, after: text, source: source)
    case "-": return PortraitChange(kind: .removes, before: text, source: source)
    default:
        guard let pair = text.wholeMatch(of: /ancien: (.+) \| nouveau: (.+)/) else { return nil }
        return PortraitChange(kind: .changes, before: String(pair.1), after: String(pair.2), source: source)
    }
}

func portraitOf(_ config: String, files: any FileAccess) -> PortraitView {
    let path = "\(config)/portrait.md", data = try? files.whole(path, max: PORTRAIT_MAX)
    return PortraitView(text: data.map { String(decoding: $0, as: UTF8.self) }, modifiedAt: data == nil ? nil : (try? files.info(path))?.modifiedMs,
                        sheets: sheetsIn("\(config)/state/portrait", files: files))
}

/// nil when the folder, or the one of treated sheets, could not be read.
private func sheetsIn(_ dir: String, files: any FileAccess) -> [PortraitSheet]? {
    guard let entries = try? files.list(dir) else { return nil }
    let treated: Set<String>
    do { treated = Set(try files.list("\(dir)/traitees").map(\.name)) } catch FileError.missing { treated = [] } catch { return nil }
    var sheets: [PortraitSheet] = []
    for name in entries.filter({ !$0.isDirectory }).map(\.name).sorted() {
        guard let date = name.wholeMatch(of: /proposition-(\d{4}-\d{2}-\d{2})\.md/).map({ String($0.1) }) else { continue }
        // Already copied there: treated, even if the original stayed behind.
        if treated.contains(name) {
            let copy = (try? files.read("\(dir)/traitees/\(name)", from: 0, upTo: 64)).map { String(decoding: $0, as: UTF8.self) }
            if copy == nil { sheets.append(PortraitSheet(date: date, changes: [], notes: ["Fiche illisible."])) }
            if copy?.hasPrefix(UNDER_WAY) == true { sheets.append(PortraitSheet(date: date, changes: [], notes: ["Application interrompue."])) }
            continue
        }
        guard let sheet = try? files.whole("\(dir)/\(name)", max: SHEET_MAX) else {
            sheets.append(PortraitSheet(date: date, changes: [], notes: ["Fiche illisible."]))
            continue
        }
        var out = PortraitSheet(date: date, changes: [], notes: [])
        for line in String(decoding: sheet, as: UTF8.self).split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
            // As written, spaces included: the scene looks for these words in the portrait.
            if let change = portraitChange(plainOf(String(line))) { out.changes.append(change) } else { out.notes.append(oneLine(String(line))) }
        }
        sheets.append(out)
    }
    return sheets
}

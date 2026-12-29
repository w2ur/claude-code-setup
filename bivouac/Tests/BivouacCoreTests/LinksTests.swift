import Foundation
import Testing
@testable import BivouacCore

/// Invented texts, on an invented disk.
struct LinksTests {
    private func disk() -> FakeFiles {
        let f = FakeFiles()
        for p in ["/h/notes/plan.md", "/h/notes/Mes cartes/côte nord.pdf", "/h/notes/page.html", "/h/notes/run.sh", "/h/notes/faux.md", "/h/notes/sans", "/h/notes/clip.command", "/h/notes/a(1).txt",
                  "/h/Dev/atelier/docs/encre.md", "/h/Dev/atelier/README.md", "/h/Jeu.app/Contents/MacOS/Jeu", "/etc/hosts", "/h/notes/lien.md"] { f.put(p, "x") }
        for name in ["atelier", "carte-marine", "sans-page", "cadran"] { f.folders.insert("/h/Dev/\(name)") }
        for name in ["atelier", "carte-marine", "cadran"] { f.put("/h/Dev/\(name)/.git/config", "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = https://github.com/w2ur/\(name).git\n\tfetch = x\n") }
        f.executables.insert("/h/notes/faux.md")
        f.links["/h/notes/lien.md"] = "/etc/hosts"
        return f
    }
    /// What each link shows and where it leads.
    private func found(_ text: String, folder: String? = "/h/Dev/atelier") -> [String] {
        let all = Array(text.utf16)
        return LinkFinder(home: "/h", projects: "/h/Dev", files: disk()).links(in: text, folder: folder).map { String(decoding: all[$0.start..<$0.end], as: UTF16.self) + " → " + $0.target }
    }

    @Test(arguments: [
        // Addresses.
        ("Voir https://example.com/a_(b)?c=d#e.", ["https://example.com/a_(b)?c=d#e → https://example.com/a_(b)?c=d#e"]),
        ("(http://localhost:5199), puis", ["http://localhost:5199 → http://localhost:5199"]),
        ("Sur github.com/x/y !", ["github.com/x/y → https://github.com/x/y"]),
        ("« https://example.com »", ["https://example.com → https://example.com"]),
        ("https://banque.fr@example.com et https://a:b@example.com", []),
        ("javascript:alert(1) file:///h/notes/plan.md ftp://example.com x-apple.systempreferences:a data:text/html,x https://", []),
        // Paths.
        ("Lire ~/notes/plan.md.", ["~/notes/plan.md → /h/notes/plan.md"]),
        ("Lire /h/notes/plan.md, puis (~/notes/).", ["/h/notes/plan.md → /h/notes/plan.md", "~/notes/ → /h/notes"]),
        ("Dans ~/notes/Mes cartes/côte nord.pdf, page 2", ["~/notes/Mes cartes/côte nord.pdf → /h/notes/Mes cartes/côte nord.pdf"]),
        ("Dans ~/notes/Mes\\ cartes et", ["~/notes/Mes\\ cartes → /h/notes/Mes cartes"]),
        ("`~/notes/plan.md`:12 et ~/notes/plan.md:12", ["~/notes/plan.md → /h/notes/plan.md", "~/notes/plan.md → /h/notes/plan.md"]),
        ("~/notes/a(1).txt", ["~/notes/a(1).txt → /h/notes/a(1).txt"]),
        ("👩‍🎨 l’été : ~/notes/plan.md", ["~/notes/plan.md → /h/notes/plan.md"]),
        ("Rien : ~/notes/absent.md, ~/notes/plan.md.bak, ~/notes/plan.md/x, ~/absent/plan.md, ~, ~/, /h, /h/", []),
        ("Dehors : /etc/hosts, ~/../etc/hosts, ~/notes/lien.md, /hh/notes", []),
        // From the task's folder.
        ("Écrire docs/encre.md et/ou docs/absent.md ou ../notes/plan.md", ["docs/encre.md → /h/Dev/atelier/docs/encre.md"]),
        // Repos.
        ("Pousser w2ur/carte-marine. Pas autre/chose", ["w2ur/carte-marine → https://github.com/w2ur/carte-marine"]),
        ("carte-marine, sans-page et carte-marine-2", ["carte-marine → https://github.com/w2ur/carte-marine", "sans-page → /h/Dev/sans-page"]),
        ("Un cadran à l’atelier ; le dépôt atelier, le repo « cadran »", ["atelier → https://github.com/w2ur/atelier", "cadran → https://github.com/w2ur/cadran"]),
        ("`atelier` et `pas ici`", ["atelier → https://github.com/w2ur/atelier"]),
        ("", []),
    ] as [(String, [String])])
    func whatATextNames(text: String, links: [String]) { #expect(found(text) == links) }

    @Test func aTaskWithoutFolderHasNoPathFromIt() { #expect(found("docs/encre.md", folder: nil) == []) }

    @Test(arguments: [
        ("/h/notes/plan.md", .file("/h/notes/plan.md")), ("/h/notes/page.html", .file("/h/notes/page.html")), ("/h/notes", .folder("/h/notes")),
        // Run by a click, or of a kind not known: shown, never opened. A page with the right to run is no page.
        ("/h/notes/run.sh", .reveal("/h/notes/run.sh")), ("/h/notes/clip.command", .reveal("/h/notes/clip.command")), ("/h/Jeu.app", .reveal("/h/Jeu.app")),
        ("/h/notes/faux.md", .reveal("/h/notes/faux.md")), ("/h/notes/sans", .reveal("/h/notes/sans")),
        ("https://example.com/", .web(URL(string: "https://example.com/")!)),
        ("/etc/hosts", nil), ("/h/notes/lien.md", nil), ("/h", nil), ("/h/absent", nil), ("notes/plan.md", nil), ("", nil),
        ("file:///h/notes/plan.md", nil), ("javascript:alert(1)", nil), ("https:///h", nil), ("https://a@example.com", nil), ("ssh://example.com", nil),
    ] as [(String, Opening?)])
    func whatAClickDoes(target: String, does: Opening?) { #expect(opening(target, home: "/h", files: disk()) == does) }

    @Test func aLinkIsFollowedOnlyWhereItWasShownToLead() {
        let files = disk(), tasks = [TaskView(id: "a", text: "~/notes/plan.md", who: "toi", links: [TextLink(start: 0, end: 15, target: "/h/notes/plan.md"), TextLink(start: 20, end: 22, target: "/etc/hosts")])]
        func go(_ task: String, _ start: Int, _ target: String, _ all: [TaskView]?) -> Followed { followed(task: task, start: start, target: target, in: all, home: "/h", files: files) }
        #expect(go("a", 0, "/h/notes/plan.md", tasks) == .open(.file("/h/notes/plan.md")))
        // Another target shown, another place, another task, no list: the task changed since it was drawn, or the page invents.
        for changed in [go("a", 0, "/h/notes/page.html", tasks), go("a", 1, "/h/notes/plan.md", tasks), go("b", 0, "/h/notes/plan.md", tasks), go("a", 0, "/h/notes/plan.md", nil)] {
            #expect(changed == .no("Cette tâche a changé entre-temps : le lien n’a pas été ouvert."))
        }
        #expect(go("a", 20, "/etc/hosts", tasks) == .no("Ce lien ne mène plus à rien."))
    }

    /// Regression: an address or a name cut by Desk was a link, to somewhere else.
    @Test(arguments: ["https://example.com/phares/nord", "https://example.com/phares.", "w2ur/carte-marine", "carte-marine", "~/notes/plan.md", "docs/encre.md"])
    func whatTouchesTheCutIsNoLink(end: String) {
        func at(_ count: Int) -> String { String(repeating: "a", count: count - end.utf16.count - 1) + " " + end }
        #expect(found(at(299)).count == 1 && found(at(300)).isEmpty)
        // A whole one before the cut stays.
        #expect(found(end + " " + String(repeating: "b", count: 299 - end.utf16.count)).count == 1)
    }

    /// Regression: the disk was asked at every place where each name might stop. 20 such texts took seconds, a letter with many accents minutes.
    @Test func aTextCannotAskTheDiskForever() {
        let texts = [String(repeating: "~/a;;", count: 60), String(repeating: "~/a b ", count: 50), String(repeating: "x/y,", count: 75), "~/" + String(repeating: "é ", count: 149),
                     String(repeating: "~/a" + String(repeating: "\u{301}", count: 200) + " ", count: 75), String(repeating: "sans-page ", count: 30), String(repeating: "(", count: 300), String(repeating: "https://a)", count: 30)]
        for text in texts {
            let files = Counting(disk()), finder = LinkFinder(home: "/h", projects: "/h/Dev", files: files)
            _ = finder.links(in: text, folder: "/h/Dev/atelier")
            // Two for the home folder and the place, each time.
            #expect(files.asked <= 2 * LinkFinder.CHECKS + 5, "\(text.prefix(12)): \(files.asked)")
        }
        let files = Counting(disk()), finder = LinkFinder(home: "/h", projects: "/h/Dev", files: files)
        for _ in 0..<200 { _ = finder.links(in: texts[0], folder: nil) }
        #expect(files.asked <= 6100)
        // A name with spaces is still found in a long sentence.
        #expect(found("Lire ~/notes/Mes cartes/côte nord.pdf " + String(repeating: "et la suite ", count: 20)) == ["~/notes/Mes cartes/côte nord.pdf → /h/notes/Mes cartes/côte nord.pdf"])
    }

    @Test func thePageOfARepoComesFromItsOrigin() {
        func page(_ url: String, _ name: String = "origin") -> String? { githubPage(config: "[remote \"\(name)\"]\n  url = \(url)\n[branch \"main\"]\n  remote = origin") }
        for url in ["https://github.com/o/n.git", "https://github.com/o/n", "git@github.com:o/n.git", "ssh://git@github.com/o/n.git", "https://jeton@github.com/o/n.git"] { #expect(page(url) == "https://github.com/o/n") }
        for url in ["https://example.com/o/n.git", "https://github.com.example.com/o/n", "/tmp/o/n", "https://github.com/o/n/../../x"] { #expect(page(url) == nil) }
        #expect(page("https://github.com/o/n", "amont") == nil)
    }

    /// Whatever the text: in order, apart, inside it, and leading only where a click may go.
    @Test func linksNeverLeaveTheirText() {
        let parts = ["~/notes/plan.md", "https://example.com", "~/", "/h/notes", " ", "é", "👩‍🎨", "(", ")", "»", ".", ":", "w2ur/", "carte-marine", "`", "/", "..", "\\ ", "Mes cartes"]
        var random = SystemRandomNumberGenerator()
        let files = disk(), finder = LinkFinder(home: "/h", projects: "/h/Dev", files: files)
        for _ in 0..<300 {
            let text = (0..<Int.random(in: 1...9, using: &random)).map { _ in parts.randomElement(using: &random)! }.joined()
            var at = 0
            for l in finder.links(in: text, folder: "/h/Dev/atelier") {
                #expect(l.start >= at && l.end > l.start && l.end <= text.utf16.count && opening(l.target, home: "/h", files: files) != nil, "\(text)")
                at = l.end
            }
        }
    }
}

/// A disk that counts what it is asked.
private final class Counting: FileAccess, @unchecked Sendable {
    let under: FakeFiles
    private(set) var asked = 0
    init(_ under: FakeFiles) { self.under = under }
    func info(_ path: String) throws -> FileInfo { try under.info(path) }
    func list(_ path: String) throws -> [FileEntry] { asked += 1; return try under.list(path) }
    func read(_ path: String, from: Int, upTo: Int) throws -> Data { asked += 1; return try under.read(path, from: from, upTo: upTo) }
    func isExecutable(_ path: String) -> Bool { under.isExecutable(path) }
    func real(_ path: String) -> String? { asked += 1; return under.real(path) }
    func replace(_ path: String, holding old: Data, with new: Data) throws { try under.replace(path, holding: old, with: new) }
}

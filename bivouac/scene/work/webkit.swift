// The scene in the engine of the app. Usage:
//   swiftc -O scene/work/webkit.swift -o /tmp/bivouac-webkit && /tmp/bivouac-webkit scene/pages/bardenas.html <out dir> [back]
// With « back »: only the way back from a hidden window, eight times (45 s).
// Offscreen window, invented states, snapshots with takeSnapshot. Exit 1 when a check fails.
import AppKit
import WebKit

final class Bench: NSObject, WKScriptMessageHandler {
    var posts: [[String: Any]] = [], console: [String] = [], bad = 0
    let view: WKWebView, window: NSWindow, out: String
    init(out: String) {
        self.out = out
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent()
        c.userContentController.addUserScript(WKUserScript(source: """
            for (const k of ['log', 'warn', 'error', 'info']) console[k] = (...a) => webkit.messageHandlers.console.postMessage(k + ' ' + a.join(' '));
            addEventListener('error', e => webkit.messageHandlers.console.postMessage('error event ' + e.message));
            addEventListener('securitypolicyviolation', e => webkit.messageHandlers.console.postMessage('policy ' + e.violatedDirective + ' ' + e.blockedURI.slice(0, 40)));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1080, height: 720), configuration: c)
        window = NSWindow(contentRect: NSRect(x: -4000, y: 100, width: 1080, height: 720), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        view.setValue(false, forKey: "windowOcclusionDetectionEnabled")   // private, bench only: an offscreen window counts as visible
        c.userContentController.add(self, name: "bivouac"); c.userContentController.add(self, name: "console")
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderFrontRegardless()
    }
    func userContentController(_: WKUserContentController, didReceive m: WKScriptMessage) {
        if m.name == "console" { console.append("\(m.body)") } else { posts.append(m.body as? [String: Any] ?? [:]) }
    }
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { if !value { bad += 1 }; print(value ? "ok  " : "FAIL", name, detail) }
    func js(_ s: String) async -> String { do { return "\(try await view.evaluateJavaScript(s) ?? "nil")" } catch { return "threw \(error)" } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func see() async -> String { await js("[...document.querySelectorAll('#dead,.unk,#five,#week,#tk,#po,.ask,#hov')].filter(e => e.checkVisibility({ opacityProperty: true, visibilityProperty: true })).map(e => e.id + ': ' + e.innerText.replace(/\\s+/g, ' ')).join(' | ')") }
    func shot(_ name: String) async {
        let i = try? await view.takeSnapshot(configuration: nil); guard let t = i?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return ok("snapshot \(name)", false) }
        try? p.write(to: URL(fileURLWithPath: "\(out)/wk-\(name).png"))
    }
    func kinds(_ k: String) -> [[String: Any]] { posts.filter { $0["kind"] as? String == k } }
    static let state = """
        window.good = (o = {}) => ({ readAt: Date.now() - 2000, sessions: [
          { id: 's1', name: 'Trier les photos du mur', folder: 'images', state: 'travaille', sinceMs: 5e5, endsWithQuestion: false, crew: [{ id: 'a', name: 'relire', model: 'opus', sinceMs: 1, isDone: false }, { id: 'b', name: 'mesurer', model: 'haiku', sinceMs: 1, isDone: false }] },
          { id: 's2', name: 'Traduire la notice', folder: 'ecrits', state: 'attend', sinceMs: 3e5, endsWithQuestion: false, crew: [], ask: 'Je garde la virgule, ou je coupe la phrase en deux ?' },
          { id: 's3', name: 'Plan de la bibliothèque', folder: 'atelier', state: 'repos', sinceMs: 5e6, endsWithQuestion: true, crew: [] },
          { id: 's4', name: 'Vérifier la sauvegarde', folder: 'outils', state: 'inconnu', endsWithQuestion: false },
          { id: 's5', name: 'Mesurer les pages lentes', folder: 'outils', state: 'travaille', endsWithQuestion: false } ],
          limits: { readMsAgo: 4e4, isOld: false, five: { percent: 34, resetsInMs: 9e6, landing: 85 }, week: { percent: 51, resetsInMs: 25e7, landing: 77 } },
          tasks: [{ id: 't1', text: 'Tâche inventée', who: 'toi', isDone: false }], unreadableTasks: 1, portrait: { text: '# Camille\\n\\n- Marche le matin.', modifiedAt: Date.now(), sheets: [] }, pitches: {}, ...o }); 1
        """
    /// Processor time and memory of the web and GPU processes over `s` seconds (bench only: private process ids).
    func load(_ name: String, _ s: Double) async {
        func ps() -> [(Double, Double)] {
            ["_webProcessIdentifier", "_gpuProcessIdentifier"].map { key in
                let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/bin/ps"); t.arguments = ["-o", "time=,rss=", "-p", "\(view.value(forKey: key) ?? 0)"]; t.standardOutput = o; try? t.run()
                let w = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: " ").map(String.init); guard w.count > 1 else { return (-1, -1) }
                return (w[0].split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }, (Double(w[1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) / 1024)
            }
        }
        let a = ps(); await wait(s); let b = ps()
        print("     \(name): web \(String(format: "%.1f", (b[0].0 - a[0].0) / s * 100)) % \(Int(b[0].1)) MB resident, gpu \(String(format: "%.1f", (b[1].0 - a[1].0) / s * 100)) % \(Int(b[1].1)) MB")
    }
    /// The window hidden long enough for the watchdog to be overdue, then shown: a healthy scene must not report an error.
    func back() async {
        for i in 0..<8 {
            window.orderOut(nil); await wait(2); _ = await js("bivouac.receive(good()); document.visibilityState === 'hidden' || console.log('not hidden'); 1"); await wait(2.6 + Double(i) * 0.12)
            window.orderFrontRegardless(); await wait(0.8)
        }
        let s = await see(); ok("back from a hidden window, eight times", kinds("error").isEmpty && !s.contains("dead") && console.isEmpty, "\(kinds("error").count) errors, \(console.joined(separator: " ; "))")
    }
    /// Real Tab keys, and what they reach.
    func tab(_ wanted: Set<String>) async {
        window.makeFirstResponder(view); var met: Set<String> = []
        for _ in 0..<12 {
            for type in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48) { window.sendEvent(e) } }
            await wait(0.12); met.insert(await js("(e => e.id || e.className.split(' ')[0] || e.type || e.tagName)(document.activeElement)"))
        }
        ok("Tab reaches \(wanted.sorted().joined(separator: ", "))", met.isSuperset(of: wanted), met.sorted().joined(separator: " "))
    }
    /// Six hundred invented notes: how long before the map, what a move costs, and nothing at rest.
    func memory() async {
        _ = await js("if (!document.querySelector('#r-memoire').classList.contains('on')) document.querySelector('#mm').click(); window.gap = 0; window.at = performance.now(); (function f(t) { gap = Math.max(gap, performance.now() - at); at = performance.now(); requestAnimationFrame(f); })(); 1"); await wait(0.6)
        ok("the memory is asked for", kinds("memory").count == 1)
        _ = await js("{ const N = [], P = [130, 70, 60, 50, 47, 44, 39, 24, 20, 16, 11, 11, 11, 11, 9, 7, 6, 6, 5, 5, 3, 2, 1, 1]; P.forEach((n, p) => { for (let i = 0; i < n; i++) N.push({ id: `.claude/projects/-Dev-p${p}/memory/n${i}.md`, title: 'Note ' + i, place: 'projet ' + p, kind: i % 3 ? 'project' : 'feedback', modifiedAt: Date.now() - i * 864e5, links: i ? [`.claude/projects/-Dev-p${p}/memory/n${i * 7 % Math.min(i, 9)}.md`] : [] }); }); gap = 0; window.t0 = performance.now(); bivouac.memory({ words: '', notes: N, found: N.map(n => n.id), unread: [] }); (function f() { if (bivouac.test.map()) window.t1 = performance.now(); else setTimeout(f, 5); })(); } 1"); await wait(2.5)
        let held = Double(await js("gap")) ?? 1e9; print("     map ready after, ms:", await js("Math.round(t1 - t0)"), "| longest hold, ms:", Int(held)); ok("the scene is never held for a second", held < 1000); await shot("memoire")
        let zoomed = await js("(() => { const c = document.querySelector('#map'), z = () => { const m = bivouac.test.map(); return Math.hypot(m[0][0] - m[9][0], m[0][1] - m[9][1]); }, a = z(), send = (n, scale) => { const e = new Event(n, { cancelable: true }); Object.assign(e, { scale, clientX: 600, clientY: 400 }); c.dispatchEvent(e); }; send('gesturestart', 1); send('gesturechange', 2); send('gestureend', 2); return (z() / a).toFixed(2); })()"); ok("a pinch zooms", zoomed == "2.00", zoomed)
        _ = await js("window.frames_ = 0; window.until = performance.now() + 2000; (function f() { if (performance.now() > until) return; frames_++; document.querySelector('#map').dispatchEvent(new WheelEvent('wheel', { deltaX: 3, deltaY: 1, cancelable: true })); requestAnimationFrame(f); })(); 1"); await wait(2.4); print("     frames per second while the map is moved:", (Int(await js("frames_")) ?? 0) / 2)
        _ = await js("bivouac.test.map() && 1"); await load("map at rest", 6)
        _ = await js("document.querySelector('#mm').click(); 1"); await wait(0.8); ok("the room is left, its picture let go", await js("document.querySelector('#map').width") == "0")
    }
    func run(_ page: String, backOnly: Bool) async {
        let url = URL(fileURLWithPath: page).absoluteURL; window.appearance = NSAppearance(named: .darkAqua)
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()); await wait(1.5)
        ok("ready is posted", kinds("ready").count == 1); print("     visibility", await js("document.visibilityState"), "| canvas filter", await js("'filter' in CanvasRenderingContext2D.prototype"), "|", await js("navigator.userAgent"))
        await wait(1); var s = await see(); ok("nothing received: inconnu", s.contains("aucune lecture reçue"), s)
        _ = await js(Self.state); _ = await js("bivouac.receive(good()); 1"); await wait(1.5); s = await see()
        if backOnly { await back(); exit(bad == 0 ? 0 : 1) }
        ok("a good state is shown", !s.contains("dead") && s.contains("Je garde la virgule") && s.contains("34 %") && s.contains("1 tâche, 1 illisible"), s); await shot("nuit")
        window.appearance = NSAppearance(named: .aqua); await wait(1.5); ok("day follows the window", await js("document.documentElement.classList.contains('day')") == "1"); await shot("jour")
        _ = await js("document.querySelector('.ask button').click(); bivouac.said('s2', 'Terminal introuvable'); 1"); await wait(0.3); s = await see(); ok("open is posted, the answer shown", kinds("open").first?["session"] as? String == "s2" && s.contains("Terminal introuvable"))
        await tab(["s", "tk", "dk", "mm", "po"]); _ = await js("document.querySelector('#tk').click(); document.querySelector('#tl input').click(); 1"); await wait(0.5); ok("task is posted", kinds("task").first?["done"] as? Bool == true); await shot("taches"); await tab(["tk", "dk", "mm", "po", "checkbox", "more"]); _ = await js("document.querySelector('#dk').click(); 1"); await wait(0.5); ok("documents are asked for", kinds("documents").count == 1); _ = await js("document.querySelector('#po').click(); 1"); await wait(0.6); ok("the portrait is read", await js("document.querySelector('#pl').innerText").contains("Marche le matin")); await shot("portrait"); _ = await js("document.querySelector('#po').click(); 1")
        await wait(7); let n0 = Int(await js("bivouac.test.draws")) ?? 0; await wait(5); let n1 = Int(await js("bivouac.test.draws")) ?? 0
        print("     draws per second at work:", (n1 - n0) / 5, "| ms per draw, median:", await js("[...bivouac.test.cost].sort((a, b) => a - b)[bivouac.test.cost.length >> 1].toFixed(2)"), "| pictures held, MB:", await js("(bivouac.test.pixels * 4 / 1e6).toFixed(0)"))
        await load("at work", 10); _ = await js("bivouac.receive(good({ sessions: good().sessions.map(s => ({ ...s, state: 'repos', crew: [] })) })); 1"); await wait(3); await load("calm", 10)
        await memory()
        _ = await js("bivouac.receive(good({ readAt: Date.now() - 55e3 })); 1"); await wait(1); let before = await see(); await wait(7); s = await see()
        ok("older than 60 s by its own clock: inconnu", !before.contains("Sessions non lues") && s.contains("dernière lecture il y a 1 min"), s); await wait(1); await shot("vieux")
        _ = await js("bivouac.receive({ sessions: 'x' }); 1"); await wait(1); s = await see(); ok("wrong shape: inconnu", s.contains("réponse illisible"), s)
        ok("no error before the forced one", console.isEmpty, console.joined(separator: " ; ")); let e0 = kinds("error").count
        _ = await js("bivouac.receive(good()); 1"); await wait(2.6); s = await see(); ok("known again", !s.contains("inconnu Sessions")); window.setContentSize(NSSize(width: 760, height: 520)); await wait(1.5); await shot("petit")
        _ = await js("window.keep = CanvasRenderingContext2D.prototype.drawImage; CanvasRenderingContext2D.prototype.drawImage = () => { throw new Error('exprès') }; 1"); await wait(1); s = await see()
        ok("exception: inconnu, posted", s.contains("La scène a eu une erreur") && kinds("error").count == e0 + 1, "\(kinds("error").last ?? [:])"); await shot("erreur")
        _ = await js("CanvasRenderingContext2D.prototype.drawImage = window.keep; bivouac.receive(good()); 1"); await wait(1.5); s = await see(); ok("recovers", !s.contains("dead"))
        ok("console clean", console.isEmpty, console.joined(separator: " ; "))
        print(bad == 0 ? "all good" : "\(bad) bad"); exit(bad == 0 ? 0 : 1)
    }
}
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let args = CommandLine.arguments, bench = Bench(out: args.count > 2 ? args[2] : "/tmp")
Task { @MainActor in await bench.run(args[1], backOnly: args.last == "back") }
app.run()

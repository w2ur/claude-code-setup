// Bivouac: a tent in the menu bar that says whether a Claude Code session waits.
import AppKit

// Run by Claude Code beside each of its dialogs: before anything of the app is started.
if CommandLine.arguments.dropFirst().first == "--demande" { exit(Mailbox.ask()) }
if let code = Drawings.run(CommandLine.arguments) { exit(code) }

// A misspelt or newer option must not start a second Bivouac beside the owner's.
if let odd = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") && !["--fenetre", "--demo", "--page", "--apparence", "--capture", "--paysage"].contains($0) }) {
    FileHandle.standardError.write(Data("Option inconnue : \(odd)\n".utf8))
    exit(2)
}

// A pipe whose reader has gone is an error to handle, not a death.
signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let options = LaunchOptions(CommandLine.arguments)
let delegate: any NSApplicationDelegate = CommandLine.arguments.contains("--fenetre") ? WindowDelegate(options: options) : AppDelegate(options: options)
app.delegate = delegate
// The Dock icon is the icon's process; the window's would add a second one. LSUIElement stays, or it would flash at each opening.
app.setActivationPolicy((delegate as? AppDelegate)?.isInDock == true ? .regular : .accessory)
app.run()

// Keys that work anywhere, without the accessibility permission.
import Carbon.HIToolbox
import BivouacCore

@MainActor
final class HotKey {
    enum Outcome: Equatable { case registered, taken, failed(OSStatus) }
    private(set) var outcome: Outcome = .failed(0)
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    init(_ shortcut: Shortcut, _ action: @escaping @MainActor () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, info in
            guard let info else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { me.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        use(shortcut)
    }

    /// macOS lets an app register its own keys, ⇧⌘4 for one: asked for apart.
    private func isSystems(_ shortcut: Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { k in
            k[kHISymbolicHotKeyEnabled] as? Bool == true && k[kHISymbolicHotKeyCode] as? Int == Int(shortcut.code) && (k[kHISymbolicHotKeyModifiers] as? Int).map { $0 & 0x1F00 } == Int(shortcut.modifiers)
        }
    }

    func pause() { if let key { UnregisterEventHotKey(key) }; key = nil }

    @discardableResult func use(_ shortcut: Shortcut) -> Outcome {
        pause()
        guard !isSystems(shortcut) else { outcome = .taken; return outcome }
        // Exclusive: the only way to learn that another app holds it.
        let status = RegisterEventHotKey(shortcut.code, shortcut.modifiers, EventHotKeyID(signature: 0x4249_5655, id: 1),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key)
        outcome = status == noErr ? .registered : status == OSStatus(eventHotKeyExistsErr) ? .taken : .failed(status)
        return outcome
    }
}

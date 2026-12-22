import AppKit
import Carbon.HIToolbox

/// Global shortcut that shows / hides the window from any app (Carbon hot keys need no permission).
struct Shortcut: Equatable {
    var keyCode: UInt32
    var carbonMods: UInt32
    var key: String   // display character, e.g. "N"

    var display: String {
        var s = ""
        if carbonMods & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonMods & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonMods & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonMods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    static func carbon(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

enum HotKey {
    static let defaultsKey = "globalShortcut", disabledKey = "globalShortcutDisabled"
    static var handler: (() -> Void)?
    private static var ref: EventHotKeyRef?
    private static var installed = false

    static var current: Shortcut? {
        get {
            if UserDefaults.standard.bool(forKey: disabledKey) { return nil }
            if let d = UserDefaults.standard.dictionary(forKey: defaultsKey),
               let k = d["code"] as? Int, let m = d["mods"] as? Int, let s = d["key"] as? String {
                return Shortcut(keyCode: UInt32(k), carbonMods: UInt32(m), key: s)
            }
            return Shortcut(keyCode: UInt32(kVK_ANSI_N), carbonMods: UInt32(optionKey), key: "N")   // default: ⌥N
        }
        set {
            if let s = newValue {
                UserDefaults.standard.set(["code": Int(s.keyCode), "mods": Int(s.carbonMods), "key": s.key], forKey: defaultsKey)
                UserDefaults.standard.set(false, forKey: disabledKey)
            } else {
                UserDefaults.standard.set(true, forKey: disabledKey)
            }
            register()
        }
    }

    static func register() {
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.handler?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        guard let s = current else { return }
        RegisterEventHotKey(s.keyCode, s.carbonMods, EventHotKeyID(signature: OSType(0x544F4D4D), id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }
}

extension Shortcut {
    /// Builds a shortcut from a key event, or nil when it has no ⌘/⌥/⌃ modifier
    init?(event e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !mods.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let name: String
        switch Int(e.keyCode) {
        case kVK_Space: name = "Space"
        case kVK_Return: name = "↩"
        case kVK_Tab: name = "⇥"
        default:
            guard let ch = e.charactersIgnoringModifiers?.uppercased(), !ch.isEmpty else { return nil }
            name = ch
        }
        self.init(keyCode: UInt32(e.keyCode), carbonMods: Shortcut.carbon(mods), key: name)
    }
}

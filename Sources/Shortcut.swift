import AppKit
import Carbon.HIToolbox

/// The key combination that turns Caps Pulse on and off in any app. macOS
/// reports only this combination, so it needs no permission and no other keys
/// are ever seen. Other keys are read only while a new one is being chosen in
/// the open menu.
final class Shortcut {
    struct Combo: Codable, Equatable {
        var key: UInt32
        var modifiers: UInt32

        static let standard = Combo(key: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey))

        var text: String {
            var text = ""
            if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
            if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
            if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
            if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
            return text + (Shortcut.keyNames[Int(key)] ?? "?")
        }
    }

    private static weak var current: Shortcut?
    private static let savedKey = "keyboardShortcut"

    private let pressed: () -> Void
    private var registered: EventHotKeyRef?
    private(set) var combo = Combo.standard

    /// False if macOS refused it, for example because another app has it.
    var isWorking: Bool { registered != nil }

    init(pressed: @escaping () -> Void) {
        self.pressed = pressed
        Self.current = self
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Shortcut.current?.pressed() }
            return noErr
        }, 1, &kind, nil, nil)

        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let saved = try? JSONDecoder().decode(Combo.self, from: data) { combo = saved }
        register(combo)
    }

    @discardableResult
    private func register(_ new: Combo) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: 0x43505053, id: 1)
        let result = RegisterEventHotKey(new.key, new.modifiers, id,
                                         GetApplicationEventTarget(), 0, &registered)
        if result != noErr { registered = nil }
        return registered != nil
    }

    private func unregister() {
        if let old = registered { UnregisterEventHotKey(old) }
        registered = nil
    }

    // MARK: Choosing a new one

    private var finished: (() -> Void)?
    private var monitor: Any?
    private var rawKeys: EventHandlerRef?

    var isRecording: Bool { finished != nil }

    /// Uses the next key combination as the shortcut. Which of these ways a key
    /// press arrives while a menu is open depends on the version of macOS, so
    /// all are ready. The menu's own view passes keys to `handle` as well.
    func record(finished: @escaping () -> Void) {
        guard !isRecording else { return }
        self.finished = finished
        unregister()                    // so the present one can be pressed too

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventRawKeyDown))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var code: UInt32 = 0, modifiers: UInt32 = 0
            GetEventParameter(event, EventParamName(kEventParamKeyCode), EventParamType(typeUInt32),
                              nil, MemoryLayout<UInt32>.size, nil, &code)
            GetEventParameter(event, EventParamName(kEventParamKeyModifiers), EventParamType(typeUInt32),
                              nil, MemoryLayout<UInt32>.size, nil, &modifiers)
            let used = MainActor.assumeIsolated {
                Shortcut.current?.handle(key: Int(code), modifiers: Int(modifiers)) ?? false
            }
            return used ? noErr : OSStatus(eventNotHandledErr)
        }, 1, &kind, nil, &rawKeys)
    }

    /// Ends the recording and keeps the present shortcut.
    func cancel() { finish(with: nil) }

    func handle(_ event: NSEvent) -> Bool {
        var modifiers = 0
        if event.modifierFlags.contains(.command) { modifiers |= cmdKey }
        if event.modifierFlags.contains(.option) { modifiers |= optionKey }
        if event.modifierFlags.contains(.control) { modifiers |= controlKey }
        if event.modifierFlags.contains(.shift) { modifiers |= shiftKey }
        return handle(key: Int(event.keyCode), modifiers: modifiers)
    }

    /// Returns whether the key was meant for the recording.
    private func handle(key: Int, modifiers: Int) -> Bool {
        guard isRecording else { return false }
        let modifiers = modifiers & (cmdKey | optionKey | controlKey | shiftKey)
        if key == kVK_Escape, modifiers == 0 {
            cancel()
            return true
        }
        // A plain key, or one with only Shift, would get in the way of typing.
        let strong = modifiers & (cmdKey | optionKey | controlKey) != 0
        guard Self.keyNames[key] != nil, strong || Self.functionKeys.contains(key) else {
            NSSound.beep()
            return true
        }
        finish(with: Combo(key: UInt32(key), modifiers: UInt32(modifiers)))
        return true
    }

    private func finish(with new: Combo?) {
        guard let done = finished else { return }
        finished = nil
        if let monitor = monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let handler = rawKeys { RemoveEventHandler(handler) }
        rawKeys = nil

        if let new = new, register(new) {
            combo = new
            UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.savedKey)
        } else {
            if new != nil { NSSound.beep() }        // macOS refused it
            register(combo)
        }
        done()
    }

    // MARK: Key names

    nonisolated private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
        kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]

    /// Latin names, so the label stays readable with a Cyrillic layout.
    nonisolated fileprivate static let keyNames: [Int: String] = {
        var names: [Int: String] = [
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let others: [(Int, String)] = [
            (kVK_Space, "Space"), (kVK_Return, "↩"), (kVK_Tab, "⇥"), (kVK_Delete, "⌫"),
            (kVK_LeftArrow, "←"), (kVK_RightArrow, "→"), (kVK_UpArrow, "↑"), (kVK_DownArrow, "↓"),
            (kVK_ANSI_Minus, "-"), (kVK_ANSI_Equal, "="), (kVK_ANSI_LeftBracket, "["),
            (kVK_ANSI_RightBracket, "]"), (kVK_ANSI_Backslash, "\\"), (kVK_ANSI_Semicolon, ";"),
            (kVK_ANSI_Quote, "'"), (kVK_ANSI_Comma, ","), (kVK_ANSI_Period, "."),
            (kVK_ANSI_Slash, "/"), (kVK_ANSI_Grave, "`"),
        ]
        let letters: [(Int, String)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"),
            (kVK_ANSI_E, "E"), (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"),
            (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"), (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"),
            (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"),
            (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"),
            (kVK_ANSI_Y, "Y"), (kVK_ANSI_Z, "Z"),
        ]
        let digits: [(Int, String)] = [
            (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"),
            (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"),
            (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"),
        ]
        for (code, name) in others + letters + digits { names[code] = name }
        return names
    }()
}

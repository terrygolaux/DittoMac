import AppKit
import Carbon
import OSLog

struct HotKeyShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    static let standard = HotKeyShortcut(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "V"
    )

    var label: String {
        var prefix = ""
        if modifiers & UInt32(controlKey) != 0 { prefix += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { prefix += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { prefix += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { prefix += "⌘" }
        return prefix + keyLabel
    }

    static func load() -> HotKeyShortcut {
        guard let data = UserDefaults.standard.data(forKey: "historyShortcut"),
              let shortcut = try? JSONDecoder().decode(HotKeyShortcut.self, from: data),
              shortcut.keyCode <= 127,
              shortcut.modifiers & UInt32(controlKey | optionKey | cmdKey) != 0,
              shortcut.modifiers & ~UInt32(controlKey | optionKey | cmdKey | shiftKey) == 0,
              !shortcut.keyLabel.isEmpty else { return .standard }
        return shortcut
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "historyShortcut")
        }
    }

    init(keyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              let characters = event.charactersIgnoringModifiers, !characters.isEmpty else { return nil }
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        let label: String
        switch Int(event.keyCode) {
        case kVK_Space: label = "Espace"
        case kVK_Return: label = "↩"
        case kVK_Tab: label = "⇥"
        case kVK_ANSI_Grave: label = "`"
        case let code where Self.functionKeys[code] != nil:
            label = Self.functionKeys[code] ?? ""
        default:
            guard !characters.unicodeScalars.contains(where: { $0.value < 32 || (0xF700...0xF8FF).contains($0.value) }) else { return nil }
            label = characters.uppercased()
        }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: label)
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}

/// Owns a public Carbon hot-key registration, delivered on the main event loop.
@MainActor
final class HotKeyCenter {
    private static let logger = Logger(subsystem: "dev.terry.DittoMac", category: "GlobalShortcut")
    private var hotKey: EventHotKeyRef?
    /// ⎋ with the shortcut's modifiers, registered only while a paste on release is armed:
    /// with ⌘ held, the panel does not receive ⌘⎋ as an ordinary key event.
    private var cancelHotKey: EventHotKeyRef?
    private static let shortcutSignature: OSType = 0x44544D43 // "DTMC"
    private static let cancelSignature: OSType = 0x44544D58 // "DTMX"
    private var eventHandler: EventHandlerRef?
    private var registered: HotKeyShortcut?
    private var nextID: UInt32 = 1
    private let onPress: () -> Void
    private let onCancel: () -> Void

    init(onPress: @escaping () -> Void, onCancel: @escaping () -> Void = {}) {
        self.onPress = onPress
        self.onCancel = onCancel
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr else { return status }
                return MainActor.assumeIsolated {
                    let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
                    switch identifier.signature {
                    case HotKeyCenter.shortcutSignature: center.onPress()
                    case HotKeyCenter.cancelSignature: center.onCancel()
                    default: return OSStatus(eventNotHandledErr)
                    }
                    return noErr
                }
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandler
        )
        if status != noErr { Self.logger.error("Event handler install failed: \(status)") }
    }

    isolated deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let cancelHotKey { UnregisterEventHotKey(cancelHotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    func register(_ shortcut: HotKeyShortcut) -> OSStatus {
        if registered == shortcut { return noErr }
        guard eventHandler != nil else { return OSStatus(eventNotHandledErr) }
        let identifier = EventHotKeyID(signature: Self.shortcutSignature, id: nextID)
        nextID &+= 1
        var candidate: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, identifier,
                                         GetApplicationEventTarget(), 0, &candidate)
        // Keep the previous registration until the replacement succeeds.
        if status == noErr {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = candidate
            registered = shortcut
        }
        Self.logger.notice("Hot-key registration status: \(status)")
        return status
    }

    /// Registers ⎋ with the current shortcut's modifiers, or removes it.
    func setCancelKeyActive(_ active: Bool) {
        if let cancelHotKey {
            UnregisterEventHotKey(cancelHotKey)
            self.cancelHotKey = nil
        }
        guard active, let registered else { return }
        var candidate: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Escape), registered.modifiers,
                                         EventHotKeyID(signature: Self.cancelSignature, id: 1),
                                         GetApplicationEventTarget(), 0, &candidate)
        if status == noErr { cancelHotKey = candidate }
        Self.logger.notice("Cancel-key registration (active: \(active)) status: \(status)")
    }
}

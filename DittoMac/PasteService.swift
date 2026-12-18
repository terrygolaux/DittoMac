import AppKit
import ApplicationServices
import Carbon

/// Sends ⌘V to the frontmost app. Posting keyboard events requires the Accessibility permission.
enum PasteService {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func sendPasteShortcut() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // kVK_ANSI_V is a physical position, which is V on QWERTY and AZERTY layouts.
        let key = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

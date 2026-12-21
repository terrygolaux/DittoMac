import AppKit
import OSLog
import Carbon
import Observation

@MainActor
@Observable
final class AppModel {
    /// UI tests leave the keychain alone.
    let store = ClipboardStore(directory: UITestConfiguration.current?.directory,
                               keys: UITestConfiguration.current == nil ? .keychain : .fixed())
    /// UI tests use the default shortcut, whatever the user saved.
    private(set) var shortcut = UITestConfiguration.current == nil ? HotKeyShortcut.load() : .standard
    private(set) var shortcutStatus = "Raccourci non initialisé"
    private(set) var shortcutRegistrationFailed = false
    private(set) var hasPermission = PasteService.isTrusted
    private(set) var permissionNotice: String?
    var isRecordingShortcut = false
    var autoPaste = UserDefaults.standard.object(forKey: "autoPaste") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoPaste, forKey: "autoPaste") }
    }
    /// After moving down with the shortcut, releasing its modifiers pastes the selection.
    var pasteOnModifierRelease = UserDefaults.standard.object(forKey: "pasteOnModifierRelease") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pasteOnModifierRelease, forKey: "pasteOnModifierRelease") }
    }
    /// ↩ keeps the formatting of a text and ⇧↩ pastes it as plain text, or the reverse when off.
    var pasteRichTextByDefault = UserDefaults.standard.object(forKey: "pasteRichTextByDefault") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pasteRichTextByDefault, forKey: "pasteRichTextByDefault") }
    }
    var pasteSeparator = UserDefaults.standard.string(forKey: "pasteSeparator")
        .flatMap(PasteSeparator.init(rawValue:)) ?? .standard {
        didSet { UserDefaults.standard.set(pasteSeparator.rawValue, forKey: "pasteSeparator") }
    }
    /// Used with `.custom`; `\n` and `\t` are written as escapes.
    var customSeparator = UserDefaults.standard.string(forKey: "customPasteSeparator") ?? " | " {
        didSet { UserDefaults.standard.set(customSeparator, forKey: "customPasteSeparator") }
    }
    static let standardTextSize = 13.0
    static let textSizeRange = 10.0...24.0
    /// Point size of the titles in the history panel; its other texts and icons follow.
    /// UI tests always start from the standard size and save nothing.
    private(set) var textSize = UITestConfiguration.current != nil ? standardTextSize
        : clampedTextSize(UserDefaults.standard.object(forKey: "historyTextSize") as? Double ?? standardTextSize) {
        didSet {
            if UITestConfiguration.current == nil { UserDefaults.standard.set(textSize, forKey: "historyTextSize") }
        }
    }

    func setTextSize(_ size: Double) { textSize = Self.clampedTextSize(size) }

    private static func clampedTextSize(_ size: Double) -> Double {
        min(max(size, textSizeRange.lowerBound), textSizeRange.upperBound)
    }

    var separatorValue: String { pasteSeparator.value(custom: customSeparator) }
    @ObservationIgnored private var hotKeys: HotKeyCenter?
    @ObservationIgnored private var panel: HistoryPanelController?

    func start() {
        if let testing = UITestConfiguration.current {
            startForUITests(testing)
            return
        }
        store.startMonitoring()
        let panel = HistoryPanelController(model: self)
        self.panel = panel
        let hotKeys = HotKeyCenter(
            onPress: { [weak self] in self?.historyShortcutPressed() },
            onCancel: { [weak panel] in panel?.cancelPasteOnRelease() }
        )
        self.hotKeys = hotKeys
        panel.onPasteArmedChange = { [weak hotKeys] armed in hotKeys?.setCancelKeyActive(armed) }
        reportRegistration(hotKeys.register(shortcut))
    }

    private func startForUITests(_ testing: UITestConfiguration) {
        store.seed(UITestConfiguration.samples.map {
            ClipItem.text($0.text, sourceApp: $0.app, sourceBundleID: $0.bundleID)
        })
        panel = HistoryPanelController(model: self)
        Diagnostics.panel.notice("UI-test mode started")
        if testing.showPanel { panel?.show() }
    }

    func historyShortcutPressed() {
        guard !isRecordingShortcut else { return }
        panel?.showOrAdvance()
    }

    func showHistory() {
        // Opened from the menu: wait for the menu to close so the panel can become key.
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            panel?.show()
        }
    }

    func updateShortcut(_ newShortcut: HotKeyShortcut) {
        let status = hotKeys?.register(newShortcut) ?? OSStatus(eventNotHandledErr)
        if status == noErr {
            shortcut = newShortcut
            newShortcut.save()
        }
        reportRegistration(status)
    }

    private func reportRegistration(_ status: OSStatus) {
        shortcutRegistrationFailed = status != noErr
        shortcutStatus = switch status {
        case noErr: "Raccourci actif : \(shortcut.label)"
        case OSStatus(eventHotKeyExistsErr): "Combinaison déjà utilisée par une autre app. Raccourci conservé : \(shortcut.label)"
        default: "Enregistrement du raccourci impossible (code \(status))."
        }
    }

    func refreshPermission() {
        hasPermission = PasteService.isTrusted
        if hasPermission { permissionNotice = nil }
    }

    func requestPermission() {
        PasteService.requestPermission()
        refreshPermission()
    }

    func reportMissingPermission() {
        refreshPermission()
        permissionNotice = "Élément copié. Autorisez l’accès Accessibilité pour le coller automatiquement."
        NSSound.beep()
    }

    func confirmClear() {
        let alert = NSAlert()
        let pinned = store.history.pinnedCount
        let count = store.history.items.count - pinned
        alert.messageText = "Effacer l’historique ?"
        alert.informativeText = "Les \(count) éléments non épinglés seront supprimés définitivement."
            + (pinned > 0 ? " Les \(pinned) éléments épinglés sont conservés." : "")
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Effacer")
        alert.addButton(withTitle: "Annuler")
        alert.buttons.first?.hasDestructiveAction = true
        NSApplication.shared.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            store.clear()
        }
    }
}

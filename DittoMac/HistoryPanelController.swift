import AppKit
import OSLog
import Carbon
import Observation
import SwiftUI

@MainActor
@Observable
final class HistoryPanelState {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = 0
            Diagnostics.logQuery(query)
        }
    }
    var selection = 0
    var notice: String?
}

private final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A nonactivating panel near the pointer: the app being pasted into keeps its focus.
@MainActor
final class HistoryPanelController {
    private let model: AppModel
    private let state = HistoryPanelState()
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var outsideMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var targetApp: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool { panel != nil }

    func toggle() {
        if panel != nil { dismiss() } else { show() }
    }

    private var results: [ClipItem] { model.store.search(state.query) }

    func show() {
        guard panel == nil else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        targetApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        state.query = ""
        state.selection = 0
        state.notice = nil

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = NSSize(width: min(440, visible.width), height: min(520, visible.height))
        // Open beside the pointer, flipping near an edge and keeping the whole panel visible.
        let preferredX = mouse.x + 12 + size.width <= visible.maxX ? mouse.x + 12 : mouse.x - size.width - 12
        let preferredY = mouse.y - size.height - 12 >= visible.minY ? mouse.y - size.height - 12 : mouse.y + 12
        let origin = NSPoint(
            x: min(max(preferredX, visible.minX), visible.maxX - size.width),
            y: min(max(preferredY, visible.minY), visible.maxY - size.height)
        )
        let panel = HistoryPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView:
            HistoryView(
                store: model.store,
                state: state,
                onPaste: { [weak self] item in self?.paste(item) },
                onTogglePin: { [weak self] item in self?.togglePin(item) },
                onDelete: { [weak self] item in self?.delete(item) }
            )
            .frame(width: size.width, height: size.height)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12))
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        )
        self.panel = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        panel.makeKeyAndOrderFront(nil)
        Diagnostics.panel.notice("Panel shown, key: \(panel.isKeyWindow), target: \(self.targetApp?.localizedName ?? "none", privacy: .public)")
        focusSearchField()
        // SwiftUI may only create the field during the next layout pass.
        DispatchQueue.main.async { [weak self] in
            self?.focusSearchField()
            self?.logFocus("after layout")
        }
    }

    // MARK: Search field focus

    private func logFocus(_ moment: String) {
        let responder = panel?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        Diagnostics.panel.notice("Focus \(moment, privacy: .public): editing search: \(self.isEditingSearch), first responder: \(responder, privacy: .public)")
    }

    /// True while the search field's editor has the keyboard.
    private var isEditingSearch: Bool {
        guard let editor = panel?.firstResponder as? NSTextView else { return false }
        return editor.isFieldEditor
    }

    /// SwiftUI's FocusState is unreliable in a nonactivating panel: focus the AppKit field directly.
    private func focusSearchField(moveCaretToEnd: Bool = false) {
        guard let panel, !isEditingSearch,
              let field = Self.firstEditableTextField(in: panel.contentView) else {
            if panel != nil, !isEditingSearch { Diagnostics.panel.error("Search field not found") }
            return
        }
        panel.makeFirstResponder(field)
        guard moveCaretToEnd else { return }
        // Focusing selects the whole text; wait for the binding to reach the field, then go to the end.
        DispatchQueue.main.async { [weak self] in
            (self?.panel?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil)
        }
    }

    private static func firstEditableTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews {
            if let field = firstEditableTextField(in: subview) { return field }
        }
        return nil
    }

    /// Typing that reaches the panel outside the field still goes to the search.
    private func redirectTyping(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard !isEditingSearch, flags.isDisjoint(with: [.command, .control]),
              let characters = event.characters, !characters.isEmpty,
              !characters.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || (0xF700...0xF8FF).contains($0.value) })
        else { return false }
        Diagnostics.panel.notice("Typing redirected to the search field")
        state.query += characters
        focusSearchField(moveCaretToEnd: true)
        return true
    }

    /// Returns true for the keys the panel handles, so the search field does not receive them.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let panel, event.window === panel else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let items = results
        switch Int(event.keyCode) {
        case kVK_Escape:
            dismiss()
        case kVK_DownArrow:
            if !items.isEmpty { state.selection = min(state.selection + 1, items.count - 1) }
        case kVK_UpArrow:
            state.selection = max(state.selection - 1, 0)
        case kVK_PageDown:
            if !items.isEmpty { state.selection = min(state.selection + 8, items.count - 1) }
        case kVK_PageUp:
            state.selection = max(state.selection - 8, 0)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if items.indices.contains(state.selection) { paste(items[state.selection]) }
        case kVK_Delete where flags.contains(.command), kVK_ForwardDelete where flags.contains(.command):
            if items.indices.contains(state.selection) { delete(items[state.selection]) }
        case kVK_Delete where !isEditingSearch && !flags.contains(.command):
            if !state.query.isEmpty { state.query.removeLast() }
            focusSearchField(moveCaretToEnd: true)
        case kVK_ANSI_P where flags.contains(.command):
            if items.indices.contains(state.selection) { togglePin(items[state.selection]) }
        default:
            // ⌘1…⌘9 paste the matching entry directly, whatever the keyboard layout.
            if flags.contains(.command), let digit = Self.digitKeys[Int(event.keyCode)] {
                if items.indices.contains(digit - 1) { paste(items[digit - 1]) }
                return true
            }
            return redirectTyping(event, flags: flags)
        }
        return true
    }

    private static let digitKeys: [Int: Int] = [
        kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
        kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
        kVK_ANSI_Keypad1: 1, kVK_ANSI_Keypad2: 2, kVK_ANSI_Keypad3: 3, kVK_ANSI_Keypad4: 4,
        kVK_ANSI_Keypad5: 5, kVK_ANSI_Keypad6: 6, kVK_ANSI_Keypad7: 7, kVK_ANSI_Keypad8: 8,
        kVK_ANSI_Keypad9: 9,
    ]

    /// Pinning moves the entry; the selection follows it.
    private func togglePin(_ item: ClipItem) {
        model.store.togglePin(item)
        if let index = results.firstIndex(where: { $0.id == item.id }) { state.selection = index }
    }

    private func delete(_ item: ClipItem) {
        model.store.delete(item)
        state.selection = min(state.selection, max(0, results.count - 1))
    }

    private func paste(_ item: ClipItem) {
        Diagnostics.panel.notice("Paste requested: \(item.kind.rawValue, privacy: .public)")
        // In UI tests, leave the real pasteboard and the frontmost app alone.
        if UITestConfiguration.current != nil {
            state.notice = "Collé : \(item.title)"
            return
        }
        guard model.store.copy(item) else {
            NSSound.beep()
            state.notice = "Cet élément n’est plus disponible."
            return
        }
        let target = targetApp
        dismiss()
        guard model.autoPaste else { return }
        guard PasteService.isTrusted else {
            model.reportMissingPermission()
            return
        }
        target?.activate()
        Task {
            // Let the target app regain its key window before the keystroke arrives.
            try? await Task.sleep(for: .milliseconds(120))
            PasteService.sendPasteShortcut()
        }
    }

    func dismiss() {
        guard let panel else { return }
        self.panel = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        outsideMonitor = nil
        resignObserver = nil
        panel.orderOut(nil)
    }
}

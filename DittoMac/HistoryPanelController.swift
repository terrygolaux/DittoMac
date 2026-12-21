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
    /// The cursor row in the results.
    var selection = 0
    /// Marked entries for a multi-selection, in the order they were marked.
    /// Marks survive a new search, as in fzf.
    var marked: [UUID] = []
    var notice: String?
    /// Set when the shortcut moved the cursor: releasing its modifiers then pastes, as ⌘⇥ switches apps.
    var pasteOnRelease = false

    func isMarked(_ id: UUID) -> Bool { marked.contains(id) }

    /// 1-based position in the marking order, shown on the row.
    func markNumber(of id: UUID) -> Int? { marked.firstIndex(of: id).map { $0 + 1 } }

    func toggleMark(_ id: UUID) {
        if let index = marked.firstIndex(of: id) { marked.remove(at: index) } else { marked.append(id) }
    }

    func mark(_ id: UUID) {
        if !marked.contains(id) { marked.append(id) }
    }
}

private final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The size the user gave the panel by dragging its edges, kept between openings and launches.
/// UI tests always start from the standard size and save nothing.
private enum HistoryPanelSize {
    static let standard = NSSize(width: 440, height: 520)
    static let minimum = NSSize(width: 320, height: 240)
    private static let widthKey = "historyPanelWidth"
    private static let heightKey = "historyPanelHeight"

    static func load() -> NSSize {
        let defaults = UserDefaults.standard
        guard UITestConfiguration.current == nil,
              let width = defaults.object(forKey: widthKey) as? Double,
              let height = defaults.object(forKey: heightKey) as? Double else { return standard }
        return NSSize(width: max(width, minimum.width), height: max(height, minimum.height))
    }

    static func save(_ size: NSSize) {
        guard UITestConfiguration.current == nil else { return }
        UserDefaults.standard.set(Double(size.width), forKey: widthKey)
        UserDefaults.standard.set(Double(size.height), forKey: heightKey)
    }
}

/// Resizes the window from its edges and corners. The resizable style only gives this borderless
/// panel 2 or 3 points to grab, and a click just beside them reaches the app behind, which closes
/// the panel. Everything but the edges lets the mouse through to the content.
private final class ResizeGripView: NSView {
    private struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let bottom = Edges(rawValue: 4)
        static let top = Edges(rawValue: 8)
    }

    private static let thickness: CGFloat = 5
    /// Larger than the edges: the rounded corners leave the very tip of the window transparent.
    private static let cornerSize: CGFloat = 12

    var onResizeEnd: (NSSize) -> Void = { _ in }
    private var drag: (edges: Edges, mouse: NSPoint, frame: NSRect)?

    private func edges(at point: NSPoint) -> Edges {
        guard bounds.contains(point) else { return [] }
        func near(_ distance: CGFloat) -> Edges {
            var edges: Edges = []
            if point.x < distance { edges.insert(.left) }
            if point.x >= bounds.maxX - distance { edges.insert(.right) }
            if point.y < distance { edges.insert(.bottom) }
            if point.y >= bounds.maxY - distance { edges.insert(.top) }
            return edges
        }
        let corner = near(Self.cornerSize)
        let isCorner = !corner.isDisjoint(with: [.left, .right]) && !corner.isDisjoint(with: [.bottom, .top])
        return isCorner ? corner : near(Self.thickness)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        edges(at: convert(point, from: superview)).isEmpty ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        drag = (edges(at: convert(event.locationInWindow, from: nil)), NSEvent.mouseLocation, window.frame)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - drag.mouse.x, dy = mouse.y - drag.mouse.y
        let minimum = HistoryPanelSize.minimum
        var frame = drag.frame
        // The opposite edge stays in place, also once the minimum is reached.
        if drag.edges.contains(.right) {
            frame.size.width = max(minimum.width, drag.frame.width + dx)
        } else if drag.edges.contains(.left) {
            frame.size.width = max(minimum.width, drag.frame.width - dx)
            frame.origin.x = drag.frame.maxX - frame.width
        }
        if drag.edges.contains(.top) {
            frame.size.height = max(minimum.height, drag.frame.height + dy)
        } else if drag.edges.contains(.bottom) {
            frame.size.height = max(minimum.height, drag.frame.height - dy)
            frame.origin.y = drag.frame.maxY - frame.height
        }
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard let window, let drag else { return }
        self.drag = nil
        window.invalidateShadow()
        if window.frame.size != drag.frame.size { onResizeEnd(window.frame.size) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        let corner = Self.cornerSize, edge = Self.thickness
        let width = bounds.width, height = bounds.height
        let innerWidth = max(0, width - 2 * corner), innerHeight = max(0, height - 2 * corner)
        let areas: [(NSRect, Edges)] = [
            (NSRect(x: 0, y: corner, width: edge, height: innerHeight), .left),
            (NSRect(x: width - edge, y: corner, width: edge, height: innerHeight), .right),
            (NSRect(x: corner, y: 0, width: innerWidth, height: edge), .bottom),
            (NSRect(x: corner, y: height - edge, width: innerWidth, height: edge), .top),
            (NSRect(x: 0, y: 0, width: corner, height: corner), [.left, .bottom]),
            (NSRect(x: width - corner, y: 0, width: corner, height: corner), [.right, .bottom]),
            (NSRect(x: 0, y: height - corner, width: corner, height: corner), [.left, .top]),
            (NSRect(x: width - corner, y: height - corner, width: corner, height: corner), [.right, .top]),
        ]
        for (rect, edges) in areas { addCursorRect(rect, cursor: Self.cursor(for: edges)) }
    }

    private static func cursor(for edges: Edges) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch edges {
            case .left: .left
            case .right: .right
            case .bottom: .bottom
            case .top: .top
            case [.left, .bottom]: .bottomLeft
            case [.right, .bottom]: .bottomRight
            case [.left, .top]: .topLeft
            default: .topRight
            }
            return .frameResize(position: position, directions: .all)
        }
        // macOS 14 has no public diagonal cursor.
        return edges.isDisjoint(with: [.left, .right]) ? .resizeUpDown : .resizeLeftRight
    }
}

/// A nonactivating panel near the pointer: the app being pasted into keeps its focus.
@MainActor
final class HistoryPanelController {
    private let model: AppModel
    private let state = HistoryPanelState()
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    /// Turns the global ⎋ registration on while a paste on release is armed.
    var onPasteArmedChange: (Bool) -> Void = { _ in }
    private var outsideMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var targetApp: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool { panel != nil }

    /// As in Ditto: the first press opens the panel, each further press moves down the history,
    /// wrapping to the top after the last entry.
    func showOrAdvance() {
        if panel == nil { show() } else { cycleWithShortcut(by: 1) }
    }

    private func cycle(by offset: Int) {
        let count = results.count
        guard count > 0 else { return }
        state.selection = ((state.selection + offset) % count + count) % count
    }

    private func cycleWithShortcut(by offset: Int) {
        cycle(by: offset)
        setPasteOnRelease(model.pasteOnModifierRelease)
    }

    private func setPasteOnRelease(_ armed: Bool) {
        guard state.pasteOnRelease != armed else { return }
        state.pasteOnRelease = armed
        onPasteArmedChange(armed)
    }

    /// ⎋ before releasing the shortcut: no paste, the panel stays open on the reached entry.
    func cancelPasteOnRelease() {
        guard state.pasteOnRelease else { return }
        setPasteOnRelease(false)
        Diagnostics.panel.notice("Paste on release cancelled")
    }

    /// Pastes once none of the shortcut's modifiers (⇧ aside) is held after navigating with it.
    private func handleFlagsChanged(_ event: NSEvent) {
        guard state.pasteOnRelease, let panel, event.window === panel else { return }
        Diagnostics.panel.debug("flagsChanged: \(event.modifierFlags.rawValue, privacy: .public)")
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let required = model.shortcut.modifiers
        let held = (required & UInt32(controlKey) != 0 && flags.contains(.control))
            || (required & UInt32(optionKey) != 0 && flags.contains(.option))
            || (required & UInt32(cmdKey) != 0 && flags.contains(.command))
        guard !held else { return }
        setPasteOnRelease(false)
        Diagnostics.panel.notice("Shortcut modifiers released: pasting the selection")
        paste(selectedItems(in: results))
    }

    /// True when the event is the global shortcut, with or without an extra ⇧.
    /// The global registration normally swallows the exact combination; this catches ⇧ and UI tests.
    private func isHistoryShortcut(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        let shortcut = model.shortcut
        guard UInt32(event.keyCode) == shortcut.keyCode else { return false }
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        let shift = UInt32(shiftKey)
        return modifiers == shortcut.modifiers
            || (shortcut.modifiers & shift == 0 && modifiers == shortcut.modifiers | shift)
    }

    private var results: [ClipItem] { model.store.search(state.query) }

    func show() {
        guard panel == nil else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        targetApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        state.query = ""
        state.selection = 0
        state.marked = []
        state.notice = nil
        setPasteOnRelease(false)

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let saved = HistoryPanelSize.load()
        let size = NSSize(width: min(saved.width, visible.width), height: min(saved.height, visible.height))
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
        let hostingView = NSHostingView(rootView:
            HistoryView(
                model: model,
                state: state,
                onClick: { [weak self] index in self?.click(at: index) },
                onPaste: { [weak self] item, alternate in
                    self?.paste(self?.targets(for: item) ?? [], alternate: alternate)
                },
                onTogglePin: { [weak self] item in self?.togglePin(self?.targets(for: item) ?? []) },
                onDelete: { [weak self] item in self?.delete(self?.targets(for: item) ?? []) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12))
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        )
        // The window sets the size, not the SwiftUI content.
        hostingView.sizingOptions = []
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        let grips = ResizeGripView(frame: container.bounds)
        // Only a drag by the user is saved, not a size reduced to fit a small screen.
        grips.onResizeEnd = { HistoryPanelSize.save($0) }
        for view in [hostingView, grips] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        panel.contentView = container
        self.panel = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlagsChanged(event) }
            return event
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
        Diagnostics.panel.debug("keyDown \(event.keyCode, privacy: .public), flags \(flags.rawValue, privacy: .public)")
        let items = results
        if isHistoryShortcut(event, flags: flags) {
            // Pressing the shortcut again moves down; with an added ⇧ it moves up.
            let up = flags.contains(.shift) && model.shortcut.modifiers & UInt32(shiftKey) == 0
            cycleWithShortcut(by: up ? -1 : 1)
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            // Escape first cancels the paste on release, then drops the multi-selection, then closes.
            if state.pasteOnRelease {
                cancelPasteOnRelease()
            } else if state.marked.isEmpty { dismiss() } else { state.marked = [] }
        case kVK_Tab:
            // fzf: Tab marks or unmarks the current row and moves on; ⇧Tab moves up.
            guard items.indices.contains(state.selection) else { break }
            state.toggleMark(items[state.selection].id)
            moveCursor(by: flags.contains(.shift) ? -1 : 1, in: items)
        case kVK_DownArrow where flags.contains(.shift), kVK_UpArrow where flags.contains(.shift):
            // ⇧↑/⇧↓ extend the multi-selection, as in a list.
            guard items.indices.contains(state.selection) else { break }
            state.mark(items[state.selection].id)
            moveCursor(by: Int(event.keyCode) == kVK_DownArrow ? 1 : -1, in: items)
            state.mark(items[state.selection].id)
        case kVK_DownArrow:
            moveCursor(by: 1, in: items)
        case kVK_UpArrow:
            moveCursor(by: -1, in: items)
        case kVK_PageDown:
            if !items.isEmpty { state.selection = min(state.selection + 8, items.count - 1) }
        case kVK_PageUp:
            state.selection = max(state.selection - 8, 0)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // ⇧↩ switches between keeping the formatting and plain text.
            paste(selectedItems(in: items), alternate: flags.contains(.shift))
        case kVK_Delete where flags.contains(.command), kVK_ForwardDelete where flags.contains(.command):
            delete(selectedItems(in: items))
        case kVK_Delete where !isEditingSearch && !flags.contains(.command):
            if !state.query.isEmpty { state.query.removeLast() }
            focusSearchField(moveCaretToEnd: true)
        case kVK_ANSI_P where flags.contains(.command):
            togglePin(selectedItems(in: items))
        default:
            // ⌘1…⌘9 paste the matching entry directly, whatever the keyboard layout; ⇧ as with ↩.
            if flags.contains(.command), let digit = Self.digitKeys[Int(event.keyCode)] {
                if items.indices.contains(digit - 1) { paste([items[digit - 1]], alternate: flags.contains(.shift)) }
                return true
            }
            if flags.contains(.command), changeTextSize(event) { return true }
            return redirectTyping(event, flags: flags)
        }
        return true
    }

    /// ⌘+, ⌘− and ⌘0. Plus and minus go by character: their keys move between AZERTY and QWERTY.
    private func changeTextSize(_ event: NSEvent) -> Bool {
        if [kVK_ANSI_0, kVK_ANSI_Keypad0].contains(Int(event.keyCode)) {
            model.setTextSize(AppModel.standardTextSize)
            return true
        }
        switch event.charactersIgnoringModifiers {
        // "=" is ⌘+ without ⇧ on the layouts where they share a key.
        case "+", "=": model.setTextSize(model.textSize + 1)
        case "-", "_": model.setTextSize(model.textSize - 1)
        default: return false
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

    // MARK: Selection

    private func moveCursor(by offset: Int, in items: [ClipItem]) {
        guard !items.isEmpty else { return }
        state.selection = min(max(state.selection + offset, 0), items.count - 1)
    }

    /// Click moves the cursor; ⌘-click toggles a mark; ⇧-click marks the range from the cursor.
    private func click(at index: Int) {
        let items = results
        guard items.indices.contains(index) else { return }
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            state.toggleMark(items[index].id)
        } else if flags.contains(.shift), items.indices.contains(state.selection) {
            let range = min(state.selection, index)...max(state.selection, index)
            // Mark from the cursor towards the click, so the paste order follows the gesture.
            let ordered = index >= state.selection ? Array(range) : Array(range.reversed())
            for row in ordered { state.mark(items[row].id) }
        }
        state.selection = index
    }

    /// The marked entries in marking order, including those hidden by the search,
    /// or the cursor entry when nothing is marked.
    private func selectedItems(in items: [ClipItem]) -> [ClipItem] {
        if !state.marked.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: model.store.history.items.map { ($0.id, $0) })
            return state.marked.compactMap { byID[$0] }
        }
        return items.indices.contains(state.selection) ? [items[state.selection]] : []
    }

    /// A context-menu or double-click action applies to the selection when the row is part of it.
    private func targets(for item: ClipItem) -> [ClipItem] {
        state.isMarked(item.id) ? selectedItems(in: results) : [item]
    }

    // MARK: Actions

    /// Pins every entry unless all are already pinned, which unpins them; the cursor follows.
    private func togglePin(_ items: [ClipItem]) {
        guard let first = items.first else { return }
        model.store.setPinned(items, pinned: items.contains { !$0.isPinned })
        if let index = results.firstIndex(where: { $0.id == first.id }) { state.selection = index }
    }

    private func delete(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        model.store.delete(items)
        let removed = Set(items.map(\.id))
        state.marked.removeAll { removed.contains($0) }
        state.selection = min(state.selection, max(0, results.count - 1))
    }

    /// `alternate` (⇧) pastes texts the other way than the preference: plain instead of formatted, or the reverse.
    private func paste(_ items: [ClipItem], alternate: Bool = false) {
        guard let first = items.first else { return }
        let plainText = alternate == model.pasteRichTextByDefault
        Diagnostics.panel.notice("Paste requested: \(items.count) item(s), first \(first.kind.rawValue, privacy: .public), plain text: \(plainText)")
        let content = items.count > 1 ? ClipItem.combined(items, separator: model.separatorValue) : nil
        if items.count > 1, content == nil {
            NSSound.beep()
            state.notice = "Les images ne peuvent pas être collées ensemble."
            return
        }
        // In UI tests, leave the real pasteboard and the frontmost app alone.
        if UITestConfiguration.current != nil {
            let pasted = plainText ? "Collé en texte brut : " : "Collé : "
            if case .text(let text) = content {
                state.notice = pasted + text.replacingOccurrences(of: "\n", with: " ⏎ ")
            } else {
                state.notice = pasted + (items.count > 1 ? "\(items.count) éléments" : first.title)
            }
            return
        }
        let copied = content.map {
            model.store.copy($0, of: items, separator: model.separatorValue, plainText: plainText)
        } ?? model.store.copy(first, plainText: plainText)
        guard copied else {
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
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        flagsMonitor = nil
        setPasteOnRelease(false)
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        outsideMonitor = nil
        resignObserver = nil
        panel.orderOut(nil)
    }
}

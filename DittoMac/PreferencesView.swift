import AppKit
import Carbon
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    private static var height: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return min(760, max(360, screen - 120))
    }

    var body: some View {
        Form {
            Section("Collage") {
                Toggle("Coller automatiquement dans l’app active", isOn: Binding(
                    get: { model.autoPaste }, set: { model.autoPaste = $0 }
                ))
                Toggle("Coller en relâchant le raccourci après l’avoir répété", isOn: Binding(
                    get: { model.pasteOnModifierRelease }, set: { model.pasteOnModifierRelease = $0 }
                ))
                .help("Comme ⌘⇥ : rappuyer sur la touche du raccourci descend dans l’historique, relâcher les modificateurs colle.")
                Toggle("Coller le texte avec sa mise en forme", isOn: Binding(
                    get: { model.pasteRichTextByDefault }, set: { model.pasteRichTextByDefault = $0 }
                ))
                .help("Le texte copié depuis une page web, Pages ou Mail garde ses styles (RTF, HTML).")
                Text(model.pasteRichTextByDefault
                     ? "↩ garde la mise en forme, ⇧↩ colle en texte brut."
                     : "↩ colle en texte brut, ⇧↩ garde la mise en forme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("Accessibilité") {
                    HStack {
                        Label(model.hasPermission ? "Autorisée" : "Non autorisée",
                              systemImage: model.hasPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.hasPermission ? .green : .orange)
                        if !model.hasPermission {
                            Button("Autoriser l’accès…") { model.requestPermission() }
                        }
                    }
                }
                if !model.hasPermission {
                    Text("Sans cette permission, Ditto Mac remet l’élément dans le presse-papiers et vous collez avec ⌘V. Activez Ditto Mac dans Réglages Système > Confidentialité et sécurité > Accessibilité.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let notice = model.permissionNotice {
                    Text(notice).font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Sélection multiple") {
                SeparatorPreferences(model: model)
            }

            Section("Raccourci") {
                ShortcutRecorder(model: model)
            }

            Section("Affichage") {
                HStack {
                    Stepper("Taille du texte du panneau : \(Int(model.textSize)) pt", value: Binding(
                        get: { model.textSize }, set: { model.setTextSize($0) }
                    ), in: AppModel.textSizeRange)
                    Button("Par défaut") { model.setTextSize(AppModel.standardTextSize) }
                        .disabled(model.textSize == AppModel.standardTextSize)
                }
                Text("Dans le panneau : ⌘+ agrandit, ⌘− réduit, ⌘0 rétablit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Historique") {
                HistoryLimitStepper(store: model.store)
                Toggle("Mettre en pause l’enregistrement", isOn: Binding(
                    get: { model.store.isPaused }, set: { model.store.isPaused = $0 }
                ))
                HStack {
                    Button("Afficher les données dans le Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.directory])
                    }
                    Spacer()
                    Button("Effacer l’historique…", role: .destructive) { model.confirmClear() }
                        .disabled(model.store.history.items.count == model.store.history.pinnedCount)
                }
                Text("Les éléments épinglés (⌘P dans le panneau) restent en tête, ne comptent pas dans la limite et sont conservés lors de l’effacement.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Apps ignorées") {
                IgnoredAppsPreferences(store: model.store)
            }

            Section("Démarrage") {
                LoginItemToggle()
            }
        }
        .formStyle(.grouped)
        // The form scrolls when the window cannot hold it: never taller than the screen.
        .frame(width: 480, height: Self.height)
        .onAppear { model.refreshPermission() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshPermission() }
        }
    }
}

private struct SeparatorPreferences: View {
    @Bindable var model: AppModel

    var body: some View {
        Picker("Séparateur entre les éléments", selection: $model.pasteSeparator) {
            ForEach(PasteSeparator.allCases) { separator in
                Text(separator.label).tag(separator)
            }
        }
        if model.pasteSeparator == .custom {
            TextField("Séparateur personnalisé", text: $model.customSeparator)
                .font(.body.monospaced())
            Text("\\n insère un retour à la ligne, \\t une tabulation.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        LabeledContent("Aperçu") {
            Text(preview)
                .font(.body.monospaced())
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        Text("Utilisé quand plusieurs éléments sont collés ensemble (↩ après ⇥). Une sélection composée uniquement de fichiers est collée comme une liste de fichiers.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// Shows the separator's invisible characters.
    private var preview: String {
        let separator = model.separatorValue
            .replacingOccurrences(of: "\t", with: "⇥")
            .replacingOccurrences(of: "\n", with: "⏎\n")
        return "un" + separator + "deux" + separator + "trois"
    }
}

private struct IgnoredAppsPreferences: View {
    let store: ClipboardStore

    var body: some View {
        if store.ignoredApps.apps.isEmpty {
            Text("Aucune app ignorée.").foregroundStyle(.secondary)
        }
        ForEach(store.ignoredApps.apps) { app in
            HStack {
                Image(nsImage: icon(for: app))
                    .resizable()
                    .frame(width: 20, height: 20)
                Text(app.name)
                Spacer()
                Button {
                    store.ignoredApps.remove(bundleID: app.bundleID)
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Ne plus ignorer \(app.name)")
                .accessibilityLabel("Ne plus ignorer \(app.name)")
            }
            .help(app.bundleID)
        }
        HStack {
            Menu("Ajouter une app ouverte") {
                ForEach(runningApps) { app in
                    Button(app.name) { store.ignoredApps.add(app) }
                }
            }
            .fixedSize()
            Button("Choisir une app…") { chooseApp() }
            Spacer()
            Button("Par défaut") { store.ignoredApps = IgnoredAppList() }
                .disabled(store.ignoredApps == IgnoredAppList())
        }
        Text("Rien de ce qui est copié depuis ces apps n’est enregistré. Les contenus marqués comme confidentiels (mots de passe des gestionnaires comme 1Password) sont de toute façon ignorés, quelle que soit l’app.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// Regular apps currently open, except Ditto Mac and those already ignored.
    private var runningApps: [IgnoredApp] {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> IgnoredApp? in
            guard app.activationPolicy == .regular, let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  !store.ignoredApps.contains(bundleID: bundleID) else { return nil }
            return IgnoredApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        return Set(apps).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func icon(for app: IgnoredApp) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.prompt = "Ignorer"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            store.ignoredApps.add(IgnoredApp(bundleID: bundleID, name: name))
        }
    }
}

private struct HistoryLimitStepper: View {
    let store: ClipboardStore
    @State private var limit = 0

    var body: some View {
        Stepper("Éléments conservés : \(limit)", value: $limit,
                in: ClipboardHistory.limitRange, step: limit < 100 ? 10 : 100)
            .onAppear { limit = store.limit }
            .onChange(of: limit) { _, newValue in
                if newValue != store.limit { store.setLimit(newValue) }
            }
    }
}

private struct ShortcutRecorder: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyMonitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Afficher l’historique")
                Spacer()
                Button(model.isRecordingShortcut ? "Tapez une combinaison…" : model.shortcut.label) {
                    startRecording()
                }
                .accessibilityLabel("Modifier le raccourci de l’historique")
                .accessibilityValue(model.shortcut.label)
                if model.isRecordingShortcut {
                    Button("Annuler") { stopRecording() }
                } else {
                    Button("Par défaut") { model.updateShortcut(.standard) }
                        .disabled(model.shortcut == .standard)
                }
            }
            Text(hint ?? "Utilisez ⌘, ⌃ ou ⌥ avec une touche. Échap pour annuler.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(model.shortcutStatus)
                .font(.caption)
                .foregroundStyle(model.shortcutRegistrationFailed ? .red : .secondary)
        }
        .onDisappear { stopRecording() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { stopRecording() }
        }
    }

    private func startRecording() {
        guard keyMonitor == nil else { return }
        hint = nil
        model.isRecordingShortcut = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == UInt16(kVK_Escape) {
                    stopRecording()
                } else if let shortcut = HotKeyShortcut(event: event) {
                    stopRecording()
                    model.updateShortcut(shortcut)
                } else {
                    hint = "Choisissez une touche accompagnée de ⌘, ⌃ ou ⌥."
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model.isRecordingShortcut = false
    }
}

private struct LoginItemToggle: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = SMAppService.mainApp.status
    @State private var errorMessage: String?

    var body: some View {
        Group {
        Toggle("Lancer Ditto Mac à l’ouverture de session", isOn: Binding(
            get: { status == .enabled || status == .requiresApproval },
            set: { setEnabled($0) }
        ))
        if status == .requiresApproval {
            Button("Ouvrir les réglages d’ouverture de session…") {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
        if let errorMessage {
            Text(errorMessage).font(.caption).foregroundStyle(.red)
        }
        }
        .onAppear { status = SMAppService.mainApp.status }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = SMAppService.mainApp.status }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Modification impossible : \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }
}

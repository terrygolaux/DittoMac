import AppKit
import Carbon
import ServiceManagement
import SwiftUI

struct PreferencesView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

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
                Text("Les contenus marqués comme confidentiels (mots de passe des gestionnaires comme 1Password) ne sont jamais enregistrés.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Démarrage") {
                LoginItemToggle()
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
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

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.save()
    }
}

@main
struct DittoMac: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Ditto Mac", systemImage: "doc.on.clipboard") {
            MenuContent(model: appDelegate.model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            PreferencesView(model: appDelegate.model)
        }
    }
}

private struct MenuContent: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Afficher l’historique (\(model.shortcut.label))") { model.showHistory() }
        Text("\(model.store.history.items.count) éléments")
        if let problem = model.store.persistenceProblem {
            Text(problem)
        }
        Divider()
        Button(model.store.isPaused ? "Reprendre l’enregistrement" : "Mettre en pause") {
            model.store.isPaused.toggle()
        }
        Button("Effacer l’historique…") { model.confirmClear() }
            .disabled(model.store.history.items.count == model.store.history.pinnedCount)
        Divider()
        Button("Préférences…") {
            // Agent app (LSUIElement): SettingsLink opens the window without
            // activating the app, which leaves it behind the frontmost app.
            NSApplication.shared.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Quitter Ditto Mac") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

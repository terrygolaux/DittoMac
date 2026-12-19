import Foundation
import OSLog

/// Panel diagnostics, readable with:
/// log show --last 5m --style compact --predicate 'subsystem == "dev.terry.DittoMac" AND category == "Panel"'
/// Typed text is only shown in Debug builds; Release redacts it.
enum Diagnostics {
    static let panel = Logger(subsystem: "dev.terry.DittoMac", category: "Panel")

    static func logQuery(_ query: String) {
        #if DEBUG
        panel.notice("Query: \"\(query, privacy: .public)\"")
        #else
        panel.notice("Query: \"\(query, privacy: .private)\"")
        #endif
    }
}

/// UI-test mode, Debug builds only: launched with `-UITestMode`, the app uses a temporary
/// history seeded with sample entries, records nothing from the real clipboard, registers
/// no global shortcut and never sends ⌘V. `-UITestShowPanel` opens the panel at launch.
struct UITestConfiguration {
    let showPanel: Bool
    let directory: URL

    static let current: UITestConfiguration? = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-UITestMode") else { return nil }
        return UITestConfiguration(
            showPanel: arguments.contains("-UITestShowPanel"),
            directory: FileManager.default.temporaryDirectory
                .appending(path: "DittoMacUITest-\(UUID().uuidString)", directoryHint: .isDirectory)
        )
        #else
        return nil
        #endif
    }()

    /// Oldest first, so the last one is at the top of the history; each with the app it came from.
    static let samples: [(text: String, app: String, bundleID: String)] = [
        ("export PATH=/usr/local/bin:$PATH", "Terminal", "com.apple.Terminal"),
        ("Bonjour,\nvoici le mot de passe Wi-Fi du bureau\nMerci", "Mail", "com.apple.mail"),
        ("git commit --amend --no-edit", "Terminal", "com.apple.Terminal"),
        ("Réunion de lundi à 10 h", "Notes", "com.apple.Notes"),
        ("https://example.com/documentation", "Safari", "com.apple.Safari"),
    ]
}

import Foundation

/// An app whose copies are never recorded, identified by its bundle identifier.
struct IgnoredApp: Codable, Hashable, Identifiable, Sendable {
    var bundleID: String
    var name: String

    var id: String { bundleID }
}

/// The apps whose copies are never recorded, sorted by name.
/// Plain value without AppKit, shared with the unit tests.
struct IgnoredAppList: Codable, Equatable, Sendable {
    private(set) var apps: [IgnoredApp]

    /// Keychain Access and Passwords: they do not always mark what they copy as concealed.
    static let defaultApps = [
        IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Trousseau d’accès"),
        IgnoredApp(bundleID: "com.apple.Passwords", name: "Mots de passe"),
    ]

    init(apps: [IgnoredApp] = Self.defaultApps) {
        self.apps = []
        for app in apps { add(app) }
    }

    /// Bundle identifiers are case-insensitive for Launch Services.
    func contains(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return apps.contains { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// Returns false when the app is already in the list.
    @discardableResult
    mutating func add(_ app: IgnoredApp) -> Bool {
        guard !app.bundleID.isEmpty, !contains(bundleID: app.bundleID) else { return false }
        apps.append(app)
        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return true
    }

    mutating func remove(bundleID: String) {
        apps.removeAll { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    // MARK: Persistence

    static let defaultsKey = "ignoredApps"

    /// The saved list, or the default one on first launch.
    static func load(from defaults: UserDefaults = .standard) -> IgnoredAppList {
        guard let data = defaults.data(forKey: defaultsKey),
              let apps = try? JSONDecoder().decode([IgnoredApp].self, from: data) else { return IgnoredAppList() }
        return IgnoredAppList(apps: apps)
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

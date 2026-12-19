import Foundation

enum ClipKind: String, Codable, Sendable {
    case text, image, files
}

/// One captured clipboard entry. Images live in a separate file named by `imageFile`.
struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: ClipKind
    let text: String?
    let filePaths: [String]?
    let imageFile: String?
    let imageWidth: Int?
    let imageHeight: Int?
    /// File holding the formatted versions of a text (RTF, HTML), beside the history.
    /// Optional so older archives decode unchanged; var because copying the text again replaces it.
    var richFile: String?
    /// Identical content shares a fingerprint, so copying it again moves it to the top.
    let fingerprint: String
    /// When the content was last put on the pasteboard: copied, copied again or pasted from the history.
    var date: Date
    /// Name of the app that was frontmost when the content was copied.
    var sourceApp: String?
    /// Its bundle identifier, for the icon; optional so older archives decode unchanged.
    var sourceBundleID: String?
    /// Set while the entry is pinned; optional so older archives decode unchanged.
    var pinnedAt: Date?
    /// How often and how recently the entry was pasted from the history: each paste adds 1 and the
    /// sum halves every `usageHalfLife`. Optional so older archives decode unchanged.
    var usage: Double?
    /// When `usage` was last brought up to date.
    var usedAt: Date?

    /// A week: an entry pasted every day keeps its rank, one pasted once a month ago has lost it.
    static let usageHalfLife: TimeInterval = 7 * 24 * 3600
    /// Below this, past use no longer counts: about one paste more than two weeks ago.
    static let minimumSearchBoost = 0.25

    var isPinned: Bool { pinnedAt != nil }
    var hasRichText: Bool { kind == .text && richFile != nil }

    init(id: UUID = UUID(), kind: ClipKind, text: String? = nil, filePaths: [String]? = nil,
         imageFile: String? = nil, imageWidth: Int? = nil, imageHeight: Int? = nil, richFile: String? = nil,
         fingerprint: String, date: Date = Date(), sourceApp: String? = nil, sourceBundleID: String? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.filePaths = filePaths
        self.imageFile = imageFile
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.richFile = richFile
        self.fingerprint = fingerprint
        self.date = date
        self.sourceApp = sourceApp
        self.sourceBundleID = sourceBundleID
    }

    /// The fingerprint ignores the formatting: the same text copied with another style stays one entry.
    static func text(_ text: String, richFile: String? = nil, date: Date = Date(), sourceApp: String? = nil,
                     sourceBundleID: String? = nil) -> ClipItem {
        ClipItem(kind: .text, text: text, richFile: richFile, fingerprint: "t:" + text, date: date,
                 sourceApp: sourceApp, sourceBundleID: sourceBundleID)
    }

    static func files(_ paths: [String], date: Date = Date(), sourceApp: String? = nil,
                      sourceBundleID: String? = nil) -> ClipItem {
        ClipItem(kind: .files, filePaths: paths, fingerprint: "f:" + paths.joined(separator: "\n"),
                 date: date, sourceApp: sourceApp, sourceBundleID: sourceBundleID)
    }

    /// `hash` identifies the image bytes; the store computes it.
    static func image(file: String?, hash: String, width: Int, height: Int,
                      date: Date = Date(), sourceApp: String? = nil, sourceBundleID: String? = nil) -> ClipItem {
        ClipItem(kind: .image, imageFile: file, imageWidth: width, imageHeight: height,
                 fingerprint: "i:" + hash, date: date, sourceApp: sourceApp, sourceBundleID: sourceBundleID)
    }

    /// `usage` as of `date`, decayed since it was last updated.
    func frecency(at date: Date) -> Double {
        guard let usage, let usedAt else { return 0 }
        return usage * exp2(-max(0, date.timeIntervalSince(usedAt)) / Self.usageHalfLife)
    }

    /// What breaks ties between equal search scores: entries pasted often and lately come first.
    func searchBoost(at date: Date) -> Double {
        let value = frecency(at: date)
        return value < Self.minimumSearchBoost ? 0 : value
    }

    mutating func recordPaste(at date: Date) {
        usage = frecency(at: date) + 1
        usedAt = date
    }

    /// Single-line label for the history list.
    var title: String {
        switch kind {
        case .text:
            let line = (text ?? "")
                .split(whereSeparator: \.isNewline)
                .lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return String(line.prefix(300))
        case .files:
            let names = (filePaths ?? []).map { ($0 as NSString).lastPathComponent }
            return names.joined(separator: ", ")
        case .image:
            return "Image \(imageWidth ?? 0) × \(imageHeight ?? 0)"
        }
    }

    /// Number of extra lines beyond the title, shown as a hint for multi-line text.
    var extraLineCount: Int {
        guard kind == .text, let text else { return 0 }
        let lines = text.split(whereSeparator: \.isNewline).filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return max(0, lines.count - 1)
    }

    /// The searched text, capped for long clips.
    var searchCorpus: String {
        let text = searchableText
        return text.count > FuzzyMatcher.maxSearchedCharacters
            ? String(text.prefix(FuzzyMatcher.maxSearchedCharacters))
            : text
    }

    /// What `@app` terms match: the app name, or its bundle identifier when the name is unknown.
    var sourceSearchText: String {
        sourceApp ?? sourceBundleID ?? ""
    }

    var searchableText: String {
        switch kind {
        case .text: text ?? ""
        case .files: (filePaths ?? []).joined(separator: "\n")
        case .image: "image " + title
        }
    }
}

/// Pure history logic: ordering, de-duplication, size limit and search.
struct ClipboardHistory: Equatable, Sendable {
    static let limitRange = 10...5000
    static let defaultLimit = 500

    private(set) var items: [ClipItem]
    private(set) var limit: Int

    init(items: [ClipItem] = [], limit: Int = ClipboardHistory.defaultLimit) {
        let limit = min(max(limit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        self.limit = limit
        self.items = items
        trim()
    }

    /// Display order: pinned entries first, in the order they were pinned, then the rest by recency.
    /// Pinned entries thus keep their ⌘1…⌘9 slots when others are copied.
    var ordered: [ClipItem] {
        let pinned = items.filter(\.isPinned).sorted { ($0.pinnedAt ?? .distantPast) < ($1.pinnedAt ?? .distantPast) }
        return pinned + items.filter { !$0.isPinned }
    }

    var pinnedCount: Int { items.count(where: \.isPinned) }

    func contains(fingerprint: String) -> Bool {
        items.contains { $0.fingerprint == fingerprint }
    }

    /// Inserts `item` at the top. Identical content keeps its existing entry, moved to the top.
    /// Returns the entries that left the history, so the caller can delete their files.
    @discardableResult
    mutating func add(_ item: ClipItem) -> [ClipItem] {
        if let index = items.firstIndex(where: { $0.fingerprint == item.fingerprint }) {
            var existing = items.remove(at: index)
            existing.date = item.date
            // The name and the bundle identifier describe the same app: replace them together.
            if item.sourceApp != nil || item.sourceBundleID != nil {
                existing.sourceApp = item.sourceApp
                existing.sourceBundleID = item.sourceBundleID
            }
            // The latest copy's formatting wins, as the pasteboard would have it; the old file goes.
            var unused: [ClipItem] = []
            if existing.kind == .text, existing.richFile != item.richFile {
                if let old = existing.richFile {
                    unused.append(ClipItem(kind: .text, richFile: old, fingerprint: ""))
                }
                existing.richFile = item.richFile
            }
            items.insert(existing, at: 0)
            // A new file written for a duplicate is not referenced by any entry.
            if let file = item.imageFile, file != existing.imageFile { unused.append(item) }
            return unused
        }
        items.insert(item, at: 0)
        return trim()
    }

    mutating func setPinned(_ pinned: Bool, id: UUID, date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].isPinned != pinned else { return }
        // No trim on unpin: an old entry stays until the next copy pushes it out.
        items[index].pinnedAt = pinned ? date : nil
    }

    /// Moves an entry to the top, as when it is pasted again.
    mutating func promote(id: UUID, date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: index)
        item.date = date
        items.insert(item, at: 0)
    }

    /// Counts a paste of these entries from the history, for the search ranking; the order is unchanged.
    mutating func recordPaste(ids: [UUID], date: Date = Date()) {
        for id in Set(ids) {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            items[index].recordPaste(at: date)
        }
    }

    @discardableResult
    mutating func remove(id: UUID) -> ClipItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// Removes every entry that is not pinned and returns them.
    @discardableResult
    mutating func removeUnpinned() -> [ClipItem] {
        let removed = items.filter { !$0.isPinned }
        items.removeAll { !$0.isPinned }
        return removed
    }

    @discardableResult
    mutating func setLimit(_ newLimit: Int) -> [ClipItem] {
        limit = min(max(newLimit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        return trim()
    }

    /// fzf-style search over the display order, best matches first; among equal matches,
    /// the entries pasted often and lately, then the display order.
    /// ClipboardStore uses its cached variant; this one folds the text on every call.
    func search(_ query: String, now: Date = Date()) -> [ClipItem] {
        FuzzyMatcher.rank(ordered, query: FuzzyQuery(query), tieBreak: { $0.searchBoost(at: now) }) { item, field, caseSensitive in
            FuzzyMatcher.fold(field == .app ? item.sourceSearchText : item.searchCorpus, caseSensitive: caseSensitive)
        }
    }

    /// Pinned entries never count toward the limit and are never evicted.
    @discardableResult
    private mutating func trim() -> [ClipItem] {
        var kept = 0
        var removed: [ClipItem] = []
        items.removeAll { item in
            guard !item.isPinned else { return false }
            kept += 1
            if kept > limit { removed.append(item); return true }
            return false
        }
        return removed
    }
}

/// Text placed between entries when a multi-selection is pasted as text.
enum PasteSeparator: String, CaseIterable, Identifiable, Sendable {
    case newline, blankLine, space, comma, tab, none, custom

    static let standard = PasteSeparator.newline

    var id: String { rawValue }

    var label: String {
        switch self {
        case .newline: "Retour à la ligne"
        case .blankLine: "Ligne vide"
        case .space: "Espace"
        case .comma: "Virgule et espace"
        case .tab: "Tabulation"
        case .none: "Aucun"
        case .custom: "Personnalisé…"
        }
    }

    /// `custom` is only used for `.custom`; there `\n` and `\t` stand for a newline and a tab.
    func value(custom: String) -> String {
        switch self {
        case .newline: "\n"
        case .blankLine: "\n\n"
        case .space: " "
        case .comma: ", "
        case .tab: "\t"
        case .none: ""
        case .custom: Self.unescape(custom)
        }
    }

    static func unescape(_ text: String) -> String {
        var result = ""
        var escaping = false
        for character in text {
            if escaping {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "\\": result.append("\\")
                default: result.append("\\"); result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result.append("\\") }
        return result
    }
}

/// What a multi-selection puts on the pasteboard.
enum PasteContent: Equatable, Sendable {
    case text(String)
    case files([String])
}

extension ClipItem {
    /// Combines several entries, in the given order, into one paste.
    /// Only files give a list of files; otherwise texts and file paths are joined with `separator`.
    /// Images cannot be merged into text and are left out; nil when nothing remains.
    static func combined(_ items: [ClipItem], separator: String = "\n") -> PasteContent? {
        guard !items.isEmpty else { return nil }
        if items.allSatisfy({ $0.kind == .files }) {
            var seen = Set<String>()
            let paths = items.flatMap { $0.filePaths ?? [] }.filter { seen.insert($0).inserted }
            return paths.isEmpty ? nil : .files(paths)
        }
        let pieces = items.compactMap { item -> String? in
            switch item.kind {
            case .text:
                // A copied line often ends with a newline: avoid blank lines between pieces.
                var text = item.text ?? ""
                while text.last?.isNewline == true { text.removeLast() }
                return text
            case .files:
                // Each path is a piece of its own, separated like the other entries.
                return (item.filePaths ?? []).joined(separator: separator)
            case .image:
                return nil
            }
        }
        return pieces.isEmpty ? nil : .text(pieces.joined(separator: separator))
    }
}

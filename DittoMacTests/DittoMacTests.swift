import CryptoKit
import Foundation
import Security
import Testing
import SQLite3

struct ClipboardHistoryTests {
    @Test func newestEntryComesFirst() {
        var history = ClipboardHistory()
        history.add(.text("un"))
        history.add(.text("deux"))
        #expect(history.items.map(\.text) == ["deux", "un"])
    }

    @Test func copyingAgainMovesExistingEntryToTop() {
        var history = ClipboardHistory()
        history.add(.text("un"))
        let firstID = history.items[0].id
        history.add(.text("deux"))
        let removed = history.add(.text("un", sourceApp: "Notes"))
        #expect(removed.isEmpty)
        #expect(history.items.count == 2)
        #expect(history.items[0].id == firstID)
        #expect(history.items[0].sourceApp == "Notes")
    }

    @Test func duplicateImageReturnsItsUnusedFile() {
        var history = ClipboardHistory()
        history.add(.image(file: "a.png", hash: "h", width: 2, height: 2))
        let removed = history.add(.image(file: "b.png", hash: "h", width: 2, height: 2))
        #expect(removed.map(\.imageFile) == ["b.png"])
        #expect(history.items.map(\.imageFile) == ["a.png"])
        #expect(history.add(.image(file: nil, hash: "h", width: 2, height: 2)).isEmpty)
    }

    @Test func copyingTextAgainKeepsTheLatestFormattingAndFreesTheOldFile() {
        var history = ClipboardHistory()
        history.add(.text("titre", richFile: "a.plist"))
        let id = history.items[0].id
        let restyled = history.add(.text("titre", richFile: "b.plist"))
        #expect(restyled.map(\.richFile) == ["a.plist"])
        #expect(history.items.count == 1)
        #expect(history.items[0].id == id)
        #expect(history.items[0].richFile == "b.plist")
        // Copied again without formatting, from a terminal for example: the text becomes plain.
        let plain = history.add(.text("titre"))
        #expect(plain.map(\.richFile) == ["b.plist"])
        #expect(history.items[0].hasRichText == false)
        #expect(history.add(.text("titre")).isEmpty)
    }

    @Test func archivesWithoutFormattingStillDecode() throws {
        let item = ClipItem.text("bonjour", richFile: "r.plist")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
        #expect(json["richFile"] as? String == "r.plist")
        json["richFile"] = nil
        let old = try JSONDecoder().decode(ClipItem.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.text == "bonjour")
        #expect(old.hasRichText == false)
    }

    @Test func limitEvictsOldestEntries() {
        var history = ClipboardHistory(limit: 10)
        for index in 0..<10 { history.add(.text("\(index)")) }
        let removed = history.add(.text("10"))
        #expect(history.items.count == 10)
        #expect(removed.map(\.text) == ["0"])
        #expect(history.items.first?.text == "10")
    }

    @Test func loweringLimitReturnsEvictedEntries() {
        var history = ClipboardHistory(limit: 20)
        for index in 0..<20 { history.add(.text("\(index)")) }
        let removed = history.setLimit(10)
        #expect(removed.map(\.text) == (0..<10).reversed().map { "\($0)" })
        #expect(history.items.map(\.text) == (10..<20).reversed().map { "\($0)" })
    }

    @Test func limitIsClamped() {
        #expect(ClipboardHistory(limit: 1).limit == ClipboardHistory.limitRange.lowerBound)
        var history = ClipboardHistory()
        history.setLimit(1_000_000)
        #expect(history.limit == ClipboardHistory.limitRange.upperBound)
    }

    @Test func promoteAndRemove() {
        var history = ClipboardHistory()
        history.add(.text("a"))
        history.add(.text("b"))
        let a = history.items[1]
        history.promote(id: a.id)
        #expect(history.items.map(\.text) == ["a", "b"])
        #expect(history.remove(id: a.id)?.id == a.id)
        #expect(history.items.map(\.text) == ["b"])
        #expect(history.removeUnpinned().count == 1)
        #expect(history.items.isEmpty)
    }

    @Test func searchMatchesAllWordsIgnoringCaseAndAccents() {
        var history = ClipboardHistory()
        history.add(.text("Réunion de lundi à 10 h"))
        history.add(.text("Liste de courses"))
        history.add(.files(["/Users/terry/Documents/Facture.pdf"]))
        #expect(history.search("").count == 3)
        #expect(history.search("reunion LUNDI").isEmpty) // smart case
        #expect(history.search("reunion lundi").map(\.text) == ["Réunion de lundi à 10 h"])
        #expect(history.search("facture").first?.kind == .files)
        #expect(history.search("lundi courses").isEmpty)
    }

    @Test func titlesSummarizeContent() {
        let text = ClipItem.text("\n   premier  \n\nsecond\ntroisième")
        #expect(text.title == "premier")
        #expect(text.extraLineCount == 2)
        #expect(ClipItem.files(["/a/b.txt", "/c/d"]).title == "b.txt, d")
        #expect(ClipItem.image(file: nil, hash: "x", width: 640, height: 480).title == "Image 640 × 480")
    }

    @Test func entriesSurviveEncoding() throws {
        let item = ClipItem.text("bonjour", date: Date(timeIntervalSince1970: 1000), sourceApp: "Safari",
                                 sourceBundleID: "com.apple.Safari")
        let decoded = try JSONDecoder().decode(ClipItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
    }

    @Test func pinnedEntriesComeFirstInPinOrder() {
        var history = ClipboardHistory()
        for text in ["a", "b", "c", "d"] { history.add(.text(text)) }
        let byText = Dictionary(uniqueKeysWithValues: history.items.map { ($0.text ?? "", $0.id) })
        history.setPinned(true, id: byText["a"]!, date: Date(timeIntervalSince1970: 1))
        history.setPinned(true, id: byText["c"]!, date: Date(timeIntervalSince1970: 2))
        #expect(history.ordered.map(\.text) == ["a", "c", "d", "b"])
        // Copying something new or pasting a pinned entry keeps the pinned slots.
        history.add(.text("e"))
        history.promote(id: byText["c"]!)
        #expect(history.ordered.map(\.text) == ["a", "c", "e", "d", "b"])
        #expect(history.search("").map(\.text) == history.ordered.map(\.text))
        history.setPinned(false, id: byText["a"]!)
        #expect(history.ordered.map(\.text) == ["c", "e", "d", "b", "a"])
        #expect(history.pinnedCount == 1)
    }

    @Test func pinnedEntriesSurviveLimitAndClearing() {
        var history = ClipboardHistory(limit: 10)
        history.add(.text("épinglé"))
        history.setPinned(true, id: history.items[0].id)
        for index in 0..<15 { history.add(.text("\(index)")) }
        #expect(history.items.count == 11)
        #expect(history.ordered.first?.text == "épinglé")
        #expect(history.removeUnpinned().count == 10)
        #expect(history.items.map(\.text) == ["épinglé"])
    }

    @Test func archivesWithoutPinDecode() throws {
        let json = #"{"id":"8C1D2F4E-1111-4222-8333-944455556666","kind":"text","text":"x","fingerprint":"t:x","date":0}"#
        let item = try JSONDecoder().decode(ClipItem.self, from: Data(json.utf8))
        #expect(!item.isPinned)
        #expect(item.sourceBundleID == nil)
    }

    @Test func copyingAgainReplacesTheSourceApp() {
        var history = ClipboardHistory()
        history.add(.text("x", sourceApp: "Safari", sourceBundleID: "com.apple.Safari"))
        history.add(.text("x", sourceApp: "Notes", sourceBundleID: "com.apple.Notes"))
        #expect(history.items[0].sourceApp == "Notes")
        #expect(history.items[0].sourceBundleID == "com.apple.Notes")
        // An unknown source keeps the one already recorded.
        history.add(.text("x"))
        #expect(history.items[0].sourceBundleID == "com.apple.Notes")
    }
}

struct FuzzyMatcherTests {
    private func search(_ query: String, in texts: [String]) -> [String] {
        var history = ClipboardHistory()
        for text in texts.reversed() { history.add(.text(text)) }
        return history.search(query).compactMap(\.text)
    }

    @Test func fuzzyMatchesCharactersInOrder() {
        let texts = ["git commit --amend", "configuration", "tmig"]
        #expect(search("gcm", in: texts) == ["git commit --amend"])
        #expect(search("cfg", in: texts) == ["configuration"])
        #expect(search("mgc", in: texts).isEmpty)
    }

    @Test func wordStartsAndConsecutiveCharactersRankFirst() {
        // Without the query, "a_b_c..." would come first: ranking must beat recency.
        let texts = ["xaxxbxxcxx", "abc", "le xabc", "a bc"]
        #expect(search("abc", in: texts).first == "abc")
        #expect(search("abc", in: texts).last == "xaxxbxxcxx")
        #expect(search("pl", in: ["apple", "pomme lavée"]) == ["pomme lavée", "apple"])
    }

    @Test func equalScoresKeepHistoryOrder() {
        #expect(search("note", in: ["note 2", "note 1"]) == ["note 2", "note 1"])
    }

    @Test func pastedEntriesWinTiesOnly() {
        var history = ClipboardHistory()
        let now = Date()
        for text in ["note 1", "note 2", "note 3", "xaxxbxxcxx", "abc"] { history.add(.text(text, date: now)) }
        let id = { (text: String) in history.items.first { $0.text == text }!.id }
        // note 1 pasted three times, note 2 once: both rise above the more recent note 3.
        for _ in 0..<3 { history.recordPaste(ids: [id("note 1")], date: now) }
        history.recordPaste(ids: [id("note 2")], date: now)
        #expect(history.search("note", now: now).compactMap(\.text) == ["note 1", "note 2", "note 3"])
        // A better match still comes first, however often the other was pasted.
        for _ in 0..<20 { history.recordPaste(ids: [id("xaxxbxxcxx")], date: now) }
        #expect(history.search("abc", now: now).compactMap(\.text) == ["abc", "xaxxbxxcxx"])
        // Without a query the list stays in recency order.
        #expect(history.search("", now: now).compactMap(\.text) == ["abc", "xaxxbxxcxx", "note 3", "note 2", "note 1"])
    }

    @Test func pasteUsageFadesWithTime() {
        var history = ClipboardHistory()
        let start = Date(timeIntervalSince1970: 1_000_000)
        history.add(.text("old habit", date: start))
        history.add(.text("recent", date: start))
        let old = history.items[1].id
        for _ in 0..<4 { history.recordPaste(ids: [old], date: start) }
        let item = history.items[1]
        #expect(item.frecency(at: start) == 4)
        #expect(abs(item.frecency(at: start + ClipItem.usageHalfLife) - 2) < 1e-9)
        // Four pastes two months ago no longer beat the recency order.
        let later = start + 60 * 24 * 3600
        #expect(item.searchBoost(at: later) == 0)
        #expect(history.search("e", now: later).first?.text == "recent")
        // A new paste adds to what is left.
        history.recordPaste(ids: [old], date: start + ClipItem.usageHalfLife)
        #expect(abs(history.items[1].frecency(at: start + ClipItem.usageHalfLife) - 3) < 1e-9)
    }

    @Test func fzfSyntax() {
        let texts = ["https://example.com", "export PATH=/usr/bin", "foo.swift", "swift foo", "exemple"]
        #expect(search("'exa", in: texts) == ["https://example.com"])
        #expect(search("^exp", in: texts) == ["export PATH=/usr/bin"])
        #expect(search(".swift$", in: texts) == ["foo.swift"])
        #expect(search("^foo.swift$", in: texts) == ["foo.swift"])
        #expect(search("swift !foo.", in: texts) == ["swift foo"])
        #expect(Set(search("^https | ^export", in: texts)) == ["https://example.com", "export PATH=/usr/bin"])
        #expect(search("!e", in: texts) == ["foo.swift", "swift foo"])
    }

    @Test func suffixIgnoresTrailingNewline() {
        #expect(search("fin$", in: ["une fin\n", "fin du début"]) == ["une fin\n"])
    }

    @Test func smartCaseAndAccents() {
        let texts = ["Élément Important", "element important"]
        #expect(search("element", in: texts) == texts)
        #expect(search("Imp", in: texts) == ["Élément Important"])
        #expect(search("Élé", in: texts) == ["Élément Important"])
    }

    @Test func queryParsing() {
        #expect(FuzzyQuery("").isEmpty)
        #expect(FuzzyQuery("   ^  ").isEmpty)
        let query = FuzzyQuery("a | b c")
        #expect(query.groups.map(\.count) == [2, 1])
        #expect(FuzzyQuery("!x").groups[0][0].inverse)
        #expect(FuzzyQuery("$").groups[0][0].mode == .fuzzy)
    }

    @Test func appFilter() {
        var history = ClipboardHistory()
        history.add(.text("commande ls", sourceApp: "Terminal", sourceBundleID: "com.apple.Terminal"))
        history.add(.text("https://exemple.fr", sourceApp: "Safari", sourceBundleID: "com.apple.Safari"))
        history.add(.text("liste safari", sourceApp: "Notes", sourceBundleID: "com.apple.Notes"))
        history.add(.text("sans source"))
        history.add(.text("ancien", sourceBundleID: "com.example.Old"))
        func texts(_ query: String) -> [String] { history.search(query).compactMap(\.text) }
        #expect(texts("@safari") == ["https://exemple.fr"])  // the app, not the content
        #expect(texts("@SAF").isEmpty)                        // smart case
        #expect(texts("@term ls") == ["commande ls"])
        #expect(texts("@term exemple").isEmpty)
        #expect(Set(texts("@safari | @notes")) == ["https://exemple.fr", "liste safari"])
        #expect(texts("!@terminal !@safari !@notes") == ["ancien", "sans source"])
        #expect(texts("@^not") == ["liste safari"])
        #expect(texts("@old") == ["ancien"])                  // no name: the bundle identifier
        #expect(texts("'@safari").isEmpty)                    // quoted: searched in the content
        #expect(FuzzyQuery("@").isEmpty)
        #expect(FuzzyQuery("!@x").groups[0][0].field == .app)
        #expect(FuzzyQuery("!@x").groups[0][0].inverse)
    }

    @Test func appFilterKeepsContentRanking() {
        // Recency would put "xaxxbxxcxx" first: the content score must still decide.
        var history = ClipboardHistory()
        history.add(.text("abc", sourceApp: "Notes"))
        history.add(.text("xaxxbxxcxx", sourceApp: "Notes"))
        #expect(history.search("@notes abc").compactMap(\.text) == ["abc", "xaxxbxxcxx"])
        #expect(FuzzyMatcher.highlights(of: FuzzyQuery("@notes abc"), in: "abc").positions == [0, 1, 2])
    }

    @Test func highlightsReportCharacterOffsets() {
        let result = FuzzyMatcher.highlights(of: FuzzyQuery("gcm"), in: "git commit --amend")
        #expect(result.matchesAll)
        #expect(result.positions == [0, 4, 6])
        let accented = FuzzyMatcher.highlights(of: FuzzyQuery("ete"), in: "été")
        #expect(accented.positions == [0, 1, 2])
    }

    @Test func bestLinePrefersLineMatchingEverything() throws {
        let text = "Bonjour,\nvoici le mot de passe Wi-Fi\nmerci"
        let best = try #require(FuzzyMatcher.bestLine(in: text, query: FuzzyQuery("wifi")))
        #expect(best.line == "voici le mot de passe Wi-Fi")
        #expect(FuzzyMatcher.bestLine(in: text, query: FuzzyQuery("zzz")) == nil)
    }

    @Test func largeHistoryStaysFast() {
        let items = (0..<5000).map { ClipItem.text("élément numéro \($0) avec un peu de texte à parcourir") }
        let history = ClipboardHistory(items: items, limit: 5000)
        let start = Date()
        let results = history.search("nm 4999")
        #expect(results.first?.text?.contains("4999") == true)
        #expect(Date().timeIntervalSince(start) < 1)
    }
}

struct CombinedPasteTests {
    @Test func textsJoinOnePerLineWithoutTrailingNewlines() {
        let items = [ClipItem.text("un\n"), .text("deux"), .text("trois\r\n")]
        #expect(ClipItem.combined(items) == .text("un\ndeux\ntrois"))
        #expect(ClipItem.combined(items, separator: ", ") == .text("un, deux, trois"))
    }

    @Test func multiLineTextKeepsItsInnerLines() {
        #expect(ClipItem.combined([.text("a\nb"), .text("c")]) == .text("a\nb\nc"))
    }

    @Test func onlyFilesStayFilesWithoutDuplicates() {
        let items = [ClipItem.files(["/a", "/b"]), .files(["/b", "/c"])]
        #expect(ClipItem.combined(items) == .files(["/a", "/b", "/c"]))
    }

    @Test func mixedContentBecomesTextAndSkipsImages() {
        let image = ClipItem.image(file: "x.png", hash: "h", width: 1, height: 1)
        let items = [ClipItem.text("note"), .files(["/tmp/a.txt"]), image]
        #expect(ClipItem.combined(items) == .text("note\n/tmp/a.txt"))
        #expect(ClipItem.combined([image, image]) == nil)
        #expect(ClipItem.combined([]) == nil)
    }
}

struct PasteSeparatorTests {
    @Test func presetValues() {
        #expect(PasteSeparator.standard.value(custom: "x") == "\n")
        #expect(PasteSeparator.blankLine.value(custom: "") == "\n\n")
        #expect(PasteSeparator.comma.value(custom: "") == ", ")
        #expect(PasteSeparator.tab.value(custom: "") == "\t")
        #expect(PasteSeparator.none.value(custom: "x") == "")
    }

    @Test func customSeparatorUnescapes() {
        #expect(PasteSeparator.custom.value(custom: " | ") == " | ")
        #expect(PasteSeparator.custom.value(custom: ";\\n") == ";\n")
        #expect(PasteSeparator.custom.value(custom: "\\t-\\\\n") == "\t-\\n")
        #expect(PasteSeparator.custom.value(custom: "a\\") == "a\\")
        #expect(PasteSeparator.custom.value(custom: "\\x") == "\\x")
    }

    @Test func separatorAppliesToTextsAndPathsButNotToFileLists() {
        let items = [ClipItem.text("a"), .files(["/b", "/c"])]
        #expect(ClipItem.combined(items, separator: ", ") == .text("a, /b, /c"))
        #expect(ClipItem.combined([.files(["/b"]), .files(["/c"])], separator: ", ") == .files(["/b", "/c"]))
    }
}

struct IgnoredAppListTests {
    @Test func defaultListIgnoresKeychainAccess() {
        let list = IgnoredAppList()
        #expect(list.contains(bundleID: "com.apple.keychainaccess"))
        #expect(list.contains(bundleID: "COM.APPLE.KEYCHAINACCESS"))
        #expect(!list.contains(bundleID: "com.apple.Terminal"))
        #expect(!list.contains(bundleID: nil))
    }

    @Test func addingKeepsNamesSortedAndRefusesDuplicates() {
        var list = IgnoredAppList(apps: [])
        let added = [
            list.add(IgnoredApp(bundleID: "com.apple.Terminal", name: "Terminal")),
            list.add(IgnoredApp(bundleID: "com.googlecode.iterm2", name: "iTerm")),
            list.add(IgnoredApp(bundleID: "com.apple.terminal", name: "Terminal bis")),
            list.add(IgnoredApp(bundleID: "", name: "Sans identifiant")),
        ]
        #expect(added == [true, true, false, false])
        #expect(list.apps.map(\.name) == ["iTerm", "Terminal"])
        list.remove(bundleID: "COM.APPLE.TERMINAL")
        #expect(list.apps.map(\.bundleID) == ["com.googlecode.iterm2"])
    }

    @Test func savedListSurvivesReloadEvenWhenEmpty() throws {
        let defaults = try #require(UserDefaults(suiteName: "IgnoredAppListTests"))
        defaults.removePersistentDomain(forName: "IgnoredAppListTests")
        #expect(IgnoredAppList.load(from: defaults) == IgnoredAppList())
        IgnoredAppList(apps: []).save(to: defaults)
        #expect(IgnoredAppList.load(from: defaults).apps.isEmpty)
        defaults.removePersistentDomain(forName: "IgnoredAppListTests")
    }
}

struct HistoryDatabaseTests {
    private let cipher = HistoryCipher(key: SymmetricKey(size: .bits256))

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "HistoryDatabaseTests-\(UUID().uuidString).sqlite")
    }

    private func remove(_ url: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
    }

    @Test func savedHistoryReadsBackInOrder() throws {
        let url = temporaryURL()
        defer { remove(url) }
        var history = ClipboardHistory()
        history.add(.text("un", richFile: "a.plist", sourceApp: "Notes", sourceBundleID: "com.apple.Notes"))
        history.add(.files(["/tmp/x"]))
        history.add(.image(file: "i.png", hash: "h", width: 3, height: 4))
        history.setPinned(true, id: history.items[2].id)
        try HistoryDatabase(url: url, cipher: cipher).sync(history.items)
        #expect(try HistoryDatabase(url: url, cipher: cipher).load() == history.items)
    }

    @Test func syncWritesOnlyWhatChanged() throws {
        let url = temporaryURL()
        defer { remove(url) }
        let database = try HistoryDatabase(url: url, cipher: cipher)
        var history = ClipboardHistory(limit: 5000)
        for index in 0..<5000 { history.add(.text("élément \(index)")) }
        #expect(try database.sync(history.items) == 5000)
        #expect(try database.sync(history.items) == 0)

        history.add(.text("nouveau"))
        #expect(try database.sync(history.items) == 2) // the new entry, and the oldest pushed out

        history.promote(id: history.items[2500].id)
        #expect(try database.sync(history.items) == 1)

        history.setPinned(true, id: history.items[10].id)
        #expect(try database.sync(history.items) == 1)

        history.remove(id: history.items[42].id)
        #expect(try database.sync(history.items) == 1)

        // A paste from a multi-selection keeps the order but is saved for the ranking.
        history.recordPaste(ids: [history.items[100].id])
        #expect(try database.sync(history.items) == 1)

        #expect(try HistoryDatabase(url: url, cipher: cipher).load() == history.items)
    }

    @Test func reopenedDatabaseKeepsSyncingIncrementally() throws {
        let url = temporaryURL()
        defer { remove(url) }
        var history = ClipboardHistory()
        for index in 0..<10 { history.add(.text("\(index)")) }
        try HistoryDatabase(url: url, cipher: cipher).sync(history.items)

        let reopened = try HistoryDatabase(url: url, cipher: cipher)
        #expect(try reopened.load() == history.items)
        history.promote(id: history.items[9].id)
        #expect(try reopened.sync(history.items) == 1)
        #expect(try HistoryDatabase(url: url, cipher: cipher).load() == history.items)
    }

    @Test func unreadableRowsAreDropped() throws {
        let url = temporaryURL()
        defer { remove(url) }
        var history = ClipboardHistory()
        history.add(.text("gardé"))
        try HistoryDatabase(url: url, cipher: cipher).sync(history.items)
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        sqlite3_exec(db, "INSERT INTO entries VALUES ('\(UUID().uuidString)', 99, x'00')", nil, nil, nil)
        sqlite3_close(db)

        #expect(try HistoryDatabase(url: url, cipher: cipher).load() == history.items)
        sqlite3_open(url.path, &db)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT count(*) FROM entries", -1, &statement, nil)
        sqlite3_step(statement)
        #expect(sqlite3_column_int(statement, 0) == 1)
        sqlite3_finalize(statement)
        sqlite3_close(db)
    }
}

struct CLITests {
    private let cipher = HistoryCipher(key: SymmetricKey(size: .bits256))

    @Test func listNumbersPinnedEntriesFirstOnOneLineEach() {
        var history = ClipboardHistory()
        history.add(.text("un"))
        history.add(.text("\n  a\tb\u{1B}[31m\nsuite"))
        history.setPinned(true, id: history.items[1].id)
        let ordered = CLI.ordered(history.items)
        #expect(CLI.list(ordered) == "1\tun\n2\ta b [31m\n")
    }

    @Test func getReturnsTheContentAsItIs() throws {
        let items = [ClipItem.text("a\nb"), .files(["/tmp/x", "/tmp/y"]), .image(file: "i.png", hash: "h", width: 1, height: 1)]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let images = directory.appending(path: "Images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try cipher.write(Data("png".utf8), to: images.appending(path: "i.png"))
        func content(_ number: String) throws -> String {
            String(decoding: try CLI.content(number: number, in: items, directory: directory, cipher: cipher), as: UTF8.self)
        }
        #expect(try content("1") == "a\nb")
        #expect(try content("2") == "/tmp/x\n/tmp/y\n")
        #expect(try content("3") == "png")
        for wrong in ["0", "4", "x"] {
            #expect(throws: CLI.Failure.self) { try content(wrong) }
        }
    }

    @Test func readingNeverWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "history.sqlite")
        #expect(throws: (any Error).self) { try HistoryDatabase.readItems(at: url, cipher: cipher) }
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // Closed cleanly, as after the app quits: no -wal file is left.
        do { try HistoryDatabase(url: url, cipher: cipher).sync([.text("deux"), .text("un")]) }
        #expect(try HistoryDatabase.readItems(at: url, cipher: cipher).map(\.text) == ["deux", "un"])

        var connection: OpaquePointer?
        sqlite3_open(url.path, &connection)
        sqlite3_exec(connection, "INSERT INTO entries VALUES ('broken', 99, X'00')", nil, nil, nil)
        #expect(try HistoryDatabase.readItems(at: url, cipher: cipher).map(\.text) == ["deux", "un"])
        // The unreadable row is still there.
        var statement: OpaquePointer?
        sqlite3_prepare_v2(connection, "SELECT COUNT(*) FROM entries", -1, &statement, nil)
        sqlite3_step(statement)
        #expect(sqlite3_column_int(statement, 0) == 3)
        sqlite3_finalize(statement)
        sqlite3_close(connection)
    }
}

@MainActor
struct HistoryEncryptionTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "HistoryEncryption-\(UUID().uuidString)")
    private let key = SymmetricKey(size: .bits256)
    private let secret = "mot-de-passe-très-secret"

    private var database: URL { directory.appending(path: "history.sqlite") }

    /// Everything on disk, to look for plain text in.
    private func bytesOnDisk() throws -> Data {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        var bytes = Data()
        while let url = files?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                bytes += try Data(contentsOf: url)
            }
        }
        return bytes
    }

    /// A history as the previous version left it: plain rows, one of them deleted, and plain files.
    private func writePlainHistory() throws -> [ClipItem] {
        for folder in ["Images", "RichText"] {
            try FileManager.default.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: true)
        }
        try Data("\(secret) image".utf8).write(to: directory.appending(path: "Images/i.png"))
        try Data("\(secret) rtf".utf8).write(to: directory.appending(path: "RichText/a.plist"))
        let items = [ClipItem.image(file: "i.png", hash: "h", width: 1, height: 1),
                     .text(secret, richFile: "a.plist")]
        var db: OpaquePointer?
        sqlite3_open(database.path, &db)
        defer { sqlite3_close(db) }
        var sql = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE items (id TEXT PRIMARY KEY NOT NULL, seq INTEGER NOT NULL, data BLOB NOT NULL) WITHOUT ROWID;
            CREATE INDEX items_seq ON items (seq);
            PRAGMA user_version = 1;
            """
        for (offset, item) in (items + [.text("\(secret) effacé")]).enumerated() {
            let hex = try JSONEncoder().encode(item).map { String(format: "%02x", $0) }.joined()
            sql += "INSERT INTO items VALUES ('\(item.id.uuidString)', \(10 - offset), X'\(hex)');"
        }
        sql += "DELETE FROM items WHERE seq = 8;"
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        return items
    }

    @Test func plainHistoryIsEncryptedAndLeavesNoPlainText() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let items = try writePlainHistory()
        #expect(try bytesOnDisk().range(of: Data(secret.utf8)) != nil)

        let store = ClipboardStore(directory: directory, keys: .fixed(key))
        #expect(store.persistenceProblem == nil)
        #expect(store.history.items == items)
        #expect(store.imageData(for: items[0]) == Data("\(secret) image".utf8))
        #expect(try bytesOnDisk().range(of: Data(secret.utf8)) == nil)
        // And it reads back on the next launch.
        #expect(ClipboardStore(directory: directory, keys: .fixed(key)).history.items == items)
    }

    @Test func unavailableKeyLeavesEverythingAsItWas() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try writePlainHistory()
        let before = try bytesOnDisk()
        let denied = HistoryKeySource(read: { throw HistoryKeySource.Failure(status: errSecAuthFailed) },
                                      create: { Issue.record("must not create a key"); return key })
        let store = ClipboardStore(directory: directory, keys: denied)
        #expect(store.persistenceProblem != nil)
        #expect(store.history.items.isEmpty)
        #expect(try bytesOnDisk() == before)
    }

    @Test(arguments: [true, false])
    func historyWithoutItsKeyIsMovedAside(keyIsGone: Bool) throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try writePlainHistory()
        _ = ClipboardStore(directory: directory, keys: .fixed(key))
        let other = SymmetricKey(size: .bits256)
        // Either no key is left in the keychain, or another one is.
        let keys = keyIsGone ? HistoryKeySource(read: { nil }, create: { other }) : .fixed(other)
        let store = ClipboardStore(directory: directory, keys: keys)
        #expect(store.persistenceProblem == nil)
        #expect(store.history.items.isEmpty)
        let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .first { $0.hasPrefix("unreadable-") })
        for path in ["history.sqlite", "Images/i.png", "RichText/a.plist"] {
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: aside).appending(path: path).path))
        }
    }

    @Test func sealedDataOpensOnlyWithItsContext() throws {
        let cipher = HistoryCipher(key: key)
        let sealed = try cipher.seal(Data(secret.utf8), context: "a")
        #expect(try cipher.open(sealed, context: "a") == Data(secret.utf8))
        #expect(throws: (any Error).self) { try cipher.open(sealed, context: "b") }
    }
}

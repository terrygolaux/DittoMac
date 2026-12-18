import Foundation
import Testing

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
        #expect(history.removeAll().count == 1)
        #expect(history.items.isEmpty)
    }

    @Test func searchMatchesAllWordsIgnoringCaseAndAccents() {
        var history = ClipboardHistory()
        history.add(.text("Réunion de lundi à 10 h"))
        history.add(.text("Liste de courses"))
        history.add(.files(["/Users/terry/Documents/Facture.pdf"]))
        #expect(history.search("").count == 3)
        #expect(history.search("reunion LUNDI").map(\.text) == ["Réunion de lundi à 10 h"])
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
        let item = ClipItem.text("bonjour", date: Date(timeIntervalSince1970: 1000), sourceApp: "Safari")
        let decoded = try JSONDecoder().decode(ClipItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
    }
}

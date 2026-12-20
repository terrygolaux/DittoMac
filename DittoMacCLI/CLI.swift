import Foundation

/// What `dittomac` prints. Entries are numbered as the panel shows them: pinned first, then by recency.
enum CLI {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static let usage = """
        Usage: dittomac list        numbered entries, one per line
               dittomac get <n>     content of entry n

        """

    static func ordered(_ items: [ClipItem]) -> [ClipItem] {
        // The widest limit: the app's own setting decides what is stored, not this tool.
        ClipboardHistory(items: items, limit: ClipboardHistory.limitRange.upperBound).ordered
    }

    /// `number<TAB>title` lines. Control characters are replaced, so a copied escape sequence
    /// cannot drive the terminal and a tab cannot add a column.
    static func list(_ items: [ClipItem]) -> String {
        items.enumerated().map { index, item in
            let title = String(String.UnicodeScalarView(item.title.unicodeScalars.map {
                $0.properties.generalCategory == .control ? " " : $0
            }))
            return "\(index + 1)\t\(title)\n"
        }.joined()
    }

    /// A text exactly as copied; the paths of files, one per line; the PNG of an image, decrypted.
    static func content(number: String, in items: [ClipItem], directory: URL,
                        cipher: HistoryCipher) throws -> Data {
        guard let number = Int(number), number >= 1, number <= items.count else {
            throw Failure(description: "no entry \(number) (the history has \(items.count))")
        }
        let item = items[number - 1]
        switch item.kind {
        case .text:
            return Data((item.text ?? "").utf8)
        case .files:
            return Data((item.filePaths ?? []).map { $0 + "\n" }.joined().utf8)
        case .image:
            guard let file = item.imageFile else { throw Failure(description: "image file missing") }
            return try cipher.read(directory.appending(path: "Images").appending(path: file))
        }
    }
}

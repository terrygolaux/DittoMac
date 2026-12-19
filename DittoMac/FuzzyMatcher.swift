import Foundation

/// A parsed fzf-style query: space-separated terms must all match; `a | b` matches either.
///
/// Term syntax, as in fzf: `abc` fuzzy, `'abc` exact, `^abc` prefix, `abc$` suffix,
/// `^abc$` whole text, `!abc` excludes (also `!^abc`, `!abc$`).
/// `@abc` matches the name of the app the entry was copied from instead of its content, with
/// the same modifiers (`@'abc`, `@^abc`, `@abc$`, `!@abc`); it filters without changing the ranking.
/// Smart case: a term is case-sensitive only when it contains an uppercase letter.
/// Accents are always ignored.
struct FuzzyQuery: Equatable, Sendable {
    enum Mode: Equatable, Sendable { case fuzzy, exact, prefix, suffix, equal }
    /// What a term is matched against.
    enum Field: Equatable, Sendable { case content, app }

    struct Term: Equatable, Sendable {
        let pattern: [UInt32]
        let mode: Mode
        let inverse: Bool
        let caseSensitive: Bool
        let field: Field
    }

    /// Every group must match; within a group, one term is enough.
    let groups: [[Term]]

    var isEmpty: Bool { groups.isEmpty }

    init(_ query: String) {
        var groups: [[Term]] = []
        var joinNext = false
        for token in query.split(whereSeparator: \.isWhitespace) {
            if token == "|" {
                joinNext = !groups.isEmpty
                continue
            }
            guard let term = Self.parse(token) else { continue }
            if joinNext { groups[groups.count - 1].append(term) } else { groups.append([term]) }
            joinNext = false
        }
        self.groups = groups
    }

    private static func parse(_ token: Substring) -> Term? {
        var text = token
        var inverse = false
        var mode = Mode.fuzzy
        if text.hasPrefix("!") {
            inverse = true
            mode = .exact
            text = text.dropFirst()
        }
        var field = Field.content
        if text.hasPrefix("@") {
            field = .app
            text = text.dropFirst()
        }
        if text.hasPrefix("'") {
            mode = .exact
            text = text.dropFirst()
        } else if text.hasPrefix("^") {
            mode = .prefix
            text = text.dropFirst()
        }
        if text.count > 1, text.hasSuffix("$"), !text.hasSuffix("\\$") {
            mode = mode == .prefix ? .equal : .suffix
            text = text.dropLast()
        }
        guard !text.isEmpty else { return nil }
        let caseSensitive = text.contains { $0.isUppercase }
        return Term(pattern: FuzzyMatcher.fold(String(text), caseSensitive: caseSensitive),
                    mode: mode, inverse: inverse, caseSensitive: caseSensitive, field: field)
    }
}

/// Scoring follows fzf's v1 algorithm: the shortest window holding the pattern,
/// with bonuses for word starts and consecutive characters, and penalties for gaps.
enum FuzzyMatcher {
    struct Match: Equatable {
        var score: Int
        var positions: [Int]
    }

    /// Longest text prefix searched per entry, to keep each keystroke fast on huge clips.
    static let maxSearchedCharacters = 200_000

    private static let scoreMatch = 16
    private static let scoreGapStart = -3
    private static let scoreGapExtension = -1
    private static let bonusBoundary = scoreMatch / 2
    private static let bonusNonWord = scoreMatch / 2
    private static let bonusCamel123 = bonusBoundary + scoreGapExtension
    private static let bonusConsecutive = -(scoreGapStart + scoreGapExtension)
    private static let bonusFirstCharMultiplier = 2
    private static let bonusBoundaryWhite = bonusBoundary + 2
    private static let bonusBoundaryDelimiter = bonusBoundary + 1

    /// Removes accents, and case unless `caseSensitive`; returns Unicode scalar values.
    static func fold(_ string: String, caseSensitive: Bool) -> [UInt32] {
        let options: String.CompareOptions = caseSensitive
            ? [.diacriticInsensitive]
            : [.caseInsensitive, .diacriticInsensitive]
        return string.folding(options: options, locale: nil).unicodeScalars.map(\.value)
    }

    /// Folds one character to one scalar, so match positions are character offsets.
    static func foldPerCharacter(_ characters: [Character], caseSensitive: Bool) -> [UInt32] {
        characters.map { fold(String($0), caseSensitive: caseSensitive).first ?? 0 }
    }

    // MARK: Ranking

    /// Sums the best term score of every group, or nil when the entry does not match.
    /// `text` returns the folded text of a field for the requested case sensitivity.
    static func score(_ query: FuzzyQuery,
                      text: (_ field: FuzzyQuery.Field, _ caseSensitive: Bool) -> [UInt32]) -> Int? {
        var total = 0
        for group in query.groups {
            var best: Int?
            for term in group {
                let match = self.match(term, in: text(term.field, term.caseSensitive), positions: false)
                if term.inverse {
                    if match == nil { best = max(best ?? 0, 0) }
                } else if let match {
                    // An app filter keeps the content ranking: entries from that app stay in their order.
                    best = max(best ?? .min, term.field == .app ? 0 : match.score)
                }
            }
            guard let best else { return nil }
            total += best
        }
        return total
    }

    /// Matching entries by descending score; equal scores go by descending `tieBreak`, then keep their original order.
    static func rank<Item>(_ items: [Item], query: FuzzyQuery, tieBreak: (Item) -> Double = { _ in 0 },
                           text: (Item, _ field: FuzzyQuery.Field, _ caseSensitive: Bool) -> [UInt32]) -> [Item] {
        guard !query.isEmpty else { return items }
        var scored: [(index: Int, score: Int, tie: Double)] = []
        for (index, item) in items.enumerated() {
            if let score = score(query, text: { text(item, $0, $1) }) {
                scored.append((index, score, tieBreak(item)))
            }
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.tie != $1.tie { return $0.tie > $1.tie }
            return $0.index < $1.index
        }
        return scored.map { items[$0.index] }
    }

    // MARK: Highlighting

    /// Character offsets of `line` matched by the query's positive terms,
    /// and whether every group found a match in this line.
    static func highlights(of query: FuzzyQuery, in line: String) -> (positions: Set<Int>, matchesAll: Bool) {
        let characters = Array(line)
        var insensitive: [UInt32]?
        var sensitive: [UInt32]?
        var positions = Set<Int>()
        var matchesAll = true
        for group in query.groups {
            var groupMatched = false
            for term in group {
                // Exclusions and app filters highlight nothing in the content.
                if term.inverse || term.field == .app {
                    groupMatched = true
                    continue
                }
                let text: [UInt32]
                if term.caseSensitive {
                    if sensitive == nil { sensitive = foldPerCharacter(characters, caseSensitive: true) }
                    text = sensitive ?? []
                } else {
                    if insensitive == nil { insensitive = foldPerCharacter(characters, caseSensitive: false) }
                    text = insensitive ?? []
                }
                if let match = match(term, in: text, positions: true) {
                    positions.formUnion(match.positions)
                    groupMatched = true
                }
            }
            if !groupMatched { matchesAll = false }
        }
        return (positions, matchesAll)
    }

    /// The line of a multi-line text that best shows why it matched:
    /// the first line matching every group, otherwise the one with the most highlighted characters.
    static func bestLine(in text: String, query: FuzzyQuery, maxLines: Int = 2000) -> (line: String, positions: Set<Int>)? {
        var best: (line: String, positions: Set<Int>)?
        var checked = 0
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let result = highlights(of: query, in: line)
            if result.matchesAll, !result.positions.isEmpty { return (line, result.positions) }
            if result.positions.count > best?.positions.count ?? 0 { best = (line, result.positions) }
            checked += 1
            if checked >= maxLines { break }
        }
        return best
    }

    // MARK: Matching

    static func match(_ term: FuzzyQuery.Term, in text: [UInt32], positions: Bool) -> Match? {
        let pattern = term.pattern
        guard !pattern.isEmpty, pattern.count <= text.count else { return nil }
        switch term.mode {
        case .fuzzy:
            return fuzzy(pattern, in: text, positions: positions)
        case .exact:
            guard let start = firstOccurrence(of: pattern, in: text) else { return nil }
            return score(pattern, in: text, start: start, end: start + pattern.count, positions: positions)
        case .prefix:
            let start = text.firstIndex { !isWhitespace($0) } ?? text.count
            guard text.count - start >= pattern.count,
                  Array(text[start..<start + pattern.count]) == pattern else { return nil }
            return score(pattern, in: text, start: start, end: start + pattern.count, positions: positions)
        case .suffix, .equal:
            // Copied text often ends with a newline: ignore trailing whitespace.
            let end = (text.lastIndex { !isWhitespace($0) } ?? -1) + 1
            let start = end - pattern.count
            guard start >= 0, Array(text[start..<end]) == pattern else { return nil }
            if term.mode == .equal, text[..<start].contains(where: { !isWhitespace($0) }) { return nil }
            return score(pattern, in: text, start: start, end: end, positions: positions)
        }
    }

    private static func fuzzy(_ pattern: [UInt32], in text: [UInt32], positions: Bool) -> Match? {
        // Forward pass: the first end where the whole pattern appears in order.
        var patternIndex = 0
        var start = -1
        var end = -1
        for index in text.indices where text[index] == pattern[patternIndex] {
            if start < 0 { start = index }
            patternIndex += 1
            if patternIndex == pattern.count {
                end = index + 1
                break
            }
        }
        guard end >= 0 else { return nil }
        // Backward pass: shrink the window to the latest possible start.
        patternIndex = pattern.count - 1
        var index = end - 1
        while index >= start {
            if text[index] == pattern[patternIndex] {
                patternIndex -= 1
                if patternIndex < 0 {
                    start = index
                    break
                }
            }
            index -= 1
        }
        return score(pattern, in: text, start: start, end: end, positions: positions)
    }

    private static func score(_ pattern: [UInt32], in text: [UInt32], start: Int, end: Int, positions: Bool) -> Match {
        var match = Match(score: 0, positions: [])
        var patternIndex = 0
        var inGap = false
        var consecutive = 0
        var firstBonus = 0
        var previousClass = start > 0 ? charClass(text[start - 1]) : .white
        for index in start..<end {
            let character = text[index]
            let currentClass = charClass(character)
            if patternIndex < pattern.count, character == pattern[patternIndex] {
                if positions { match.positions.append(index) }
                match.score += scoreMatch
                var bonus = self.bonus(previous: previousClass, current: currentClass)
                if consecutive == 0 {
                    firstBonus = bonus
                } else {
                    // A boundary inside a run starts a new, stronger run.
                    if bonus >= bonusBoundary, bonus > firstBonus { firstBonus = bonus }
                    bonus = max(bonus, firstBonus, bonusConsecutive)
                }
                match.score += patternIndex == 0 ? bonus * bonusFirstCharMultiplier : bonus
                inGap = false
                consecutive += 1
                patternIndex += 1
            } else {
                match.score += inGap ? scoreGapExtension : scoreGapStart
                inGap = true
                consecutive = 0
                firstBonus = 0
            }
            previousClass = currentClass
        }
        return match
    }

    private static func firstOccurrence(of pattern: [UInt32], in text: [UInt32]) -> Int? {
        guard let first = pattern.first, text.count >= pattern.count else { return nil }
        var index = 0
        let last = text.count - pattern.count
        while index <= last {
            if text[index] == first {
                var offset = 1
                while offset < pattern.count, text[index + offset] == pattern[offset] { offset += 1 }
                if offset == pattern.count { return index }
            }
            index += 1
        }
        return nil
    }

    // MARK: Character classes

    private enum CharClass: Int, Comparable {
        case white, nonWord, delimiter, lower, upper, letter, number
        static func < (lhs: CharClass, rhs: CharClass) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private static func isWhitespace(_ value: UInt32) -> Bool {
        Unicode.Scalar(value)?.properties.isWhitespace ?? false
    }

    private static func charClass(_ value: UInt32) -> CharClass {
        switch value {
        case 0x61...0x7A: return .lower
        case 0x41...0x5A: return .upper
        case 0x30...0x39: return .number
        case 0x20, 0x09, 0x0A, 0x0D: return .white
        case 0x2F, 0x2C, 0x3A, 0x3B, 0x7C: return .delimiter // / , : ; |
        default:
            guard let scalar = Unicode.Scalar(value) else { return .nonWord }
            let properties = scalar.properties
            if properties.isWhitespace { return .white }
            if properties.isLowercase { return .lower }
            if properties.isUppercase { return .upper }
            if properties.isAlphabetic { return .letter }
            if properties.numericType != nil { return .number }
            return .nonWord
        }
    }

    private static func bonus(previous: CharClass, current: CharClass) -> Int {
        if current > .delimiter {
            switch previous {
            case .white: return bonusBoundaryWhite
            case .delimiter: return bonusBoundaryDelimiter
            case .nonWord: return bonusBoundary
            default: break
            }
        }
        if (previous == .lower && current == .upper) || (previous != .number && current == .number) {
            return bonusCamel123
        }
        switch current {
        case .nonWord, .delimiter: return bonusNonWord
        case .white: return bonusBoundaryWhite
        default: return 0
        }
    }
}

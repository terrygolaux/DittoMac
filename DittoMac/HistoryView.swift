import SwiftUI

struct HistoryView: View {
    let model: AppModel
    @Bindable var state: HistoryPanelState
    let onClick: (Int) -> Void
    /// The flag asks for the other text mode than the preference, as ⇧↩ does.
    let onPaste: (ClipItem, Bool) -> Void
    let onTogglePin: (ClipItem) -> Void
    let onDelete: (ClipItem) -> Void
    @FocusState private var searchFocused: Bool

    private var store: ClipboardStore { model.store }
    private var pasteRichTextByDefault: Bool { model.pasteRichTextByDefault }
    private var fonts: PanelFonts { PanelFonts(size: model.textSize) }

    var body: some View {
        let results = store.search(state.query)
        let query = FuzzyQuery(state.query)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher  ('exact  ^début  fin$  !exclure  a | b  @app)", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(fonts.search)
                    .focused($searchFocused)
                    .accessibilityIdentifier("searchField")
                if store.isPaused {
                    Label("En pause", systemImage: "pause.circle")
                        .font(fonts.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(12)
            Divider()

            if results.isEmpty {
                ContentUnavailableView(
                    state.query.isEmpty ? "Historique vide" : "Aucun résultat",
                    systemImage: state.query.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                    description: Text(state.query.isEmpty
                        ? "Copiez du texte, une image ou des fichiers : ils apparaîtront ici."
                        : "Aucun élément ne correspond à « \(state.query) ».")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                let markedCount = state.marked.count
                                let groupAction = state.isMarked(item.id) && markedCount > 1
                                ClipRow(item: item, index: index, isSelected: index == state.selection,
                                        markNumber: state.markNumber(of: item.id), query: query,
                                        thumbnail: item.kind == .image ? store.thumbnail(for: item) : nil,
                                        appIcon: store.appIcon(for: item), fonts: fonts)
                                    .id(item.id)
                                    .accessibilityIdentifier("clipRow")
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { onPaste(item, false) }
                                    .simultaneousGesture(TapGesture().onEnded { onClick(index) })
                                    .contextMenu {
                                        if groupAction {
                                            Button("Coller les \(markedCount) éléments ensemble") { onPaste(item, false) }
                                            if store.history.items.contains(where: { $0.hasRichText && state.isMarked($0.id) }) {
                                                Button(pasteRichTextByDefault ? "Coller ensemble en texte brut" : "Coller ensemble avec la mise en forme") {
                                                    onPaste(item, true)
                                                }
                                            }
                                            Button("Épingler ou désépingler les \(markedCount) éléments") { onTogglePin(item) }
                                            Divider()
                                            Button("Supprimer les \(markedCount) éléments", role: .destructive) { onDelete(item) }
                                        } else {
                                            Button("Coller") { onPaste(item, false) }
                                            if item.hasRichText {
                                                Button(pasteRichTextByDefault ? "Coller en texte brut" : "Coller avec la mise en forme") {
                                                    onPaste(item, true)
                                                }
                                            }
                                            Button(item.isPinned ? "Désépingler" : "Épingler") { onTogglePin(item) }
                                            Divider()
                                            Button("Supprimer", role: .destructive) { onDelete(item) }
                                        }
                                    }
                                if item.isPinned, results.indices.contains(index + 1), !results[index + 1].isPinned {
                                    Divider().padding(.vertical, 4)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.selection) { _, selection in
                        if results.indices.contains(selection) { proxy.scrollTo(results[selection].id) }
                    }
                    .onChange(of: model.textSize) {
                        if results.indices.contains(state.selection) { proxy.scrollTo(results[state.selection].id) }
                    }
                }
            }

            Divider()
            HStack {
                Text(state.notice ?? footerHint)
                    .foregroundStyle(state.notice == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
                    .accessibilityIdentifier("footerNotice")
                Spacer()
                Text("\(results.count) élément\(results.count > 1 ? "s" : "")")
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("resultCount")
                    .foregroundStyle(.secondary)
            }
            .font(fonts.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .onAppear { searchFocused = true }
    }

    private var footerHint: String {
        if state.pasteOnRelease { return "Relâcher le raccourci pour coller · Échap annuler" }
        let count = state.marked.count
        guard count > 0 else { return "↩ coller · ⇥ sélection multiple · ⌘P épingler · ⌘⌫ supprimer" }
        return "\(count) sélectionné\(count > 1 ? "s" : "") · ↩ coller ensemble · Échap désélectionner"
    }
}

/// macOS has no Dynamic Type: the panel's fonts and icons are derived from the chosen title size,
/// in the proportions of the system styles (title3, body, caption).
private struct PanelFonts {
    let size: CGFloat

    var search: Font { .system(size: size * 15 / 13) }
    var title: Font { .system(size: size) }
    var caption: Font { .system(size: size * 10 / 13) }

    /// A dimension given for the standard size.
    func scaled(_ length: CGFloat) -> CGFloat { (length * size / AppModel.standardTextSize).rounded() }
}

private struct ClipRow: View {
    let item: ClipItem
    let index: Int
    let isSelected: Bool
    let markNumber: Int?
    let query: FuzzyQuery
    let thumbnail: NSImage?
    let appIcon: NSImage?
    let fonts: PanelFonts

    private static let maxDisplayedCharacters = 300

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let markNumber {
                    // Marked: the number is the paste order.
                    Text("\(markNumber)")
                        .font(fonts.caption.bold().monospacedDigit())
                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                        .frame(width: fonts.scaled(18), height: fonts.scaled(18))
                        .background(isSelected ? Color.white : Color.accentColor, in: Circle())
                        .accessibilityLabel("Sélectionné, position \(markNumber)")
                } else {
                    Text(index < 9 ? "\(index + 1)" : "")
                        .font(fonts.caption.monospacedDigit())
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                }
            }
            .frame(width: fonts.scaled(18))
            preview
                .frame(width: fonts.scaled(32), height: fonts.scaled(32))
            VStack(alignment: .leading, spacing: 2) {
                Text(highlightedTitle)
                    .lineLimit(2)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if item.extraLineCount > 0 {
                        Text("+\(item.extraLineCount) ligne\(item.extraLineCount > 1 ? "s" : "")")
                    }
                    if item.sourceApp != nil || appIcon != nil {
                        HStack(spacing: 3) {
                            if let appIcon {
                                Image(nsImage: appIcon)
                                    .resizable()
                                    .frame(width: fonts.scaled(14), height: fonts.scaled(14))
                                    .accessibilityHidden(true)
                            }
                            if let source = item.sourceApp { Text(source) }
                        }
                        Text("·")
                    }
                    Text(Self.timeLabel(item.date))
                        .help(item.date.formatted(date: .complete, time: .standard))
                }
                .font(fonts.caption)
                .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
            }
            Spacer(minLength: 0)
            if item.hasRichText {
                Image(systemName: "textformat")
                    .font(fonts.caption)
                    .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                    .help("Texte avec mise en forme : ⇧↩ pour changer de mode de collage")
                    .accessibilityLabel("Texte riche")
            }
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(fonts.caption)
                    .foregroundStyle(isSelected ? Color.white : Color.orange)
                    .accessibilityLabel("Épinglé")
            }
        }
        .font(fonts.title)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : markNumber != nil ? Color.accentColor.opacity(0.15) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected || markNumber != nil ? .isSelected : [])
    }

    /// Copy time: the hour today, then the day as well, briefer for recent days.
    static func timeLabel(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return "hier, \(time)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if (0..<7).contains(days) { return date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    /// The title, or for a search the line that matched, with matched characters highlighted.
    private var highlightedTitle: AttributedString {
        let (line, positions) = displayedLine
        var result = AttributedString()
        var run = ""
        var runMatched = false
        func flush() {
            guard !run.isEmpty else { return }
            var part = AttributedString(run)
            if runMatched {
                part.font = fonts.title.bold()
                part.foregroundColor = isSelected ? .yellow : .orange
            }
            result += part
            run = ""
        }
        for (offset, character) in line.enumerated() {
            let matched = positions.contains(offset)
            if matched != runMatched { flush() }
            runMatched = matched
            run.append(character)
        }
        flush()
        return result.characters.isEmpty ? AttributedString(" ") : result
    }

    private var displayedLine: (String, Set<Int>) {
        guard !query.isEmpty else { return (item.title, []) }
        let title = FuzzyMatcher.highlights(of: query, in: item.title)
        if title.matchesAll || item.kind == .image { return (item.title, title.positions) }
        // Show the line that matched: a later text line, or the full path of a file.
        guard let best = FuzzyMatcher.bestLine(in: item.searchableText, query: query),
              best.positions.count > title.positions.count else { return (item.title, title.positions) }
        return Self.window(best.line, positions: best.positions)
    }

    /// Keeps the first match visible in a long line.
    private static func window(_ line: String, positions: Set<Int>) -> (String, Set<Int>) {
        guard let first = positions.min(), line.count > maxDisplayedCharacters,
              first > maxDisplayedCharacters - 100 else {
            return (String(line.prefix(maxDisplayedCharacters)), positions)
        }
        let start = first - 40
        let text = "…" + line.dropFirst(start).prefix(maxDisplayedCharacters)
        return (text, Set(positions.map { $0 - start + 1 }.filter { $0 > 0 }))
    }

    @ViewBuilder private var preview: some View {
        switch item.kind {
        case .image:
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "photo")
            }
        case .files:
            if let path = item.filePaths?.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "doc")
            }
        case .text:
            Image(systemName: "text.alignleft")
                .foregroundStyle(isSelected ? .white : .secondary)
        }
    }
}

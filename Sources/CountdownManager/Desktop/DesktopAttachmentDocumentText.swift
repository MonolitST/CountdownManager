import AppKit
import CountdownCore
import SwiftUI

struct DesktopAttachmentTextReader: View {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    @Environment(\.locale) private var locale
    @State private var fontSize = 16
    @State private var query = ""
    @State private var searchedQuery = ""
    @State private var matches: [NSRange] = []
    @State private var currentIndex = 0
    @State private var searchFocusRequest = 0

    private var prefix: String { DesktopAttachmentDocument.controlPrefix }
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentMatch: NSRange? {
        guard searchedQuery == searchTerm, matches.indices.contains(currentIndex) else { return nil }
        return matches[currentIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            DesktopAttachmentDocumentToolbar {
                DesktopAttachmentDocumentScaleControls(
                    scale: AppText.string("attachment.reader.textSize", fontSize.formatted(.number.locale(locale))),
                    value: fontSize,
                    decreaseLabel: AppText.string("attachment.reader.textSmaller"),
                    increaseLabel: AppText.string("attachment.reader.textLarger"),
                    canDecrease: fontSize > 12,
                    canIncrease: fontSize < 32,
                    decrease: { fontSize -= 2 },
                    increase: { fontSize += 2 }
                )
                DesktopAttachmentTextSearchField(
                    query: $query,
                    placeholder: AppText.string("attachment.reader.findText"),
                    focusRequest: searchFocusRequest,
                    moveMatch: moveMatch(by:)
                )
                    .frame(minWidth: 100, maxWidth: 220)
                    .accessibilityIdentifier(prefix + ".text-search")
                    .uiSmokeControl(id: prefix + ".text-search", action: { searchFocusRequest += 1 }, value: { query })
                matchButton(symbol: "chevron.up", id: "previous-match",
                            label: AppText.string("attachment.reader.previousMatch"), distance: -1)
                matchButton(symbol: "chevron.down", id: "next-match",
                            label: AppText.string("attachment.reader.nextMatch"), distance: 1)
                matchStatus
            }
            DesktopAttachmentTextHost(text: text, fontSize: fontSize, match: currentMatch)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: searchTerm) {
            let term = searchTerm
            guard !term.isEmpty else {
                searchedQuery = ""
                matches = []
                currentIndex = 0
                return
            }
            let found = await withTaskGroup(of: [NSRange].self) { group in
                group.addTask(priority: .userInitiated) { Self.find(term, in: text) }
                return await group.next() ?? []
            }
            guard !Task.isCancelled, term == searchTerm else { return }
            searchedQuery = term
            matches = found
            currentIndex = 0
        }
    }

    @ViewBuilder
    private var matchStatus: some View {
        if !searchTerm.isEmpty, searchedQuery == searchTerm {
            let position = currentIndex + 1
            let status = matches.isEmpty ? AppText.string("attachment.reader.noMatches") :
                AppText.string("attachment.preview.position", position.formatted(.number.locale(locale)),
                               matches.count.formatted(.number.locale(locale)))
            Text(status)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(palette.nativeSecondary(for: colorScheme))
                .accessibilityIdentifier(prefix + ".match-status")
                .uiSmokeControl(id: prefix + ".match-status", value: {
                    matches.isEmpty ? "0" : "\(position)/\(matches.count)"
                })
        }
    }

    private func matchButton(symbol: String, id: String, label: String, distance: Int) -> some View {
        Button { moveMatch(by: distance) } label: {
            Image(systemName: symbol)
                .frame(minWidth: 18)
                .accessibilityHidden(true)
        }
        .buttonStyle(.bordered)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(prefix + "." + id)
        .uiSmokeControl(id: prefix + "." + id, action: { moveMatch(by: distance) })
        .disabled(currentMatch == nil)
    }

    private func moveMatch(by distance: Int) {
        guard currentMatch != nil else { return }
        currentIndex = (currentIndex + distance + matches.count) % matches.count
    }

    nonisolated private static func find(_ query: String, in text: String) -> [NSRange] {
        let source = text as NSString
        let length = source.length
        var ranges: [NSRange] = []
        var offset = 0
        while offset < length, !Task.isCancelled {
            let range = source.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                     range: NSRange(location: offset, length: length - offset))
            guard range.location != NSNotFound, range.length > 0 else { break }
            ranges.append(range)
            offset = NSMaxRange(range)
        }
        return ranges
    }
}

private struct DesktopAttachmentTextSearchField: NSViewRepresentable {
    @Binding var query: String
    let placeholder: String
    let focusRequest: Int
    let moveMatch: (Int) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> DesktopAttachmentQueryField {
        let field = DesktopAttachmentQueryField(string: query)
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        field.bezelStyle = .roundedBezel
        field.cell?.usesSingleLineMode = true
        field.delegate = field
        field.setAccessibilityIdentifier(DesktopAttachmentDocument.controlPrefix + ".text-search")
        return field
    }

    func updateNSView(_ field: DesktopAttachmentQueryField, context: Context) {
        field.isEnabled = isEnabled
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.changeQuery = { query = $0 }
        field.moveMatch = moveMatch
        if field.currentEditor() == nil, field.stringValue != query { field.stringValue = query }
        if field.lastFocusRequest != focusRequest {
            field.lastFocusRequest = focusRequest
            field.selectQuery()
        }
    }
}

private final class DesktopAttachmentQueryField: NSTextField, NSTextFieldDelegate {
    var changeQuery: ((String) -> Void)?
    var moveMatch: ((Int) -> Void)?
    var lastFocusRequest = 0

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let window, event.window === window, window.attachedSheet == nil,
           event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           event.characters?.lowercased() == "f", selectQuery() {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @discardableResult
    func selectQuery() -> Bool {
        guard window != nil, isEnabled, !isHiddenOrHasHiddenAncestor else { return false }
        selectText(nil)
        return currentEditor() != nil
    }

    func controlTextDidChange(_ notification: Notification) {
        changeQuery?(stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText(), selector == #selector(NSResponder.insertNewline(_:))
            || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) else { return false }
        let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.command, .shift, .control, .option]) ?? []
        guard modifiers.isEmpty || modifiers == .shift else { return false }
        moveMatch?(modifiers.contains(.shift) ? -1 : 1)
        return true
    }
}

private struct DesktopAttachmentTextHost: NSViewRepresentable {
    let text: String
    let fontSize: Int
    let match: NSRange?
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> DesktopAttachmentTextScrollView {
        DesktopAttachmentTextScrollView(text: text, fontSize: fontSize)
    }

    func updateNSView(_ view: DesktopAttachmentTextScrollView, context: Context) {
        let contrast = palette.highContrast
        view.update(fontSize: fontSize, match: match,
                    textColor: palette.native("text_attachment_reader.text", for: colorScheme,
                                              highContrast: contrast, fallback: .labelColor),
                    selectionColor: palette.native("text_attachment_reader.search_match", for: colorScheme,
                                                   highContrast: contrast,
                                                   fallback: NSColor.systemOrange.withAlphaComponent(0.35)))
    }
}

private final class DesktopAttachmentTextScrollView: NSScrollView {
    private let storage: NSTextStorage
    private let reader: NSTextView
    private var highlightedRange: NSRange?
    private var highlightColor: NSColor?
    private var fontSize: Int

    init(text: String, fontSize: Int) {
        self.fontSize = fontSize
        // Attach TextKit 1 explicitly because its layout manager owns temporary find highlights.
        let storage = NSTextStorage(string: text)
        self.storage = storage
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        reader = NSTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        reader.isEditable = false
        reader.isSelectable = true
        reader.isRichText = false
        reader.drawsBackground = false
        reader.isHorizontallyResizable = false
        reader.isVerticallyResizable = true
        reader.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        reader.autoresizingMask = [.width]
        reader.textContainerInset = CGSize(width: 24, height: 24)
        reader.font = NSFont.systemFont(ofSize: CGFloat(fontSize))
        reader.textColor = .labelColor
        reader.setAccessibilityIdentifier(DesktopAttachmentDocument.controlPrefix + ".text")
        documentView = reader
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(fontSize: Int, match: NSRange?, textColor: NSColor, selectionColor: NSColor) {
        if reader.textColor != textColor { reader.textColor = textColor }
        if self.fontSize != fontSize {
            // Retain a character near the current viewport when a type-size change rewraps the text.
            let anchor = reader.characterIndexForInsertion(
                at: CGPoint(x: reader.textContainerOrigin.x + 1, y: reader.visibleRect.minY + 4)
            )
            self.fontSize = fontSize
            reader.font = NSFont.systemFont(ofSize: CGFloat(fontSize))
            if anchor != NSNotFound {
                reader.scrollRangeToVisible(NSRange(location: anchor, length: 0))
            }
        }
        guard highlightedRange != match || highlightColor != selectionColor,
              let layoutManager = reader.layoutManager else { return }
        let didMoveMatch = highlightedRange != match
        if let highlightedRange {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: highlightedRange)
        }
        highlightedRange = match
        highlightColor = selectionColor
        if let match {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: selectionColor, forCharacterRange: match)
            if didMoveMatch { reader.scrollRangeToVisible(match) }
        }
    }
}

import CountdownCore
import SwiftUI

enum DesktopAttachmentEntry: Hashable {
    case tile(UUID)
    case all
}

extension View {
    @ViewBuilder func desktopAttachmentFocus(
        _ focus: FocusState<DesktopAttachmentEntry?>.Binding?, equals entry: DesktopAttachmentEntry
    ) -> some View {
        if let focus { focused(focus, equals: entry) }
        else { self }
    }
}

struct DesktopAttachmentReader<ErrorBanner: View>: View {
    @Environment(\.countdownPalette) private var palette
    let owner: SavedMaterialOwner
    @ObservedObject var session: AttachmentPreviewSession
    let back: () -> Void
    let resolveURL: AttachmentPreviewSession.URLResolver
    let openExternally: @MainActor (EventAttachment, UUID) async -> AttachmentExternalOpenFailure?
    @ViewBuilder let errorBanner: () -> ErrorBanner

    @State private var query = ""
    @State private var showsSidebar = true
    @State private var revealSelectedFile = false
    @FocusState private var backFocused: Bool
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedFile: UUID?
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let previewID = "desktop.attachment.preview"
    private let sidebarWidth: CGFloat = 248
    private var libraryID: String { "desktop.attachments.list" }
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var selectedFileID: UUID? { session.selection?.attachmentID }
    private var selectedIndex: Int? { owner.attachments.firstIndex { $0.id == selectedFileID } }
    private var selectedFile: EventAttachment? { selectedIndex.map { owner.attachments[$0] } }
    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [EventAttachment] {
        needle.isEmpty ? owner.attachments : owner.attachments.filter { $0.name.localizedStandardContains(needle) }
    }
    private var summary: String {
        needle.isEmpty ? AppText.string("attachment.fileCount", "\(owner.attachments.count)")
            : AppText.string("attachment.searchCount", "\(filtered.count)", "\(owner.attachments.count)")
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            errorBanner()
            HStack(spacing: 0) {
                sidebar
                    .frame(width: sidebarWidth)
                    .disabled(!showsSidebar)
                    .allowsHitTesting(showsSidebar)
                    .accessibilityHidden(!showsSidebar)
                    .frame(width: showsSidebar ? sidebarWidth : 0, alignment: .leading)
                    .clipped()
                if showsSidebar { Divider() }
                document
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas(for: colorScheme))
        .foregroundStyle(palette.ink(for: colorScheme))
        .tint(palette.accent(for: colorScheme, highContrast: highContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.attachments.reader")
        .uiSmokeControl(id: "desktop.attachments.reader")
        .uiSmokeControl(id: previewID, value: { selectedFileID?.uuidString })
        .onAppear { backFocused = true }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Label(AppText.string("attachment.reader.back"), systemImage: "chevron.left")
            }
            .keyboardShortcut(.cancelAction)
            .focused($backFocused)
            .accessibilityIdentifier(previewID + ".back")
            .uiSmokeControl(id: previewID + ".back", action: back)

            let sidebarTitle = showsSidebar ? AppText.string("attachment.reader.hideList")
                : AppText.string("attachment.reader.showList")
            Button(action: toggleSidebar) { Label(sidebarTitle, systemImage: "sidebar.left") }
                .accessibilityIdentifier(previewID + ".sidebar")
                .uiSmokeControl(id: previewID + ".sidebar", action: toggleSidebar,
                                value: { showsSidebar ? "visible" : "hidden" })

            if let selectedFile { filename(selectedFile) }
            Spacer(minLength: 0)

            HStack(spacing: 4) {
                navigationButton(distance: -1, symbol: "chevron.left", label: AppText.string("attachment.preview.previous"))
                navigationButton(distance: 1, symbol: "chevron.right", label: AppText.string("attachment.preview.next"))
            }

            Button(AppText.string("attachment.preview.openExternally"), action: openCurrentFile)
                .accessibilityIdentifier(previewID + ".external")
                .uiSmokeControl(id: previewID + ".external", action: openCurrentFile)
                .disabled(session.url == nil || session.isResolving || session.isOpeningExternally)
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 20)
        .frame(height: 54)
        .onMoveCommand(perform: moveInSavedOrder)
    }

    private func filename(_ attachment: EventAttachment) -> some View {
        let position = selectedIndex.map { AppText.string("attachment.preview.position", "\($0 + 1)", "\(owner.attachments.count)") } ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            Text(attachment.name)
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .help(attachment.name)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(previewID + ".name")
                .uiSmokeControl(id: previewID + ".name", value: { attachment.name })
            Text(position)
                .font(.caption).monospacedDigit()
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .accessibilityIdentifier(previewID + ".position")
                .uiSmokeControl(id: previewID + ".position", value: {
                    selectedIndex.map { "\($0 + 1)/\(owner.attachments.count)" }
                })
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AppText.string("attachment.titlePlural"))
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .uiSmokeControl(id: "\(libraryID).title.\(owner.id)", value: { AppText.string("attachment.titlePlural") })
                .padding([.horizontal, .top], 16)
            filenameSearch
                .padding(16)
            if filtered.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(AppText.string("attachment.noSearchResults")).font(.system(size: 13, weight: .medium))
                    Text(AppText.string("attachment.retrySearch")).font(.system(size: 12)).foregroundStyle(palette.nativeSecondary(for: colorScheme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("\(libraryID).empty.\(owner.id)")
                .uiSmokeControl(id: "\(libraryID).empty.\(owner.id)")
            } else {
                fileList
            }
            Divider()
            Text(summary)
                .font(.caption).foregroundStyle(palette.nativeSecondary(for: colorScheme))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .uiSmokeControl(id: "\(libraryID).summary.\(owner.id)", value: { summary })
        }
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(libraryID).\(owner.id)")
        .uiSmokeControl(id: "\(libraryID).\(owner.id)", value: { "\(filtered.count)/\(owner.attachments.count)" })
    }

    private var filenameSearch: some View {
        HStack(spacing: 8) {
            TextField(AppText.string("attachment.search"), text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .accessibilityLabel(AppText.string("attachment.search"))
                .accessibilityIdentifier("\(libraryID).search.\(owner.id)")
                .uiSmokeControl(id: "\(libraryID).search.\(owner.id)", action: { searchFocused = true }, value: { query })
            Button { query = "" } label: {
                Image(systemName: "xmark.circle.fill").accessibilityHidden(true)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(AppText.string("common.clear"))
            .help(AppText.string("common.clear"))
            .accessibilityIdentifier("\(libraryID).clear.\(owner.id)")
            .uiSmokeControl(id: "\(libraryID).clear.\(owner.id)", action: { query = "" })
            .disabled(query.isEmpty)
        }
    }

    private var fileList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(filtered) { attachment in
                        fileRow(attachment)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .accessibilityIdentifier("\(libraryID).scroll.\(owner.id)")
            .uiSmokeControl(id: "\(libraryID).scroll.\(owner.id)")
            .onChange(of: selectedFileID) { id in
                if revealSelectedFile, let id, filtered.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
            }
        }
    }

    private func fileRow(_ attachment: EventAttachment) -> some View {
        let selected = selectedFileID == attachment.id
        let id = "\(libraryID).open.\(owner.id).\(attachment.id)"
        let action = { select(attachment) }
        return Button(action: action) {
            HStack(spacing: 6) {
                AttachmentFileLabel(attachment: attachment)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.accent(for: colorScheme, highContrast: highContrast))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(minHeight: 44)
            .background(selected ? palette.accentSurface(for: colorScheme, highContrast: highContrast) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedFile, equals: attachment.id)
        .onMoveCommand { direction in
            switch direction {
            case .up: moveInFilteredList(from: attachment.id, by: -1)
            case .down: moveInFilteredList(from: attachment.id, by: 1)
            default: moveInSavedOrder(direction)
            }
        }
        .accessibilityLabel(AppText.string("attachment.openItem", attachment.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: action)
    }

    private var document: some View {
        Group {
            if let url = session.url {
                DesktopAttachmentDocument(url: url)
                    .id(session.rendererID)
            } else if session.isResolving {
                ProgressView(AppText.string("attachment.preview.loading"))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc").font(.system(size: 28)).accessibilityHidden(true)
                    Text(AppText.string("attachment.preview.unavailable")).font(.system(size: 13, weight: .medium))
                    Text(AppText.string("attachment.preview.originalPreserved")).font(.system(size: 12)).foregroundStyle(palette.nativeSecondary(for: colorScheme))
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast))
        .accessibilityIdentifier(previewID + ".canvas")
        .uiSmokeControl(id: previewID + ".canvas", value: {
            session.isResolving ? "resolving" : (session.url == nil ? "unavailable" : "ready")
        })
    }

    private func navigationButton(distance: Int, symbol: String, label: String) -> some View {
        let id = previewID + (distance < 0 ? ".previous" : ".next")
        return Button { move(by: distance) } label: {
            Image(systemName: symbol).frame(width: 14)
        }
        .accessibilityLabel(label)
        .help(label)
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: { move(by: distance) })
        .disabled(selectedIndex.map { !owner.attachments.indices.contains($0 + distance) } ?? true)
    }

    private func select(_ attachment: EventAttachment, reveal: Bool = false) {
        focusedFile = attachment.id
        guard let selection = session.selection, selection.attachmentID != attachment.id else { return }
        revealSelectedFile = reveal
        session.open(owner: owner, attachmentID: attachment.id, origin: selection.origin, resolveURL: resolveURL)
    }

    private func moveInFilteredList(from id: UUID, by distance: Int) {
        let files = filtered
        guard let index = files.firstIndex(where: { $0.id == id }), files.indices.contains(index + distance) else { return }
        select(files[index + distance], reveal: true)
    }

    private func moveInSavedOrder(_ direction: MoveCommandDirection) {
        if direction == .left { move(by: -1) }
        if direction == .right { move(by: 1) }
    }

    private func move(by distance: Int) {
        let fileHadFocus = focusedFile != nil
        let previous = selectedFileID
        session.move(by: distance, in: owner, resolveURL: resolveURL)
        if selectedFileID != previous { revealSelectedFile = true }
        if fileHadFocus {
            if let id = selectedFileID, filtered.contains(where: { $0.id == id }) { focusedFile = id }
            else { backFocused = true }
        }
    }

    private func toggleSidebar() {
        showsSidebar.toggle()
        if !showsSidebar, searchFocused || focusedFile != nil { backFocused = true }
    }

    private func openCurrentFile() {
        session.openExternally(in: owner, reportFailureFrom: openExternally)
    }
}

import AppKit
import CountdownCore
import UniformTypeIdentifiers

extension UTType {
    static let countdownArchive = UTType(exportedAs: "local.countdownmanager.archive", conformingTo: .zip)
}

@MainActor
final class ArchiveCoordinator {
    enum Request {
        case export, chooseArchive, open(URL), undo
    }

    private weak var store: Store?
    private let defaults: UserDefaults
    private let engine: CountdownArchive
    private let updates: ApplicationUpdates
    private let editors: EventEditorSession
    private let palette: ApplicationPalette
    private var task: Task<Void, Never>?
    var isHandlingRequest: Bool { task != nil }

    init(store: Store, directory: URL, defaults: UserDefaults, updates: ApplicationUpdates,
         editors: EventEditorSession, palette: ApplicationPalette) {
        self.store = store
        self.defaults = defaults
        self.updates = updates
        self.editors = editors
        self.palette = palette
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        engine = CountdownArchive(directory: directory, appVersion: version, validate: {
            try ArchivePreferences.validate($0, configuration: $1)
        })
    }

    func canUndoRestore() async -> Bool {
        (try? await engine.undoCandidate()) != nil
    }

    func start(_ request: Request) {
        guard task == nil, let store else { NSSound.beep(); return }
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.task = nil }
            // LaunchServices can deliver a Finder request before the three stores have loaded.
            if case .open = request {
                while store.hasPendingPersistence || store.isLoadingRecords || store.money.isLoading || store.money.isSaving {
                    do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
                }
            }
            guard !updates.isInstallingUpdate, !updates.isPresentingUpdateUI,
                  NSApp.modalWindow == nil, store.beginArchive(editors: editors) else {
                await message(AppText.string("archive.busy"), detail: AppText.string("archive.busy.detail"))
                return
            }
            defer { store.endArchive(editors: editors) }
            do {
                let profile = store.archiveProfile(preferences: try JSONEncoder().encode(ArchivePreferences(defaults)))
                switch request {
                case .export: try await export(profile)
                case .chooseArchive:
                    if let source = await choose() { try await restore(source, profile: profile) }
                case let .open(source):
                    try await restore(source, profile: profile)
                case .undo:
                    guard let candidate = try await engine.undoCandidate() else { throw ArchiveFailure.changed }
                    try await restore(candidate.url, profile: profile, undoPreview: candidate.preview)
                }
            } catch let ArchiveFailure.rollback(backup, profile) {
                store.archiveRequiresExit = true
                await message(AppText.string("archive.failed"), detail: AppText.string("archive.rollback", backup.path, profile.path),
                        reveal: backup)
                NSApp.terminate(nil)
            } catch let ArchiveFailure.reverted(folder) {
                await message(AppText.string("archive.failed"), detail: AppText.string("archive.reverted", folder.path), reveal: folder)
            } catch let ArchiveFailure.destinationConflict(file) {
                await message(AppText.string("archive.failed"), detail: AppText.string("archive.conflict", file.path), reveal: file)
            } catch {
                await message(AppText.string("archive.failed"), detail: failureMessage(error))
            }
        }
    }

    private func export(_ profile: ArchiveProfile) async throws {
        let summary = try await engine.estimate(profile)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.countdownArchive]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = AppText.string("archive.create")
        panel.message = describe(summary) + "\n" + AppText.string("archive.cleartext")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        panel.nameFieldStringValue = "Countdown Manager — \(formatter.string(from: Date())).countdown"
        guard let destination = await run(panel) else { return }
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }
        let result = try await engine.export(profile, to: destination)
        await message(AppText.string("archive.created"), detail: destination.lastPathComponent + " · " + size(result.archiveBytes), reveal: destination)
    }

    private func choose() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.countdownArchive]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = AppText.string("archive.restore")
        panel.prompt = AppText.string("archive.review")
        return await run(panel)
    }

    private func restore(_ source: URL, profile: ArchiveProfile, undoPreview: ArchivePreview? = nil) async throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let preview: ArchivePreview
        if let undoPreview { preview = undoPreview }
        else {
            do { preview = try await engine.inspect(source) }
            catch let error as ArchiveFailure { throw error }
            catch { throw ArchiveFailure.invalid }
        }
        let undo = undoPreview != nil
        let current = try await engine.estimate(profile)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = undo ? AppText.string("archive.undoConfirm") : AppText.string("archive.confirm")
        let date = preview.created.formatted(.dateTime.locale(AppText.language.locale).day().month().year().hour().minute())
        let name = source.lastPathComponent.split(whereSeparator: \.isNewline).joined(separator: " ")
        let label = name.count > 70 ? String(name.prefix(37)) + "…" + name.suffix(32) : name
        let origin = undo ? AppText.string("archive.beforeRestore") : label
        alert.informativeText = "\(origin)\nCountdown Archive · \(preview.appVersion) · \(date) · \(size(preview.archiveBytes))"
        let cancel = alert.addButton(withTitle: AppText.string("common.cancel"))
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
        cancel.keyEquivalent = "\u{1b}"
        let restore = alert.addButton(withTitle: undo ? AppText.string("archive.undoButton") : AppText.string("archive.confirmButton"))
        restore.hasDestructiveAction = true
        restore.keyEquivalent = ""
        let host = NSApp.keyWindow
        let colors = host != nil && host === store?.dialogAppearanceSource ? palette.mini : palette.desktop
        let comparison = ArchiveComparison(current: current, preview: preview, undo: undo, action: restore, palette: colors)
        alert.accessoryView = comparison
        guard await confirm(alert, cancel: cancel), comparison.acknowledged else { return }

        let result = try await engine.restore(source, confirmed: preview, replacing: profile, undo: undo)
        store?.archiveRequiresExit = true
        var detail = AppText.string("archive.reopen")
        if let folder = result.retainedChanges {
            detail = AppText.string("archive.retained", folder.path) + "\n\n" + detail
        }
        await message(undo ? AppText.string("archive.undone") : AppText.string("archive.restored"),
                      detail: detail, reveal: result.retainedChanges ?? result.recovery)
        NSApp.terminate(nil)
    }

    private func confirm(_ alert: NSAlert, cancel: NSButton) async -> Bool {
        // Escape is the cancel key equivalent. Return must also be safe, including on
        // keyboards with a separate Enter key. Intercept only this confirmation.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.modalWindow === alert.window, alert.window.isKeyWindow,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  event.keyCode == 36 || event.keyCode == 76 else { return event }
            cancel.performClick(nil)
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        return await present(alert) == .alertSecondButtonReturn
    }

    private func run(_ panel: NSSavePanel) async -> URL? {
        let host = NSApp.keyWindow
        panel.appearanceSource = host ?? store?.dialogAppearanceSource
        NSApp.activate(ignoringOtherApps: true)
        // A modeless panel can be buried by a click on the disabled Settings sheet.
        let response = await runModal { panel.runModal() }
        panel.orderOut(nil)
        return response == .OK ? panel.url : nil
    }

    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        let host = NSApp.keyWindow
        alert.window.appearanceSource = host ?? store?.dialogAppearanceSource
        NSApp.activate(ignoringOtherApps: true)
        return await runModal { alert.runModal() }
    }

    private func runModal(_ show: @escaping @MainActor () -> NSApplication.ModalResponse) async -> NSApplication.ModalResponse {
        // AppKit assigns its own level to modal windows, below the menu-bar panel.
        // Keep the panel visible and return its level without reopening it on dismissal.
        let mini = store?.dialogAppearanceSource
        let lowerMini = mini?.level == .popUpMenu
        if lowerMini { mini?.level = .normal }
        defer {
            if lowerMini, mini?.level == .normal, !updates.isPresentingUpdateUI {
                mini?.level = .popUpMenu
            }
        }
        // Enter AppKit's modal loop outside the main dispatch queue so that queued
        // application work can still run while a person reads the preview.
        return await withCheckedContinuation { continuation in
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    continuation.resume(returning: show())
                }
            }
        }
    }

    private func message(_ title: String, detail: String, reveal: URL? = nil) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: AppText.string("common.ok"))
        if reveal != nil { alert.addButton(withTitle: AppText.string("archive.reveal")) }
        if await present(alert) == .alertSecondButtonReturn, let reveal {
            NSWorkspace.shared.activateFileViewerSelecting([reveal])
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func describe(_ summary: ArchiveSummary) -> String {
        AppText.string("archive.counts", String(summary.events), String(summary.records), String(summary.tasks),
                       String(summary.links), String(summary.images), String(summary.otherFiles), String(summary.operations),
                       size(summary.bytes))
    }

    private func failureMessage(_ error: Error) -> String {
        switch error {
        case ArchiveFailure.incompatible: return AppText.string("archive.incompatible")
        case ArchiveFailure.insufficientSpace: return AppText.string("archive.space")
        case ArchiveFailure.changed: return AppText.string("archive.changed")
        case ArchiveFailure.unsafeLocation: return AppText.string("archive.location")
        case ArchiveFailure.invalid: return AppText.string("archive.invalid")
        case ArchiveFailure.unavailable, is EventAttachmentError: return AppText.string("archive.unavailable")
        default: return AppText.string("archive.io")
        }
    }
}

/// The checkbox belongs to one presentation. Never carry consent across files or retries.
@MainActor
private final class ArchiveComparison: NSStackView {
    private let checkbox = NSButton(checkboxWithTitle: AppText.string("archive.acknowledge"), target: nil, action: nil)
    private weak var destructiveAction: NSButton?
    var acknowledged: Bool { checkbox.state == .on }

    init(current: ArchiveSummary, preview: ArchivePreview, undo: Bool, action: NSButton, palette: WindowPalette) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 12
        destructiveAction = action
        action.isEnabled = false
        checkbox.state = .off
        checkbox.target = self
        checkbox.action = #selector(toggleConsent)
        checkbox.setAccessibilityIdentifier("archive.acknowledge")

        let width = max(390, checkbox.fittingSize.width.rounded(.up) + 4)
        let warning = paragraph(AppText.string("archive.warning"), width: width)
        warning.font = .systemFont(ofSize: 13, weight: .semibold)
        warning.setAccessibilityIdentifier("archive.warning")
        warning.textColor = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let contrast = appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua])
            return palette.native("deletion.color", for: dark ? .dark : .light,
                                 highContrast: contrast == .accessibilityHighContrastDarkAqua || contrast == .accessibilityHighContrastAqua,
                                 drawingIn: appearance, fallback: .systemRed)
        }
        addArrangedSubview(warning)
        addArrangedSubview(comparison(current, preview.summary, width: width))
        var notes = [AppText.string("archive.replace")]
        if !undo { notes.append(AppText.string("archive.verified")) }
        if preview.expired > 0 { notes.append(AppText.string("archive.expired", String(preview.expired))) }
        let detail = paragraph(notes.joined(separator: " "), width: width)
        detail.font = .systemFont(ofSize: 12)
        addArrangedSubview(detail)
        addArrangedSubview(checkbox)
        setFrameSize(fittingSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @objc private func toggleConsent() {
        destructiveAction?.isEnabled = acknowledged
    }

    private func paragraph(_ text: String, width: CGFloat) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.preferredMaxLayoutWidth = width
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    private func comparison(_ now: ArchiveSummary, _ incoming: ArchiveSummary, width: CGFloat) -> NSGridView {
        let currentTitle = AppText.string("archive.now")
        let incomingTitle = AppText.string("archive.incoming")
        func header(_ title: String) -> NSTextField {
            let field = NSTextField(labelWithString: title)
            field.font = .systemFont(ofSize: 12, weight: .semibold)
            field.textColor = .secondaryLabelColor
            field.alignment = .right
            return field
        }
        var rows: [[NSView]] = [[NSGridCell.emptyContentView, header(currentTitle), header(incomingTitle)]]
        func row(_ id: String, _ title: String, _ lhs: Int, _ rhs: Int) {
            func number(_ value: Int, _ column: String, _ heading: String) -> NSTextField {
                let field = NSTextField(labelWithString: String(value))
                field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                field.alignment = .right
                field.setAccessibilityIdentifier("archive.\(column).\(id)")
                field.setAccessibilityLabel("\(title), \(heading)")
                return field
            }
            rows.append([NSTextField(labelWithString: title), number(lhs, "current", currentTitle),
                         number(rhs, "incoming", incomingTitle)])
        }
        row("events", AppText.string("archive.events"), now.events, incoming.events)
        row("records", AppText.string("archive.records"), now.records, incoming.records)
        row("tasks", AppText.string("archive.tasks"), now.tasks, incoming.tasks)
        row("links", AppText.string("archive.links"), now.links, incoming.links)
        row("attachments", AppText.string("archive.attachments"), now.images + now.otherFiles, incoming.images + incoming.otherFiles)
        row("photos", AppText.string("archive.photos"), now.images, incoming.images)
        row("operations", AppText.string("archive.operations"), now.operations, incoming.operations)
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 4
        grid.columnSpacing = 12
        grid.column(at: 0).width = width - 224
        grid.column(at: 1).width = 100
        grid.column(at: 2).width = 100
        grid.xPlacement = .fill
        return grid
    }
}

import AppKit
import CountdownCore
import CryptoKit
import ImageIO
import PDFKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

private final class WeekSmokePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct EditorStabilityRender {
    let rgb: [Double]
    let inkSamples: [Int]
    let geometry: [String: CGRect]
    let opaqueFraction: Double
    let rootIsFlipped: Bool
    let diagnostic: [String: Any]
    let bitmap: NSBitmapImageRep
    let pixelROI: CGRect
}

private actor DesktopSmokeWriteGate {
    private let repository: CountdownRepository
    private var holdsNextWrite = false
    private var blockedWrite: CheckedContinuation<Void, Error>?
    private var blockedWaiters: [CheckedContinuation<Void, Never>] = []
    private var writes = 0

    init(fileURL: URL) { repository = CountdownRepository(fileURL: fileURL) }

    func holdNextWrite() { holdsNextWrite = true }
    func writeCount() -> Int { writes }

    func save(_ data: CountdownData, revision: Int) async throws -> Bool {
        writes += 1
        if holdsNextWrite {
            holdsNextWrite = false
            try await withCheckedThrowingContinuation { continuation in
                blockedWrite = continuation
                blockedWaiters.forEach { $0.resume() }
                blockedWaiters.removeAll()
            }
        }
        return try await repository.save(data, revision: revision)
    }

    func waitUntilBlocked() async {
        if blockedWrite != nil { return }
        await withCheckedContinuation { blockedWaiters.append($0) }
    }

    func release(failing: Bool = false) {
        let continuation = blockedWrite
        blockedWrite = nil
        if failing { continuation?.resume(throwing: CocoaError(.fileWriteNoPermission)) }
        else { continuation?.resume() }
    }
}

private actor DesktopSmokeForecastGate {
    private var response: [String: DailyWeatherForecast]?
    private var pending: [CheckedContinuation<[String: DailyWeatherForecast], Never>] = []

    func load() async -> [String: DailyWeatherForecast] {
        if let response { return response }
        return await withCheckedContinuation { pending.append($0) }
    }

    func hasRequest() -> Bool { !pending.isEmpty }

    func release(_ response: [String: DailyWeatherForecast]) {
        self.response = response
        pending.forEach { $0.resume(returning: response) }
        pending.removeAll()
    }
}

// Measure the column separately so a narrow hit target cannot move the test click inward.
package func onboardingHelpPaddingPoint(column: CGRect, row: CGRect, title: CGRect) -> CGPoint? {
    let point = CGPoint(x: column.maxX - 8, y: row.midY)
    guard column.contains(point), row.contains(point), point.x > title.maxX + 4 else { return nil }
    return point
}

@MainActor
final class DesktopSmokeRuntime {
    private let configuration: UISmokeConfiguration
    private let store: Store
    private let timer: CountdownTimer
    private let editorSession: EventEditorSession
    private let keepAwake: KeepAwakeController
    private let weather: WeatherController
    private let accessibilitySettings: AuroraAccessibilitySettings
    private let visualEnvironment: UISmokeVisualEnvironment
    private let appPreferences: ApplicationPreferences
    private let desktopWindow: () -> NSWindow?
    private let panelWindow: () -> NSWindow?
    private let statusButton: () -> NSStatusBarButton?
    private let showDesktop: () -> Void
    private let hideDesktop: () -> Void
    private let showPanel: () -> Void
    private let pressStatusItem: () -> Void
    private let whatsNewWindow: () -> NSWindow?
    private let showWhatsNew: () -> Void
    private let presentOnboardingLocator: () -> Void
    private let onboardingLocatorWindow: () -> NSWindow?
    private var captures: [[String: Any]] = []
    private var passed: [String] = []
    private var captureFixture: [String: String]?
    private var editorStabilityAXInspectable: Bool?
    private var controls: UISmokeControlRegistry { .shared }

    init(configuration: UISmokeConfiguration, store: Store, timer: CountdownTimer,
         editorSession: EventEditorSession, keepAwake: KeepAwakeController, weather: WeatherController,
         accessibilitySettings: AuroraAccessibilitySettings, visualEnvironment: UISmokeVisualEnvironment,
         appPreferences: ApplicationPreferences,
         desktopWindow: @escaping () -> NSWindow?, panelWindow: @escaping () -> NSWindow?,
         statusButton: @escaping () -> NSStatusBarButton?,
         showDesktop: @escaping () -> Void, hideDesktop: @escaping () -> Void, showPanel: @escaping () -> Void,
         pressStatusItem: @escaping () -> Void,
         whatsNewWindow: @escaping () -> NSWindow?, showWhatsNew: @escaping () -> Void,
         presentOnboardingLocator: @escaping () -> Void = {},
         onboardingLocatorWindow: @escaping () -> NSWindow? = { nil }) {
        self.configuration = configuration
        self.store = store
        self.timer = timer
        self.editorSession = editorSession
        self.keepAwake = keepAwake
        self.weather = weather
        self.accessibilitySettings = accessibilitySettings
        self.visualEnvironment = visualEnvironment
        self.appPreferences = appPreferences
        self.desktopWindow = desktopWindow
        self.panelWindow = panelWindow
        self.statusButton = statusButton
        self.showDesktop = showDesktop
        self.hideDesktop = hideDesktop
        self.showPanel = showPanel
        self.pressStatusItem = pressStatusItem
        self.whatsNewWindow = whatsNewWindow
        self.showWhatsNew = showWhatsNew
        self.presentOnboardingLocator = presentOnboardingLocator
        self.onboardingLocatorWindow = onboardingLocatorWindow
    }

    func start() {
        let resultURL = configuration.resultURL
        let modeArguments = ProcessInfo.processInfo.arguments.filter { $0.hasPrefix("--ui-smoke-") }
        let timeout = modeArguments == [UISmokeConfiguration.desktopLaunchArgument] ? 120.0 : 65.0
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            try? "DesktopSmoke\nFAIL: hard timeout".write(to: resultURL, atomically: true, encoding: .utf8)
            Darwin._exit(124)
        }
        Task { @MainActor in
            do {
                if UISmokeConfiguration.localizationWasRequested {
                    try await verifyLocalizationPresentation()
                } else if let onboardingScenario = UISmokeConfiguration.onboardingScenario {
                    try await verifyOnboarding(onboardingScenario)
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-whats-new") {
                    try await verifyWhatsNew()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-material-intake") {
                    try await verifyMaterialIntakeWithoutStatus()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-event-links") {
                    try await wait("loaded isolated link store") { !self.store.isLoading }
                    try require(store.active.isEmpty, "link fixture must start empty")
                    showDesktop()
                    try await wait("link desktop shown") { self.desktopWindow()?.isVisible == true }
                    try await verifyEventLinks()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-search") {
                    try await wait("search parent loaded") { !self.store.isLoading }
                    showDesktop()
                    try await wait("search parent shown") { self.desktopWindow()?.isVisible == true }
                    try await verifySubtaskSearch()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-reorder") {
                    try await verifySubtaskReorder()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-monkey") {
                    try await verifySubtaskMutationChain()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-completion") {
                    try await verifySubtaskCompletionLayout()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-transfer") {
                    try await verifySubtaskTransfer()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-records") {
                    try await verifyRecords()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-money") {
                    try await verifyMoney()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-money-periods") {
                    try await wait("isolated Money journal loaded") { self.store.money.canMutate }
                    try require(store.money.operations.isEmpty, "Money periods require an empty isolated journal")
                    showDesktop()
                    let window = try value(desktopWindow(), "Money periods desktop")
                    try await wait("Money periods desktop is ready") {
                        window.isKeyWindow && self.controls.entries["desktop.section.money"]?.isEnabled == true
                    }
                    try await press("desktop.section.money")
                    try await verifyExpandedMoneyPeriods(in: window, today: store.today)
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-money-map") {
                    try await wait("isolated money journal loaded") { self.store.money.canMutate }
                    try require(store.money.operations.isEmpty, "money map requires an empty isolated journal")
                    accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
                    showDesktop()
                    let window = try value(desktopWindow(), "money map desktop")
                    try await wait("money map desktop is ready") {
                        window.isKeyWindow && self.controls.entries["desktop.section.money"]?.isEnabled == true
                    }
                    try await press("desktop.section.money")
                    try await verifyMoneySpendingTiles(in: window, today: store.today)
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-records-monkey") {
                    try await verifyRecordsMonkey()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-deletion") {
                    try await verifyDeletionConfirmations()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-detail-press") {
                    try await verifyDetailPressFeedback()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-event-copy") {
                    try await verifyEventCopy()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-event-pdf-capture") {
                    try await captureOffscreenEventPDF()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-week-creation") {
                    try await verifyWeekCreation()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-editor-stability") {
                    try await verifyEditorStability()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-desktop-note") {
                    try await verifyDesktopNote()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-desktop-title-alignment") {
                    try await verifyDesktopTitleAlignment()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-desktop-monthly-browsing") {
                    try await wait("isolated event store loaded") { !self.store.isLoading }
                    showDesktop()
                    try await wait("monthly browsing desktop is ready") { self.desktopWindow()?.isKeyWindow == true }
                    try await verifyMonthlyBrowsing()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-attachment-preview") {
                    try await runAttachmentFocusedChecks()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-smoke-attachment-reader-capture") {
                    try await captureOffscreenAttachmentReader()
                } else {
                    try await run()
                }
                try writeManifest()
                finish("DesktopSmoke\n" + passed.map { "✓ " + $0 }.joined(separator: "\n")
                       + "\nPASS: \(passed.count)/\(passed.count)", status: 0)
            } catch {
                try? capture("failure-desktop", window: NSApp.keyWindow ?? desktopWindow() ?? panelWindow())
                finish("DesktopSmoke\nFAIL after \(passed.count) scenarios: \(error.localizedDescription)", status: 1)
            }
        }
    }

    private func verifyLocalizationPresentation() async throws {
        let language = AppText.language
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: nil, reduceMotion: true)
        try await wait("isolated localization store ready") { !self.store.isLoading }
        try require(store.active.isEmpty, "localization fixture must start empty")
        let day = store.today
        let note = language == .english ? "Collect the tickets before leaving." : "Забрать билеты перед выходом."
        let task = try Subtask(text: language == .english ? "Check train times" : "Проверить расписание")
        let mainEvent = Countdown(title: "", note: note, date: day, emoji: "🚆", subtasks: [task], usesAutomaticTitle: true)
        let nextDay = Day(store.tomorrow)
        let nextEvent = Countdown(title: language == .english ? "Museum visit" : "Поход в музей", date: nextDay, emoji: "🏛️")
        let savedMain = await store.save(mainEvent, primary: false)
        let savedNext = await store.save(nextEvent, primary: false)
        try require(savedMain && savedNext, "cannot seed localization fixture")
        let fileName = language == .english ? "Tickets.txt" : "Билеты.txt"
        let file = TextAttachment(name: fileName, text: note)
        let attached = await store.appendMaterials(EventMaterials(textFile: file), to: mainEvent.id)
        try require(attached, "cannot seed the localization attachment")
        visualEnvironment.colorSchemeOverride = .dark
        showDesktop()
        let window = try value(desktopWindow(), "localized desktop")
        window.setContentSize(NSSize(width: 960, height: 680))
        try await wait("localized desktop controls") { window.isKeyWindow && self.controls.frame("desktop.search") != nil }
        try await expect("desktop.attachments.\(mainEvent.id.uuidString)", "1")
        try require(NSApp.windowsMenu?.title == (language == .english ? "Window" : "Окно"), "application menu language mismatch")
        try capture("desktop-\(language.rawValue)", window: window)

        visualEnvironment.colorSchemeOverride = .light
        try await wait("status item attached to screen") { self.statusButton()?.window?.screen != nil }
        try await press("desktop.panel")
        let panel = try value(panelWindow(), "localized mini panel")
        try await expect("event.title.\(mainEvent.id.uuidString)", automaticEventTitle(for: day))
        try await wait("localized mini panel is visible") { panel.isKeyWindow && panel.isVisible }
        await store.makePrimary(mainEvent.id)
        try await wait("localized favorite shown in the light panel") {
            panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
                && self.controls.frame("event.featured.title.\(mainEvent.id.uuidString)") != nil
        }
        // The cached bitmap must show the settled colors and card layout after the surface switch.
        try await Task.sleep(nanoseconds: 300_000_000)
        try capture("mini-panel-\(language.rawValue)", window: panel)
        try await press("settings.open")
        try await wait("language menu laid out") { self.controls.frame("settings.language") != nil }
        try capture("language-settings-\(language.rawValue)", window: panel)
        try await press("settings.back")
        showDesktop()
        try await wait("desktop visible for localized editor") { window.isKeyWindow && window.isVisible }
        try await captureLocalizedEditor(in: window, date: day, language: language)
        passed.append("Rendered \(language.title) desktop, mini panel, Settings, AppKit menu and date editor using isolated events")
    }

    private func captureLocalizedEditor(in window: NSWindow, date: Day, language: AppLanguage) async throws {
        try await press("desktop.detail.edit")
        try await wait("native date picker in the editor sheet") {
            guard let root = window.attachedSheet?.contentView else { return false }
            return self.copyDatePicker(in: root) != nil
        }
        let sheet = try value(window.attachedSheet, "localized editor sheet")
        let root = try value(sheet.contentView, "localized editor view")
        let picker = try value(copyDatePicker(in: root), "localized date picker")
        try require(Day(picker.dateValue) == date, "the localized date picker must retain the event date")
        try capture("editor-\(language.rawValue)", window: sheet)
        try require(picker.locale?.identifier.hasPrefix(language.rawValue) == true,
                    "date picker follows \(String(describing: picker.locale)) instead of \(language.locale.identifier)")
        try await verifyLiveLanguageInEditor(sheet: sheet, picker: picker, date: date, initialLanguage: language)
        try await press("editor.cancel")
        try await wait("localized editor dismissed") { window.attachedSheet == nil && !self.editorSession.hasActiveEditor }
    }

    private func verifyLiveLanguageInEditor(
        sheet: NSWindow, picker: NSDatePicker, date: Day, initialLanguage: AppLanguage
    ) async throws {
        let nextLanguage: AppLanguage = initialLanguage == .english ? .russian : .english
        let draftNote = "Unsaved localization test note"
        try await wait("localized editor sheet is key") { sheet.isKeyWindow }
        try await press("editor.note")
        try await wait("native note editor received focus") { (sheet.firstResponder as? NoteTextView)?.isEditable == true }
        let note = try value(sheet.firstResponder as? NoteTextView, "focused native note editor")
        note.selectAll(nil)
        note.insertText(draftNote, replacementRange: note.selectedRange())
        try await expect("editor.note", draftNote)
        let original = try Data(contentsOf: configuration.dataURL)
        timer.start(minutes: timer.configuration.defaultMinutes)
        let deadline = timer.deadline
        defer {
            timer.delete()
            appPreferences.setLanguage(initialLanguage)
        }

        // Settings cannot cover an active editor. Exercise the shared preference directly here.
        appPreferences.setLanguage(nextLanguage)
        let translatedTitle = automaticEventTitle(for: date)
        try await wait("localization reaches the open native date field") {
            picker.locale?.identifier.hasPrefix(nextLanguage.rawValue) == true
        }
        try await wait("localization reaches the native note placeholder") { note.placeholder == AppText.string("note.prompt") }
        try await expect("editor.title", translatedTitle)
        try require(sheet.isVisible && sheet.firstResponder === note && note.string == draftNote,
                    "switching language changed the editor's focus or note")
        try require(Day(picker.dateValue) == date && timer.deadline == deadline,
                    "switching language changed the date or timer deadline")
        try require(NSApp.windowsMenu?.title == (nextLanguage == .english ? "Window" : "Окно"),
                    "AppKit menu did not switch language")
        try require(statusButton()?.toolTip == timer.statusToolTip, "status item did not switch language")
        let current = try Data(contentsOf: configuration.dataURL)
        try require(current == original, "switching language rewrote saved events")
        passed.append("Switched language in an open editor while retaining its date, draft, focus and timer")
    }

    private func verifyDesktopTitleAlignment() async throws {
        try await wait("title fixture store loaded") { !self.store.isLoading }
        try require(store.active.isEmpty, "title alignment requires an empty isolated profile")
        let titles = ["День рождения участников", "День рождения всей команды весной"]
        let events = titles.map { Countdown(title: $0, date: store.today, emoji: "🎉") }
        for event in events {
            let saved = await store.save(event, primary: false)
            try require(saved, "cannot seed desktop title fixture")
        }
        visualEnvironment.colorSchemeOverride = .dark
        showDesktop()
        let window = try value(desktopWindow(), "title alignment desktop")
        window.setContentSize(NSSize(width: 960, height: 680))
        let ids = events.map { "desktop.card.title.\($0.id)" }
        try await wait("desktop grid titles laid out") {
            window.isKeyWindow && self.controls.value("desktop.mode") == DesktopEventViewMode.collection.rawValue
                && ids.allSatisfy { self.controls.frame($0) != nil }
        }
        try capture("desktop-title-alignment-dark", window: window)
        try requireLeadingCardTitles(ids, window: window)
        try await replaceFocusedText(control: "desktop.search", text: "рождения", inputWindow: window)
        try capture("desktop-title-alignment-search-dark", window: window)
        try requireLeadingCardTitles(ids, window: window)
        passed.append("Wrapped desktop grid titles keep a common leading edge, including while search colors a match")
    }

    private func requireLeadingCardTitles(_ ids: [String], window: NSWindow) throws {
        let root = try value(window.contentView, "desktop title bitmap root")
        root.layoutSubtreeIfNeeded()
        let bitmap = try value(root.bitmapImageRepForCachingDisplay(in: root.bounds), "desktop title bitmap")
        root.cacheDisplay(in: root.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / root.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / root.bounds.height
        for id in ids {
            let frame = try value(controls.frame(id), "grid title frame")
            let top = root.isFlipped ? frame.minY : root.bounds.maxY - frame.maxY
            let minX = Int(ceil(frame.minX * scaleX))
            let maxX = Int(floor(frame.maxX * scaleX))
            let minY = Int(ceil(top * scaleY))
            let maxY = Int(floor((top + frame.height) * scaleY))
            try require(minX >= 0 && minY >= 0 && maxX <= bitmap.pixelsWide && maxY <= bitmap.pixelsHigh
                        && minX < maxX && minY < maxY, "grid title sample escaped the desktop")
            var lineStarts: [Int] = []
            var lastInkRow: Int?
            for y in minY..<maxY {
                guard let start = (minX..<maxX).first(where: { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.redComponent > 0.58 && color.greenComponent > 0.45 && color.blueComponent > 0.37
                }) else { continue }
                if let lastInkRow, y - lastInkRow <= Int(ceil(3 * scaleY)), let line = lineStarts.indices.last {
                    lineStarts[line] = min(lineStarts[line], start)
                } else {
                    lineStarts.append(start)
                }
                lastInkRow = y
            }
            try require(lineStarts.count >= 2 && lineStarts.allSatisfy { CGFloat($0 - minX) <= 4 * scaleX },
                        "wrapped title lines do not start at the leading edge: \(lineStarts.map { $0 - minX }) pixels")
        }
    }

    private func verifyDesktopNote() async throws {
        try await wait("isolated note store loaded") { !self.store.isLoading }
        try require(store.active.isEmpty, "note monkey smoke requires an empty test profile")
        let original = "Проверить смету\nВызвать мастера\n\n\nДо среды\n\nПодготовить список материалов и сроки"
        let tasks = try (1...6).map { try Subtask(text: "Подготовка \($0)") }
        let favorite = Countdown(title: "Контрольная дата", date: store.today, emoji: "")
        let date = Day(try value(Day.calendar.date(byAdding: .day, value: 42, to: store.today.date()), "note date"))
        let event = Countdown(title: "План работ", note: original, date: date, emoji: "🔧", subtasks: tasks)
        let seededFavorite = await store.save(favorite, primary: true)
        let seededEvent = await store.save(event, primary: false)
        try require(seededFavorite && seededEvent, "cannot seed note fixture")
        visualEnvironment.colorSchemeOverride = .dark
        showDesktop()
        let window = try value(desktopWindow(), "note desktop")
        window.setContentSize(NSSize(width: 1600, height: 1030))
        try await press("desktop.event.\(event.id)")
        try await expect("desktop.inspector", event.id.uuidString)
        try await wait("rendered note section") { self.controls.frame("desktop.detail.note") != nil }
        try capture("monkey-before-edit", window: window)
        let baseline = try desktopNoteInk(in: window)
        try require(baseline > 50, "note body ROI must have baseline ink: \(baseline)")

        var expectedNote = original
        var expectedTasks = tasks
        for index in 0..<10 {
            let searchActive = !index.isMultiple(of: 3)
            let commit = !index.isMultiple(of: 2)
            if index == 3 || index == 7 {
                window.setContentSize(NSSize(width: index == 3 ? 1050 : 1600, height: 1030))
            }
            if index == 5 || index == 8 {
                try await press("desktop.mode")
            }
            if searchActive {
                try await replaceFocusedText(control: "desktop.search", text: "Проверить", inputWindow: window)
            } else {
                try await replaceFocusedText(control: "desktop.search", text: "", inputWindow: window)
            }
            try await expect("desktop.inspector", event.id.uuidString)
            if index == 6 {
                let first = try value(tasks.first, "first note fixture subtask")
                let last = try value(tasks.last, "last note fixture subtask")
                try await dragSavedSubtask(last, before: first, window: window, scope: "desktop.")
                expectedTasks = [last] + tasks.dropLast()
                try await requireSavedTaskOrder(expectedTasks, eventID: event.id)
            }
            try await wait("note geometry ready for selection") { self.controls.frame("desktop.detail.note") != nil }
            try await selectVisibleNoteText(in: window)
            if index == 0 || index == 1 { try capture("monkey-selected-\(index)", window: window) }

            let priorBytes = try Data(contentsOf: configuration.dataURL)
            try await clickNotePencil(in: window)
            try await wait("note editor sheet is key") { window.attachedSheet?.isKeyWindow == true }
            try await press("editor.note")
            try await wait("native note editor received focus") {
                (window.attachedSheet?.firstResponder as? NoteTextView)?.isEditable == true
            }
            let editor = try value(window.attachedSheet?.firstResponder as? NoteTextView, "native note editor")
            let draft = original + "\nИзменение \(index)"
            editor.selectAll(nil)
            editor.insertText(draft, replacementRange: editor.selectedRange())
            try await expect("editor.note", draft)
            if index % 3 == 2 {
                try await press("editor.title")
            }
            try await press(commit ? "editor.save" : "editor.cancel")
            try await wait("note editor has closed") {
                window.attachedSheet == nil && !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence
            }
            let current = try Data(contentsOf: configuration.dataURL)
            let persisted = try JSONDecoder().decode(CountdownData.self, from: current)
            if commit { expectedNote = draft }
            let saved = persisted.items.first { $0.id == event.id }
            try require(saved?.note == expectedNote && saved?.subtasks == expectedTasks,
                        "unexpected saved note or subtask order after cycle \(index)")
            if !commit { try require(current == priorBytes, "note Cancel changed saved bytes in cycle \(index)") }
            try capture("monkey-after-\(index)-\(commit ? "save" : "cancel")", window: window)
            let ink = try desktopNoteInk(in: window)
            try require(ink > 50, "note body lost ink after cycle \(index): \(ink); saved note still present")
        }
        passed.append("Ten native desktop note edit cycles preserve text ink and storage after prior text selection, search, focus handoff, layout changes and task reordering")
    }

    private func selectVisibleNoteText(in window: NSWindow) async throws {
        let root = try value(window.contentView, "note text root")
        let rect = try value(controls.frame("desktop.detail.note"), "visible note frame")
        let y = root.isFlipped ? rect.minY + 29 : rect.maxY - 29
        let coords = [rect.minX + 2, rect.minX + 42, rect.minX + 81].map {
            let point = root.convert(CGPoint(x: $0, y: y), to: nil)
            return CGPoint(x: point.x, y: window.frame.height - point.y)
        }
        try postReorderMouse(.leftMouseDown, at: coords[0], in: window)
        try await Task.sleep(nanoseconds: 40_000_000)
        try postReorderMouse(.leftMouseDragged, at: coords[1], in: window)
        try await Task.sleep(nanoseconds: 40_000_000)
        try postReorderMouse(.leftMouseDragged, at: coords[2], in: window)
        try postReorderMouse(.leftMouseUp, at: coords[2], in: window)
        try await Task.sleep(nanoseconds: 85_000_000)
    }

    private func clickNotePencil(in window: NSWindow) async throws {
        let root = try value(window.contentView, "note editor root")
        try await wait("note pencil enabled") { self.controls.entries["desktop.detail.edit"]?.isEnabled == true }
        let rect = try value(controls.frame("desktop.detail.edit"), "note pencil frame")
        let center = root.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let point = CGPoint(x: center.x, y: window.frame.height - center.y)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func desktopNoteInk(in window: NSWindow) throws -> Int {
        let root = try value(window.contentView, "note bitmap root")
        let rect = try value(controls.frame("desktop.detail.note"), "note body frame")
        let top = root.isFlipped ? rect.minY : root.bounds.maxY - rect.maxY
        let bitmap = try value(root.bitmapImageRepForCachingDisplay(in: root.bounds), "note bitmap")
        root.cacheDisplay(in: root.bounds, to: bitmap)
        let sx = CGFloat(bitmap.pixelsWide) / root.bounds.width
        let sy = CGFloat(bitmap.pixelsHigh) / root.bounds.height
        let xs = max(0, Int(rect.minX * sx))..<min(bitmap.pixelsWide, max(0, Int((rect.minX + min(130, rect.width)) * sx)))
        let ys = max(0, Int((top + 23) * sy))..<min(bitmap.pixelsHigh, max(0, Int((top + 57) * sy)))
        var ink = 0
        for y in ys {
            for x in xs {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.redComponent > 0.58, color.greenComponent > 0.48, color.blueComponent > 0.37 {
                    ink += 1
                }
            }
        }
        return ink
    }

    private func verifyEditorStability() async throws {
        try await wait("editor stability bootstrap loaded") { !self.store.isLoading }
        try require(store.active.isEmpty, "editor stability requires an isolated bootstrap")
        showDesktop()
        try await wait("editor stability parent window") { self.desktopWindow()?.isVisible == true }
        let retained = try value(desktopWindow(), "editor stability parent")
        let directory = configuration.homeURL.appendingPathComponent("EditorStability", isDirectory: true)
        let fileURL = directory.appendingPathComponent("events.json")
        let suite = "CountdownEditorStability.\(UUID().uuidString)"
        let defaults = try value(UserDefaults(suiteName: suite), "editor stability preferences")
        let now = try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 12)), "stability clock")
        let fixture = Store(fileURL: fileURL, disclosureDefaults: defaults, now: { now }, loginItemManagementIsAvailable: false)
        try await wait("synthetic stability store loaded") { !fixture.hasPendingPersistence }
        let sources = try UISmokeAttachmentMedia.make(in: directory.appendingPathComponent("SyntheticSources"))
        let sourceImage = try value(sources.first, "synthetic PNG")
        var materialSources = [sourceImage, sources[1]]
        for number in 2...3 {
            let copy = directory.appendingPathComponent("SyntheticSources/Иллюстрация \(number).png")
            try FileManager.default.copyItem(at: sourceImage, to: copy)
            materialSources.append(copy)
        }
        let token = UUID()
        let prepared = await fixture.beginAttachmentDraft(token)
        try require(prepared, "cannot prepare synthetic stability materials")
        var attachments: [EventAttachment] = []
        for source in materialSources {
            attachments.append(try value(await fixture.importAttachment(from: source, draftID: token), "synthetic material import"))
        }
        var events: [Countdown] = []
        for index in 0..<12 {
            let day = Day(try value(Day.calendar.date(byAdding: .day, value: index, to: now), "stability event date"))
            let item = Countdown(title: String(format: "День %02d", index + 1),
                                 note: index == 10 ? "Первая строка плана\nВторая строка плана\nТретья строка плана\nЧетвёртая строка плана" : nil,
                                 date: day, emoji: "", attachments: index == 10 ? attachments : [])
            let saved = await fixture.save(item, primary: false)
            try require(saved, "cannot seed synthetic stability event")
            events.append(item)
        }
        await fixture.discardAttachmentDraft(token)
        let selected = events[10]
        let observed = events[0]
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let prefix = "stability."
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: ApplicationPreferences(defaults: defaults), showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: prefix
        ), editorSession: session)
        let window = try value(controller.window, "stability native desktop")
        window.setContentSize(NSSize(width: 1400, height: 640))
        let oldScheme = visualEnvironment.colorSchemeOverride
        let oldContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let oldMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        var trace: [[String: Any]] = []
        var brightnessFailures: [String] = []
        editorStabilityAXInspectable = true
        retained.orderOut(nil)
        controller.show()
        defer {
            try? writeEditorStabilityTrace(trace)
            window.close()
            visualEnvironment.colorSchemeOverride = oldScheme
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: oldContrast, reduceMotion: oldMotion)
            captureFixture = nil
            defaults.removePersistentDomain(forName: suite)
            retained.makeKeyAndOrderFront(nil)
        }
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        captureFixture = ["scenario": "ordinary-editor-stability", "referenceDay": "2026-11-05",
                          "dataset": "12 generic nonfavorite events; four generated PNG/PDF materials; no working data"]
        try await press(prefix + "desktop.event.\(selected.id)")
        try await expect(prefix + "desktop.inspector", selected.id.uuidString)
        let root = try value(window.contentView, "stability root")
        let split = try value(nativeSplit(in: root), "stability native split")
        _ = try await positionDivider(in: window, fraction: 2.0 / 3.0, controlScope: prefix)
        let browser = try value(split.arrangedSubviews.first, "stability browser pane")
        let scroll = try value(nativeScroll(in: browser), "stability browser scroll")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 80))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await wait("stability browser offset") { abs(scroll.contentView.bounds.minY - 80) < 1 }
        let baselineBytes = try Data(contentsOf: fileURL)
        let materialHashes = try await editorStabilityMaterialHashes(attachments, eventID: selected.id, store: fixture)
        for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            let theme = scheme == .dark ? "dark" : "light"
            for cycle in 1...2 {
                let baseline = try editorStabilityRender(window: window, scroll: scroll, eventID: observed.id,
                                                         scope: prefix, scheme: scheme)
                if cycle == 1 { try capture("editor-stability-baseline-\(theme)", window: window) }
                try writeEditorStabilityBaseline(baseline, theme: theme, cycle: cycle)
                try require(baseline.opaqueFraction > 0.99 && baseline.inkSamples.count >= 12 && baseline.rgb.count >= 6_000,
                            "stability ROI is empty, translucent or lacks known title ink")
                var visited: Set<ObjectIdentifier> = []
                let baselineAX = editorStabilityAXIdentifiers(window, visited: &visited)
                let baselineAXInspectable = baselineAX.contains("desktop.event.\(observed.id)")
                if !baselineAXInspectable { editorStabilityAXInspectable = false }
                let openedAt = ProcessInfo.processInfo.systemUptime
                try await press(prefix + "desktop.detail.edit")
                try await sampleEditorStabilityTransition("open", start: openedAt, baseline: baseline, window: window,
                                                         scroll: scroll, eventID: observed.id, scope: prefix, scheme: scheme,
                                                         cycle: cycle, trace: &trace, failures: &brightnessFailures)
                try await wait("ordinary stability editor attached") {
                    window.attachedSheet?.isVisible == true && session.desktopIsPresented
                }
                let sheet = try value(window.attachedSheet, "ordinary stability sheet")
                try await expect(prefix + "editor.attachments", "4")
                try require(controls.entries[prefix + "desktop.event.\(observed.id)"]?.isEnabled == false,
                            "modal card became enabled while preserving its appearance")
                try require(!controls.press(prefix + "desktop.event.\(observed.id)") && fixture.data.primaryID == nil
                            && controls.value(prefix + "desktop.inspector") == selected.id.uuidString,
                            "disabled card accepted a mutation under the editor")
                visited.removeAll()
                let modalAX = editorStabilityAXIdentifiers(window, visited: &visited)
                if baselineAXInspectable {
                    try require(!modalAX.contains("desktop.event.\(observed.id)"), "modal background card remains exposed in native AX")
                }
                let peak = try editorStabilityRender(window: window, scroll: scroll, eventID: observed.id, scope: prefix, scheme: scheme)
                try recordEditorStabilitySample("modal", baseline: baseline, current: peak, scheme: theme, cycle: cycle,
                                                 offset: -1, window: window, trace: &trace, failures: &brightnessFailures)
                if cycle == 1 { try capture("editor-stability-with-sheet-\(theme)", window: window) }
                let cancelledAt = ProcessInfo.processInfo.systemUptime
                try await press(prefix + "editor.cancel")
                try await sampleEditorStabilityTransition("cancel", start: cancelledAt, baseline: baseline, window: window,
                                                         scroll: scroll, eventID: observed.id, scope: prefix, scheme: scheme,
                                                         cycle: cycle, trace: &trace, failures: &brightnessFailures)
                try await wait("ordinary stability Cancel closes native presentation") {
                    window.attachedSheet == nil && sheet.sheetParent == nil && !sheet.isVisible && !session.hasActiveEditor
                        && !fixture.hasPendingPersistence
                }
                let after = try editorStabilityRender(window: window, scroll: scroll, eventID: observed.id, scope: prefix, scheme: scheme)
                try recordEditorStabilitySample("after-cancel", baseline: baseline, current: after, scheme: theme, cycle: cycle,
                                                 offset: -1, window: window, trace: &trace, failures: &brightnessFailures)
                if cycle == 1 { try capture("editor-stability-after-cancel-\(theme)", window: window) }
                let currentBytes = try Data(contentsOf: fileURL)
                let currentHashes = try await editorStabilityMaterialHashes(attachments, eventID: selected.id, store: fixture)
                try require(currentBytes == baselineBytes && currentHashes == materialHashes,
                            "ordinary editor Cancel changed event bytes or owned synthetic files")
            }
        }
        try require(brightnessFailures.isEmpty, "ordinary editor changed background card/title RGB: " + brightnessFailures.joined(separator: "; "))
        let axScope = editorStabilityAXInspectable == true
            ? "native AX baseline present and modal background hidden"
            : "GAP: native AX baseline unsupported; separate external AX acceptance required"
        passed.append("ordinary editor open/Cancel twice per theme preserves opaque card/title RGB, native geometry, disabled background, twelve-event JSON and four owned synthetic files; \(axScope)")
    }

    private func editorStabilityRender(window: NSWindow, scroll: NSScrollView, eventID: UUID,
                                       scope: String, scheme: ColorScheme) throws -> EditorStabilityRender {
        let root = try value(window.contentView, "stability render root")
        root.layoutSubtreeIfNeeded()
        root.display()
        let bitmap = try value(root.bitmapImageRepForCachingDisplay(in: root.bounds), "stability root bitmap")
        root.cacheDisplay(in: root.bounds, to: bitmap)
        let card = try value(controls.frame(scope + "desktop.event.\(eventID)"), "stability card frame")
        let title = try value(controls.frame(scope + "desktop.card.title.\(eventID)"), "stability title frame")
        let roi = card.insetBy(dx: 6, dy: 6)
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: root)
        try require(viewport.insetBy(dx: -1, dy: -1).contains(roi) && roi.contains(title), "stability card/title ROI is clipped")
        let palette = accessibilitySettings.palette.desktop.withContrast(accessibilitySettings.prefersHighContrast)
        let ink = try value(NSColor(palette.ink(for: scheme)).usingColorSpace(.sRGB), "stability expected title ink")
        let scaleX = CGFloat(bitmap.pixelsWide) / root.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / root.bounds.height
        let imageROI = root.isFlipped ? roi : CGRect(x: roi.minX, y: root.bounds.maxY - roi.maxY, width: roi.width, height: roi.height)
        let imageTitle = root.isFlipped ? title : CGRect(x: title.minX, y: root.bounds.maxY - title.maxY,
                                                        width: title.width, height: title.height)
        let minX = max(0, Int(ceil(imageROI.minX * scaleX)))
        let maxX = min(bitmap.pixelsWide, Int(floor(imageROI.maxX * scaleX)))
        let minY = max(0, Int(ceil(imageROI.minY * scaleY)))
        let maxY = min(bitmap.pixelsHigh, Int(floor(imageROI.maxY * scaleY)))
        let step = max(1, Int(window.backingScaleFactor * 2))
        var rgb: [Double] = []
        var inkSamples: [Int] = []
        var opaque = 0
        for y in stride(from: minY, to: maxY, by: step) {
            for x in stride(from: minX, to: maxX, by: step) {
                let color = try value(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), "stability pixel")
                let index = rgb.count / 3
                rgb.append(Double(color.redComponent * 255))
                rgb.append(Double(color.greenComponent * 255))
                rgb.append(Double(color.blueComponent * 255))
                if color.alphaComponent > 0.99 { opaque += 1 }
                let point = CGPoint(x: CGFloat(x) / scaleX, y: CGFloat(y) / scaleY)
                let distance = max(abs(color.redComponent - ink.redComponent), abs(color.greenComponent - ink.greenComponent),
                                   abs(color.blueComponent - ink.blueComponent))
                // The observed color-managed solid ink is 12.3 bytes from the semantic token.
                // This bounds baseline glyph selection only; before/after RGB tolerance stays one byte.
                if imageTitle.contains(point), distance <= 15.0 / 255.0, color.alphaComponent > 0.99 { inkSamples.append(index) }
            }
        }
        let split = try value(nativeSplit(in: root), "stability split geometry")
        var geometry: [String: CGRect] = [:]
        geometry["window"] = window.frame
        geometry["root"] = root.bounds
        geometry["card"] = card
        geometry["title"] = title
        geometry["clip"] = scroll.contentView.bounds
        for (index, pane) in split.arrangedSubviews.enumerated() { geometry["pane.\(index)"] = pane.frame }
        let count = rgb.count / 3
        let opaqueFraction = count == 0 ? 0 : Double(opaque) / Double(count)
        let pixelROI = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let rect = { (value: CGRect) in [value.minX, value.minY, value.width, value.height] }
        var diagnostic: [String: Any] = [:]
        diagnostic["rgbCount"] = rgb.count
        diagnostic["opaqueFraction"] = opaqueFraction
        diagnostic["inkCount"] = inkSamples.count
        diagnostic["expectedInkRGBABytes"] = [ink.redComponent * 255, ink.greenComponent * 255, ink.blueComponent * 255, ink.alphaComponent * 255]
        diagnostic["baselineKnownInkToleranceBytes"] = 15
        diagnostic["beforeAfterMeanRGBToleranceBytes"] = 1
        diagnostic["rootIsFlipped"] = root.isFlipped
        diagnostic["rootClass"] = String(describing: type(of: root))
        diagnostic["bitmapDimensions"] = [bitmap.pixelsWide, bitmap.pixelsHigh]
        diagnostic["bitmapBitsPerSample"] = bitmap.bitsPerSample
        diagnostic["bitmapSamplesPerPixel"] = bitmap.samplesPerPixel
        diagnostic["sampleStepPixels"] = step
        diagnostic["viewROI"] = rect(roi)
        diagnostic["imageROI"] = rect(imageROI)
        diagnostic["pixelROI"] = rect(pixelROI)
        diagnostic["viewTitle"] = rect(title)
        diagnostic["imageTitle"] = rect(imageTitle)
        diagnostic["viewport"] = rect(viewport)
        diagnostic["geometry"] = geometry.mapValues(rect)
        diagnostic["rgbMinimum"] = rgb.min() ?? -1
        diagnostic["rgbMaximum"] = rgb.max() ?? -1
        diagnostic["windowVisible"] = window.isVisible
        diagnostic["windowKey"] = window.isKeyWindow
        return EditorStabilityRender(rgb: rgb, inkSamples: inkSamples, geometry: geometry,
                                     opaqueFraction: opaqueFraction, rootIsFlipped: root.isFlipped,
                                     diagnostic: diagnostic, bitmap: bitmap, pixelROI: pixelROI)
    }

    private func writeEditorStabilityBaseline(_ sample: EditorStabilityRender, theme: String, cycle: Int) throws {
        let directory = configuration.homeURL.appendingPathComponent("Captures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "editor-stability-baseline-\(theme)-\(cycle)"
        try JSONSerialization.data(withJSONObject: sample.diagnostic, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent(name + "-diagnostic.json"))
        if let image = sample.bitmap.cgImage?.cropping(to: sample.pixelROI),
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try png.write(to: directory.appendingPathComponent(name + "-roi.png"))
        }
    }

    private func sampleEditorStabilityTransition(_ phase: String, start: TimeInterval, baseline: EditorStabilityRender,
                                                 window: NSWindow, scroll: NSScrollView, eventID: UUID, scope: String,
                                                 scheme: ColorScheme, cycle: Int, trace: inout [[String: Any]],
                                                 failures: inout [String]) async throws {
        for milliseconds in [0, 33, 100, 240] {
            let delay = start + Double(milliseconds) / 1_000 - ProcessInfo.processInfo.systemUptime
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            let current = try editorStabilityRender(window: window, scroll: scroll, eventID: eventID, scope: scope, scheme: scheme)
            try recordEditorStabilitySample(phase, baseline: baseline, current: current,
                                             scheme: scheme == .dark ? "dark" : "light", cycle: cycle, offset: milliseconds,
                                             window: window, trace: &trace, failures: &failures)
            trace[trace.count - 1]["actionStartedAt"] = start
            trace[trace.count - 1]["elapsedMilliseconds"] = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        }
    }

    private func recordEditorStabilitySample(_ phase: String, baseline: EditorStabilityRender, current: EditorStabilityRender,
                                             scheme: String, cycle: Int, offset: Int, window: NSWindow,
                                             trace: inout [[String: Any]], failures: inout [String]) throws {
        try require(current.rgb.count == baseline.rgb.count && current.opaqueFraction > 0.99, "stability opaque sample bounds changed")
        for (key, expected) in baseline.geometry {
            let actual = try value(current.geometry[key], "stability geometry \(key)")
            let displacement = max(abs(actual.minX - expected.minX), abs(actual.minY - expected.minY),
                                   abs(actual.width - expected.width), abs(actual.height - expected.height))
            try require(displacement < 0.5, "ordinary editor moved \(key): \(expected) → \(actual)")
        }
        var difference = 0.0
        for index in baseline.rgb.indices { difference += abs(current.rgb[index] - baseline.rgb[index]) }
        let mean = difference / Double(max(1, baseline.rgb.count))
        var inkDifference = 0.0
        for pixel in baseline.inkSamples {
            for channel in 0..<3 { inkDifference += abs(current.rgb[pixel * 3 + channel] - baseline.rgb[pixel * 3 + channel]) }
        }
        let inkMean = inkDifference / Double(max(1, baseline.inkSamples.count * 3))
        var record: [String: Any] = [:]
        record["phase"] = phase
        record["theme"] = scheme
        record["cycle"] = cycle
        record["requestedMilliseconds"] = offset
        record["uptime"] = ProcessInfo.processInfo.systemUptime
        record["cardMeanRGBDeltaBytes"] = mean
        record["titleInkMeanRGBDeltaBytes"] = inkMean
        record["opaqueFraction"] = current.opaqueFraction
        record["pixelSamples"] = current.rgb.count / 3
        record["titleInkSamples"] = baseline.inkSamples.count
        record["rootIsFlipped"] = current.rootIsFlipped
        record["nativeAXBaselineInspectable"] = editorStabilityAXInspectable ?? false
        record["nativeSheetVisible"] = window.attachedSheet?.isVisible ?? false
        record["geometry"] = current.geometry.mapValues { [$0.minX, $0.minY, $0.width, $0.height] }
        trace.append(record)
        if mean > 1 || inkMean > 1 {
            failures.append("\(scheme)/\(cycle)/\(phase)/\(offset)ms card=\(String(format: "%.3f", mean)) ink=\(String(format: "%.3f", inkMean))")
        }
    }

    private func editorStabilityMaterialHashes(_ attachments: [EventAttachment], eventID: UUID, store: Store) async throws -> [String] {
        var hashes: [String] = []
        for attachment in attachments {
            let url = try value(await store.attachmentThumbnailURL(attachment, eventID: eventID), "synthetic owned file")
            hashes.append(SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined())
        }
        return hashes
    }

    private func editorStabilityAXIdentifiers(_ element: Any, visited: inout Set<ObjectIdentifier>) -> Set<String> {
        guard let node = element as? NSAccessibilityProtocol else { return [] }
        let identifier = ObjectIdentifier(node)
        guard visited.insert(identifier).inserted, visited.count < 5_000, !node.isAccessibilityHidden() else { return [] }
        var identifiers: Set<String> = []
        if let value = node.accessibilityIdentifier() { identifiers.insert(value) }
        for child in node.accessibilityChildren() ?? [] {
            identifiers.formUnion(editorStabilityAXIdentifiers(child, visited: &visited))
        }
        return identifiers
    }

    private func writeEditorStabilityTrace(_ trace: [[String: Any]]) throws {
        let directory = configuration.homeURL.appendingPathComponent("Captures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: trace, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("editor-stability-trace.json"))
    }

    private func verifyRecordsMonkey() async throws {
        captureFixture = ["scenario": "records-monkey", "data": "Synthetic records and dated event in isolated Application Support"]
        defer { captureFixture = nil }
        let scenario = RecordsMonkeySmokeScenario(
            configuration: configuration, store: store, editorSession: editorSession,
            visualEnvironment: visualEnvironment, accessibility: accessibilitySettings,
            desktopWindow: desktopWindow, panelWindow: panelWindow, statusButton: statusButton,
            showDesktop: showDesktop, showPanel: showPanel,
            pressStatusItem: pressStatusItem, replaceFocusedText: replaceFocusedText,
            capture: { name, window in try self.capture(name, window: window) }
        )
        passed.append(contentsOf: try await scenario.run())
    }

    private func verifyDeletionConfirmations() async throws {
        try await wait("isolated deletion fixture loaded") { !self.store.isLoading && !self.store.isLoadingRecords }
        try require(store.active.isEmpty && store.records.isEmpty, "deletion capture requires an empty isolated profile")
        let event = Countdown(title: "Кухня", date: store.today, emoji: "",
                              subtasks: [try Subtask(text: "Уточнить размеры столешницы")])
        let record = UndatedRecord(title: "Замеры кухни", note: "Размеры и материалы для заказа.",
                                   subtasks: [try Subtask(text: "Сверить план с замерами")])
        let eventSaved = await store.save(event, primary: false)
        let recordSaved = await store.saveRecord(record)
        let plan = TextAttachment(name: "План кухни.txt", text: "Ширина столешницы 240 см")
        let planSaved = await store.appendMaterials(EventMaterials(textFile: plan), to: .record(record.id))
        try require(eventSaved && recordSaved && planSaved, "cannot seed isolated deletion data")
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let eventBytes = try Data(contentsOf: configuration.dataURL)
        let recordBytes = try Data(contentsOf: recordsURL)
        captureFixture = ["scenario": "inline-deletion", "data": "Synthetic Russian event, record and text attachment"]
        defer { captureFixture = nil }
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        visualEnvironment.colorSchemeOverride = .dark

        showDesktop()
        let desktop = try value(desktopWindow(), "deletion desktop")
        desktop.setContentSize(NSSize(width: 1040, height: 640))
        try await wait("deletion desktop is key") { desktop.isVisible && desktop.isKeyWindow }
        // Place the native divider for the resized window before taking the closed baseline.
        _ = try await positionDivider(in: desktop, fraction: 0.61)
        try await verifyDesktopDeletionConfirmation(event: event, record: record, window: desktop)

        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        visualEnvironment.colorSchemeOverride = .dark
        desktop.appearance = NSAppearance(named: .darkAqua)
        try await press("desktop.panel")
        let panel = try value(panelWindow(), "deletion mini-panel")
        try await wait("deletion mini-panel is key") { panel.isVisible && panel.isKeyWindow }
        do {
            try await verifyEditorDeletionConfirmation(event: event, record: record, window: panel)
        } catch {
            try? capture("mini-editor-deletion-unready", window: panel)
            throw error
        }

        let eventsAfterCancel = try Data(contentsOf: configuration.dataURL)
        let recordsAfterCancel = try Data(contentsOf: recordsURL)
        try require(eventsAfterCancel == eventBytes && recordsAfterCancel == recordBytes,
                    "showing or cancelling a deletion changed persisted data")
        try await press("record.delete.confirm")
        try await wait("explicit record deletion commits and exits the editor") {
            self.store.records.isEmpty && !self.store.hasPendingPersistence && !self.editorSession.hasActiveEditor
        }
        let persistedRecords = try await CountdownRepository(fileURL: configuration.dataURL).loadRecords()
        let eventsAfterDelete = try Data(contentsOf: configuration.dataURL)
        try require(persistedRecords.isEmpty && eventsAfterDelete == eventBytes,
                    "explicit record deletion was not durable or changed the event")
        passed.append("Explicit confirmation deletes the isolated record durably and preserves the event")

        // A detached SwiftUI sheet can retain smoke registrations. Finish the mini editor before opening the sheet.
        showDesktop()
        try await wait("deletion desktop returns as the key window") { desktop.isKeyWindow && !panel.isVisible }
        try await verifyDesktopEditorDeletionEscape(event: event, window: desktop)
    }

    private func verifyDesktopDeletionConfirmation(event: Countdown, record: UndatedRecord, window: NSWindow) async throws {
        try await expect("desktop.inspector", event.id.uuidString)
        let headerID = "desktop.detail.header"
        let prefix = "desktop.delete"
        try await wait("desktop detail and header laid out") {
            self.controls.frame(headerID) != nil && self.controls.frame("desktop.detail.identity") != nil
        }
        let header = try value(controls.frame(headerID), "desktop detail header")
        let identity = try value(controls.frame("desktop.detail.identity"), "closed desktop identity")
        try require(!controls.press("\(prefix).confirm"), "closed desktop confirmation accepted input")
        try capture("desktop-event-deletion-before", window: window)
        captures[captures.count - 1]["eventIdentityY"] = identity.minY
        try await captureDeletionReveal(in: window)
        try await expect("\(prefix).title", "Удалить событие «Кухня»?")
        try await requireDeletionLayout(prefix)
        try await wait("desktop disclosure lands between its unchanged header and event identity") {
            guard let button = self.controls.frame("\(prefix).confirm"),
                  let revealedIdentity = self.controls.frame("desktop.detail.identity") else { return false }
            return self.controls.frame(headerID) == header && revealedIdentity.minY > identity.minY + 25
                && button.maxY <= revealedIdentity.minY
        }
        try await captureWindowThemes("desktop-event-deletion", window: window)
        let button = try value(controls.frame(prefix + ".confirm"), "settled confirmation hit rectangle")
        let staleConfirm = try value(controls.entries[prefix + ".confirm"]?.action, "settled confirmation action")
        let staleCancel = try value(controls.entries[prefix + ".cancel"]?.action, "settled cancellation action")
        try await press("\(prefix).cancel")
        try await wait("direct event confirmation dismissed and event layout restored") {
            self.controls.entries["\(prefix).confirm"]?.isEnabled != true
                && self.controls.frame("desktop.detail.identity") == identity
        }
        try await verifyDesktopDeletionRevealInput(window: window, closedIdentity: identity, previousButton: button,
                                                   staleConfirm: staleConfirm, staleCancel: staleCancel)
        try await press("desktop.section.records")
        try await press("desktop.record.\(record.id)")
        try await press("desktop.record.detail.delete")
        try await expect("desktop.record.delete.title", "Удалить запись «Замеры кухни»?")
        try await requireDeletionLayout("desktop.record.delete")
        try await press("desktop.record.delete.cancel")
        try await wait("direct record confirmation dismissed") {
            self.controls.entries["desktop.record.delete.confirm"]?.isEnabled != true
        }
        passed.append("Native desktop confirmations name the selected event or record and restore the inline layout after Cancel")
    }

    private func verifyDesktopDeletionRevealInput(
        window: NSWindow, closedIdentity: CGRect, previousButton: CGRect,
        staleConfirm: () -> Void, staleCancel: () -> Void
    ) async throws {
        let prefix = "desktop.delete"
        let before = try Data(contentsOf: configuration.dataURL)
        let root = try value(window.contentView, "confirmation content view")
        let center = root.convert(CGPoint(x: previousButton.midX, y: previousButton.midY), to: nil)
        let point = CGPoint(x: center.x, y: window.frame.height - center.y)
        try await press("desktop.detail.delete")
        try await Task.sleep(nanoseconds: 35_000_000)
        let intermediate = try value(controls.frame("desktop.detail.identity"), "revealing event identity")
        try require(intermediate.minY >= closedIdentity.minY && intermediate.minY < previousButton.midY,
                    "early input missed the clipped region; closed=\(closedIdentity), sample=\(intermediate), button=\(previousButton)")
        try require(!controls.press(prefix + ".confirm"), "the clipped confirmation accepted an early action")
        staleConfirm()
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
        try await requireDeletionLayout(prefix)
        staleConfirm()
        staleCancel()
        try await Task.sleep(nanoseconds: 80_000_000)
        try await requireDeletionLayout(prefix)
        let after = try Data(contentsOf: configuration.dataURL)
        try require(after == before, "a stale action or a click in the clipped confirmation changed saved bytes")
        try await press(prefix + ".cancel")
        passed.append("Desktop rejects actions from a prior prompt during and after reveal and a native click below visible bounds")
    }

    private func captureDeletionReveal(in window: NSWindow) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        try require(controls.press("desktop.detail.delete"), "sampled desktop deletion action rejected")
        for milliseconds in [40, 100, 165, 260] {
            let delay = started + Double(milliseconds) / 1_000 - ProcessInfo.processInfo.systemUptime
            try await Task.sleep(nanoseconds: UInt64(max(0.001, delay) * 1_000_000_000))
            try capture("desktop-event-deletion-reveal-\(milliseconds)ms", window: window)
            let capturedAt = captures[captures.count - 1]["observationUptime"] as? Double ?? started
            captures[captures.count - 1]["requestedOffsetMilliseconds"] = milliseconds
            captures[captures.count - 1]["elapsedMilliseconds"] = (capturedAt - started) * 1_000
            captures[captures.count - 1]["eventIdentityY"] = controls.frame("desktop.detail.identity")?.minY
        }
    }

    private func verifyEditorDeletionConfirmation(event: Countdown, record: UndatedRecord, window: NSWindow) async throws {
        try await press("panel.section.events")
        try await press("event.edit.\(event.id)")
        try await press("event.delete")
        try await expect("event.delete.title", "Удалить событие «Кухня»?")
        try await expect("event.delete.explanation", "manual")
        try await press("event.delete.cancel")
        try await wait("event confirmation dismissed but editor still open") {
            self.controls.entries["event.delete.confirm"]?.isEnabled != true && self.editorSession.hasActiveEditor
        }
        try await press("editor.cancel")
        try await wait("event editor dismissed") { !self.editorSession.hasActiveEditor }
        try await press("panel.section.records")
        try await press("panel.record.edit.\(record.id)")
        try await expect("editor.title", record.title)
        try await wait("valid record form has a laid-out Save action") {
            self.controls.entries["editor.save"]?.isEnabled == true && self.controls.frame("editor.save") != nil
        }
        let save = try value(controls.frame("editor.save"), "closed record editor Save")
        try await press("record.delete")
        try await expect("record.delete.title", "Удалить запись «Замеры кухни»?")
        try await requireDeletionLayout("record.delete")
        try await wait("record confirmation sits above the retained disabled Save action") {
            guard let confirm = self.controls.frame("record.delete.confirm") else { return false }
            return self.controls.entries["editor.save"]?.isEnabled == false
                && self.controls.frame("editor.save") == save && confirm.maxY < save.minY
        }
        try await captureWindowThemes("editor-record-deletion", window: window)
        try await captureRecordsContrast("editor-record-deletion", window: window)
        let staleConfirm = try value(controls.entries["record.delete.confirm"]?.action, "prior record confirmation action")
        let staleCancel = try value(controls.entries["record.delete.cancel"]?.action, "prior record cancellation action")
        try await press("record.delete.cancel")
        try await wait("record editor restored after Cancel") { self.controls.entries["editor.save"]?.isEnabled == true }
        try await replaceFocusedText(control: "editor.title", text: "Черновик замеров", inputWindow: window)
        try await press("record.delete")
        try await expect("record.delete.title", "Удалить запись «Замеры кухни»?")
        try await requireDeletionLayout("record.delete")
        staleConfirm()
        staleCancel()
        try await Task.sleep(nanoseconds: 80_000_000)
        try await requireDeletionLayout("record.delete")
        try await expect("editor.title", "Черновик замеров")
        try await verifyHeldDeletionEscape("record.delete", draft: "Черновик замеров", window: window)
        try postDeletionEscape(.keyDown, repeating: false, to: window)
        try postDeletionEscape(.keyUp, repeating: false, to: window)
        try await wait("a distinct Escape immediately after autorepeat closes the mini editor") {
            !self.editorSession.hasActiveEditor
        }
        try await press("panel.record.edit.\(record.id)")
        try await expect("editor.title", record.title)
        try await replaceFocusedText(control: "editor.title", text: "Черновик замеров", inputWindow: window)
        try await press("record.delete")
        try await requireDeletionLayout("record.delete")
        try postDeletionEscape(.keyDown, repeating: false, to: window)
        try postDeletionEscape(.keyUp, repeating: false, to: window)
        try await waitForDeletionEscapeDismissal("record.delete")
        try await press("record.delete")
        try await wait("confirmation reopens in the same unsaved draft after Escape") {
            self.controls.entries["record.delete.confirm"]?.isEnabled == true
                && self.controls.value("editor.title") == "Черновик замеров" && self.editorSession.hasActiveEditor
        }
        passed.append("Mini editor retains its fixed footer, saved title and draft through Escape autorepeat under Reduce Motion")
    }

    private func verifyDesktopEditorDeletionEscape(event: Countdown, window: NSWindow) async throws {
        try await press("desktop.section.events")
        try await expect("desktop.inspector", event.id.uuidString)
        try await press("desktop.detail.edit")
        try await wait("desktop editor sheet is key") { window.attachedSheet?.isKeyWindow == true }
        let sheet = try value(window.attachedSheet, "deletion editor sheet")
        let draft = "Черновик события"
        try await replaceFocusedText(control: "editor.title", text: draft, inputWindow: sheet)
        try await press("event.delete")
        try await requireDeletionLayout("event.delete")
        try await verifyHeldDeletionEscape("event.delete", draft: draft, window: sheet)
        try postDeletionEscape(.keyDown, repeating: false, to: sheet)
        try postDeletionEscape(.keyUp, repeating: false, to: sheet)
        try await wait("a second distinct Escape closes the desktop editor") {
            !self.editorSession.hasActiveEditor && window.attachedSheet == nil && sheet.sheetParent == nil && !sheet.isVisible
        }
        passed.append("Desktop editor preserves the draft through Escape autorepeat and closes on a distinct press")
    }

    private func verifyHeldDeletionEscape(_ prefix: String, draft: String, window: NSWindow) async throws {
        try postDeletionEscape(.keyDown, repeating: false, to: window)
        try await waitForDeletionEscapeDismissal(prefix)
        for _ in 0..<2 {
            try postDeletionEscape(.keyDown, repeating: true, to: window)
        }
        try postDeletionEscape(.keyUp, repeating: false, to: window)
        try await Task.sleep(nanoseconds: 80_000_000)
        try require(editorSession.hasActiveEditor && controls.value("editor.title") == draft,
                    "Escape autorepeat canceled the editor or discarded the draft")
    }

    private func waitForDeletionEscapeDismissal(_ prefix: String) async throws {
        try await wait("Escape dismisses confirmation without closing the editor") {
            self.controls.entries[prefix + ".confirm"]?.isEnabled != true
                && self.controls.entries["editor.save"]?.isEnabled == true && self.editorSession.hasActiveEditor
        }
    }

    private func postDeletionEscape(_ type: NSEvent.EventType, repeating: Bool, to window: NSWindow) throws {
        let event = try value(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: repeating, keyCode: 0x35),
            "deletion Escape event")
        NSApp.postEvent(event, atStart: false)
    }

    private func requireDeletionLayout(_ prefix: String) async throws {
        try await wait("\(prefix) shows a distinct title and both actions") {
            guard let title = self.controls.frame("\(prefix).title"), let cancel = self.controls.frame("\(prefix).cancel"),
                  let confirm = self.controls.frame("\(prefix).confirm") else { return false }
            return !title.isEmpty && !cancel.isEmpty && !confirm.isEmpty && title.maxY < cancel.minY
                && title.maxY < confirm.minY && !cancel.intersects(confirm)
                && self.controls.entries["\(prefix).cancel"]?.isEnabled == true
                && self.controls.entries["\(prefix).confirm"]?.isEnabled == true
        }
    }

    private func verifyMoney() async throws {
        try await wait("isolated money journal loaded") { self.store.money.canMutate }
        try require(store.money.operations.isEmpty, "money scenario requires an empty isolated profile")
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        captureFixture = ["scenario": "money", "data": "Synthetic RUB expenses and income in isolated Application Support"]
        defer { captureFixture = nil }
        let today = store.today
        let priorMonth = try value(MoneyMonth(today).adding(-1), "prior calendar month")

        try await wait("money status item available") { self.statusButton()?.window?.screen != nil }
        showPanel()
        let panel = try value(panelWindow(), "money mini-panel")
        try await wait("money mini-panel key") { panel.isVisible && panel.isKeyWindow }
        try await expect("panel.section", "events")
        try capture("mini-money-entry-baseline", window: panel)
        try await press("panel.section.money")
        try await verifyUnsetMoneyBalance(in: panel)
        try await press("panel.money.add")
        try await wait("focused native amount field") {
            panel.firstResponder is NSTextView && self.controls.frame("money.editor.amount") != nil
        }
        let field = try value(panel.firstResponder as? NSTextView, "money field editor")
        field.insertText("рубли", replacementRange: field.selectedRange())
        try require(field.string.isEmpty, "letters entered the native money field")
        field.insertText("125,50", replacementRange: field.selectedRange())
        try require(field.string == "125,50", "decimal amount was rejected")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("12 34,56", forType: .string)
        field.selectAll(nil)
        try require(!field.readSelection(from: pasteboard, type: .string) && field.string == "125,50",
                    "invalid paste replaced the previous amount")
        try await replaceFocusedText(control: "money.editor.note", text: "Кофе", inputWindow: panel)
        try await press("money.editor.save")
        try await wait("mini money operation persisted") { self.store.money.operations.first?.amount == 12_550 }
        let first = try value(store.money.operations.first, "saved money operation")
        try require(first.note == "Кофе" && first.day == today && first.kind == .expense, "saved money fields differ")
        try await verifyMoneyEditorRecovery(in: panel, first: first)
        try capture("mini-money-expenses-only", window: panel)
        try await configureMoneyBalance(in: panel)
        passed.append("Native mini-panel focus, numeric editing and precise save")

        let income = try MoneyOperation(kind: .income, day: today, amount: 500_000, note: "Оплата за работу")
        let groceries = try MoneyOperation(kind: .expense, day: today, amount: 171_450, note: "Продукты")
        let fuel = try MoneyOperation(kind: .expense, day: priorMonth.firstDay, amount: 318_000, note: "Бензин")
        let earlierIncome = try MoneyOperation(kind: .income, day: priorMonth.firstDay, amount: 21_600, note: "Возврат оплаты")
        let survivingOperations = [income, groceries, fuel, earlierIncome]
        for operation in survivingOperations {
            let saved = await store.money.insert(operation)?.value ?? false
            try require(saved, "cannot seed isolated money operation")
        }
        try await expectMoneyBalance("panel", cents: Decimal(8_645_000 + income.amount - groceries.amount))
        try await captureMoneyAppearance("mini-money", window: panel)
        try await clickMoneyTrash(first.id, in: panel)
        try await wait("mini inline confirmation") { self.controls.frame("panel.money.deletion.cancel") != nil }
        try await captureWindowThemes("mini-money-deletion", window: panel)
        try await press("panel.money.deletion.cancel")
        try require(store.money.operations.contains(first), "cancel deleted the mini operation")
        try await clickMoneyTrash(first.id, in: panel)
        try await wait("mini confirmation is pending before handoff") {
            self.controls.entries["panel.money.deletion.confirm"]?.isEnabled == true
        }

        try await press("desktop.open")
        let desktop = try value(desktopWindow(), "money desktop")
        try await wait("Money handoff to desktop") {
            desktop.isVisible && desktop.isKeyWindow && self.controls.value("desktop.section") == "money"
        }
        try await expectMoneyBalance("desktop", cents: Decimal(8_645_000 + income.amount - groceries.amount))
        let screen = try value(desktop.screen, "money desktop display")
        try require(screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(desktop.frame),
                    "money desktop opens partially offscreen: \(desktop.frame), available \(screen.visibleFrame)")
        desktop.setContentSize(NSSize(width: 1120, height: 720))
        try await wait("desktop Money opens today's mixed operations") {
            self.controls.frame("desktop.money.edit.\(income.id.uuidString)") != nil
                && self.controls.frame("desktop.money.edit.\(groceries.id.uuidString)") != nil
        }
        try await wait("both daily Money chart lanes are visible and vertically separated") {
            guard let expenses = self.controls.frame("desktop.money.chart.lane.expenses"),
                  let income = self.controls.frame("desktop.money.chart.lane.income") else { return false }
            return !expenses.isEmpty && !income.isEmpty && expenses.maxY <= income.minY
        }
        try await expectMoneyChartAmounts(expenses: first.amount + groceries.amount, income: income.amount)
        try await captureMoneyAppearance("desktop-money-seven-days", window: desktop)
        try await verifyMoneySearch(in: desktop, today: today)
        try await verifyMoneyDateFocus(in: desktop)
        try await press("desktop.money.period.twelveMonths")
        try await expectMoneyChartAmounts(expenses: first.amount + groceries.amount, income: income.amount)
        try await captureWindowThemes("desktop-money", window: desktop)
        try await captureRecordsContrast("desktop-money", window: desktop)
        let minimum = DesktopWindowController.minimumContentSize
        try require(desktop.contentMinSize == minimum,
                    "Money changed the desktop minimum window size: \(desktop.contentMinSize)")
        desktop.setContentSize(minimum)
        try await wait("desktop reaches the accepted minimum content size") {
            desktop.contentView?.bounds.size == minimum
        }
        try await captureWindowThemes("desktop-money-minimum", window: desktop)
        desktop.setContentSize(NSSize(width: 1120, height: 720))
        let monthDay = priorMonth.firstDay
        try await press("desktop.money.chart.month.\(monthDay.year)-\(monthDay.month)")
        try await wait("month plot opens the day with both saved operation types") {
            self.controls.frame("desktop.money.edit.\(fuel.id.uuidString)") != nil
                && self.controls.frame("desktop.money.edit.\(earlierIncome.id.uuidString)") != nil
        }
        try await expectMoneyChartAmounts(expenses: fuel.amount, income: earlierIncome.amount)
        try await press("desktop.money.add")
        try await expect("money.editor.date", MoneyChartPoint.key(monthDay))
        try await press("money.editor.cancel")
        try await wait("desktop Add Cancel releases editor") {
            desktop.attachedSheet == nil && !self.editorSession.hasActiveEditor
        }
        try await press("desktop.money.chart.back")
        try await press("desktop.money.report")
        try await wait("native report sheet") { desktop.attachedSheet?.isKeyWindow == true }
        let report = try value(desktop.attachedSheet, "money report")
        try await captureWindowThemes("desktop-money-report", window: report)
        try await verifyMoneyPDFChooser(report: report, desktop: desktop, monthDay: monthDay)
        passed.append("Native handoff, annual drill-down and report sheet")

        try await press("desktop.money.delete.\(fuel.id.uuidString)")
        try await wait("desktop confirmation is pending before handoff") {
            self.controls.entries["desktop.money.deletion.confirm"]?.isEnabled == true
        }
        try await press("desktop.panel")
        try await wait("Money handoff to mini") {
            panel.isKeyWindow && self.controls.value("panel.section") == "money"
        }
        try await wait("mini confirmation was dismissed by handoff") {
            self.controls.entries["panel.money.deletion.confirm"]?.isEnabled != true
        }
        try await clickMoneyTrash(first.id, in: panel)
        try await press("panel.money.deletion.confirm")
        try await wait("confirmed mini deletion is durable") {
            self.store.money.operations.count == survivingOperations.count && !self.store.money.operations.contains(first)
        }
        try require(survivingOperations.allSatisfy { store.money.operations.contains($0) }, "unrelated operation changed")
        try await press("desktop.open")
        try await wait("desktop returns after confirmed mini deletion") {
            desktop.isKeyWindow && self.controls.value("desktop.section") == "money"
        }
        try await wait("desktop confirmation was dismissed by handoff") {
            self.controls.entries["desktop.money.deletion.confirm"]?.isEnabled != true
        }
        try await press("desktop.money.period.today")
        try require(MoneyTotals(store.money.operations.filter { $0.day == today }).expenses == 171_450,
                    "shared daily total did not update")
        try await expectMoneyBalance("desktop", cents: Decimal(8_645_000 + income.amount - groceries.amount))
        try await press("desktop.section.records")
        try await expect("desktop.section", "records")
        try await press("desktop.section.events")
        try await expect("desktop.section", "events")
        try capture("desktop-money-neighbors", window: desktop)
        try await verifyMoneyHandoffDuringSettings(desktop: desktop, panel: panel)
        try require(store.active.isEmpty && store.records.isEmpty, "money changed events or records")
        passed.append("Visible mini trash, cancel, shared delete and neighboring sections")

        try await verifyMoneyTodayChart(in: desktop, today: today)
        try await verifyDenseMoneyTodayChart(in: desktop, today: today)
        try await verifyMoneyChartIncomeOnly(in: desktop, today: today)
        try await verifyMoneySpendingTiles(in: desktop, today: today)
        try await verifyMoneyMonthlyHistory(in: desktop, today: today)
        try await verifyMoneyBalanceAdjustment(desktop: desktop, panel: panel)
    }

    private func verifyExpandedMoneyPeriods(in window: NSWindow, today: Day) async throws {
        let latest = MoneyMonth(today)
        let earliest = try value(latest.adding(-42), "first month of a multi-year Money journal")
        let oldDay = try value(MoneyLedger.adjacentDay(earliest.firstDay, by: 11), "old operation day")
        let quarter = try value(latest.adding(-2), "first month of the latest quarter")
        let beforeQuarter = try value(latest.adding(-3), "month just outside the latest quarter")
        let year = try value(latest.adding(-11), "first month of the latest year")
        let oldExpense = try MoneyOperation(kind: .expense, day: oldDay, amount: 1_973_930, note: "Мастерская")
        let oldIncome = try MoneyOperation(kind: .income, day: oldDay, amount: 3_653_070, note: "Возврат")
        try await replaceMoneyFixture(with: [
            oldExpense, oldIncome,
            try MoneyOperation(kind: .expense, day: year.firstDay, amount: 280_000),
            try MoneyOperation(kind: .expense, day: beforeQuarter.firstDay, amount: 440_000),
            try MoneyOperation(kind: .expense, day: quarter.firstDay, amount: 160_000),
            try MoneyOperation(kind: .income, day: today, amount: 520_000)
        ])
        let support = configuration.dataURL.deletingLastPathComponent()
        let journal = support.appendingPathComponent("money.json")
        let balance = support.appendingPathComponent("money-balance.json")
        let journalBytes = try Data(contentsOf: journal)
        let balanceBytes = try? Data(contentsOf: balance)
        let root = try value(window.contentView, "desktop content at the Money period controls")
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("Money period controls render at the desktop minimum") {
            root.bounds.size == minimum && self.controls.frame("desktop.money.period.all") != nil
        }
        let scroll = try await moneySpendingScroll(in: window)
        try scrollBrowser(scroll, toEnd: false)
        try await verifyCashFlowDateAxis(in: window, scroll: scroll)
        try await press("desktop.money.period.threeMonths")
        try await expect("desktop.money.period.today", MoneyPeriod.threeMonths.rawValue)
        let chartPrefix = "desktop.money.chart.month."
        let quarterIDs = try (0...2).map { offset in
            let month = try value(latest.adding(-offset), "included quarter month")
            return "\(chartPrefix)\(month.year)-\(month.month)"
        }.sorted()
        try await wait("cash flow uses exactly the three most recent civil months") {
            self.controls.ids(withPrefix: chartPrefix) == quarterIDs
        }
        try await captureMoneyAppearance("desktop-money-periods-minimum", window: window)
        try await verifyScrollableMoneyChart(in: window, overview: scroll)
        try await verifyAllMoneyDrillDown(in: window, scroll: scroll, oldest: earliest, operation: oldExpense)

        let history = "desktop.money.history"
        try await verifyMoneyChartModeScroll(in: window, cashFlow: scroll)
        try scrollBrowser(scroll, toEnd: false)
        try await press("desktop.money.chart.history")
        try await expect("\(history).chart", "all")
        try await expect("\(history).first-month", "\(earliest.year)-\(earliest.month)")
        let monthCount = latest.year * 12 + latest.month - earliest.year * 12 - earliest.month + 1
        try await verifyStableMoneyHistoryTicks(in: window, first: earliest, last: latest, monthCount: monthCount)
        try await verifyHistoryCurrencyFits(in: window, day: oldDay, expenses: oldExpense.amount, income: oldIncome.amount)
        try await press("\(history).range.twelveMonths")
        try await expect("\(history).chart", "twelveMonths")
        try await expect("\(history).first-month", "\(year.year)-\(year.month)")
        try await wait("history's four period controls render at minimum desktop width") {
            self.controls.frame("\(history).range.twelveMonths") != nil
        }
        try await captureMoneyAppearance("desktop-money-history-twelve-months-minimum", window: window)
        try await press("\(history).range.all")
        try await expect("\(history).first-month", "\(earliest.year)-\(earliest.month)")
        try await press("desktop.money.chart.expenses")
        try await expect("desktop.money.period.today", MoneyPeriod.all.rawValue)
        try await verifyHistoryKeepsEarlierRevealedMonth(in: window, earliest: earliest, monthCount: monthCount)
        let finalJournalBytes = try Data(contentsOf: journal)
        try require(finalJournalBytes == journalBytes && (try? Data(contentsOf: balance)) == balanceBytes,
                    "Changing Money ranges or opening older operations changed the journal or balance file")
        passed.append("Three calendar months include the current month; All opens the oldest month's saved day and operation")
        passed.append("History's twelve-month and All selectors fit at minimum width, retain the cash-flow range and leave journal files unchanged")
    }

    private func verifyHistoryKeepsEarlierRevealedMonth(in window: NSWindow, earliest: MoneyMonth,
                                                        monthCount: Int) async throws {
        let earlier = try value(earliest.adding(-3), "empty month preceding the journal")
        let root = try value(window.contentView, "Cash-flow window with a native day field")
        try await wait("the native cash-flow day field returns after leaving History") {
            self.copyDatePicker(in: root) != nil
        }
        let picker = try value(copyDatePicker(in: root), "Cash-flow day picker")
        picker.dateValue = earlier.firstDay.date(calendar: MoneyLedger.civilCalendar)
        try require(picker.sendAction(picker.action, to: picker.target), "could not choose an earlier cash-flow day")
        try await expectMoneyPickerDay(earlier.firstDay, in: window, after: "choosing an empty month before the journal")
        try await press("desktop.money.chart.history")
        let firstMonth = "desktop.money.history.first-month"
        let first = "\(earlier.year)-\(earlier.month)"
        try await expect(firstMonth, first)
        try await clickMoneyHistoryMonth(at: 3.5 / CGFloat(monthCount + 3), in: window)
        try await expect("desktop.money.history.selected-month", "\(earliest.year)-\(earliest.month)")
        try await expect(firstMonth, first)
        passed.append("Selecting a saved History month retains the earlier empty months revealed from cash flow")
    }

    private func verifyCashFlowDateAxis(in window: NSWindow, scroll: NSScrollView) async throws {
        let root = try value(window.contentView, "cash-flow window content")
        let grip = try value(dividerGrip(in: root, target: .money), "cash-flow divider")
        grip.refreshSplitView()
        let split = try value(grip.splitView, "cash-flow native split")
        let savedPosition = split.arrangedSubviews[0].frame.maxX
        defer { split.setPosition(savedPosition, ofDividerAt: 0) }
        split.setPosition(split.minPossiblePositionOfDivider(at: 0), ofDividerAt: 0)
        for range in ["sevenDays", "thirtyDays", "threeMonths", "sixMonths", "twelveMonths", "all"] {
            try await press("desktop.money.period.\(range)")
            try await expect("desktop.money.period.today", range)
            try await wait("cash-flow dates are wholly visible at rest for \(range)") {
                guard let axis = self.controls.inputFrame("desktop.money.chart.date-axis", in: window) else { return false }
                let viewport = self.moneyViewport(scroll.contentView, in: window)
                return axis.height > 8 && axis.minY >= viewport.minY - 1 && axis.maxY <= viewport.maxY + 1
            }
            if range == "thirtyDays" {
                try await verifyCashFlowTickClicks(in: window, root: root)
            }
        }
        passed.append("Both cash-flow rows and date labels fit the minimum window in every multi-day period")
    }

    private func verifyReadableCashFlowTicks(in window: NSWindow) async throws {
        let prefix = "desktop.money.chart.date-tick."
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        try await wait("cash-flow date ticks fit wholly in their own space") {
            let identifiers = self.controls.ids(withPrefix: prefix)
            let ticks = identifiers.compactMap { id -> CGRect? in
                guard let frame = self.controls.inputFrame(id, in: window), let label = self.controls.value(id),
                      !label.isEmpty else { return nil }
                let requiredWidth = (label as NSString).size(withAttributes: [.font: font]).width
                return frame.width + 1 >= requiredWidth ? frame : nil
            }.sorted { $0.minX < $1.minX }
            return ticks.count == identifiers.count && ticks.count >= 5
                && zip(ticks, ticks.dropFirst()).allSatisfy { $0.0.maxX <= $0.1.minX + 1 }
        }
    }

    private func verifyCashFlowTickClicks(in window: NSWindow, root: NSView) async throws {
        let latest = store.today
        let earliest = try value(MoneyLedger.adjacentDay(latest, by: -29), "first day of the 30-day period")
        let prefix = "desktop.money.chart.date-tick."
        let leadingID = prefix + MoneyChartPoint.key(earliest)
        let trailingID = prefix + MoneyChartPoint.key(latest)
        try await wait("both endpoints of the new 30-day layout are rendered") {
            self.controls.inputFrame(leadingID, in: window) != nil && self.controls.inputFrame(trailingID, in: window) != nil
        }
        try await verifyReadableCashFlowTicks(in: window)
        let leadingLabel = try value(controls.inputFrame(leadingID, in: window), "first date label")
        let trailingLabel = try value(controls.inputFrame(trailingID, in: window), "last date label")
        let first = CGPoint(x: leadingLabel.maxX - 0.75, y: leadingLabel.midY)
        try postReorderMouse(.leftMouseDown, at: first, in: window)
        try postReorderMouse(.leftMouseUp, at: first, in: window)
        try await expectMoneyPickerDay(earliest, in: window, after: "clicking the inner edge of the first date label")
        let picker = try value(copyDatePicker(in: root), "focused day picker for the axis handoff")
        try require(window.makeFirstResponder(picker) && window.firstResponder === picker, "native day field could not start editing")
        let last = CGPoint(x: trailingLabel.minX + 0.75, y: trailingLabel.midY)
        window.sendEvent(try reorderMouseEvent(.leftMouseDown, at: first, in: window))
        window.sendEvent(try reorderMouseEvent(.leftMouseDragged, at: last, in: window))
        window.sendEvent(try reorderMouseEvent(.leftMouseUp, at: last, in: window))
        try require(!moneyDateFieldHasFocus(picker, in: window), "the date editor did not hand off the drag")
        try await Task.sleep(nanoseconds: 50_000_000)
        let pickerAfterDrag = try value(copyDatePicker(in: root), "native day picker after the canceled drag")
        try require(Day(pickerAfterDrag.dateValue, calendar: MoneyLedger.civilCalendar) == earliest,
                    "releasing on an unpressed date changed the day")
        try require(window.makeFirstResponder(pickerAfterDrag) && window.firstResponder === pickerAfterDrag,
                    "cannot refocus the native date field")
        window.sendEvent(try reorderMouseEvent(.leftMouseDown, at: last, in: window))
        window.sendEvent(try reorderMouseEvent(.leftMouseUp, at: last, in: window))
        try await expectMoneyPickerDay(latest, in: window, after: "clicking the inner edge of the last date label from the date editor")
        try require(!moneyDateFieldHasFocus(pickerAfterDrag, in: window), "the axis click left the native date field focused")
        try postReorderMouse(.leftMouseDown, at: first, in: window)
        try postReorderMouse(.leftMouseUp, at: first, in: window)
        try await expectMoneyPickerDay(earliest, in: window, after: "clicking a label while a different date column is focused")
        try await wait("the clicked label focuses the native date axis") {
            (window.firstResponder as? MoneyChartPointerInput.InputView)?.isPointerFocusOnly == true
        }
        window.sendEvent(try windowKeyDown("\u{F703}", code: 124, modifiers: [.numericPad, .function], in: window))
        let next = try value(MoneyLedger.adjacentDay(earliest, by: 1), "day after the clicked date")
        try await expectMoneyPickerDay(next, in: window, after: "stepping from the clicked date with the right arrow")
        try postReorderMouse(.leftMouseDown, at: last, in: window)
        try postReorderMouse(.leftMouseUp, at: last, in: window)
        try await expectMoneyPickerDay(latest, in: window, after: "restoring today before the All viewport verification")
        passed.append("Date-label edges open the printed date both normally and from the active native date editor")
        passed.append("Date-label drags do not select another day, and arrows continue from the clicked label")
    }

    private func verifyMoneyChartModeScroll(in window: NSWindow, cashFlow: NSScrollView) async throws {
        let target = "desktop.money.chart.mode"
        let picker = try value(controls.inputFrame(target, in: window), "chart selector before scrolling")
        try await revealMoneySpendingTiles(cashFlow, in: window)
        let cashOrigin = cashFlow.contentView.bounds.origin
        try require(cashOrigin.y > 24, "cash-flow fixture must have a nontrivial vertical offset")
        try await press("desktop.money.chart.history")
        try await expect("desktop.money.chart.history", "history")
        let history = try await moneyOverviewScroll(in: window, mode: "history")
        try require(history !== cashFlow, "History reused the cash-flow document")
        let historyOrigin = history.contentView.bounds.origin
        for _ in 0..<3 {
            try await press("desktop.money.chart.expenses")
            try await expect("desktop.money.chart.expenses", "expenses")
            try await wait("cash-flow viewport returns at its prior offset") {
                let active = self.controls.entries["desktop.money.overview.scroll.expenses"]
                return active?.isEnabled == true && active?.enclosingScrollView?() === cashFlow && cashFlow.window === window
                    && abs(cashFlow.contentView.bounds.minY - cashOrigin.y) < 1
                    && self.controls.inputFrame(target, in: window) == picker
            }
            try await press("desktop.money.chart.history")
            try await expect("desktop.money.chart.history", "history")
            try await wait("History keeps its own position and a fixed chart selector") {
                let active = self.controls.entries["desktop.money.overview.scroll.history"]
                return active?.isEnabled == true && active?.enclosingScrollView?() === history && history.window === window
                    && abs(history.contentView.bounds.minY - historyOrigin.y) < 1
                    && self.controls.inputFrame(target, in: window) == picker
            }
        }
        try await press("desktop.money.chart.expenses")
        try await expect("desktop.money.chart.expenses", "expenses")
        passed.append("Rapid repeated chart switches preserve each native viewport and hold the mode control in place")
    }

    private func verifyStableMoneyHistoryTicks(in window: NSWindow, first: MoneyMonth, last: MoneyMonth,
                                               monthCount: Int) async throws {
        let prefix = "desktop.money.history.tick."
        let firstID = "\(prefix)\(first.year)-\(first.month)"
        let lastID = "\(prefix)\(last.year)-\(last.month)"
        try await wait("multi-year native History axis lays out its endpoints") {
            self.controls.frame(firstID) != nil && self.controls.frame(lastID) != nil
        }
        func tickFrames() -> [String: CGRect] {
            Dictionary(uniqueKeysWithValues: controls.ids(withPrefix: prefix).compactMap { id in
                controls.frame(id).map { (id, $0) }
            })
        }
        let baseline = tickFrames()
        let ordered = baseline.values.sorted { $0.minX < $1.minX }
        try require(ordered.count >= 3 && zip(ordered, ordered.dropFirst()).allSatisfy { $0.0.maxX + 2 <= $0.1.minX },
                    "visible History labels must have their own nonoverlapping space: \(baseline)")
        for index in [monthCount / 4, monthCount / 2, (monthCount * 3) / 4, 0] {
            let selected = try value(first.adding(index), "intermediate History month")
            try await clickMoneyHistoryMonth(at: (CGFloat(index) + 0.5) / CGFloat(monthCount), in: window)
            try await expect("desktop.money.history.selected-month", "\(selected.year)-\(selected.month)")
            try await wait("selecting an off-tick month preserves native axis labels and positions") {
                tickFrames() == baseline
            }
        }
        passed.append("Multi-year History keeps the same nonoverlapping labels when a plotted month is selected")
    }

    private func verifyHistoryCurrencyFits(in window: NSWindow, day: Day, expenses: Int64, income: Int64) async throws {
        let content = try value(window.contentView, "History native split content")
        let grip = try value(dividerGrip(in: content, target: .money), "History native divider")
        grip.refreshSplitView()
        let split = try value(grip.splitView, "History native split")
        let savedPosition = split.arrangedSubviews[0].frame.maxX
        defer { split.setPosition(savedPosition, ofDividerAt: 0) }
        split.setPosition(split.maxPossiblePositionOfDivider(at: 0), ofDividerAt: 0)
        try await expectHistoryDay(day, expenses: expenses, income: income)
        let row = historyDayControl(day)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let locale = AppText.language.locale
        let amounts = [(row + ".spent", expenses), (row + ".received", income)]
        try await wait("both complete currency labels fit on one line in the minimum History inspector") {
            amounts.allSatisfy { id, value in
                guard let amount = self.controls.frame(id) else { return false }
                let text = MoneyAmount.format(value, locale: locale) as NSString
                let minimumWidth = text.size(withAttributes: [.font: font]).width * 0.75
                return amount.height > 10 && amount.height <= 20 && amount.width + 1 >= minimumWidth
            }
        }
        try capture("desktop-money-history-narrow-currency", window: window)
        passed.append("History amounts and currency stay together in the narrow inspector")
    }

    private func verifyScrollableMoneyChart(in window: NSWindow, overview: NSScrollView) async throws {
        try await press("desktop.money.period.all")
        try await expect("desktop.money.period.today", MoneyPeriod.all.rawValue)
        func horizontalChart() -> NSScrollView? {
            nativeViews(NSScrollView.self, in: overview.contentView).first {
                ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width + 1
            }
        }
        try await wait("the long monthly chart mounts its horizontal viewport") { horizontalChart() != nil }
        let chart = try value(horizontalChart(), "horizontal All chart")
        let latest = MoneyMonth(store.today)
        let latestID = "desktop.money.chart.month.\(latest.year)-\(latest.month)"
        try await wait("the current month fits in the horizontal All chart viewport") {
            guard let frame = self.controls.inputFrame(latestID, in: window) else { return false }
            let visible = frame.intersection(self.moneyViewport(chart.contentView, in: window))
            return abs(visible.width - frame.width) < 2 && abs(visible.height - frame.height) < 2
        }
        passed.append("The All chart has a horizontal viewport with room for the current month's full column and label")
    }

    private func verifyAllMoneyDrillDown(
        in window: NSWindow, scroll: NSScrollView, oldest: MoneyMonth, operation: MoneyOperation
    ) async throws {
        try await expect("desktop.money.period.today", MoneyPeriod.all.rawValue)
        try await revealMoneySpendingTiles(scroll, in: window)
        let prefix = "desktop.money.spending"
        let monthID = "\(prefix).month." + String(format: "%04d-%02d", oldest.year, oldest.month)
        try await expectSpendingTile(monthID, expenses: operation.amount)
        try await clickMoneyControl(monthID, in: window)
        try await expectMoneyPickerDay(operation.day, in: window, after: "opening the oldest month map")
        try scrollBrowser(scroll, toEnd: false)
        try await verifyReadableCashFlowTicks(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        let dayID = "\(prefix).day.\(spendingDayKey(operation.day))"
        try await expectSpendingTile(dayID, expenses: operation.amount)
        try await clickMoneyControl(dayID, in: window)
        try await expectMoneyPickerDay(operation.day, in: window, after: "opening the oldest recorded Money day")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile("\(prefix).operation.\(operation.id.uuidString)", expenses: operation.amount)
        try await clickMoneyControl("\(prefix).back", in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl("\(prefix).back", in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(monthID, expenses: operation.amount)
        try await expect("desktop.money.period.today", MoneyPeriod.all.rawValue)
    }

    private func verifyMoneySpendingTiles(in window: NSWindow, today: Day) async throws {
        let prefix = "desktop.money.spending"
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let original = store.money.operations
        let screenSize = try value(window.contentView?.bounds.size, "desktop size before spending tiles")
        let previousCaptureFixture = captureFixture
        captureFixture = ["scenario": "money-spending-tiles", "data": "Synthetic RUB transactions across 12 months in isolated Application Support"]
        defer {
            window.setContentSize(screenSize)
            captureFixture = previousCaptureFixture
        }
        let currentMonth = MoneyMonth(today)
        let earlierMonth = try value(currentMonth.adding(-2), "spending tiles drill-down month")
        let earlierDay = earlierMonth.firstDay
        let laterDay = try value(MoneyLedger.adjacentDay(earlierDay, by: 12), "second day in drill-down month")
        let olderDay = try value(MoneyLedger.adjacentDay(today, by: -15), "day outside the weekly spending range")
        let recentDay = try value(MoneyLedger.adjacentDay(today, by: -2), "recent spending day")
        let incomeDay = try value(MoneyLedger.adjacentDay(today, by: -1), "income-only spending-map day")
        let first = try MoneyOperation(kind: .expense, day: earlierDay, amount: 85_050, note: "Билеты")
        let twin = try MoneyOperation(kind: .expense, day: earlierDay, amount: 85_050, note: "Билеты")
        let dayIncome = try MoneyOperation(kind: .income, day: earlierDay, amount: 1_000_000, note: "Перевод")
        let later = try MoneyOperation(kind: .expense, day: laterDay, amount: 420_000, note: "Мастерская")
        let older = try MoneyOperation(kind: .expense, day: olderDay, amount: 153_400, note: "Пополнение проездного")
        let recent = try MoneyOperation(kind: .expense, day: recentDay, amount: 300_000, note: "Аптека")
        let income = try MoneyOperation(kind: .income, day: incomeDay, amount: 200_000, note: "Возврат")
        let recentIncome = try MoneyOperation(kind: .income, day: recentDay, amount: 100_000, note: "Компенсация")
        let todayOperations = [
            try MoneyOperation(kind: .expense, day: today, amount: 450_000, note: "Продукты"),
            try MoneyOperation(kind: .expense, day: today, amount: 100_000, note: "Такси"),
            try MoneyOperation(kind: .expense, day: today, amount: 50_000, note: "Обед")
        ]
        let otherMonths = try (1...11).filter { $0 != 2 }.map { offset in
            let month = try value(currentMonth.adding(-offset), "spending-map fixture month")
            let amount = Int64(360_000 + (offset * 98_761) % 560_000)
            return try MoneyOperation(kind: .expense, day: month.firstDay, amount: amount, note: "Оплата услуг")
        }
        let otherReceipts = try (4...11).filter { $0.isMultiple(of: 2) }.map { offset in
            let month = try value(currentMonth.adding(-offset), "mixed mosaic fixture month")
            let amount = Int64(440_000 + (offset * 76_517) % 470_000)
            return try MoneyOperation(kind: .income, day: month.firstDay, amount: amount, note: "Поступление")
        }
        try await replaceMoneyFixture(with: todayOperations + [first, twin, dayIncome, later, older, recent, income, recentIncome]
                                      + otherMonths + otherReceipts)
        let bytes = try Data(contentsOf: journal)
        window.setContentSize(NSSize(width: 1120, height: 720))
        try await press("desktop.money.chart.expenses")
        try await press("desktop.money.period.sevenDays")
        let scroll = try await moneySpendingScroll(in: window)
        try scrollBrowser(scroll, toEnd: false)
        let todayID = "\(prefix).day.\(spendingDayKey(today))"
        let recentID = "\(prefix).day.\(spendingDayKey(recentDay))"
        let olderID = "\(prefix).day.\(spendingDayKey(olderDay))"
        let incomeDayID = "\(prefix).day.\(spendingDayKey(incomeDay))"
        let incomeID = incomeDayID + ".income"
        let recentIncomeID = recentID + ".income"
        let locale = AppText.language.locale
        try await captureMoneyAppearance("desktop-money-spending-week-initial", window: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(todayID, expenses: 600_000)
        try await expectSpendingTile(recentID, expenses: 300_000)
        try await expectSpendingTile(incomeID, income: income.amount)
        try await expectSpendingTile(recentIncomeID, income: recentIncome.amount)
        try require(controls.entries[olderID] == nil && controls.entries[incomeDayID] == nil
                    && controls.entries[todayID + ".income"] == nil && controls.ids(withPrefix: "\(prefix).kind.").isEmpty,
                    "weekly mosaic shows only populated amounts in range and has no kind switch")
        try verifyWeeklyMosaicGeometry(today: todayID, recent: recentID, income: incomeID, recentIncome: recentIncomeID, in: window)
        try await captureMoneyAppearance("desktop-money-mosaic-week", window: window)
        try await cancelSpendingTilePress(todayID, in: window, capturePress: true)
        try await expectSpendingTile(todayID, expenses: 600_000)
        try await clickMoneyControl(incomeID, in: window)
        try await expectMoneyPickerDay(incomeDay, in: window, after: "income-only tile opens day")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expect("\(prefix).operation.\(income.id.uuidString)", "+" + MoneyAmount.format(income.amount, locale: locale))
        try await clickMoneyControl("\(prefix).back", in: window)
        try scrollBrowser(scroll, toEnd: false)
        try await clickMoneyControl("desktop.money.chart.day.\(MoneyChartPoint.key(recentDay))", in: window)
        try await expectMoneyPickerDay(recentDay, in: window, after: "weekly chart selection")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expect("\(prefix).operation.\(recent.id.uuidString)", MoneyAmount.format(-recent.amount, locale: locale))
        let emptyDay = try value(MoneyLedger.adjacentDay(today, by: -3), "empty date on the weekly chart")
        try await verifySpendingDayScroll(scroll, in: window, filled: recentDay, empty: emptyDay)

        try scrollBrowser(scroll, toEnd: false)
        try await press("desktop.money.period.thirtyDays")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(olderID, expenses: older.amount)
        try await expectSpendingTile(incomeID, income: income.amount)
        try await verifySixMonthSpendingMap(in: window, scroll: scroll, today: today, expense: first, income: dayIncome)
        try scrollBrowser(scroll, toEnd: false)
        try await press("desktop.money.period.twelveMonths")
        try await revealMoneySpendingTiles(scroll, in: window)
        let monthID = "\(prefix).month.\(String(format: "%04d-%02d", earlierMonth.year, earlierMonth.month))"
        try await expectSpendingTile(monthID, expenses: 590_100)
        try await expectSpendingTile(monthID + ".income", income: dayIncome.amount)
        try await captureMoneyAppearance("desktop-money-mosaic-year", window: window)
        try await cancelSpendingTilePress(monthID, in: window)
        try await expectSpendingTile(monthID, expenses: 590_100)
        try await clickMoneyControl(monthID + ".income", in: window)
        let dayID = "\(prefix).day.\(spendingDayKey(earlierDay))"
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(dayID, expenses: 170_100)
        try await expectSpendingTile(dayID + ".income", income: dayIncome.amount)
        try await cancelSpendingTilePress(dayID, in: window)
        try await expectMoneyPickerDay(laterDay, in: window, after: "spending tile opens month")
        try require(controls.entries[prefix + ".names"] == nil, "the full-period picker displaced the month return control")
        let root = try value(window.contentView, "Money content before spending day click")
        let picker = try value(copyDatePicker(in: root), "Money date field before spending day click")
        try require(window.makeFirstResponder(picker), "the Money date field did not accept focus")
        try await wait("the native Money date field is focused before the tile click") {
            self.moneyDateFieldHasFocus(picker, in: window)
        }
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(dayID, in: window)
        try await expectMoneyPickerDay(earlierDay, in: window, after: "spending tile opens day")
        try await wait("one tile click opens the selected day and leaves native date editing") {
            guard let activePicker = self.copyDatePicker(in: root) else { return false }
            return !self.moneyDateFieldHasFocus(activePicker, in: window)
        }
        try await revealMoneySpendingTiles(scroll, in: window)
        try await verifySpendingOperationTiles(first: first, twin: twin, income: dayIncome, scroll: scroll, in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        let dayBack = try value(controls.inputFrame(prefix + ".back", in: window), "day return action")
        try await clickMoneyControl("\(prefix).back", in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(dayID, expenses: 170_100)
        let monthBack = try value(controls.inputFrame(prefix + ".back", in: window), "month return action")
        try require(abs(dayBack.midY - monthBack.midY) < 2, "return shifted vertically from \(dayBack) to \(monthBack)")
        try await clickMoneyControl("\(prefix).back", in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(monthID, expenses: 590_100)

        try scrollBrowser(scroll, toEnd: false)
        try await press("desktop.money.period.today")
        let todayOperation = try value(todayOperations.first, "the largest expense today")
        let todayOperationID = "\(prefix).operation.\(todayOperation.id.uuidString)"
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expect(todayOperationID, MoneyAmount.format(-todayOperation.amount, locale: locale))
        let afterBrowsing = try Data(contentsOf: journal)
        try require(bytes == afterBrowsing, "browsing the spending tiles rewrote the journal")

        let todayIncome = try MoneyOperation(kind: .income, day: today, amount: 96_500, note: "Возврат")
        try await replaceMoneyFixture(with: [todayIncome])
        try await revealMoneySpendingTiles(moneySpendingScroll(in: window), in: window)
        let todayIncomeID = "\(prefix).operation.\(todayIncome.id.uuidString)"
        try await expectSpendingTile(todayIncomeID, income: todayIncome.amount)
        try require(controls.frame("\(prefix).empty") == nil
                    && controls.ids(withPrefix: "\(prefix).operation.") == [todayIncomeID],
                    "the income-only day uses the map without an expense placeholder")
        try await replaceMoneyFixture(with: [])
        try await wait("empty Today leaves the section mounted without operation tiles") {
            self.controls.frame("\(prefix).tiles") != nil
                && self.controls.ids(withPrefix: "\(prefix).operation.").isEmpty
        }
        try await revealMoneySpendingTiles(moneySpendingScroll(in: window), in: window)
        try capture("desktop-money-spending-empty", window: window)
        try await verifyExpandedSpendingScroll(in: window, expense: recent, empty: emptyDay)
        try await verifyNarrowSpendingTile(in: window, today: today)
        try await verifyDenseMoneyMosaic(in: window, today: today, journal: journal)
        try await verifySmallMixedMosaicFallback(in: window, today: today, journal: journal)
        try await verifySingleKindMosaicFallback(in: window, today: today)
        try await verifyMoneyNameGroups(in: window, today: today, journal: journal)
        try await replaceMoneyFixture(with: original)
        try await press("desktop.money.period.sevenDays")
        try await scrollBrowser(moneySpendingScroll(in: window), toEnd: false)
        passed.append("Chart and tile selection show the same day, including income-only and empty dates, without changing journal bytes")
        passed.append("The map shows both directions together, preserving chronological groups and each direction's area proportions")
    }

    private func verifyMoneyNameGroups(in window: NSWindow, today: Day, journal: URL) async throws {
        let previousFixture = captureFixture
        captureFixture = ["scenario": "money-name-groups", "data": "Synthetic expenses and income in isolated Application Support"]
        defer { captureFixture = previousFixture }
        let prefix = "desktop.money.spending"
        let inspector = "desktop.money.group"
        let locale = AppText.language.locale
        let firstDay = try value(MoneyLedger.adjacentDay(today, by: -6), "first day of this seven-day range")
        let excluded = try value(MoneyLedger.adjacentDay(today, by: -7), "first excluded date")
        let meal = try MoneyOperation(kind: .expense, day: today, amount: 18_798, note: "Еда")
        let snack = try MoneyOperation(kind: .expense, day: today, amount: 13_999, note: "еда")
        let earlier = try MoneyOperation(kind: .expense, day: firstDay, amount: 17_203, note: "Еда")
        let groceries = try MoneyOperation(kind: .expense, day: today, amount: 50_000, note: "Продукты")
        let receipt = try MoneyOperation(kind: .income, day: today, amount: 77_700, note: "Еда")
        let older = try MoneyOperation(kind: .expense, day: excluded, amount: 20_000, note: "еДА")
        let history = try [2, 5, 11, 12].map { offset in
            let month = try value(MoneyMonth(today).adding(-offset), "month in name-group history")
            return try MoneyOperation(kind: .expense, day: month.firstDay, amount: 10_000, note: "Еда")
        }
        let daily = [meal, snack, groceries, receipt]
        try await replaceMoneyFixture(with: daily + [earlier, older] + history)
        let bytes = try Data(contentsOf: journal)
        let balance = journal.deletingLastPathComponent().appendingPathComponent("money-balance.json")
        let balanceBytes = try? Data(contentsOf: balance)
        let mealID = "\(prefix).operation.\(meal.id.uuidString)"
        let receiptID = "\(prefix).operation.\(receipt.id.uuidString)"
        let mealMeta = "\(prefix).meta.\(meal.id.uuidString)"
        try await press("desktop.money.period.today")
        try await expectTodayChartOperations(daily)
        try await expectSpendingTile(mealID, expenses: 32_797)
        try await expectSpendingTile(receiptID, income: 77_700)
        try await expect(mealMeta + ".title", "Еда")
        try await expect(mealMeta + ".detail", MoneyOperationPresentation.countLabel(2, locale: locale))
        try await wait("Today's name map retains separate grocery and income groups, with no period picker") {
            self.controls.ids(withPrefix: "\(prefix).operation.") ==
                [mealID, receiptID, "\(prefix).operation.\(groceries.id.uuidString)"].sorted()
                && self.controls.entries[prefix + ".names"] == nil
        }
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await captureWindowThemes("desktop-money-name-groups-today", window: window)

        try await press("desktop.money.period.sevenDays")
        try await expect(prefix + ".names", "dates")
        let todayID = "\(prefix).day.\(spendingDayKey(today))"
        try await expectSpendingTile(todayID, expenses: 82_797)
        try await press(prefix + ".names")
        try await expect(prefix + ".names", "names")
        try await expectSpendingTile(mealID, expenses: 50_000)
        try await expectSpendingTile(receiptID, income: 77_700)
        let count = MoneyOperationPresentation.countLabel(3, locale: locale)
        try await expect(mealMeta + ".detail", "\(count) · \(0.5.formatted(.percent.locale(locale)))")
        try await expect("\(prefix).meta.\(receipt.id.uuidString).detail", 1.0.formatted(.percent.locale(locale)))
        try await revealMoneySpendingTiles(scroll, in: window)
        try await cancelSpendingTilePress(mealID, in: window)
        try require(controls.entries[inspector + ".title"] == nil, "releasing outside opened the name inspector")
        try await clickMoneyControl(mealID, in: window)
        try await expectMoneyGroupRows("Еда", members: [meal, snack, earlier])
        try await expect(inspector + ".spent", MoneyAmount.format(50_000, locale: locale))
        try await captureMoneyAppearance("desktop-money-name-groups", window: window)
        try await verifyNameGroupInspectorReturns(in: window, today: today, scroll: scroll, tile: mealID, other: receiptID)
        try await press(inspector + ".back")
        try await expectMoneyPickerDay(today, in: window, after: "returning from the expense group")
        try await clickMoneyControl(receiptID, in: window)
        try await expectMoneyGroupRows("Еда", members: [receipt])
        try await expect(inspector + ".received", MoneyAmount.format(77_700, locale: locale))
        let search = "desktop.money.search"
        try await replaceFocusedText(control: search, text: "Продукты", inputWindow: window)
        try await wait("search replaces the group inspector") {
            self.controls.frame("\(search).edit.\(groceries.id.uuidString)") != nil && self.controls.entries[inspector + ".title"] == nil
        }
        try await clickGroupBesideInspector(mealID, retaining: "\(search).edit.\(groceries.id.uuidString)", in: window)
        try await press(search + ".clear")
        try await expectMoneyPickerDay(today, in: window, after: "clearing search while grouped")
        try await expect(prefix + ".names", "names")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(mealID, in: window)
        try await expectMoneyGroupRows("Еда", members: [meal, snack, earlier])
        try scrollBrowser(scroll, toEnd: false)
        try await clickMoneyControl("desktop.money.chart.day.\(MoneyChartPoint.key(firstDay))", in: window)
        try await expectMoneyPickerDay(firstDay, in: window, after: "opening a chart day from the grouped period")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile("\(prefix).operation.\(earlier.id.uuidString)", expenses: 17_203)
        try require(controls.entries[mealID] == nil, "a period group remained behind the selected day's group")
        try await press(prefix + ".back")
        try await expect(prefix + ".names", "dates")
        try await expectSpendingTile(todayID, expenses: 82_797)
        try await press(prefix + ".names")
        try await expect(prefix + ".names", "names")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(receiptID, in: window)
        try await expectMoneyGroupRows("Еда", members: [receipt])

        let ranges: [(MoneyPeriod, Int64)] = [
            (.thirtyDays, 70_000), (.threeMonths, 80_000), (.sixMonths, 90_000), (.twelveMonths, 100_000), (.all, 110_000)
        ]
        for (range, cents) in ranges {
            try await press("desktop.money.period." + range.rawValue)
            try await expect("desktop.money.period.today", range.rawValue)
            try await expectSpendingTile(mealID, expenses: cents)
            try await expectMoneyPickerDay(firstDay, in: window, after: "changing period to \(range)")
        }
        try await press(prefix + ".dates")
        try await expect(prefix + ".names", "dates")
        try await wait("return to dates restores month targets and removes the name tiles") {
            self.controls.entries[mealID] == nil && !self.controls.ids(withPrefix: "\(prefix).month.").isEmpty
        }
        let after = try Data(contentsOf: journal)
        try require(after == bytes && balanceBytes == (try? Data(contentsOf: balance)), "name grouping changed saved Money data")
        passed.append("Today keeps each chart segment while the name map combines repeated expenses to the cent")
        passed.append("Name maps use every period boundary and separate shares per type; clicks reveal only matching dated rows")
        try await verifyLongNameHover(in: window, today: today)
        try await verifySmallNameGroup(in: window, today: today)
    }

    private func verifyLongNameHover(in window: NSWindow, today: Day) async throws {
        let title = String(repeating: "Широкая ", count: 9) + "подпись"
        let wide = try MoneyOperation(kind: .expense, day: today, amount: 10_000, note: title)
        let other = try MoneyOperation(kind: .expense, day: today, amount: 10_000, note: "Такси")
        try await replaceMoneyFixture(with: [wide, other])
        let prefix = "desktop.money.spending"
        let tile = "\(prefix).operation.\(wide.id.uuidString)"
        try await press("desktop.money.period.sevenDays")
        try await press(prefix + ".names")
        try await expectSpendingTile(tile, expenses: wide.amount)
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try clickSpendingDisclosure(.title, row: collapsedSpendingDisclosureRow(in: window), scroll: scroll, in: window)
        try await expectSpendingTile(tile + ".amounts", expenses: wide.amount)
        try scrollBrowser(scroll, toEnd: true)
        try await verifyMosaicPointerLink(parts: [tile], row: tile + ".amounts", linked: [tile], scroll: scroll, in: window)
        try await press(prefix + ".dates")
        try await expect(prefix + ".names", "dates")
        passed.append("A long name alone exposes its full row and keeps bidirectional hover without changing the day")
    }

    private func clickGroupBesideInspector(_ id: String, retaining inspector: String, in window: NSWindow) async throws {
        let frame = try value(controls.inputFrame(id, in: window), "group beside Search or Help")
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let scroll = try await moneySpendingScroll(in: window)
        try require(moneyViewport(scroll.contentView, in: window).contains(point), "expected a visible group")
        var delivered = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if event.windowNumber == window.windowNumber { delivered = true }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
        try await wait("AppKit delivers the group click while the inspector is occupied") { delivered }
        try require(controls.frame(inspector) != nil, "a group replaced the active Search or Help inspector")
    }

    private func verifyNameGroupInspectorReturns(
        in window: NSWindow, today: Day, scroll: NSScrollView, tile: String, other: String
    ) async throws {
        let group = "desktop.money.group.title"
        try await press("desktop.onboarding.help")
        try await wait("Help takes over the selected name inspector") {
            self.controls.frame("desktop.onboarding.help.search") != nil
        }
        try await clickGroupBesideInspector(other, retaining: "desktop.onboarding.help.search", in: window)
        try await press("desktop.onboarding.help.dismiss")
        try await expectMoneyPickerDay(today, in: window, after: "dismissing Help over a name group")
        try require(controls.entries[group] == nil, "Help left a stale group selection")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(tile, in: window)
        try await expect(group, "Еда")
        try await press("desktop.money.chart.history")
        try await expectHistoryInspector(MoneyMonth(today))
        try await press("desktop.money.chart.expenses")
        try await expectMoneyPickerDay(today, in: window, after: "returning from History to a name map")
        try require(controls.entries[group] == nil, "History left a stale group selection")
        try await expect("desktop.money.spending.names", "names")
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(tile, in: window)
        try await expect(group, "Еда")
        passed.append("Help and History clear a selected name and restore day actions beside the period name map")
    }

    private func expectMoneyGroupRows(_ title: String, members: [MoneyOperation]) async throws {
        let prefix = "desktop.money.group"
        try await expect(prefix + ".title", title)
        try await expect(prefix + ".count", String(members.count))
        let editIDs = members.map { "\(prefix).edit.\($0.id.uuidString)" }.sorted()
        try await wait("the group inspector shows only the expected editable members") {
            self.controls.ids(withPrefix: prefix + ".edit.") == editIDs
        }
        for operation in members {
            let date = MoneyOperationPresentation.date(operation.day, locale: AppText.language.locale)
            try await expect("\(prefix).date.\(operation.id.uuidString)", date)
        }
    }

    private func verifySmallNameGroup(in window: NSWindow, today: Day) async throws {
        let large = try MoneyOperation(kind: .expense, day: today, amount: 900_000, note: "Мастерская")
        let first = try MoneyOperation(kind: .expense, day: today, amount: 100)
        let second = try MoneyOperation(kind: .expense, day: today, amount: 200)
        try await replaceMoneyFixture(with: [large, first, second])
        let prefix = "desktop.money.spending"
        let row = "\(prefix).operation.\(first.id.uuidString)"
        try await press("desktop.money.period.sevenDays")
        try await press(prefix + ".names")
        try await expect(prefix + ".names", "names")
        try await expect(prefix + ".small", "collapsed")
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try clickSpendingDisclosure(.title, row: collapsedSpendingDisclosureRow(in: window), scroll: scroll, in: window)
        try await expect(prefix + ".small", "expanded")
        try await expectSpendingTile(row, expenses: 300)
        try scrollBrowser(scroll, toEnd: true)
        try await clickMoneyControl(row, in: window)
        let unnamed = AppText.string("money.spending.unnamed")
        try await expectMoneyGroupRows(unnamed, members: [first, second])
        let renamed = try MoneyOperation(id: second.id, kind: .expense, day: today, amount: 800, note: large.note)
        let updated = await store.money.update(renamed, replacing: second)?.value
        try require(updated == true, "cannot rename one group member")
        try await expectSpendingTile(row, expenses: 100)
        try await expectSpendingTile("\(prefix).operation.\(large.id.uuidString)", expenses: 900_800)
        try await expectMoneyGroupRows(unnamed, members: [first])
        let delete = "desktop.money.group.delete.\(first.id.uuidString)"
        try await press(delete)
        try await press("desktop.money.group.deletion.cancel")
        try await wait("cancel retains the last unnamed operation") {
            self.controls.entries["desktop.money.group.deletion.cancel"] == nil && self.store.money.operations.contains(first)
        }
        try await expectMoneyGroupRows(unnamed, members: [first])
        try await press(delete)
        try await press("desktop.money.group.deletion.confirm")
        try await wait("removing the last member drops the disclosure and closes the group inspector") {
            self.controls.entries[row] == nil && self.controls.entries["desktop.money.group.title"] == nil
                && self.controls.entries["desktop.money.day.date"] != nil
                && self.store.money.operations == [large, renamed]
        }
        try await press(prefix + ".dates")
        try await expect(prefix + ".names", "dates")
        passed.append("A narrow unnamed group opens from Smaller amounts and reflects a rename and deletion without stale rows")
    }

    private func verifyWeeklyMosaicGeometry(today: String, recent: String, income: String, recentIncome: String, in window: NSWindow) throws {
        let todayFrame = try value(controls.inputFrame(today, in: window), "today spending tile")
        let recentFrame = try value(controls.inputFrame(recent, in: window), "recent spending tile")
        let incomeFrame = try value(controls.inputFrame(income, in: window), "income-only date tile")
        let recentIncomeFrame = try value(controls.inputFrame(recentIncome, in: window), "mixed date income tile")
        let recentGroup = recentFrame.union(recentIncomeFrame)
        try require(mosaicFrame(recentGroup, precedes: incomeFrame) && mosaicFrame(incomeFrame, precedes: todayFrame),
                    "weekly mosaic does not put the mixed, income-only and expense-only dates in chronological order")
        func area(_ frame: CGRect) -> CGFloat { frame.width * frame.height }
        let expenseArea = area(todayFrame) + area(recentFrame)
        let incomeArea = area(incomeFrame) + area(recentIncomeFrame)
        try require(abs(area(todayFrame) / area(recentFrame) - 2) < 0.12
                    && abs(area(incomeFrame) / area(recentIncomeFrame) - 2) < 0.12,
                    "weekly mosaic tiles do not show the independent 2:1 expense and income ratios")
        let envelope = area(recentGroup.union(incomeFrame).union(todayFrame))
        try require(abs(expenseArea / incomeArea - 1) < 0.04 && abs((expenseArea + incomeArea) / envelope - 1) < 0.04,
                    "expenses and income must share one filled rectangle despite different period totals")
    }

    private func mosaicFrame(_ first: CGRect, precedes second: CGRect) -> Bool {
        if abs(first.minX - second.minX) <= 1 {
            return abs(first.width - second.width) <= 1 && first.maxY <= second.minY + 1
        }
        return first.maxX <= second.minX + 1
    }

    private func verifyDenseMoneyMosaic(in window: NSWindow, today: Day, journal: URL) async throws {
        let previousCaptureFixture = captureFixture
        captureFixture = ["scenario": "money-mosaic-thirty-days", "data": "Synthetic daily income and expenses in isolated Application Support"]
        defer { captureFixture = previousCaptureFixture }
        let amounts: [(expense: Int64, income: Int64)] = [
            (14_200, 0), (4_800, 6_800), (9_800, 0), (4_200, 1_800), (55_000, 192_000), (10_500, 0),
            (18_200, 4_000), (14_200, 7_500), (22_500, 0), (12_400, 14_200), (3_100, 0), (6_400, 8_100),
            (4_200, 286_000), (16_800, 0), (21_600, 6_800), (5_800, 8_700), (41_800, 0), (14_700, 0),
            (178_000, 12_600), (84_200, 151_000), (17_900, 0), (4_000, 9_200), (9_800, 6_500), (16_800, 0),
            (69_000, 26_500), (14_000, 48_000), (20_700, 0), (166_000, 132_000), (6_000, 0), (2_100, 6_500)
        ]
        let days = try amounts.indices.map {
            try value(MoneyLedger.adjacentDay(today, by: $0 - 29), "date in the dense 30-day mosaic")
        }
        let operations = try zip(days, amounts).flatMap { day, amounts -> [MoneyOperation] in
            let expense = try MoneyOperation(kind: .expense, day: day, amount: amounts.expense * 100, note: "Расход")
            guard amounts.income > 0 else { return [expense] }
            let income = try MoneyOperation(kind: .income, day: day, amount: amounts.income * 100, note: "Поступление")
            return [expense, income]
        }
        try await replaceMoneyFixture(with: operations)
        let bytes = try Data(contentsOf: journal)
        try await press("desktop.money.period.thirtyDays")
        try await expect("desktop.money.period.today", MoneyPeriod.thirtyDays.rawValue)
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await verifyDenseMoneyMosaicGeometry(days, in: window)
        try await captureMoneyAppearance("desktop-money-mosaic-thirty-days", window: window)

        let mixed = days[18]
        let mixedID = "desktop.money.spending.day.\(spendingDayKey(mixed))"
        let groupID = mixedID + ".group"
        let back = "desktop.money.spending.back"
        let groupFrame = try value(controls.inputFrame(groupID, in: window), "mixed date's shared target")
        let minorPiece = try value(controls.inputFrame(mixedID + ".income", in: window), "small income part of the mixed date")
        try require(groupFrame.contains(minorPiece) && (minorPiece.width < 32 || minorPiece.height < 28),
                    "fixture must include a color too small for a separate target inside a clickable date")
        for id in [mixedID, mixedID + ".income"] {
            try await wait("the current color center for \(id) is visible in the overview") {
                guard let frame = self.controls.inputFrame(id, in: window) else { return false }
                return self.moneyViewport(scroll.contentView, in: window).contains(CGPoint(x: frame.midX, y: frame.midY))
            }
            try await clickMoneyControl(id, in: window)
            try await expectMoneyPickerDay(mixed, in: window, after: "clicking a color inside the shared date target")
            try await wait("the date map switches to the selected day's operation tiles") {
                self.controls.inputFrame(groupID, in: window) == nil && self.controls.frame(back) != nil
            }
            try await revealMoneySpendingTiles(scroll, in: window)
            for operation in operations where operation.day == mixed {
                let amount = MoneyOperationPresentation.signedAmount(operation, locale: AppText.language.locale)
                try await expect("desktop.money.spending.operation.\(operation.id.uuidString)", amount)
            }
            // Both color clicks are native events. Other scenarios exercise the Back pointer hit target.
            try await press(back)
            try await wait("Back restores the dense date map after clicking \(id)") {
                self.controls.frame(back) == nil && self.controls.inputFrame(groupID, in: window) != nil
                    && self.controls.ids(withPrefix: "desktop.money.spending.operation.").isEmpty
            }
            try await revealMoneySpendingTiles(scroll, in: window)
        }
        try await verifyDenseMoneyMosaicGeometry(days, in: window)
        let afterBrowsing = try Data(contentsOf: journal)
        try require(bytes == afterBrowsing, "browsing a dense mosaic rewrote the journal")
        passed.append("Thirty native date groups fill chronological columns; both colors, including a tiny piece, open the same date")
    }

    private func verifyDenseMoneyMosaicGeometry(_ days: [Day], in window: NSWindow) async throws {
        let prefix = "desktop.money.spending.day."
        let ids = days.map { prefix + spendingDayKey($0) + ".group" }
        try await wait("the dense mosaic exposes exactly one frame for each of thirty dates") {
            self.controls.ids(withPrefix: prefix).filter { $0.hasSuffix(".group") } == ids
                && ids.allSatisfy { self.controls.inputFrame($0, in: window) != nil }
        }
        let frames = try ids.map { try value(controls.inputFrame($0, in: window), $0) }
        let canvas = try value(controls.inputFrame("desktop.money.spending.tiles.canvas", in: window), "dense mosaic canvas")
        let neighbors = zip(frames, frames.dropFirst())
        try require(neighbors.allSatisfy { mosaicFrame($0.0, precedes: $0.1) },
                    "dense mosaic dates must progress down each neighboring stack before moving right")
        try require(neighbors.filter { abs($0.0.minX - $0.1.minX) <= 1 }.count >= 3,
                    "the dense mosaic needs several vertically stacked dates")
        let usedArea = frames.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
        let canvasArea = canvas.width * canvas.height
        try require(canvasArea > 0 && abs(usedArea / canvasArea - 1) < 0.02
                    && frames.allSatisfy { canvas.insetBy(dx: -1, dy: -1).contains($0) },
                    "thirty date groups must fill the entire shared rectangular canvas")
    }

    private func verifySmallMixedMosaicFallback(in window: NSWindow, today: Day, journal: URL) async throws {
        let smallDay = try value(MoneyLedger.adjacentDay(today, by: -2), "small mixed date")
        let visibleDay = try value(MoneyLedger.adjacentDay(today, by: -1), "visible date with a small income part")
        let spent = try MoneyOperation(kind: .expense, day: smallDay, amount: 10_000, note: "Мелкий расход")
        let received = try MoneyOperation(kind: .income, day: smallDay, amount: 20_000, note: "Мелкое поступление")
        let visibleExpense = try MoneyOperation(kind: .expense, day: visibleDay, amount: 900_000)
        let hiddenIncome = try MoneyOperation(kind: .income, day: visibleDay, amount: 40_000)
        let largeExpense = try MoneyOperation(kind: .expense, day: today, amount: 1_000_000)
        let largeIncome = try MoneyOperation(kind: .income, day: today, amount: 2_000_000)
        try await replaceMoneyFixture(with: [spent, received, visibleExpense, hiddenIncome, largeExpense, largeIncome])
        let bytes = try Data(contentsOf: journal)
        let balance = journal.deletingLastPathComponent().appendingPathComponent("money-balance.json")
        let balanceBytes = try? Data(contentsOf: balance)
        try await press("desktop.money.period.sevenDays")
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        let base = "desktop.money.spending.day.\(spendingDayKey(smallDay))"
        let group = base + ".group"
        let row = group + ".amounts"
        let groupFrame = try value(controls.inputFrame(group, in: window), "passive mixed group frame")
        try require(groupFrame.width < 32 || groupFrame.height < 28, "fixture must exercise the passive period fallback")
        try await expect("desktop.money.spending.small", "collapsed")
        try clickSpendingDisclosure(.title, row: collapsedSpendingDisclosureRow(in: window), scroll: scroll, in: window)
        try await expect("desktop.money.spending.small", "expanded")

        let locale = AppText.language.locale
        let signedExpense = MoneyOperationPresentation.signedAmount(spent, locale: locale)
        let signedIncome = MoneyOperationPresentation.signedAmount(received, locale: locale)
        try scrollBrowser(scroll, toEnd: true)
        try await wait("one visible fallback row for the mixed date exposes both signed amounts") {
            guard let amounts = self.controls.value(row), let frame = self.controls.inputFrame(row, in: window) else { return false }
            return amounts.contains(signedExpense) && amounts.contains(signedIncome)
                && self.moneyViewport(scroll.contentView, in: window).contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        try require(controls.ids(withPrefix: group + ".amounts") == [row] && controls.entries[base + ".amounts"] == nil
                    && controls.entries[base + ".income.amounts"] == nil,
                    "the passive date must have a single disclosure row for both directions")

        let visibleBase = "desktop.money.spending.day.\(spendingDayKey(visibleDay))"
        let hiddenIncomeID = visibleBase + ".income"
        try await expectSpendingTile(hiddenIncomeID + ".amounts", income: hiddenIncome.amount)
        try require(controls.entries[visibleBase + ".amounts"] == nil && controls.entries[visibleBase + ".group.amounts"] == nil,
                    "the visible mixed date must disclose only its small income part")
        try await verifyMosaicPointerLink(parts: [visibleBase, hiddenIncomeID], row: hiddenIncomeID + ".amounts",
                                          linked: [hiddenIncomeID], scroll: scroll, in: window)
        try await verifyMosaicPointerLink(parts: [base + ".visual", base + ".income.visual"], row: row,
                                          linked: [base, base + ".income"], scroll: scroll, in: window)
        let afterHover = try Data(contentsOf: journal)
        try require(bytes == afterHover && balanceBytes == (try? Data(contentsOf: balance)),
                    "hovering over the mosaic or disclosure rewrote Money files")
        passed.append("Native mouse movement links both colors to their disclosed amounts and clears on exit without moving the map")

        try await clickMoneyControl(row, in: window)
        try await expectMoneyPickerDay(smallDay, in: window, after: "clicking the shared fallback row")
        for item in [spent, received] {
            try await expect("desktop.money.spending.operation.\(item.id.uuidString)",
                             MoneyOperationPresentation.signedAmount(item, locale: locale))
        }
        passed.append("One native smaller-amounts row opens a passive mixed date and exposes both signed values")
    }

    private func verifySingleKindMosaicFallback(in window: NSWindow, today: Day) async throws {
        let day = try value(MoneyLedger.adjacentDay(today, by: -1), "passive expense-only date")
        let expense = try MoneyOperation(kind: .expense, day: day, amount: 10_000)
        let largeExpense = try MoneyOperation(kind: .expense, day: today, amount: 1_000_000)
        try await replaceMoneyFixture(with: [expense, largeExpense])
        try await press("desktop.money.period.sevenDays")
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        let base = "desktop.money.spending.day.\(spendingDayKey(day))"
        let groupID = base + ".group"
        try await wait("the passive expense-only date is laid out in the period map") {
            self.controls.inputFrame(groupID, in: window) != nil
        }
        let frame = try value(controls.inputFrame(groupID, in: window), "passive expense-only date frame")
        try require(frame.width < 32 || frame.height < 28, "fixture must exercise the passive singleton fallback")
        try await expect("desktop.money.spending.small", "collapsed")
        try clickSpendingDisclosure(.title, row: collapsedSpendingDisclosureRow(in: window), scroll: scroll, in: window)
        let locale = AppText.language.locale
        let spent = MoneyOperationPresentation.signedAmount(expense, locale: locale)
        let zero = MoneyAmount.format(0, locale: locale)
        let row = base + ".group.amounts"
        try await expect(row, "\(AppText.string("money.expense")) \(spent), \(AppText.string("money.income")) \(zero)")
        try require(controls.ids(withPrefix: base).filter { $0.hasSuffix(".amounts") } == [row],
                    "the passive date must have just one grouped disclosure action")
        try scrollBrowser(scroll, toEnd: true)
        try await wait("the expense-only disclosure row is visible in the overview") {
            guard let frame = self.controls.inputFrame(row, in: window) else { return false }
            return self.moneyViewport(scroll.contentView, in: window).contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        try await clickMoneyControl(row, in: window)
        try await expectMoneyPickerDay(day, in: window, after: "one click on the expense-only fallback row")
        try await expect("desktop.money.spending.operation.\(expense.id.uuidString)", spent)
        passed.append("A passive expense-only date has one fallback action with the signed expense and exact zero income")
    }

    private func verifyMosaicPointerLink(
        parts: [String], row: String, linked: [String], scroll: NSScrollView, in window: NSWindow
    ) async throws {
        let ids = parts + [row]
        try await wait("the date's two colors and disclosure row have native pointer frames") {
            ids.allSatisfy { self.controls.inputFrame($0, in: window) != nil }
        }
        let frames = try ids.map { try value(controls.inputFrame($0, in: window), "pointer geometry for \($0)") }
        let rowFrame = try value(frames.last, "mosaic disclosure row")
        let canvas = try value(controls.inputFrame("desktop.money.spending.tiles.canvas", in: window), "mosaic canvas")
        let viewport = moneyViewport(scroll.contentView, in: window)
        let neutral = CGPoint(x: canvas.minX - 4, y: canvas.midY)
        let tilePoints = frames.dropLast().map { CGPoint(x: $0.midX, y: $0.midY) }
        let rowPoints = [CGPoint(x: rowFrame.midX, y: rowFrame.midY), CGPoint(x: rowFrame.maxX - 4, y: rowFrame.midY)]
        let sweep = tilePoints + rowPoints + Array(tilePoints.reversed())
        try require(([neutral] + sweep).allSatisfy { viewport.contains($0) },
                    "mosaic hover fixture places both color parts, its row and the exit point in the current viewport")
        let origin = scroll.contentView.bounds.origin
        let date = controls.value("desktop.money.day.date")
        let highlight = "desktop.money.spending.tiles.highlight"
        let expected = linked.sorted().joined(separator: "|")
        let originalPointer = CGEvent(source: nil)?.location
        defer { if let originalPointer { CGWarpMouseCursorPosition(originalPointer) } }
        for (index, point) in sweep.enumerated() {
            try await moveMosaicPointer(to: neutral, in: window)
            try await wait("mosaic highlight clears before hover point \(index + 1)") {
                self.controls.value(highlight)?.isEmpty == true
            }
            try await moveMosaicPointer(to: point, in: window)
            try await wait("mosaic hover point \(index + 1) at \(point) links \(expected)") {
                self.controls.value(highlight) == expected
            }
            try require(scroll.contentView.bounds.origin == origin && controls.value("desktop.money.day.date") == date,
                        "hovering over the mosaic changed the scroll position or selected date")
        }
        try await moveMosaicPointer(to: neutral, in: window)
        try await expect(highlight, "")
        let after = ids.map { controls.inputFrame($0, in: window) }
        try require(frames.map(Optional.some) == after && scroll.contentView.bounds.origin == origin
                    && controls.value("desktop.money.day.date") == date,
                    "leaving the mosaic highlight changed geometry, scroll position or selected date")
    }

    private func moveMosaicPointer(to point: CGPoint, in window: NSWindow) async throws {
        let location = CGPoint(x: point.x, y: window.frame.height - point.y)
        let screen = try value(NSScreen.screens.first, "main screen for mosaic pointer")
        let screenPoint = window.convertPoint(toScreen: location)
        let cursor = CGPoint(x: screenPoint.x, y: screen.frame.maxY - screenPoint.y)
        // SwiftUI tracking also consults the live cursor location when it updates a hover area.
        // Align it with the local event and let AppKit deliver that event before testing the next point.
        try require(CGWarpMouseCursorPosition(cursor) == .success, "mosaic cursor did not move to \(point)")
        var delivered = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            if event.windowNumber == window.windowNumber && event.locationInWindow == location { delivered = true }
            return event
        }
        if let monitor {
            defer { NSEvent.removeMonitor(monitor) }
            try postReorderMouse(.mouseMoved, at: point, in: window)
            try await wait("AppKit delivers the mosaic mouse movement at \(point)") { delivered }
        } else {
            throw Failure("Cannot observe mosaic mouse movement")
        }
    }

    private func verifySixMonthSpendingMap(
        in window: NSWindow, scroll: NSScrollView, today: Day, expense: MoneyOperation, income: MoneyOperation
    ) async throws {
        let month = MoneyMonth(expense.day)
        let monthPrefix = "desktop.money.spending.month."
        let monthID = monthPrefix + String(format: "%04d-%02d", month.year, month.month)
        let includedMonths = try (0...5).map { offset in
            try value(MoneyMonth(today).adding(-offset), "month in the six-month range")
        }
        let expectedChartIDs = includedMonths.map { "desktop.money.chart.month.\($0.year)-\($0.month)" }.sorted()
        let expectedMapIDs = includedMonths.map {
            monthPrefix + String(format: "%04d-%02d", $0.year, $0.month) + ".group"
        }.sorted()
        try scrollBrowser(scroll, toEnd: false)
        try await press("desktop.money.period.sixMonths")
        try await expect("desktop.money.period.today", MoneyPeriod.sixMonths.rawValue)
        try await wait("six-month cash flow contains exactly the six most recent calendar months") {
            self.controls.ids(withPrefix: "desktop.money.chart.month.") == expectedChartIDs
                && self.controls.ids(withPrefix: monthPrefix).filter { $0.hasSuffix(".group") } == expectedMapIDs
        }
        let root = try value(window.contentView, "six-month desktop window")
        let previous = root.bounds.size
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("six-month period is visible at minimum desktop width") {
            root.bounds.size == minimum && self.controls.frame("desktop.money.period.sixMonths") != nil
        }
        try await captureMoneyAppearance("desktop-money-six-months-minimum", window: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await captureMoneyAppearance("desktop-money-mosaic-six-months-minimum", window: window)
        window.setContentSize(previous)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await expectSpendingTile(monthID, expenses: 590_100)
        try await expectSpendingTile(monthID + ".income", income: income.amount)
        try await clickMoneyControl(monthID, in: window)
        let dayID = "desktop.money.spending.day.\(spendingDayKey(expense.day))"
        try await expectSpendingTile(dayID, expenses: 170_100)
        try await expectSpendingTile(dayID + ".income", income: income.amount)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(dayID, in: window)
        try await expectMoneyPickerDay(expense.day, in: window, after: "six-month day tile opens operations")
        try await expectMoneyChartAmounts(expenses: 170_100, income: income.amount)
        let operationID = "desktop.money.spending.operation.\(expense.id.uuidString)"
        try await expectSpendingTile(operationID, expenses: 170_100)
        try await expectSpendingTile("desktop.money.spending.operation.\(income.id.uuidString)", income: income.amount)
        try await clickMoneyControl("desktop.money.spending.back", in: window)
        try await expectSpendingTile(dayID, expenses: 170_100)
        try await expectSpendingTile(dayID + ".income", income: income.amount)
        try await clickMoneyControl("desktop.money.spending.back", in: window)
        try await expectSpendingTile(monthID, expenses: 590_100)
        try await expectSpendingTile(monthID + ".income", income: income.amount)
        try await expect("desktop.money.period.today", MoneyPeriod.sixMonths.rawValue)
        passed.append("Six calendar months include the current month and return to the same range after drill-down")
    }

    private func verifySpendingDayScroll(_ scroll: NSScrollView, in window: NSWindow, filled: Day, empty: Day) async throws {
        let clip = scroll.contentView
        let document = try value(scroll.documentView, "scrollable Money document")
        let origin = clip.bounds.minY
        let top = document.isFlipped ? 0 : max(0, document.bounds.height - clip.bounds.height)
        try require(abs(origin - top) > 40, "fixture must start scrolled down before choosing another date")

        for day in [empty, filled, empty, filled] {
            let id = "desktop.money.chart.day.\(MoneyChartPoint.key(day))"
            let column = try value(controls.inputFrame(id, in: window), "weekly chart column")
            let clipFrame = clip.convert(clip.bounds, to: nil)
            let viewport = CGRect(x: clipFrame.minX, y: window.frame.height - clipFrame.maxY,
                                  width: clipFrame.width, height: clipFrame.height)
            let visible = column.intersection(viewport)
            try require(visible.width > 10 && visible.height > 10, "chart column must be clickable without scrolling up")
            let click = CGPoint(x: visible.midX, y: visible.midY)
            try postReorderMouse(.leftMouseDown, at: click, in: window)
            try postReorderMouse(.leftMouseUp, at: click, in: window)
            let expected = MoneyOperationPresentation.date(day, locale: AppText.language.locale)
            try await waitForStableSpendingScroll(clip, from: origin) {
                let isEmpty = self.controls.frame("desktop.money.spending.empty") != nil
                return self.controls.value("desktop.money.spending.date") == expected && isEmpty == (day == empty)
            }
            try await expectMoneyPickerDay(day, in: window, after: "clicking a date on the already-scrolled chart")
        }
        passed.append("Alternating populated and empty dates from the visible scrolled chart preserves its viewport")
    }

    private func verifyExpandedSpendingScroll(in window: NSWindow, expense: MoneyOperation, empty: Day) async throws {
        let pennies = try (1...80).map {
            try MoneyOperation(kind: .expense, day: expense.day, amount: Int64($0), note: "Мелкий расход \($0)")
        }
        let scroll = try await openSpendingDisclosureFixture(in: window, expense: expense, pennies: pennies)
        let row = try collapsedSpendingDisclosureRow(in: window)
        try await verifySpendingDisclosureHitArea(row, scroll: scroll, in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        try await captureWindowThemes("desktop-money-spending-smaller-amounts-row", window: window)
        let clip = scroll.contentView
        let document = try value(scroll.documentView, "day map document")
        let collapsedHeight = document.bounds.height
        let collapsedOrigin = clip.bounds.minY
        try clickSpendingDisclosure(.title, row: row, scroll: scroll, in: window)
        try await expect("desktop.money.spending.small", "expanded")
        try await wait("expanding the disclosure adds scrollable height") {
            document.bounds.height > collapsedHeight + 32
        }
        let beyondCollapsedEnd = collapsedOrigin + (document.isFlipped ? 24 : -24)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: beyondCollapsedEnd))
        scroll.reflectScrolledClipView(clip)
        try require(abs(clip.bounds.minY - collapsedOrigin) > 20,
                    "expanded case must be scrolled beyond the collapsed content")
        try await verifySpendingDayScroll(scroll, in: window, filled: expense.day, empty: empty)
        passed.append("Date selection preserves scroll position with the smaller amounts disclosure open")

        let lastRow = try value(pennies.first, "smallest transaction at the end of the disclosure")
        let lastRowID = "desktop.money.spending.operation.\(lastRow.id.uuidString)"
        try await wait("the end of the long list is visible below the collapsed range") {
            try? self.scrollBrowser(scroll, toEnd: true)
            guard let row = self.controls.inputFrame(lastRowID, in: window) else { return false }
            return document.bounds.height > collapsedHeight + clip.bounds.height
                && self.moneyViewport(clip, in: window).contains(row)
        }
        let bottom = clip.bounds.minY
        let collapseID = "desktop.money.spending.small.collapse"
        try await press("desktop.money.day.previous")
        try await waitForStableSpendingScroll(clip, from: bottom) {
            guard let button = self.controls.inputFrame(collapseID, in: window) else { return false }
            return self.moneyViewport(clip, in: window).contains(button)
        }
        try await expectMoneyPickerDay(empty, in: window, after: "leaving a long open smaller amounts list")
        try capture("desktop-money-spending-empty-from-end", window: window)
        try await press("desktop.money.day.next")
        try await waitForStableSpendingScroll(clip, from: bottom) {
            self.controls.frame(collapseID) == nil && self.controls.value("desktop.money.spending.small") == "expanded"
                && self.controls.frame("desktop.money.spending.empty") == nil
        }
        try await expectMoneyPickerDay(expense.day, in: window, after: "returning to the long open smaller amounts list")
        try await press("desktop.money.day.previous")
        try await wait("the recovery row is visible after selecting the empty day") {
            guard let row = self.controls.inputFrame(collapseID, in: window) else { return false }
            return self.moneyViewport(clip, in: window).contains(SpendingDisclosureClick.title.point(in: row))
        }
        let recovery = try value(controls.inputFrame(collapseID, in: window), "smaller amounts recovery row")
        try clickSpendingDisclosure(.title, row: recovery, scroll: scroll, in: window)
        try await wait("explicitly collapsing restores the normal empty map") {
            guard let empty = self.controls.inputFrame("desktop.money.spending.empty", in: window) else { return false }
            return self.moneyViewport(clip, in: window).contains(empty) && abs(document.bounds.height - collapsedHeight) < 2
        }
        passed.append("At the end of a long disclosure, an empty day stays readable and offers an explicit collapse")
    }

    private func openSpendingDisclosureFixture(
        in window: NSWindow, expense: MoneyOperation, pennies: [MoneyOperation]
    ) async throws -> NSScrollView {
        let operations = [expense] + pennies
        try await replaceMoneyFixture(with: operations)
        try await press("desktop.money.period.sevenDays")
        try await scrollBrowser(moneySpendingScroll(in: window), toEnd: false)
        try await clickMoneyControl("desktop.money.chart.day.\(MoneyChartPoint.key(expense.day))", in: window)
        let locale = AppText.language.locale
        try await expectMoneyPickerDay(expense.day, in: window, after: "opening the day for the disclosure fixture")
        try await expect("desktop.money.day.spent", MoneyAmount.format(MoneyTotals(operations).expenses, locale: locale))
        try await expect("desktop.money.spending.date", MoneyOperationPresentation.date(expense.day, locale: locale))
        try await expectSpendingTile("desktop.money.spending.operation.\(expense.id.uuidString)", expenses: expense.amount)
        try await expect("desktop.money.spending.small", "collapsed")
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        return scroll
    }

    private func waitForStableSpendingScroll(_ clip: NSClipView, from origin: CGFloat, ready: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        var stableSince: TimeInterval?
        while ProcessInfo.processInfo.systemUptime < deadline {
            let now = ProcessInfo.processInfo.systemUptime
            try require(abs(clip.bounds.minY - origin) < 1,
                        "date selection moved the scroll position from \(origin) to \(clip.bounds.minY)")
            if ready() {
                if let stableSince, now - stableSince >= 0.3 { return }
                stableSince = stableSince ?? now
            } else {
                stableSince = nil
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Failure("timeout: the spending map did not settle at the original scroll position")
    }

    private func verifyNarrowSpendingTile(in window: NSWindow, today: Day) async throws {
        let previous = try value(MoneyLedger.adjacentDay(today, by: -1), "narrow spending tile date")
        let income = try MoneyOperation(kind: .income, day: previous, amount: 60_000, note: "Возврат")
        let largerIncome = try MoneyOperation(kind: .income, day: today, amount: 940_000, note: "Поступление")
        try await replaceMoneyFixture(with: [income, largerIncome])
        try await press("desktop.money.period.sevenDays")
        let scroll = try await moneySpendingScroll(in: window)
        try await revealMoneySpendingTiles(scroll, in: window)
        let id = "desktop.money.spending.day.\(spendingDayKey(previous)).income"
        try await expectSpendingTile(id, income: income.amount)
        let tile = try value(controls.frame(id), "narrow tile frame")
        try require(tile.width < 58, "fixture must exercise a clickable tile without enough room for its amount")
        try clickSpendingDisclosure(.title, row: collapsedSpendingDisclosureRow(in: window), scroll: scroll, in: window)
        try await expect("desktop.money.spending.small", "expanded")
        try await expectSpendingTile(id + ".amounts", income: income.amount)
        let highlighted = "desktop.money.spending.tiles.highlight"
        try await expect(highlighted, "")
        let origin = scroll.contentView.bounds.minY
        let rowFrame = try value(controls.frame(id + ".amounts"), "supplemental amount frame")
        let currentDate = controls.value("desktop.money.day.date")
        try await press("desktop.money.spending.tiles.focus." + id)
        try await expect(highlighted, id)
        try require(controls.frame(id) == tile && controls.frame(id + ".amounts") == rowFrame
                    && abs(scroll.contentView.bounds.minY - origin) < 1 && controls.value("desktop.money.day.date") == currentDate,
                    "highlighting the narrow tile changed chart geometry, viewport or selected date")
        try capture("desktop-money-spending-narrow-amounts", window: window)
        try await clickMoneyControl(id, in: window)
        try await expectMoneyPickerDay(previous, in: window, after: "clicking the narrow tile")
        try await expect(highlighted, "")
        passed.append("A clickable narrow tile also shows its exact amount in the smaller-amounts disclosure")
        passed.append("Keyboard focus links a tile and its disclosed amount without moving the map, row or selected date")
    }

    private enum SpendingDisclosureClick {
        case title, chevron, gap, trailingEdge

        func point(in row: CGRect) -> CGPoint {
            // The label starts with 3 points of padding, an 11-point chevron and a 6-point gap.
            let x: CGFloat
            switch self {
            case .title: x = row.minX + 48
            case .chevron: x = row.minX + 8.5
            case .gap: x = row.minX + 17
            case .trailingEdge: x = row.maxX - 3
            }
            return CGPoint(x: x, y: row.midY)
        }
    }

    private func verifySpendingDisclosureHitArea(_ row: CGRect, scroll: NSScrollView, in window: NSWindow) async throws {
        let disclosure = "desktop.money.spending.small"
        let clicks: [(SpendingDisclosureClick, String)] = [(.title, "expanded"), (.chevron, "collapsed"),
                                                         (.gap, "expanded"), (.trailingEdge, "collapsed")]
        for (target, expected) in clicks {
            try clickSpendingDisclosure(target, row: row, scroll: scroll, in: window)
            try await expect(disclosure, expected)
        }
        passed.append("Smaller amounts responds to native clicks on its title, arrow, gap and trailing edge")
    }

    private func collapsedSpendingDisclosureRow(in window: NSWindow) throws -> CGRect {
        // A collapsed map ends with the disclosure header and the card's bottom inset.
        let card = try value(controls.inputFrame("desktop.money.spending.tiles", in: window), "spending map card")
        let inset = MoneySpendingTiles.cardInset
        let height = MoneySpendingTiles.smallerAmountsRowHeight
        return CGRect(x: card.minX + inset, y: card.maxY - inset - height, width: card.width - 2 * inset, height: height)
    }

    private func clickSpendingDisclosure(_ target: SpendingDisclosureClick, row: CGRect, scroll: NSScrollView, in window: NSWindow) throws {
        let point = target.point(in: row)
        try require(window.isKeyWindow && row.contains(point) && moneyViewport(scroll.contentView, in: window).contains(point),
                    "the smaller amounts target \(target) must be inside the active viewport: \(point), row \(row)")
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func moneyViewport(_ clip: NSClipView, in window: NSWindow) -> CGRect {
        let frame = clip.convert(clip.bounds, to: nil)
        return CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
    }

    private func expectSpendingTile(_ id: String, expenses: Int64 = 0, income: Int64 = 0) async throws {
        let locale = AppText.language.locale
        let signed = income > 0 ? "+" + MoneyAmount.format(income, locale: locale) : MoneyAmount.format(-expenses, locale: locale)
        try await expect(id, signed)
    }

    private func verifySpendingOperationTiles(
        first: MoneyOperation, twin: MoneyOperation, income: MoneyOperation, scroll: NSScrollView, in window: NSWindow
    ) async throws {
        let prefix = "desktop.money.spending"
        let locale = AppText.language.locale
        let expenseID = "\(prefix).operation.\(first.id.uuidString)"
        let incomeID = "\(prefix).operation.\(income.id.uuidString)"
        try await expectSpendingTile(expenseID, expenses: first.amount + twin.amount)
        try await expectSpendingTile(incomeID, income: income.amount)
        try await expect("\(prefix).meta.\(first.id.uuidString).detail", MoneyOperationPresentation.countLabel(2, locale: locale))
        try await wait("only the two name groups appear in the selected day") {
            self.controls.ids(withPrefix: "\(prefix).operation.") == [expenseID, incomeID].sorted()
        }
        let root = try value(window.contentView, "desktop content at the operation level")
        let size = root.bounds.size
        defer { window.setContentSize(size) }
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("spending tiles reach the desktop minimum size") { root.bounds.size == minimum }
        try await revealMoneySpendingTiles(scroll, in: window)
        try await clickMoneyControl(expenseID, in: window)
        try await expectMoneyPickerDay(first.day, in: window, after: "clicking a read-only name group")
        try await expectSpendingTile(incomeID, income: income.amount)
        try await wait("both directions retain their editable operations in the inspector") {
            [first, twin, income].allSatisfy {
                self.controls.frame("desktop.money.edit.\($0.id.uuidString)") != nil
            }
        }
        try await captureMoneyAppearance("desktop-money-spending-operation-minimum", window: window)
        passed.append("Releasing a date outside cancels navigation; the day combines two identical expenses and retains all editable rows")
    }

    private func cancelSpendingTilePress(_ id: String, in window: NSWindow, capturePress: Bool = false) async throws {
        let frame = try value(controls.inputFrame(id, in: window), "spending tile before pressing")
        let sharedTarget = id.hasPrefix("desktop.money.spending.operation.") ? frame
            : try value(controls.inputFrame(id + ".group", in: window), "shared date target before pressing")
        let inside = CGPoint(x: frame.midX, y: frame.midY)
        let outside = CGPoint(x: sharedTarget.minX - 11, y: frame.midY)
        if capturePress {
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        }
        defer {
            if capturePress {
                accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
            }
        }
        if capturePress { try capture("desktop-money-spending-press-initial", window: window) }
        try postReorderMouse(.leftMouseDown, at: inside, in: window)
        try await Task.sleep(nanoseconds: capturePress ? 150_000_000 : 75_000_000)
        if capturePress { try capture("desktop-money-spending-press-held", window: window) }
        try postReorderMouse(.leftMouseDragged, at: outside, in: window)
        try await Task.sleep(nanoseconds: capturePress ? 150_000_000 : 75_000_000)
        try postReorderMouse(.leftMouseUp, at: outside, in: window)
        try await Task.sleep(nanoseconds: capturePress ? 150_000_000 : 75_000_000)
        if capturePress { try capture("desktop-money-spending-press-canceled", window: window) }
    }

    private func spendingDayKey(_ day: Day) -> String {
        String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }

    private func moneySpendingScroll(in window: NSWindow) async throws -> NSScrollView {
        try await moneyOverviewScroll(in: window, mode: "expenses")
    }

    private func moneyOverviewScroll(in window: NSWindow, mode: String) async throws -> NSScrollView {
        func matches() -> NSScrollView? {
            let scroll = controls.entries["desktop.money.overview.scroll.\(mode)"]?.enclosingScrollView?()
            return scroll?.window === window ? scroll : nil
        }
        try await wait("the Money overview mounts its native scroll view") { matches() != nil }
        return try value(matches(), "Money overview native scroll view")
    }

    private func revealMoneySpendingTiles(_ scroll: NSScrollView, in window: NSWindow) async throws {
        try scrollBrowser(scroll, toEnd: true)
        try await wait("spending tiles are fully inside the native Money overview viewport") {
            guard let grid = self.controls.inputFrame("desktop.money.spending.tiles", in: window) else { return false }
            let clip = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
            let viewport = CGRect(x: clip.minX, y: window.frame.height - clip.maxY, width: clip.width, height: clip.height)
            if viewport.insetBy(dx: -1, dy: -1).contains(grid) { return true }
            try? self.scrollBrowser(scroll, toEnd: true)
            return false
        }
    }

    private func verifyMoneySearch(in desktop: NSWindow, today: Day) async throws {
        let search = "desktop.money.search"
        let current = store.money.operations
        let historicalDay = try value(MoneyLedger.adjacentDay(today, by: -45), "historical search fixture day")
        let expense = try MoneyOperation(kind: .expense, day: historicalDay, amount: 350_050,
                                         note: "Шиномонтаж и балансировка")
        let income = try MoneyOperation(kind: .income, day: today, amount: 350_050, note: "")
        try await replaceMoneyFixture(with: current + [expense, income])
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let originalBytes = try Data(contentsOf: journal)
        let balance = store.money.currentBalance
        let dailyIncome = "desktop.money.edit.\(income.id.uuidString)"
        let expenseResult = "\(search).edit.\(expense.id.uuidString)"
        let incomeResult = "\(search).edit.\(income.id.uuidString)"
        let minimum = DesktopWindowController.minimumContentSize
        desktop.setContentSize(minimum)
        try await wait("ordinary seven-day Money inspector fits with the new search field at minimum size") {
            desktop.contentView?.bounds.size == minimum && self.controls.frame(search) != nil
                && self.controls.frame(dailyIncome) != nil
        }
        let initialExpenses = try value(controls.value("desktop.money.chart.selected.expenses"), "selected chart expenses")
        let initialIncome = try value(controls.value("desktop.money.chart.selected.income"), "selected chart income")
        try await expect(search, "")
        try await captureWindowThemes("desktop-money-search-before", window: desktop)

        try await replaceFocusedText(control: search, text: "ШИНО", inputWindow: desktop)
        try await wait("case-insensitive search reaches an expense outside the chart period") {
            self.controls.frame(expenseResult) != nil && self.controls.frame(incomeResult) == nil
        }
        try await replaceFocusedText(control: search, text: "3\u{202F}500,50 ₽", inputWindow: desktop)
        try await wait("exact amount finds the older expense and today's unnamed income in date order") {
            guard let recent = self.controls.frame(incomeResult), let previous = self.controls.frame(expenseResult) else { return false }
            return recent.maxY <= previous.minY
        }
        let dateLabel = MoneyOperationPresentation.date(expense.day, locale: AppText.language.locale)
        try await expect("\(search).date.\(expense.id.uuidString)", dateLabel)
        try await expect("desktop.money.chart.selected.expenses", initialExpenses)
        try await expect("desktop.money.chart.selected.income", initialIncome)
        try await captureMoneyAppearance("desktop-money-search-minimum", window: desktop)
        desktop.setContentSize(NSSize(width: 1120, height: 720))
        try await wait("search results laid out in the standard desktop") {
            desktop.contentView?.bounds.width == 1120 && self.controls.frame(expenseResult) != nil
        }
        try await captureMoneyAppearance("desktop-money-search", window: desktop)

        try await press("\(search).scope.expense")
        try await wait("expense filter hides only the income match") {
            self.controls.frame(expenseResult) != nil && self.controls.frame(incomeResult) == nil
        }
        try await press("\(search).scope.income")
        try await wait("income filter hides only the expense match") {
            self.controls.frame(expenseResult) == nil && self.controls.frame(incomeResult) != nil
        }
        try await press("desktop.onboarding.help")
        try await wait("Help covers search results while the chart stays available") {
            self.controls.frame("desktop.onboarding.help.search") != nil
                && self.controls.frame("desktop.money.chart.lane.expenses") != nil
        }
        try await press("desktop.onboarding.help.dismiss")
        try await wait("closing Help restores the income results") {
            self.controls.frame(expenseResult) == nil && self.controls.frame(incomeResult) != nil
        }
        try await replaceFocusedText(control: search, text: "0000001", inputWindow: desktop)
        try await wait("a query with no exact amount exposes the empty results") {
            self.controls.frame("\(search).empty") != nil && self.controls.frame(incomeResult) == nil
        }
        try capture("desktop-money-search-empty", window: desktop)
        try await press("\(search).clear")
        try await expect(search, "")
        try await wait("clear returns to the same editable day inspector") { self.controls.frame(dailyIncome) != nil }
        try await expect("desktop.money.chart.selected.expenses", initialExpenses)
        try await expect("desktop.money.chart.selected.income", initialIncome)
        try await replaceFocusedText(control: search, text: "3500.50", inputWindow: desktop)
        try await wait("clear resets the scope and both exact amounts match again") {
            self.controls.frame(expenseResult) != nil && self.controls.frame(incomeResult) != nil
        }
        try await press("\(search).clear")
        try await expect(search, "")
        let bytesAfterSearch = try Data(contentsOf: journal)
        try require(bytesAfterSearch == originalBytes && store.money.currentBalance == balance,
                    "Money search and filtering changed saved journal or current balance")
        try await verifyMoneySearchMinimumPane(in: desktop, historicalDay: historicalDay)
        try await verifyMoneySearchGuidanceSave(in: desktop, today: today)
        try await replaceMoneyFixture(with: current)
        passed.append("Money search browses all saved operations, restores chart context and fits both window sizes")
    }

    private func verifyMoneySearchMinimumPane(in desktop: NSWindow, historicalDay: Day) async throws {
        let original = store.money.operations
        let search = "desktop.money.search"
        let operations = [
            try MoneyOperation(kind: .expense, day: historicalDay, amount: MoneyAmount.maximum,
                note: "Замена шин, балансировка колёс и ремонт креплений перед дальней поездкой"),
            try MoneyOperation(kind: .income, day: historicalDay, amount: MoneyAmount.maximum,
                note: "Возврат предоплаты за ремонт и обслуживание автомобиля за прошлый месяц")
        ]
        try await replaceMoneyFixture(with: original + operations)
        let standardSize = try value(desktop.contentView?.bounds.size, "Money standard window size")
        let minimum = DesktopWindowController.minimumContentSize
        desktop.setContentSize(minimum)
        try await wait("Money reaches the minimum window size") { desktop.contentView?.bounds.size == minimum }
        let content = try value(desktop.contentView, "Money native split content")
        let grip = try value(dividerGrip(in: content, target: .money), "Money native divider grip")
        grip.refreshSplitView()
        let split = try value(grip.splitView, "Money native split")
        try require(split.arrangedSubviews.count == 2, "Money split requires both chart and inspector panes")
        let originalPosition = split.arrangedSubviews[0].frame.maxX
        let minimumPaneWidth: CGFloat = 280
        split.setPosition(split.bounds.width - split.dividerThickness - minimumPaneWidth, ofDividerAt: 0)
        try await wait("Money inspector reaches its 280-point minimum") {
            abs(split.arrangedSubviews[1].frame.width - minimumPaneWidth) < 2
        }

        try await replaceFocusedText(control: search, text: "9999999,99", inputWindow: desktop)
        try await wait("Money search lays out both panes and the maximum-amount rows") {
            self.controls.frame("\(search).results") != nil && self.controls.frame("desktop.money.overview") != nil
                && operations.allSatisfy {
                    self.controls.frame("\(search).date.\($0.id.uuidString)") != nil
                        && self.controls.frame("\(search).edit.\($0.id.uuidString)") != nil
                }
        }
        let pane = try value(controls.frame("\(search).results"), "Money search results bounds")
        let chart = try value(controls.frame("desktop.money.overview"), "Money chart bounds")
        try require(abs(pane.width - minimumPaneWidth) < 2 && chart.maxX <= pane.minX,
                    "Search results overflowed the native minimum inspector: chart=\(chart), results=\(pane)")
        for operation in operations {
            let date = try value(controls.frame("\(search).date.\(operation.id.uuidString)"), "Money search row date")
            let pencil = try value(controls.frame("\(search).edit.\(operation.id.uuidString)"), "Money search row pencil")
            try require(pane.contains(date) && pane.contains(pencil) && date.maxX <= pencil.minX,
                        "Search row clipped its date or edit action at minimum width: date=\(date), action=\(pencil)")
        }
        try await captureMoneyAppearance("desktop-money-search-280pt-pane", window: desktop)
        let initialLanguage = AppText.language
        appPreferences.setLanguage(.english)
        try await verifyStackedEnglishMoneyResults(operations, in: desktop)
        appPreferences.setLanguage(initialLanguage)
        try await press("\(search).clear")
        split.setPosition(originalPosition, ofDividerAt: 0)
        desktop.setContentSize(standardSize)
        try await replaceMoneyFixture(with: original)
        passed.append("Money results with the maximum signed amounts and long Russian notes fit the native 280-point pane")
    }

    private func verifyStackedEnglishMoneyResults(_ operations: [MoneyOperation], in desktop: NSWindow) async throws {
        let search = "desktop.money.search"
        try await replaceFocusedText(control: search, text: "RUB 9,999,999.99", inputWindow: desktop)
        try await wait("long English currency amounts stack under search result descriptions") {
            guard let pane = self.controls.frame("\(search).results") else { return false }
            return operations.allSatisfy { operation in
                let id = operation.id.uuidString
                guard let date = self.controls.frame("\(search).date.\(id)"),
                      let action = self.controls.frame("\(search).edit.\(id)") else { return false }
                return pane.contains(date) && pane.contains(action) && date.maxY <= action.minY + 1
            }
        }
        try await captureMoneyAppearance("desktop-money-search-280pt-english", window: desktop)
    }

    private func verifyMoneySearchGuidanceSave(in desktop: NSWindow, today: Day) async throws {
        let search = "desktop.money.search"
        let help = "desktop.onboarding.help"
        let previous = try value(MoneyLedger.adjacentDay(today, by: -1), "day for the Money Help draft")
        try await press("desktop.money.chart.day.\(MoneyChartPoint.key(previous))")
        try await press("desktop.money.chart.history")
        try await expect("desktop.money.chart.expenses", "history")
        try await replaceFocusedText(control: search, text: "несовпадающий запрос", inputWindow: desktop)
        try await wait("the nonmatching search covers a History inspector") { self.controls.frame("\(search).empty") != nil }
        let original = store.money.operations

        try await press(help)
        try await filterHelp(help, to: .money, query: "удалить", in: desktop)
        try await clickHelpTopic(.money, help: help, in: desktop)
        try await activateHitTestedHelpButton("\(help).open.money", help: help, in: desktop)
        try await wait("Money Help presents the native editor") { desktop.attachedSheet?.isKeyWindow == true }
        try await expect("money.editor.date", MoneyChartPoint.key(previous))
        let editor = try value(desktop.attachedSheet, "native Money Help editor")
        try await wait("the guided Money amount has initial keyboard focus") { editor.firstResponder is NSTextView }
        let amount = try value(editor.firstResponder as? NSTextView, "guided Money amount")
        amount.insertText("654,32", replacementRange: amount.selectedRange())
        try await expect("money.editor.amount", "654,32")
        try await press("money.editor.save")
        try await wait("the guided operation is saved and its editor closes") {
            desktop.attachedSheet == nil && !self.editorSession.hasActiveEditor
                && self.store.money.operations.count == original.count + 1
        }
        let operation = try value(store.money.operations.first, "Money operation added through Help")
        try require(operation.day == previous && operation.amount == 65_432 && operation.kind == .expense && operation.note.isEmpty,
                    "Money Help saved a different operation: \(operation)")
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let persisted = try await MoneyRepository(fileURL: journal).load()
        try require(persisted == [operation] + original, "Money Help did not persist exactly the new operation")
        try await expect(search, "")
        try await expect("desktop.money.chart.expenses", "expenses")
        let date = MoneyOperationPresentation.date(operation.day, locale: AppText.language.locale)
        try await expect("desktop.money.day.date", date)
        let pencil = "desktop.money.edit.\(operation.id.uuidString)"
        try await wait("the actual saved operation is editable in the revealed day") {
            self.controls.frame(pencil) != nil && self.controls.entries[pencil]?.isEnabled == true
                && self.controls.frame("\(search).results") == nil
                && self.controls.frame("\(help).search") == nil
        }
        try capture("desktop-money-search-guidance-save", window: desktop)
        try await press("desktop.money.chart.day.\(MoneyChartPoint.key(today))")
        passed.append("Saving a nonmatching operation through Money Help clears search and reveals its exact editable day from History")
    }

    private func verifyUnsetMoneyBalance(in panel: NSWindow) async throws {
        let edit = "panel.money.balance.edit"
        try await wait("Money shows initial balance action alongside Add") {
            self.controls.frame(edit) != nil && self.controls.entries["panel.money.add"]?.isEnabled == true
        }
        try require(controls.frame("panel.money.balance.current") == nil, "unset balance displays a numeric amount")
        try capture("mini-money-balance-unset", window: panel)
        try await clickMoneyBalanceEdge(edit, in: panel)
        let field = try await waitForMoneyBalanceField(in: panel)
        try require(field.string.isEmpty && controls.entries["money.balance.editor.save"]?.isEnabled != true,
                    "initial balance uses an implicit number")
        field.insertText("рубли", replacementRange: field.selectedRange())
        try require(field.string.isEmpty, "letters entered the native balance field")
        field.insertText("123,45", replacementRange: field.selectedRange())
        try await expect("money.balance.editor.amount", "123,45")
        try postOnboardingKey("\u{1B}", code: 53, to: panel)
        try await wait("Escape closes the mini balance draft and restores Add") {
            !self.editorSession.hasActiveEditor && self.controls.entries["panel.money.add"]?.isEnabled == true
        }
        try require(store.money.currentBalance == nil && store.money.operations.isEmpty,
                    "Cancel wrote an unset balance or changed operations")
        if #available(macOS 14.0, *) {
            try await expect("panel.money.balance.focus", "focused")
            try postOnboardingKey(" ", code: 0x31, to: panel)
            _ = try await waitForMoneyBalanceField(in: panel)
            try postOnboardingKey("\u{1B}", code: 53, to: panel)
            try await wait("the mini first-entry editor closes again without saving") {
                !self.editorSession.hasActiveEditor && self.controls.entries["panel.money.add"]?.isEnabled == true
            }
        }
    }

    private func configureMoneyBalance(in panel: NSWindow) async throws {
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let originalJournal = try Data(contentsOf: journal)
        try await clickMoneyBalanceEdge("panel.money.balance.edit", in: panel)
        _ = try await waitForMoneyBalanceField(in: panel)
        try await captureMoneyAppearance("mini-money-balance-first", window: panel)
        let field = try await waitForMoneyBalanceField(in: panel)
        field.insertText("86450", replacementRange: field.selectedRange())
        try await expect("money.balance.editor.amount", "86450")
        try await press("money.balance.editor.save")
        try await expectMoneyBalance("panel", cents: 8_645_000)
        let actualJournal = try Data(contentsOf: journal)
        try require(originalJournal == actualJournal, "setting the initial balance rewrote saved operations")
        passed.append("Mini balance has a real edge target, native field focus, validated input, Cancel and exact first save")
    }

    private func verifyMoneyBalanceAdjustment(desktop: NSWindow, panel: NSWindow) async throws {
        let files = configuration.dataURL.deletingLastPathComponent()
        let journal = files.appendingPathComponent("money.json")
        let checkpoint = files.appendingPathComponent("money-balance.json")
        let originalJournal = try Data(contentsOf: journal)
        let originalBalance = try value(store.money.currentBalance, "configured balance before desktop adjustment")
        let selectedMonth = try value(controls.value("desktop.money.history.selected-month"), "selected History month")
        try await clickMoneyBalanceEdge("desktop.money.balance.edit", in: desktop)
        try await wait("desktop balance attaches its native sheet") { desktop.attachedSheet?.isKeyWindow == true }
        let firstSheet = try value(desktop.attachedSheet, "desktop balance sheet")
        _ = try await waitForMoneyBalanceField(in: firstSheet)
        try await captureMoneyAppearance("desktop-money-balance-adjust", window: firstSheet)
        let firstField = try await waitForMoneyBalanceField(in: firstSheet)
        firstField.selectAll(nil)
        firstField.insertText("20", replacementRange: firstField.selectedRange())
        try await recoverBalanceDraft("20", afterConflictingWriteTo: checkpoint)
        try await press("money.balance.editor.cancel")
        try await wait("desktop Cancel closes the balance sheet") {
            desktop.attachedSheet == nil && desktop.isKeyWindow && !self.editorSession.hasActiveEditor
        }
        try await expectMoneyBalance("desktop", cents: originalBalance)
        try await expect("desktop.money.history.selected-month", selectedMonth)
        if #available(macOS 14.0, *) {
            try await expect("desktop.money.balance.focus", "focused")
            try postOnboardingKey(" ", code: 0x31, to: desktop)
            try await wait("Space reopens the balance sheet after Cancel restores focus") {
                desktop.attachedSheet?.isKeyWindow == true
            }
            passed.append("Cancel restores balance action focus; native Space reopens its sheet")
        } else {
            try await clickMoneyBalanceEdge("desktop.money.balance.edit", in: desktop)
            try await wait("desktop balance sheet reopens") { desktop.attachedSheet?.isKeyWindow == true }
        }
        let secondSheet = try value(desktop.attachedSheet, "reopened desktop balance sheet")
        let secondField = try await waitForMoneyBalanceField(in: secondSheet)
        secondField.selectAll(nil)
        secondField.insertText("0", replacementRange: secondField.selectedRange())
        try await expect("money.balance.editor.amount", "0")
        try await press("money.balance.editor.save")
        try await expectMoneyBalance("desktop", cents: 0)
        try await expect("desktop.money.history.selected-month", selectedMonth)
        try await press("desktop.panel")
        try await wait("the adjusted balance can be viewed in the normal mini Money entry") {
            panel.isKeyWindow && self.controls.value("panel.section") == "money"
        }
        try await expectMoneyBalance("panel", cents: 0)
        if #available(macOS 14.0, *) {
            try await clickMoneyBalanceEdge("panel.money.balance.edit", in: panel)
            let field = try await waitForMoneyBalanceField(in: panel)
            field.selectAll(nil)
            field.insertText("42", replacementRange: field.selectedRange())
            try await recoverBalanceDraft("42", afterConflictingWriteTo: checkpoint)
            try await press("money.balance.editor.cancel")
            try await wait("the mini shows the saved balance after Cancel") {
                !self.editorSession.hasActiveEditor && self.controls.entries["panel.money.balance.edit"]?.isEnabled == true
            }
            try await expect("panel.money.balance.focus", "focused")
            try postOnboardingKey(" ", code: 0x31, to: panel)
            _ = try await waitForMoneyBalanceField(in: panel)
            try postOnboardingKey("\u{1B}", code: 53, to: panel)
            try await expectMoneyBalance("panel", cents: 0)
            passed.append("Cancel restores focus to the balance action in the mini-panel before and after setup")
            passed.append("Balance conflict and Retry preserve the draft and return to the keyboard-operable pencil on both surfaces")
        }
        let actualJournal = try Data(contentsOf: journal)
        try require(originalJournal == actualJournal, "adjusting the balance rewrote saved operations")
        passed.append("Native desktop adjustment keeps History selection, supports Cancel and zero, and updates the mini without rewriting operations")
        try await verifyLongMiniBalance(in: panel)
    }

    private func recoverBalanceDraft(_ draft: String, afterConflictingWriteTo checkpoint: URL) async throws {
        try await expect("money.balance.editor.amount", draft)
        var externalBytes = try Data(contentsOf: checkpoint)
        externalBytes.append(10)
        try externalBytes.write(to: checkpoint, options: .atomic)
        try await press("money.balance.editor.save")
        try await wait("conflicting checkpoint offers Retry and keeps the balance draft") {
            self.store.money.isUnavailable && self.controls.entries["money.balance.editor.retry"]?.isEnabled == true
        }
        try await expect("money.balance.editor.amount", draft)
        try await press("money.balance.editor.retry")
        try await wait("Retry reloads the journal while the balance editor is still open") {
            self.store.money.canMutate && self.controls.entries["money.balance.editor.save"]?.isEnabled == true
        }
        try await expect("money.balance.editor.amount", draft)
    }

    private func verifyLongMiniBalance(in panel: NSWindow) async throws {
        try await clickMoneyBalanceEdge("panel.money.balance.edit", in: panel)
        let field = try await waitForMoneyBalanceField(in: panel)
        field.selectAll(nil)
        field.insertText("92233720368547758,07", replacementRange: field.selectedRange())
        try await expect("money.balance.editor.amount", "92233720368547758,07")
        try await press("money.balance.editor.save")
        try await expectMoneyBalance("panel", cents: Decimal(Int64.max))
        let amount = try value(controls.frame("panel.money.balance.current"), "visible balance frame")
        let action = try value(controls.frame("panel.money.balance.edit"), "compact adjustment frame")
        try require((1...39).contains(amount.height) && amount.midY - action.midY >= 15,
                    "expected one balance line beneath the adjustment action: amount=\(amount) action=\(action)")
        try await captureMoneyAppearance("mini-money-long-balance", window: panel)
        try await clickMoneyBalanceEdge("panel.money.balance.edit", in: panel)
        _ = try await waitForMoneyBalanceField(in: panel)
        try await press("money.balance.editor.cancel")
        passed.append("The extreme balance fits one line below its independently clickable adjustment action")
    }

    private func waitForMoneyBalanceField(in window: NSWindow) async throws -> NSTextView {
        let id = "money.balance.editor.amount"
        do {
            try await wait("balance editor presents with native amount focus") {
                let focusedField = window.firstResponder as? NSTextView
                return window.isKeyWindow && focusedField?.window === window
                    && self.moneyBalanceInputFrame(id, in: window) != nil
            }
        } catch {
            throw Failure("balance editor did not focus its amount: \(moneyBalanceInputState(id, in: window))")
        }
        return try value(window.firstResponder as? NSTextView, "balance amount field editor")
    }

    private func expectMoneyBalance(_ surface: String, cents: Decimal) async throws {
        let amount = MoneyAmount.formatBalance(cents, locale: AppText.language.locale)
        try await expect("\(surface).money.balance.current", amount)
    }

    private func clickMoneyBalanceEdge(_ id: String, in window: NSWindow) async throws {
        do {
            try await wait("balance hit target is visible and enabled in its key window") {
                window.isKeyWindow && self.controls.entries[id]?.isEnabled == true
                    && self.moneyBalanceInputFrame(id, in: window) != nil
            }
        } catch {
            throw Failure("balance hit target unavailable: \(moneyBalanceInputState(id, in: window))")
        }
        let frame = try value(moneyBalanceInputFrame(id, in: window), "balance input frame")
        try require(frame.width >= 44 && frame.height >= 44, "balance target is below 44 × 44 pt: \(frame)")
        if store.money.currentBalance != nil {
            try require(frame.width <= 44.5 && frame.height <= 44.5, "balance pencil has an oversized hit target: \(frame)")
        }
        let point = CGPoint(x: frame.midX, y: frame.minY + 3)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func moneyBalanceInputFrame(_ id: String, in window: NSWindow) -> CGRect? {
        let windowBounds = CGRect(origin: .zero, size: window.frame.size)
        if let input = controls.inputFrame(id, in: window), !input.isEmpty, windowBounds.contains(input) {
            return input
        }
        guard let root = window.contentView, let frame = controls.frame(id),
              !frame.isEmpty, root.bounds.contains(frame) else { return nil }
        let native = root.convert(frame, to: nil)
        let input = CGRect(x: native.minX, y: window.frame.height - native.maxY, width: native.width, height: native.height)
        return windowBounds.contains(input) ? input : nil
    }

    private func moneyBalanceInputState(_ id: String, in window: NSWindow) -> String {
        let entry = controls.entries[id]
        return "id=\(id) visible=\(window.isVisible) key=\(window.isKeyWindow)"
            + " enabled=\(String(describing: entry?.isEnabled)) responder=\(String(describing: window.firstResponder))"
            + " native=\(String(describing: controls.inputFrame(id, in: window)))"
            + " layout=\(String(describing: controls.frame(id)))"
            + " root=\(String(describing: window.contentView?.bounds))"
    }

    private func verifyMoneyTodayChart(in window: NSWindow, today: Day) async throws {
        let chart = "desktop.money.today.chart"
        let retained = store.money.operations.filter { $0.day == today }
        for operation in retained {
            try await changeMoneyFixture(store.money.remove(operation))
        }
        try await press("desktop.money.period.today")
        try await expect(chart, "empty")
        try await expect("\(chart).spent", MoneyAmount.format(0, locale: AppText.language.locale))
        try await expect("\(chart).received", MoneyAmount.format(0, locale: AppText.language.locale))
        try await wait("empty Today has no selectable operations") {
            self.controls.ids(withPrefix: "\(chart).operation.").isEmpty
                && self.controls.ids(withPrefix: "\(chart).segment.").isEmpty
        }
        try capture("desktop-money-today-empty", window: window)

        let expense = try MoneyOperation(kind: .expense, day: today, amount: 3_600_050)
        let income = try MoneyOperation(kind: .income, day: today, amount: 8_400_000, note: "По договору № 7")
        let small = try MoneyOperation(kind: .expense, day: today, amount: 1)
        try await changeMoneyFixture(store.money.insert(expense))
        try await expectTodayChartOperations([expense])
        try capture("desktop-money-today-expense-only", window: window)
        try await changeMoneyFixture(store.money.remove(expense))
        try await changeMoneyFixture(store.money.insert(income))
        try await expectTodayChartOperations([income])
        try capture("desktop-money-today-income-only", window: window)
        try await changeMoneyFixture(store.money.insert(expense))
        let mapPrefix = "desktop.money.spending.operation."
        try await expectSpendingTile(mapPrefix + expense.id.uuidString, expenses: expense.amount)
        try await changeMoneyFixture(store.money.insert(small))
        try await expectTodayChartOperations([expense, income, small], markerOnly: small.id)
        try await expectSpendingTile(mapPrefix + small.id.uuidString, expenses: expense.amount + small.amount)
        try await wait("prepending a blank expense replaces its group's previous accessible control") {
            self.controls.entries[mapPrefix + expense.id.uuidString] == nil
        }
        try await wait("extreme scale retains a selectable small-amount marker") {
            self.controls.frame("\(chart).small-markers") != nil
        }
        try await expect("\(chart).scale", MoneyAmount.format(15_000_000, locale: AppText.language.locale))
        try await press("\(chart).operation.\(small.id.uuidString)")
        try await expect("\(chart).selection", small.id.uuidString)
        try await press("\(chart).operation.\(small.id.uuidString)")
        try await verifyMoneyTodayChartInteraction(in: window, expense: expense, income: income)

        for operation in [expense, income, small] {
            try await changeMoneyFixture(store.money.remove(operation))
        }
        for operation in retained.reversed() {
            try await changeMoneyFixture(store.money.insert(operation))
        }
        try await press("desktop.money.period.sevenDays")
        try await expect("desktop.money.period.today", MoneyPeriod.sevenDays.rawValue)
        try await wait("7-day chart restores its own lanes, not today's segments") {
            self.controls.frame("desktop.money.chart.lane.expenses") != nil
                && self.controls.frame("desktop.money.chart.lane.income") != nil
                && self.controls.entries[chart] == nil
        }
        passed.append("Today shows exact signed operations in empty, expense-only, income-only and mixed cases; small markers remain selectable")
    }

    private func changeMoneyFixture(_ write: Task<Bool, Never>?) async throws {
        let saved = await write?.value
        try require(saved == true, "cannot write synthetic Money fixture")
    }

    private func verifyDenseMoneyTodayChart(in window: NSWindow, today: Day) async throws {
        let chart = "desktop.money.today.chart"
        let original = store.money.operations
        let history = original.filter { $0.day != today }
        let first = try MoneyOperation(kind: .expense, day: today, amount: 122_000_000, note: "Крупная покупка")
        let expenses = try (1...75).map { index in
            try MoneyOperation(kind: .expense, day: today, amount: index == 75 ? 15_202 : 15_193, note: "Покупка \(index)")
        }
        let income = try (1...24).map { index in
            try MoneyOperation(kind: .income, day: today, amount: index == 24 ? 542 : 521, note: "Возврат \(index)")
        }
        let fullDay = [first] + expenses + income
        let itemized = Array(fullDay.prefix(12))
        try await replaceMoneyFixture(with: itemized + history)
        try await press("desktop.money.period.today")
        try await expect(chart, "plotted")
        try await press("\(chart).operation.\(first.id.uuidString)")
        try await expect("\(chart).selection", first.id.uuidString)

        let next = fullDay[12]
        try await changeMoneyFixture(store.money.insert(next))
        try await expectMoneyTodaySummary(expenses: 13, income: 0)
        try await expect("\(chart).selection", "")
        try await wait("the summary frame settles after the itemized labels disappear") {
            self.controls.frame(chart).map { $0.height < 205 } ?? false
        }
        let compactHeight = try value(controls.frame(chart), "13-operation chart frame").height
        try await changeMoneyFixture(store.money.remove(next))
        try await expect(chart, "plotted")
        try await expect("\(chart).selection", "")
        try await wait("crossing back below the limit restores all itemized amount controls") {
            self.controls.ids(withPrefix: "\(chart).operation.").count == 12
        }

        try await replaceMoneyFixture(with: fullDay + history)
        try await expectMoneyTodaySummary(expenses: 76, income: 24)
        let locale = AppText.language.locale
        try await expect("\(chart).spent", MoneyAmount.format(-123_139_484, locale: locale))
        try await expect("\(chart).received", "+" + MoneyAmount.format(12_525, locale: locale))
        try await expect("\(chart).scale", MoneyAmount.format(150_000_000, locale: locale))
        try await wait("100 operations keep the chart compact and the daily list editable") {
            guard let frame = self.controls.frame(chart) else { return false }
            return abs(frame.height - compactHeight) < 1
                && self.controls.frame("desktop.money.edit.\(first.id.uuidString)") != nil
        }
        let originalSize = try value(window.contentView, "dense Today content view").bounds.size
        let previousFixture = captureFixture
        captureFixture = ["scenario": "money-today-summary", "data": "Synthetic 76 expenses and 24 receipts on the same day"]
        defer {
            window.setContentSize(originalSize)
            captureFixture = previousFixture
        }
        try await captureMoneyAppearance("desktop-money-today-summary", window: window)
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("the dense chart, day inspector and footer are visible at minimum desktop size") {
            window.contentView?.bounds.size == minimum
                && self.controls.frame("\(chart).lane.received") != nil
                && self.controls.frame("desktop.money.day.operation-count") != nil
                && self.controls.entries["desktop.panel"]?.isEnabled == true
        }
        try await captureWindowThemes("desktop-money-today-summary-minimum", window: window)
        try await verifyDenseMoneyInspector(endingWith: income[23], in: window)
        try await replaceMoneyFixture(with: original)
        try await press("desktop.money.period.sevenDays")
        passed.append("Today switches at 13 operations and keeps a 100-operation chart compact with exact totals and the editable day list")
    }

    private func verifyDenseMoneyInspector(endingWith operation: MoneyOperation, in window: NSWindow) async throws {
        let root = try value(window.contentView, "dense Today content view")
        let scroll = try value(nativeViews(NSScrollView.self, in: root).first { candidate in
            candidate.convert(candidate.bounds, to: root).midX > root.bounds.midX
                && (candidate.documentView?.bounds.height ?? 0) > 1_000
        }, "scrollable daily operation list")
        try scrollBrowser(scroll, toEnd: true)
        try await wait("the last of the 100 operations is reachable through the inspector scroll view") {
            self.controls.frame("desktop.money.edit.\(operation.id.uuidString)") != nil
        }
    }

    private func replaceMoneyFixture(with operations: [MoneyOperation]) async throws {
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let repository = MoneyRepository(fileURL: journal)
        _ = try await repository.load()
        try await repository.save(operations)
        await store.money.load()
        try require(store.money.operations == operations && store.money.canMutate, "cannot load synthetic Money fixture")
    }

    private func expectMoneyTodaySummary(expenses: Int, income: Int) async throws {
        let chart = "desktop.money.today.chart"
        let locale = AppText.language.locale
        try await expect(chart, "summary")
        try await expect("\(chart).spent.count", MoneyOperationPresentation.countLabel(expenses, locale: locale))
        try await expect("\(chart).received.count", MoneyOperationPresentation.countLabel(income, locale: locale))
        try await expect("desktop.money.day.operation-count", (expenses + income).formatted(.number.locale(locale)))
        try await wait("summary removes all per-operation chart controls") {
            self.controls.ids(withPrefix: "\(chart).operation.").isEmpty
                && self.controls.ids(withPrefix: "\(chart).segment.").isEmpty
                && self.controls.entries["\(chart).small-markers"] == nil
        }
    }

    private func expectTodayChartOperations(_ operations: [MoneyOperation], markerOnly: UUID? = nil) async throws {
        let chart = "desktop.money.today.chart"
        let locale = AppText.language.locale
        try await expect(chart, "plotted")
        let totals = MoneyTotals(operations)
        try await expect("\(chart).spent", MoneyAmount.format(-totals.expenses, locale: locale))
        let income = MoneyAmount.format(totals.income, locale: locale)
        try await expect("\(chart).received", totals.income > 0 ? "+" + income : income)
        try await wait("Today shows precisely the expected amount controls and chart segments") {
            self.controls.ids(withPrefix: "\(chart).operation.").count == operations.count
                && self.controls.ids(withPrefix: "\(chart).segment.").count == operations.count - (markerOnly == nil ? 0 : 1)
        }
        for operation in operations {
            let amount = MoneyOperationPresentation.signedAmount(operation, locale: locale)
            try await expect("\(chart).operation.\(operation.id.uuidString)", amount)
            let segment = "\(chart).segment.\(operation.id.uuidString)"
            if operation.id == markerOnly {
                try require(controls.entries[segment] == nil, "A subpixel operation should use its exact amount control")
            } else {
                try await expect(segment, amount)
            }
        }
    }

    private func verifyMoneyTodayChartInteraction(in window: NSWindow, expense: MoneyOperation,
                                                  income: MoneyOperation) async throws {
        let chart = "desktop.money.today.chart"
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let before = try Data(contentsOf: journal)
        let locale = AppText.language.locale
        let expectedRatio = Double(expense.amount) / Double(income.amount)
        try await wait("expenses and income are proportional on one rendered scale") {
            guard let spent = self.controls.inputFrame("\(chart).segment.\(expense.id.uuidString)", in: window),
                  let received = self.controls.inputFrame("\(chart).segment.\(income.id.uuidString)", in: window),
                  received.width > 50, spent.maxY <= received.minY else { return false }
            return abs(Double(spent.width / received.width) - expectedRatio) < 0.02
        }
        try await expect("\(chart).selection", "")
        try await press("desktop.money.day.previous")
        let previous = try value(MoneyLedger.adjacentDay(income.day, by: -1), "previous calendar date")
        try await expect("desktop.money.day.date", MoneyOperationPresentation.date(previous, locale: locale))
        try await clickMoneyControl("\(chart).operation.\(income.id.uuidString)", in: window)
        try await expect("\(chart).selection", income.id.uuidString)
        try await expect("\(chart).highlight", income.id.uuidString)
        try await expect("desktop.money.day.date", MoneyOperationPresentation.date(income.day, locale: locale))
        try await clickMoneyControl("\(chart).segment.\(expense.id.uuidString)", in: window)
        try await expect("\(chart).selection", expense.id.uuidString)
        try await clickMoneyControl("\(chart).operation.\(expense.id.uuidString)", in: window)
        try await expect("\(chart).selection", "")
        try await captureMoneyAppearance("desktop-money-today", window: window)
        let focus = "\(chart).focus.\(income.id.uuidString)"
        try await press(focus)
        try await expect(focus, "focused")
        try await expect("\(chart).highlight", income.id.uuidString)
        try postOnboardingKey(" ", code: 0x31, to: window)
        try await expect("\(chart).selection", income.id.uuidString)
        try capture("desktop-money-today-keyboard-focus", window: window)
        try postOnboardingKey("\u{1b}", code: 0x35, to: window)
        try await expect("\(chart).selection", "")

        let root = try value(window.contentView, "Today chart content")
        let originalSize = root.bounds.size
        defer { window.setContentSize(originalSize) }
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("Today and its inspector are present at desktop minimum size") {
            root.bounds.size == minimum && self.controls.frame(chart) != nil
                && self.controls.frame("desktop.money.day.date") != nil
        }
        try await clickMoneyControl("\(chart).operation.\(income.id.uuidString)", in: window)
        try await expect("\(chart).selection", income.id.uuidString)
        try capture("desktop-money-today-minimum", window: window)
        let after = try Data(contentsOf: journal)
        try require(after == before, "Today chart selection rewrote the stored journal")
        passed.append("Today links pointer and keyboard selection, reflows at minimum width and leaves journal bytes unchanged")
    }

    private func clickMoneyControl(_ id: String, in window: NSWindow) async throws {
        try await wait("Money target \(id) is visible and enabled") {
            guard window.isKeyWindow, self.controls.entries[id]?.isEnabled == true,
                  let frame = self.controls.inputFrame(id, in: window) else { return false }
            return CGRect(origin: .zero, size: window.frame.size).contains(frame)
        }
        let frame = try value(controls.inputFrame(id, in: window), "Money input frame for \(id)")
        let point = CGPoint(x: frame.midX, y: frame.midY)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func expectMoneyChartAmounts(expenses: Int64, income: Int64) async throws {
        let locale = AppText.language.locale
        try await expect("desktop.money.chart.selected.expenses", MoneyAmount.format(expenses, locale: locale))
        try await expect("desktop.money.chart.selected.income", MoneyAmount.format(income, locale: locale))
    }

    private func verifyMoneyChartIncomeOnly(in window: NSWindow, today: Day) async throws {
        let yesterday = try value(MoneyLedger.adjacentDay(today, by: -1), "date with income and no expenses")
        let income = try MoneyOperation(kind: .income, day: yesterday, amount: 80_250, note: "Перевод")
        let saved = await store.money.insert(income)?.value ?? false
        try require(saved, "cannot seed an isolated income-only day")
        try await press("desktop.money.period.sevenDays")
        try await press("desktop.money.chart.day.\(MoneyChartPoint.key(yesterday))")
        try await expectMoneyChartAmounts(expenses: 0, income: income.amount)
        try await wait("an income-only chart point opens the incoming operation") {
            self.controls.frame("desktop.money.edit.\(income.id.uuidString)") != nil
        }
        try await captureWindowThemes("desktop-money-income-only", window: window)
        passed.append("Independent spending and income scales retain both amounts across daily and annual navigation")
    }

    private func verifyMoneyMonthlyHistory(in window: NSWindow, today: Day) async throws {
        let month = MoneyMonth(today)
        let oldest = try value(month.adding(-7), "first recorded history month")
        let gap = try value(month.adding(-6), "history month without operations")
        let sixMonthStart = try value(month.adding(-5), "six-month history start")
        let middle = try value(month.adding(-4), "middle history month")
        let beforeShortRange = try value(month.adding(-3), "month before three-month history")
        let threeMonthStart = try value(month.adding(-2), "three-month history start")
        let oldestOperationDay = try value(MoneyLedger.adjacentDay(oldest.firstDay, by: 11), "latest date in first history month")
        let middleOperationDay = try value(MoneyLedger.adjacentDay(middle.firstDay, by: 12), "second date in middle month")
        let oldestIncome = try MoneyOperation(kind: .income, day: oldestOperationDay, amount: 480_000, note: "Архивный перевод")
        let earliestIncome = try MoneyOperation(kind: .income, day: oldest.firstDay, amount: 32_000, note: "Возврат")
        let middleExpense = try MoneyOperation(kind: .expense, day: middle.firstDay, amount: 950_000, note: "Заказ № 34")
        let middleIncome = try MoneyOperation(kind: .income, day: middle.firstDay, amount: 450_000, note: "По договору № 3")
        let middleRefund = try MoneyOperation(kind: .income, day: middle.firstDay, amount: 230_000, note: "Возврат")
        let middleTransfer = try MoneyOperation(kind: .income, day: middleOperationDay, amount: 100_000)
        let fixture = [
            oldestIncome, earliestIncome, middleExpense, middleIncome, middleRefund, middleTransfer,
            try MoneyOperation(kind: .expense, day: threeMonthStart.firstDay, amount: 210_000, note: "Книги")
        ]
        for operation in fixture {
            let saved = await store.money.insert(operation)?.value ?? false
            try require(saved, "cannot seed synthetic monthly history")
        }
        let previousCaptureFixture = captureFixture
        captureFixture = ["scenario": "money-monthly-history", "data": "Synthetic RUB monthly totals, current month and sparse prior months"]
        defer { captureFixture = previousCaptureFixture }
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let before = try Data(contentsOf: journal)
        let originalBalance = try value(store.money.currentBalance, "configured balance for monthly History")
        let locale = AppText.language.locale
        let monthKey = { (month: MoneyMonth) in "\(month.year)-\(month.month)" }
        let history = "desktop.money.history"
        let chart = "desktop.money.chart"
        let root = try value(window.contentView, "desktop Money root")

        try await expect("\(chart).expenses", "expenses")
        try await press("\(chart).day.\(MoneyChartPoint.key(today))")
        try await press("\(chart).history")
        try await expect("\(chart).history", "history")
        try await expect("\(history).chart", "all")
        try await expect("\(history).first-month", monthKey(oldest))
        try await expect("\(history).selected-month", monthKey(month))
        try await expect("\(history).expenses", "on")
        try await expect("\(history).income", "on")
        try await expectHistoryInspector(month)
        let todayTotals = MoneyTotals(store.money.operations.filter { $0.day == today })
        try await expectHistoryDay(today, expenses: todayTotals.expenses, income: todayTotals.income)
        try await expectMoneyBalance("desktop", cents: originalBalance)
        try await wait("month inspector has no day field or day navigation buttons") {
            self.copyDatePicker(in: root) == nil && self.controls.entries["desktop.money.day.previous"] == nil
        }
        try capture("desktop-money-history-current", window: window)
        try await clickMoneyHistoryMonth(at: 0.5 / 8, in: window)
        try await expect("\(history).selected-month", monthKey(oldest))
        try await expectHistoryInspector(oldest)
        try await expectHistoryDay(oldestOperationDay, expenses: 0, income: oldestIncome.amount)
        try await expectHistoryDay(oldest.firstDay, expenses: 0, income: earliestIncome.amount)
        try await wait("month selection focuses the plot without exposing operation actions") {
            window.firstResponder is MoneyChartPointerInput.InputView
                && self.controls.entries["desktop.money.edit.\(oldestIncome.id.uuidString)"] == nil
                && self.controls.entries["desktop.money.edit.\(earliestIncome.id.uuidString)"] == nil
        }
        try postOnboardingKey("\u{F703}", code: 124, to: window)
        try await expect("\(history).selected-month", monthKey(gap))
        try await expectHistoryInspector(gap)
        try await wait("empty month has a status without invented date rows") {
            self.controls.frame("\(history).inspector.empty") != nil
                && self.controls.ids(withPrefix: "\(history).day.").isEmpty
        }
        try capture("desktop-money-history-empty", window: window)
        try await expectMoneyBalance("desktop", cents: originalBalance)
        try await expect("\(history).selected.expenses", MoneyAmount.format(0, locale: locale))
        try await expect("\(history).selected.income", MoneyAmount.format(0, locale: locale))
        try postOnboardingKey("\u{F702}", code: 123, to: window)
        try await expect("\(history).selected-month", monthKey(oldest))
        try await expectHistoryInspector(oldest)
        try await expectHistoryDay(oldestOperationDay, expenses: 0, income: oldestIncome.amount)
        try await expectHistoryDay(oldest.firstDay, expenses: 0, income: earliestIncome.amount)
        let focusedPlot = window.firstResponder as? MoneyChartPointerInput.InputView
        try require(focusedPlot?.focusRingType == NSFocusRingType.none, "the focused history plot has a surrounding focus ring")
        let recentIncome = MoneyAmount.format(512_000, locale: locale)
        try await expect("\(history).selected.expenses", MoneyAmount.format(0, locale: locale))
        try await expect("\(history).selected.income", recentIncome)
        try await clickMoneyHistoryMonth(at: 3.5 / 8, in: window)
        try await expect("\(history).selected-month", monthKey(middle))
        try await expectHistoryInspector(middle)
        try await expectHistoryDay(middleOperationDay, expenses: 0, income: middleTransfer.amount)
        try await expectHistoryDay(middle.firstDay, expenses: middleExpense.amount, income: middleIncome.amount + middleRefund.amount)
        try await wait("History shows the latest recorded day above the earlier day") {
            guard let latest = self.controls.frame(self.historyDayControl(middleOperationDay)),
                  let earlier = self.controls.frame(self.historyDayControl(middle.firstDay)) else { return false }
            return latest.midY < earlier.midY
        }
        try await expect("\(history).selected.expenses", MoneyAmount.format(950_000, locale: locale))
        try await expect("\(history).selected.income", MoneyAmount.format(780_000, locale: locale))
        try await verifyMoneyHistorySummary(in: window, month: middle, early: middleExpense, later: middleTransfer)
        try await captureMoneyAppearance("desktop-money-history", window: window)
        try await clickMoneyHistoryMonth(at: 0.5 / 8, in: window)
        try await expect("\(history).selected-month", monthKey(oldest))

        try await press("\(history).expenses")
        try await expect("\(history).expenses", "off")
        try await expect("\(history).income", "on")
        try await wait("expense readout is hidden when its series is off") {
            self.controls.entries["\(history).selected.expenses"] == nil
        }
        try await expect("\(history).selected.income", recentIncome)
        try await press("\(history).income")
        try await expect("\(history).income", "off")
        try await wait("both readouts are hidden and both series controls stay available") {
            self.controls.entries["\(history).selected.expenses"] == nil
                && self.controls.entries["\(history).selected.income"] == nil
                && self.controls.entries["\(history).expenses"]?.isEnabled == true
                && self.controls.entries["\(history).income"]?.isEnabled == true
        }
        try await press("\(history).expenses")
        try await expect("\(history).expenses", "on")
        try await expect("\(history).income", "off")
        try await expect("\(history).selected.expenses", MoneyAmount.format(0, locale: locale))
        try await press("\(history).income")
        try await expect("\(history).selected.income", recentIncome)

        try await clickMoneyHistoryMonth(at: 0.5 / 8, in: window)
        try await wait("clicking the selected month focuses the plot again") {
            window.firstResponder is MoneyChartPointerInput.InputView
        }
        try await expectHistoryDay(oldest.firstDay, expenses: 0, income: earliestIncome.amount)
        try capture("desktop-money-history-keyboard-focus", window: window)
        try await press("\(chart).expenses")
        try await expect("\(chart).expenses", "expenses")
        try await expect("desktop.money.period.today", MoneyPeriod.sevenDays.rawValue)
        try await expectMoneyPickerDay(oldestOperationDay, in: window, after: "switching to the bar chart")
        try await wait("selected historical day still offers its operation editing action in cash flow") {
            self.controls.entries["desktop.money.edit.\(oldestIncome.id.uuidString)"]?.isEnabled == true
        }
        try await press("\(chart).history")
        try await expect("\(history).selected-month", monthKey(oldest))
        try await expectHistoryInspector(oldest)

        try await press("\(history).range.sixMonths")
        try await expect("\(history).chart", "sixMonths")
        try await expect("\(history).first-month", monthKey(sixMonthStart))
        try await expect("\(history).selected-month", monthKey(month))
        try await expectHistoryInspector(month)
        try await expectHistoryDay(today, expenses: todayTotals.expenses, income: todayTotals.income)
        try await press("\(history).range.threeMonths")
        try await expect("\(history).chart", "threeMonths")
        try await expect("\(history).first-month", monthKey(threeMonthStart))
        try await expect("\(history).selected-month", monthKey(month))
        try await clickMoneyHistoryMonth(at: 0.5 / 3, in: window)
        try await expect("\(history).selected-month", monthKey(threeMonthStart))
        try await expectHistoryInspector(threeMonthStart)
        try await expectHistoryDay(threeMonthStart.firstDay, expenses: 210_000, income: 0)
        try await press("\(chart).expenses")
        try await expectMoneyPickerDay(threeMonthStart.firstDay, in: window, after: "returning to the day chart")
        try await press("desktop.money.day.previous")
        try await expectMoneyPickerDay(beforeShortRange.lastDay, in: window, after: "choosing a day outside the history range")
        try await press("\(chart).history")
        try await expect("\(history).chart", "all")
        try await expect("\(history).first-month", monthKey(oldest))
        try await expect("\(history).selected-month", monthKey(beforeShortRange))
        try await expectHistoryInspector(beforeShortRange)
        try await press("\(history).range.sixMonths")
        try await expect("\(history).selected-month", monthKey(beforeShortRange))
        try await press("\(history).range.all")
        try await expect("\(history).first-month", monthKey(oldest))
        try await expect("\(history).selected-month", monthKey(beforeShortRange))

        let afterBrowsingHistory = try Data(contentsOf: journal)
        try require(afterBrowsingHistory == before, "monthly history navigation rewrote the stored journal")
        let wideExpense = try MoneyOperation(kind: .expense, day: beforeShortRange.firstDay, amount: 999_999_999)
        let wideIncome = try MoneyOperation(kind: .income, day: beforeShortRange.firstDay, amount: 876_543_210)
        try await changeMoneyFixture(store.money.insert(wideExpense))
        try await changeMoneyFixture(store.money.insert(wideIncome))
        let beforeMinimumCapture = try Data(contentsOf: journal)
        let originalSize = root.bounds.size
        let originalPlot = try value(moneyHistoryPlotFrame(in: window), "standard-size history plot")
        defer { window.setContentSize(originalSize) }
        let minimum = DesktopWindowController.minimumContentSize
        window.setContentSize(minimum)
        try await wait("history plot reflows at the minimum desktop size") {
            guard let plot = self.moneyHistoryPlotFrame(in: window) else { return false }
            return root.bounds.size == minimum && plot.width < originalPlot.width
        }
        try await expectHistoryDay(beforeShortRange.firstDay, expenses: wideExpense.amount, income: wideIncome.amount)
        try requireHistoryDayInsets(beforeShortRange.firstDay)
        try await captureMoneyAppearance("desktop-money-history-wide-amounts-minimum", window: window)
        try await clickMoneyHistoryMonth(at: 7.5 / 8, in: window)
        try await expect("\(history).selected-month", monthKey(month))
        try await expectHistoryInspector(month)
        try await expectHistoryDay(today, expenses: todayTotals.expenses, income: todayTotals.income)
        try requireHistoryDayInsets(today)
        try await expectMoneyBalance("desktop", cents: originalBalance)
        try await captureWindowThemes("desktop-money-history-minimum", window: window)
        let after = try Data(contentsOf: journal)
        try require(after == beforeMinimumCapture, "minimum-size history navigation rewrote the stored journal")
        passed.append("Monthly history reads exact totals, handles empty months and independent series, follows native pointers and arrows, and reflows at minimum desktop size")
        try await verifyMoneyHistoryLastOperationDeletion(in: window, operation: middleTransfer, retained: middleExpense)
    }

    private func expectHistoryInspector(_ month: MoneyMonth) async throws {
        try await expect("desktop.money.history.inspector", "\(month.year)-\(month.month)")
        let locale = AppText.language.locale
        let monthName = MoneyOperationPresentation.monthName(month, locale: locale).capitalized(with: locale)
        try await expect("desktop.money.history.inspector.title", AppText.string("money.history.byDay", monthName))
    }

    private func historyDayControl(_ day: Day) -> String {
        "desktop.money.history.day.\(MoneyChartPoint.key(day))"
    }

    private func expectHistoryDay(_ day: Day, expenses: Int64, income: Int64) async throws {
        let date = historyDayControl(day)
        let locale = AppText.language.locale
        try await expect("\(date).spent", MoneyAmount.format(expenses, locale: locale))
        try await expect("\(date).received", MoneyAmount.format(income, locale: locale))
        try require(controls.entries[date]?.action == nil, "read-only History date exposes an action")
    }

    private func requireHistoryDayInsets(_ day: Day) throws {
        let rowID = historyDayControl(day)
        let row = try value(controls.frame(rowID), "History summary row")
        let date = try value(controls.frame("\(rowID).date"), "History date cell")
        let spent = try value(controls.frame("\(rowID).spent"), "History spending cell")
        let received = try value(controls.frame("\(rowID).received"), "History income cell")
        let cells = [date, spent, received]
        try require(cells.allSatisfy { !$0.isEmpty && row.insetBy(dx: 5, dy: 3).contains($0) },
                    "History date and amounts need inset on all sides: row \(row), cells \(cells)")
        try require(date.maxX < spent.minX && spent.maxX < received.minX,
                    "History date and amount labels overlap or touch: \(cells)")
    }

    private func verifyMoneyHistorySummary(in window: NSWindow, month: MoneyMonth, early: MoneyOperation,
                                           later: MoneyOperation) async throws {
        let earlyRow = historyDayControl(early.day)
        let laterRow = historyDayControl(later.day)
        try requireHistoryDayInsets(early.day)
        try requireHistoryDayInsets(later.day)
        let frame = try value(controls.inputFrame(earlyRow, in: window), "native History summary hit-test frame")
        let point = CGPoint(x: frame.midX, y: frame.midY)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
        let spent = MoneyAmount.format(early.amount, locale: AppText.language.locale)
        try await expect("\(earlyRow).spent", spent)
        try require(controls.ids(withPrefix: "desktop.money.edit.").isEmpty
                    && controls.ids(withPrefix: "desktop.money.delete.").isEmpty
                    && controls.ids(withPrefix: "desktop.money.history.focus-day.").isEmpty
                    && window.attachedSheet == nil,
                    "a pointer on read-only History exposes operation or disclosure actions")
        try await press("desktop.onboarding.help")
        try await wait("Help covers the inspector and leaves the monthly graph available") {
            self.controls.frame("desktop.onboarding.help.search") != nil
                && self.controls.frame("desktop.money.history.plot") != nil
        }
        try await press("desktop.onboarding.help.dismiss")
        try await expectHistoryInspector(month)
        try await expect("\(earlyRow).spent", spent)
        try await wait("closing Help restores both daily totals without adding any action") {
            self.controls.frame(laterRow) != nil && self.controls.entries[earlyRow]?.action == nil
        }
    }

    private func verifyMoneyHistoryLastOperationDeletion(in window: NSWindow, operation: MoneyOperation,
                                                         retained: MoneyOperation) async throws {
        try await clickMoneyHistoryMonth(at: 3.5 / 8, in: window)
        let month = MoneyMonth(operation.day)
        try await expectHistoryInspector(month)
        let group = historyDayControl(operation.day)
        try await press("desktop.money.chart.expenses")
        let root = try value(window.contentView, "Money root after opening cash flow")
        try await wait("ordinary cash-flow inspector has its day picker") { self.copyDatePicker(in: root) != nil }
        let picker = try value(copyDatePicker(in: root), "date picker of ordinary cash-flow inspector")
        picker.dateValue = operation.day.date(calendar: MoneyLedger.civilCalendar)
        try require(picker.sendAction(picker.action, to: picker.target), "native Money date action was not delivered")
        try await expectMoneyPickerDay(operation.day, in: window, after: "choosing a date for deletion")
        try await press("desktop.money.delete.\(operation.id.uuidString)")
        try await press("desktop.money.deletion.confirm")
        try await wait("deleting the operation in cash flow commits without changing neighboring operations") {
            self.store.money.canMutate && !self.store.money.operations.contains(operation)
                && self.store.money.operations.contains(retained)
        }
        try await press("desktop.money.chart.history")
        try await expectHistoryInspector(month)
        try await wait("deleting the only operation removes just that daily summary row") {
            self.controls.entries[group] == nil
                && self.controls.entries[self.historyDayControl(retained.day)] != nil
        }
        try await expect("desktop.money.history.selected.income", MoneyAmount.format(680_000, locale: AppText.language.locale))
        try require(MoneyMonth(retained.day) == month, "the deletion fixture must preserve a date in the same month")
        passed.append("Deleting the last operation in cash flow removes its History row, updates totals and preserves neighboring operations")
    }

    private func clickMoneyHistoryMonth(at fraction: CGFloat, in window: NSWindow) async throws {
        try await wait("the native history plot is visible in the key window") {
            self.moneyHistoryPlotFrame(in: window) != nil
        }
        let frame = try value(moneyHistoryPlotFrame(in: window), "monthly history input frame")
        let point = CGPoint(x: frame.minX + fraction * frame.width, y: frame.midY)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func moneyHistoryPlotFrame(in window: NSWindow) -> CGRect? {
        guard window.isKeyWindow, let root = window.contentView,
              let frame = controls.frame("desktop.money.history.plot"), frame.width > 100 else { return nil }
        let native = root.convert(frame, to: nil)
        let input = CGRect(x: native.minX, y: window.frame.height - native.maxY, width: native.width, height: native.height)
        return CGRect(origin: .zero, size: window.frame.size).contains(input) ? input : nil
    }

    private func expectMoneyPickerDay(_ expected: Day, in window: NSWindow, after action: String) async throws {
        let root = try value(window.contentView, "Money content after \(action)")
        let calendar = MoneyLedger.civilCalendar
        try await wait("the native Money date is \(MoneyChartPoint.key(expected)) after \(action)") {
            self.copyDatePicker(in: root).map { Day($0.dateValue, calendar: calendar) } == expected
        }
    }

    private func captureMoneyAppearance(_ name: String, window: NSWindow) async throws {
        try await captureWindowThemes(name, window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: true)
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true) }
        try await captureWindowThemes("\(name)-contrast", window: window)
    }

    private func verifyMoneyDateFocus(in window: NSWindow) async throws {
        let root = try value(window.contentView, "money desktop root")
        try await wait("native Money date picker is mounted in the daily inspector") { self.copyDatePicker(in: root) != nil }
        let picker = try value(copyDatePicker(in: root), "native money date picker")
        let calendar = MoneyLedger.civilCalendar
        let previous = try value(MoneyLedger.adjacentDay(store.today, by: -1), "previous day")
        let point = "desktop.money.chart.day.\(MoneyChartPoint.key(previous))"
        try await wait("chart point visible beside the date picker") { self.controls.frame(point) != nil }
        let dateHasFocus = { self.moneyDateFieldHasFocus(picker, in: window) }
        try require(window.makeFirstResponder(picker), "date picker does not accept keyboard focus")
        try await wait("date picker has its native field focus") { dateHasFocus() }

        let frame = try value(controls.frame(point), "chart point bounds")
        let center = root.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        let mouse = CGPoint(x: center.x, y: window.frame.height - center.y)
        try postReorderMouse(.leftMouseDown, at: mouse, in: window)
        try postReorderMouse(.leftMouseUp, at: mouse, in: window)
        try await wait("chart updates the date and ends direct date editing") {
            Day(picker.dateValue, calendar: calendar) == previous && !dateHasFocus()
        }

        try require(window.makeFirstResponder(picker), "date picker cannot be refocused after chart navigation")
        try await wait("refocused date picker is ready for keyboard input") { dateHasFocus() }
        try postOnboardingKey("\u{F701}", code: 125, to: window)
        try await wait("keyboard edits the date while its field is focused") {
            Day(picker.dateValue, calendar: calendar) < previous && dateHasFocus()
        }
        try await press("desktop.money.period.today")
        try await wait("period control ends date editing") { !dateHasFocus() }
        passed.append("Chart ends native date editing and the date field accepts keyboard input again")
    }

    private func moneyDateFieldHasFocus(_ picker: NSDatePicker, in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        return responder === picker || picker.currentEditor() === responder
            || (responder as? NSView)?.isDescendant(of: picker) == true
    }

    private func verifyMoneyEditorRecovery(in panel: NSWindow, first: MoneyOperation) async throws {
        try await press("panel.money.add")
        try await wait("second money amount field focused") { panel.firstResponder is NSTextView }
        let field = try value(panel.firstResponder as? NSTextView, "money recovery amount field")
        field.insertText("20,25", replacementRange: field.selectedRange())
        try await expect("money.editor.amount", "20,25")
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let backup = journal.deletingLastPathComponent().appendingPathComponent("money-smoke-backup.json")
        let manager = FileManager.default
        try manager.moveItem(at: journal, to: backup)
        try manager.createDirectory(at: journal, withIntermediateDirectories: false)
        try await press("money.editor.save")
        try await wait("unavailable journal exposes Retry inside the money draft") {
            self.store.money.isUnavailable && self.controls.entries["money.editor.retry"]?.isEnabled == true
        }
        try await expect("money.editor.amount", "20,25")
        try manager.removeItem(at: journal)
        try manager.moveItem(at: backup, to: journal)
        try await press("money.editor.retry")
        try await wait("money draft recovers without changing the saved journal") { self.store.money.canMutate }
        try await expect("money.editor.amount", "20,25")
        try await press("money.editor.cancel")
        try require(store.money.operations == [first], "retrying a read and canceling changed saved operations")
        passed.append("Unreadable-journal retry preserves the native draft")
    }

    private func verifyMoneyPDFChooser(report: NSWindow, desktop: NSWindow, monthDay: Day) async throws {
        let name = String(format: "Countdown-Report-%04d-%02d.pdf", monthDay.year, monthDay.month)
        try await press("money.report.save")
        try await wait("first PDF save panel attaches to report") { report.attachedSheet is NSSavePanel }
        let canceled = try value(report.attachedSheet as? NSSavePanel, "report save panel")
        try require(canceled.isSheet && canceled.nameFieldStringValue == name, "wrong month or parent for the native PDF chooser")
        canceled.cancel(nil)
        try await wait("cancel keeps report and month") {
            report.attachedSheet == nil && desktop.attachedSheet === report
                && self.controls.entries["money.report.save"]?.isEnabled == true
        }
        try await press("money.report.save")
        try await wait("PDF save panel reopens") { report.attachedSheet is NSSavePanel }
        let dialog = try value(report.attachedSheet as? NSSavePanel, "reopened report save panel")
        try require(dialog.nameFieldStringValue == name, "cancel changed the report month")
        dialog.cancel(nil)
        try await wait("native chooser releases report controls") {
            report.attachedSheet == nil && self.controls.entries["money.report.cancel"]?.isEnabled == true
        }
        try await press("money.report.cancel")
        try await wait("report closes and releases editor") {
            desktop.attachedSheet == nil && !self.editorSession.hasActiveEditor
        }
    }

    private func clickMoneyTrash(_ id: UUID, in panel: NSWindow) async throws {
        let control = "panel.money.delete.\(id.uuidString)"
        try await wait("visible mini trash target in the native panel") {
            guard panel.isKeyWindow, self.store.money.canMutate, !self.editorSession.hasActiveEditor,
                  let frame = self.controls.inputFrame(control, in: panel) else { return false }
            return CGRect(origin: .zero, size: panel.frame.size).contains(frame)
        }
        let frame = try value(controls.inputFrame(control, in: panel), "mini money trash frame")
        try require(frame.width >= 27 && frame.height >= 27, "mini money trash hit area shrank")
        let point = CGPoint(x: frame.midX, y: frame.midY)
        try postReorderMouse(.leftMouseDown, at: point, in: panel)
        try postReorderMouse(.leftMouseUp, at: point, in: panel)
    }

    private func verifyMoneyHandoffDuringSettings(desktop: NSWindow, panel: NSWindow) async throws {
        try await press("desktop.settings")
        try await wait("settings sheet opens") { desktop.attachedSheet?.isVisible == true }
        showPanel()
        try await wait("mini-panel retains Money with desktop settings open") {
            panel.isKeyWindow && self.controls.value("panel.section") == "money"
        }
        try await press("desktop.open")
        try await wait("desktop settings resumes before pending Money handoff") { desktop.attachedSheet?.isKeyWindow == true }
        try await press("settings.close")
        try await wait("pending handoff applies after settings closes") {
            desktop.attachedSheet == nil && self.controls.value("desktop.section") == "money"
        }
    }

    private func verifyRecords() async throws {
        try await wait("isolated records and events loaded") { !self.store.isLoading && !self.store.isLoadingRecords }
        try require(store.active.isEmpty && store.records.isEmpty, "records scenario requires an empty isolated profile")
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        visualEnvironment.colorSchemeOverride = .dark
        captureFixture = ["scenario": "records", "data": "Synthetic records and dated event in isolated Application Support"]
        defer { captureFixture = nil }

        showDesktop()
        let desktop = try value(desktopWindow(), "records desktop")
        desktop.setContentSize(NSSize(width: 1120, height: 720))
        try await wait("records desktop key") { desktop.isVisible && desktop.isKeyWindow }
        try await press("desktop.section.records")
        try await wait("empty desktop records") { self.controls.frame("desktop.record.empty") != nil }
        try capture("desktop-records-empty-dark", window: desktop)

        try await wait("status item available") { self.statusButton()?.window?.screen != nil }
        try await press("desktop.panel")
        let panel = try value(panelWindow(), "records mini-panel")
        try await wait("empty mini-panel key") { panel.isVisible && panel.isKeyWindow }
        try await wait("existing mini-panel empty events") { self.controls.entries["event.empty.today"]?.isEnabled == true }
        try await press("panel.section.records")
        try await wait("mini-panel empty record action") { self.controls.entries["panel.record.create"]?.isEnabled == true }
        try capture("mini-records-empty-dark", window: panel)
        showDesktop()
        try await wait("desktop restored with selected section") {
            desktop.isKeyWindow && self.controls.value("desktop.section") == "records"
        }

        try await press("desktop.record.empty.create")
        try await wait("record editor title in native sheet") {
            desktop.attachedSheet?.isKeyWindow == true && self.controls.frame("editor.title") != nil
        }
        try require(controls.entries["editor.date"] == nil, "a record editor must not register a date field")
        try await replaceFocusedText(control: "editor.title", text: "Дом")
        try await press("editor.note")
        try await wait("native record description receives focus") {
            (desktop.attachedSheet?.firstResponder as? NoteTextView)?.isEditable == true
        }
        let description = try value(desktop.attachedSheet?.firstResponder as? NoteTextView, "native record description")
        let descriptionText = "Размеры, артикулы и мелкий ремонт."
        description.insertText(descriptionText, replacementRange: description.selectedRange())
        try await expect("editor.note", descriptionText)
        try await press("editor.save")
        try await wait("record saved from desktop editor") { self.store.records.first?.title == "Дом" && desktop.attachedSheet == nil }
        try require(store.active.isEmpty, "creating a record must leave the calendar empty")

        let task = try Subtask(text: "Найти подушку сиденья Mazda")
        let secondTask = try Subtask(text: "Проверить состояние зимних щёток")
        let completed = try Subtask(text: "Сохранить заказ-наряд", isCompleted: true)
        let link = EventLink(name: "Каталог запчастей", address: "https://example.com/parts")
        let draftID = UUID()
        let draftOpened = await store.beginRecordAttachmentDraft(draftID)
        try require(draftOpened, "cannot prepare a record attachment draft")
        let content = TextAttachment(name: "Артикулы.txt", text: "Демонстрационный список артикулов")
        let file = try value(await store.createTextAttachment(content, draftID: draftID), "record text attachment")
        let record = UndatedRecord(title: "Машина", note: "Артикулы, документы и список дел на следующее ТО.",
                                   subtasks: [task, secondTask, completed], attachments: [file], links: [link])
        let saved = await store.saveRecord(record)
        await store.discardAttachmentDraft(draftID)
        try require(saved, "cannot seed the car record")
        let event = Countdown(title: "Осмотр Mazda", date: Day(store.tomorrow), emoji: "")
        let eventSaved = await store.save(event, primary: false)
        try require(eventSaved, "cannot seed a dated event for scoped search")
        try require(store.records.map(\.title) == ["Машина", "Дом"], "new records must appear first")
        try await press("desktop.record.\(record.id.uuidString)")
        try await wait("car in desktop inspector") { self.controls.frame("desktop.record.detail.\(record.id.uuidString)") != nil }
        let house = try value(store.records.last, "second record grid fixture")
        let carCard = "desktop.record.presentation.\(record.id.uuidString)"
        let houseCard = "desktop.record.presentation.\(house.id.uuidString)"
        try await wait("record card bounds render") {
            self.controls.frame(carCard) != nil && self.controls.frame(houseCard) != nil
        }
        let carFrame = try value(controls.frame(carCard), "car card bounds")
        let houseFrame = try value(controls.frame(houseCard), "house card bounds")
        try require(abs(carFrame.minY - houseFrame.minY) < 1 && carFrame.midX < houseFrame.midX
                    && abs(carFrame.width - houseFrame.width) < 1 && abs(carFrame.height - houseFrame.height) < 1,
                    "record cards with different content must fill the same grid row: \(carFrame), \(houseFrame)")
        try await captureWindowThemes("desktop-records", window: desktop)
        try await captureRecordsContrast("desktop-records", window: desktop)

        try await verifyCollectionResize(in: desktop, section: "records", card: carCard, neighbor: houseCard)
        try await verifyScopedRecordSearch(recordID: record.id, eventID: event.id)

        visualEnvironment.colorSchemeOverride = .light
        try await wait("status item available") { self.statusButton()?.window?.screen != nil }
        try await press("desktop.panel")
        try await wait("records mini-panel key") { panel.isVisible && panel.isKeyWindow }
        try await press("panel.section.events")
        try await expect("header.active-count", eventCountLabel(1))
        try await wait("event header create button") { self.controls.entries["event.add"]?.isEnabled == true }
        let eventCreateFrame = try value(controls.frame("event.add"), "event header create button frame")
        let eventCountFrame = try value(controls.frame("header.active-count"), "event count frame")
        let dateFrame = try value(controls.frame("header.today"), "shared date frame")
        let selectorFrame = try value(controls.frame("panel.section"), "mini section selector frame")
        try require(dateFrame.maxX < selectorFrame.minX && abs(dateFrame.midY - selectorFrame.midY) < 2
                    && dateFrame.maxY < eventCountFrame.minY && abs(eventCountFrame.midY - eventCreateFrame.midY) < 2,
                    "the date and selector must sit above the single event count and actions row")
        try capture("mini-events-light", window: panel)
        try await press("panel.section.records")
        try await wait("car in mini-panel") { self.controls.frame("panel.record.card.\(record.id.uuidString)") != nil }
        try await expect("panel.records.count", recordCountLabel(2))
        try await wait("record header exposes only its creation action") {
            self.controls.entries["panel.record.create"]?.isEnabled == true
                && self.controls.entries["day.add"]?.isEnabled != true
                && self.controls.entries["event.add"]?.isEnabled != true
        }
        let recordCreateFrame = try value(controls.frame("panel.record.create"), "record header create button frame")
        let recordCountFrame = try value(controls.frame("panel.records.count"), "record count frame")
        try require(abs(eventCountFrame.minX - recordCountFrame.minX) < 1
                    && abs(eventCountFrame.midY - recordCountFrame.midY) < 1
                    && eventCountFrame.height == recordCountFrame.height
                    && controls.frame("header.today") == dateFrame && controls.frame("panel.section") == selectorFrame,
                    "switching sections moved the date, selector or count heading")
        try require(abs(eventCreateFrame.minX - recordCreateFrame.minX) < 1
                    && abs(eventCreateFrame.minY - recordCreateFrame.minY) < 1
                    && eventCreateFrame.size == recordCreateFrame.size,
                    "mini-panel create button moved from \(eventCreateFrame) to \(recordCreateFrame)")
        try await captureWindowThemes("mini-records", window: panel)
        try await captureRecordsContrast("mini-records", window: panel)
        try await press("panel.record.create")
        try await expect("editor.title", "")
        try require(controls.entries["editor.date"] == nil, "mini-panel header must open the undated editor")
        try await press("editor.cancel")
        try await wait("mini-panel creation cancellation") { !self.editorSession.hasActiveEditor }
        try await press("subtask.toggle.\(task.id.uuidString)")
        try await wait("record completion propagated to the shared store") {
            self.store.records.first?.subtasks.first(where: { $0.id == task.id })?.isCompleted == true
        }
        try require(store.records.map(\.id).first == record.id, "completing a subtask must not move its record")
        try await press("panel.record.edit.\(record.id.uuidString)")
        try await expect("editor.title", "Машина")
        try require(controls.entries["editor.date"] == nil, "the mini-panel record editor must not register a date field")
        try await press("editor.cancel")
        try await press("panel.section.events")
        try await expect("event.title.\(event.id.uuidString)", event.title)
        passed.append("Native record creation, aligned mini headers, stable record grid, scoped search, checklist and dated event navigation")
        try await verifySavedMaterialParity(desktop: desktop, panel: panel, eventID: event.id, recordID: record.id)
        passed.append("Stable event grid during resize; events and records accept file, link and text via desktop cards/details and mini cards")
        try await verifyRecordChecklistDrag(record, first: task, second: secondTask, desktop: desktop, panel: panel)
        passed.append("Record checklist drag commits and reopens in the other surface in both directions")
        try await verifyRecordLinkLimit(record.id)
        passed.append("An extra link dropped on a full record is rejected without a durable change")
        try await verifyLiveRecordOrder(desktop: desktop, panel: panel)
        passed.append("Record neighbors open a slot before mouse-up in grid, feed and mini-panel; dropping outside restores the saved order")

        try await press("panel.record.create")
        try await verifyRecordTextLimits(in: panel, surface: "mini")
        showDesktop()
        try await wait("desktop records ready for the text limit check") { desktop.isKeyWindow }
        try await press("desktop.record.create")
        try await wait("desktop record text limit sheet") { desktop.attachedSheet?.isKeyWindow == true }
        let sheet = try value(desktop.attachedSheet, "desktop record text limit sheet")
        try await verifyRecordTextLimits(in: sheet, surface: "desktop")
    }

    private func verifyRecordTextLimits(in window: NSWindow, surface: String) async throws {
        let title = "Проверка описания — \(surface)"
        let fixture = "Сверить размеры деталей, записать артикулы и приложить фотографии. "
        let note = String(String(repeating: fixture, count: 10).prefix(499)) + "."
        let task = String(String(repeating: fixture, count: 3).prefix(149)) + "."
        try await expect("editor.note.count", "0/500")
        try capture("\(surface)-record-editor-empty", window: window)
        try await replaceFocusedText(control: "editor.title", text: title, inputWindow: window)
        try await press("editor.note")
        try await wait("native \(surface) record description focus") { window.firstResponder is NoteTextView }
        let description = try value(window.firstResponder as? NoteTextView, "native record description")
        description.insertText(note + "!", replacementRange: description.selectedRange())
        try await expect("editor.note", note + "!")
        try await expect("editor.note.count", "501/500")
        try await wait("501 description characters disable Save") { self.controls.entries["editor.save"]?.isEnabled == false }
        try capture("\(surface)-record-editor-description-over-limit", window: window)
        description.selectAll(nil)
        description.insertText(note, replacementRange: description.selectedRange())
        try await expect("editor.note.count", "500/500")
        try await wait("500 description characters enable Save") { self.controls.entries["editor.save"]?.isEnabled == true }

        try await replaceFocusedText(control: "editor.title", text: title, inputWindow: window)
        let titleField = try value((window.firstResponder as? NSTextView)?.delegate, "native record title field")
        try await press("editor.subtask.add")
        let prefix = "editor.subtask."
        func taskInputs() -> [String] {
            controls.ids(withPrefix: prefix).filter { UUID(uuidString: String($0.dropFirst(prefix.count))) != nil }
        }
        try await wait("new native subtask field receives focus") {
            let editor = window.firstResponder as? NSTextView
            return editor?.isFieldEditor == true && editor?.delegate !== titleField && taskInputs().count == 1
        }
        let taskInput = try value(taskInputs().first, "new subtask input")
        let taskEditor = try value(window.firstResponder as? NSTextView, "native subtask field editor")
        let taskID = taskInput.dropFirst(prefix.count)
        let taskCount = "editor.subtask.count.\(taskID)"
        try await expect(taskCount, "0/150")
        taskEditor.insertText(task + "!", replacementRange: taskEditor.selectedRange())
        try await expect(taskInput, task + "!")
        try await expect(taskCount, "151/150")
        try await wait("151 subtask characters disable Save") { self.controls.entries["editor.save"]?.isEnabled == false }
        try capture("\(surface)-record-editor-subtask-over-limit", window: window)
        taskEditor.selectAll(nil)
        taskEditor.insertText(task, replacementRange: taskEditor.selectedRange())
        try await expect(taskInput, task)
        try await expect(taskCount, "150/150")
        try await wait("150 subtask characters enable Save") { self.controls.entries["editor.save"]?.isEnabled == true }
        try capture("\(surface)-record-editor-limits", window: window)
        try await press("editor.save")
        try await wait("\(surface) record saved at both limits") {
            !self.editorSession.hasActiveEditor && self.store.records.first?.title == title
        }
        let durable = try await CountdownRepository(fileURL: configuration.dataURL).loadRecords()
        try require(durable.first?.title == title && durable.first?.note == note
                    && durable.first?.subtasks.map(\.text) == [task], "The complete record must persist at both limits")
        passed.append("\(surface) record editor counts, rejects 501/151 without truncation, and saves all 500/150 characters")
    }

    private func verifyLiveRecordOrder(desktop: NSWindow, panel: NSWindow) async throws {
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true) }
        store.error = nil
        let calendarBytes = try Data(contentsOf: configuration.dataURL)
        let repository = CountdownRepository(fileURL: configuration.dataURL)
        let added = [
            UndatedRecord(title: "Книги"),
            UndatedRecord(title: "Мастерская", note: "Снять размеры деталей и записать всё необходимое для следующей поездки."),
            UndatedRecord(title: "Покупки", note: "Купить всё по списку для поездки.",
                          subtasks: [try Subtask(text: "Проверить список"), try Subtask(text: "Взять сумку")])
        ]
        for record in added {
            let saved = await store.saveRecord(record)
            try require(saved, "could not seed record card reorder fixture")
        }
        let baseline = store.records
        let source = try value(baseline.last, "record in a later grid row")
        let target = try value(baseline.first, "first record card")
        let moved = [source] + baseline.dropLast()
        showDesktop()
        let desktopPrefix = "desktop.record."
        try await wait("record grid ready across rows") {
            guard desktop.isKeyWindow, NSApp.isActive, self.controls.value("desktop.mode") == "collection",
                  let a = self.controls.inputFrame(desktopPrefix + source.id.uuidString, in: desktop),
                  let b = self.controls.inputFrame(desktopPrefix + target.id.uuidString, in: desktop) else { return false }
            return a.minY > b.minY
        }
        try await dragRecordCard(source, over: target, prefix: desktopPrefix, in: desktop, probe: .grid)
        try await wait("grid drop saves the preview order") { self.store.records == moved && !self.store.hasPendingPersistence }
        try await verifyDurableRecordOrder(moved, calendarBytes: calendarBytes, repository: repository)
        try await dragRecordCard(source, over: target, prefix: desktopPrefix, in: desktop, probe: .gridGutter)
        try await verifyDurableRecordOrder(moved, calendarBytes: calendarBytes, repository: repository)

        try await press("desktop.mode")
        try await wait("record feed ready") {
            guard self.controls.value("desktop.mode") == "feed", let viewport = self.controls.frame("desktop.record.browser"),
                  let a = self.controls.inputFrame(desktopPrefix + source.id.uuidString, in: desktop),
                  let b = self.controls.inputFrame(desktopPrefix + target.id.uuidString, in: desktop) else { return false }
            return abs(a.width - (viewport.width - 48)) < 1 && abs(b.width - a.width) < 1 && b.minY > a.minY
        }
        try await dragRecordCard(source, over: target, prefix: desktopPrefix, in: desktop, probe: .feedOutside)
        try await verifyDurableRecordOrder(moved, calendarBytes: calendarBytes, repository: repository)

        try await press("desktop.panel")
        try await expect("panel.section", "records")
        try await dragRecordCard(target, over: source, prefix: "panel.record.card.", in: panel, probe: .miniExpandedGap)
        let miniOrder = [target, source] + Array(moved.dropFirst(2))
        try await wait("mini drop saves the preview order") { self.store.records == miniOrder && !self.store.hasPendingPersistence }
        try await verifyDurableRecordOrder(miniOrder, calendarBytes: calendarBytes, repository: repository)
        try await dragRecordCard(source, over: target, prefix: "panel.record.card.", in: panel, probe: .miniApproachAndReturn)
        try await verifyDurableRecordOrder(miniOrder, calendarBytes: calendarBytes, repository: repository)
        try await dragRecordCard(source, over: target, prefix: "panel.record.card.", in: panel, probe: .miniShortDrop)
        try await wait("short record commits while pointer stays in original tall target") {
            self.store.records == moved && !self.store.hasPendingPersistence
        }
        try await verifyDurableRecordOrder(moved, calendarBytes: calendarBytes, repository: repository)
    }

    private enum RecordDragProbe: String {
        case grid = "desktop-record-grid-drag"
        case gridGutter = "desktop-record-grid-gutter"
        case feedOutside = "desktop-record-feed-drag"
        case miniExpandedGap = "mini-record-list-drag"
        case miniApproachAndReturn = "mini-record-list-return"
        case miniShortDrop = "mini-record-list-short-card"
    }

    private func dragRecordCard(_ source: UndatedRecord, over target: UndatedRecord, prefix: String,
                                in window: NSWindow, probe: RecordDragProbe) async throws {
        let sample = probe.rawValue
        let sourceID = prefix + source.id.uuidString
        let targetID = prefix + target.id.uuidString
        let (sourceFrame, targetFrame) = try await settledRecordInputFrames(sourceID, targetID, in: window)
        let from = prefix == "panel.record.card."
            ? CGPoint(x: sourceFrame.minX + 40, y: sourceFrame.minY + 18)
            : CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)
        let targetNearBottom = probe == .miniShortDrop || probe == .miniApproachAndReturn
        let to = CGPoint(x: targetFrame.midX, y: targetNearBottom ? targetFrame.maxY - 36 : targetFrame.midY)
        let allowsHorizontalTravel = probe == .grid || probe == .gridGutter
        let expectedLiftX = allowsHorizontalTravel ? sourceFrame.minX + (to.x - from.x) : sourceFrame.minX
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let baseline = try Data(contentsOf: recordsURL)
        try await beginReorderMouse(at: from, in: window)
        var release = probe == .feedOutside ? CGPoint(x: 12, y: 12) : to
        do {
            try postReorderMouse(.leftMouseDragged, at: to, in: window)
            try await wait("record neighbor vacates its slot before mouse-up (\(sample))") {
                guard let neighbor = self.controls.inputFrame(targetID, in: window),
                      let lifted = self.controls.inputFrame(sourceID, in: window) else { return false }
                return hypot(neighbor.minX - targetFrame.minX, neighbor.minY - targetFrame.minY) > 18
                    && abs(lifted.minX - expectedLiftX) < 3
                    && abs(lifted.minY - sourceFrame.minY - (to.y - from.y)) < 3
            }
            let whileDragging = try Data(contentsOf: recordsURL)
            try require(whileDragging == baseline, "record hover wrote the preview order")
            if probe == .grid { try capture("\(sample)-transition", window: window) }
            if probe == .miniExpandedGap {
                let gapID = "panel.record.order-gap"
                try await wait("the gap reaches the lifted record's height") {
                    guard let gap = self.controls.inputFrame(gapID, in: window) else { return false }
                    return abs(gap.height - sourceFrame.height) < 1 && abs(gap.minY - targetFrame.minY) < 1
                }
                let gapFrame = try value(controls.inputFrame(gapID, in: window), "rendered record destination gap")
                release = CGPoint(x: gapFrame.midX, y: gapFrame.maxY - 8)
                try require(gapFrame.contains(release) && !targetFrame.contains(release),
                            "the uneven-card test must release inside the displayed gap beyond the old hit area")
                try postReorderMouse(.leftMouseDragged, at: release, in: window)
                try await wait("the displayed gap stays open as the pointer crosses it") {
                    guard let gap = self.controls.inputFrame(gapID, in: window),
                          let neighbor = self.controls.inputFrame(targetID, in: window) else { return false }
                    return gap.contains(release) && hypot(neighbor.minX - targetFrame.minX, neighbor.minY - targetFrame.minY) > 18
                }
            }
            // Sample the open slot after the layout animation, with the mouse still down.
            try await Task.sleep(nanoseconds: 170_000_000)
            try capture(sample, window: window)
            if probe == .gridGutter {
                let gap = try value(controls.inputFrame("desktop.record.order-gap", in: window), "right grid gap")
                let neighbor = try value(controls.inputFrame(targetID, in: window), "left grid record")
                let top = max(gap.minY, neighbor.minY)
                let bottom = min(gap.maxY, neighbor.maxY)
                try require(gap.minX > neighbor.maxX && bottom > top, "expected space between grid slots")
                release = CGPoint(x: (gap.minX + neighbor.maxX) / 2, y: (top + bottom) / 2)
                try postReorderMouse(.leftMouseDragged, at: release, in: window)
            }
            if probe == .miniApproachAndReturn {
                let displaced = try value(controls.inputFrame(targetID, in: window), "displaced tall record")
                let towardGap = CGPoint(x: to.x, y: to.y - 24)
                try require(displaced.contains(towardGap), "forward motion must still be below the gap")
                try postReorderMouse(.leftMouseDragged, at: towardGap, in: window)
                try await wait("the gap stays open while the pointer approaches it") {
                    guard let lifted = self.controls.inputFrame(sourceID, in: window),
                          let neighbor = self.controls.inputFrame(targetID, in: window) else { return false }
                    return abs(lifted.minY - sourceFrame.minY - (towardGap.y - from.y)) < 3
                        && abs(neighbor.minY - displaced.minY) < 1
                }
                release = CGPoint(x: to.x, y: to.y + 24)
                try require(targetFrame.contains(release) && displaced.contains(release),
                            "reverse direction must cross the old target area into the visible displaced record")
                try postReorderMouse(.leftMouseDragged, at: release, in: window)
                try await wait("reverse motion restores the slot before mouse-up") {
                    guard let neighbor = self.controls.inputFrame(targetID, in: window) else { return false }
                    return abs(neighbor.minY - targetFrame.minY) < 1
                }
            }
        } catch {
            let sourceAfter = controls.inputFrame(sourceID, in: window)
            let neighborAfter = controls.inputFrame(targetID, in: window)
            try? capture("\(sample)-failure", window: window)
            try? postReorderMouse(.leftMouseUp, at: .zero, in: window)
            throw Failure("\(error.localizedDescription); source \(sourceFrame) → \(String(describing: sourceAfter)), "
                          + "neighbor \(targetFrame) → \(String(describing: neighborAfter)), pointer \(from) → \(to)")
        }
        if probe == .feedOutside { try postReorderMouse(.leftMouseDragged, at: release, in: window) }
        try postReorderMouse(.leftMouseUp, at: release, in: window)
        if probe == .feedOutside || probe == .gridGutter || probe == .miniApproachAndReturn {
            try await wait("canceled record drag restores the original positions") {
                guard let neighbor = self.controls.inputFrame(targetID, in: window),
                      let restored = self.controls.inputFrame(sourceID, in: window) else { return false }
                return hypot(neighbor.minX - targetFrame.minX, neighbor.minY - targetFrame.minY) < 1
                    && hypot(restored.minX - sourceFrame.minX, restored.minY - sourceFrame.minY) < 1
                    && !self.store.hasPendingPersistence
            }
            let afterCancel = try Data(contentsOf: recordsURL)
            try require(afterCancel == baseline, "outside release changed record bytes")
        }
    }

    private func settledRecordInputFrames(_ sourceID: String, _ targetID: String, in window: NSWindow) async throws -> (CGRect, CGRect) {
        var previous = try await reorderInputFrames(sourceID, targetID, in: window)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await wait("record frames have settled before the next pointer gesture") {
            guard let source = self.controls.inputFrame(sourceID, in: window),
                  let target = self.controls.inputFrame(targetID, in: window) else { return false }
            if source == previous.0 && target == previous.1 { return true }
            previous = (source, target)
            return false
        }
        return previous
    }

    private func verifyRecordChecklistDrag(_ record: UndatedRecord, first: Subtask, second: Subtask,
                                           desktop: NSWindow, panel: NSWindow) async throws {
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let calendarBytes = try Data(contentsOf: configuration.dataURL)
        let firstControl = "subtask.toggle.\(first.id)"
        try await expect("panel.section", "records")
        try await press(firstControl)
        try await expect(firstControl, "active")
        try await wait("mini record checklist ready for drag") {
            panel.isKeyWindow && !self.store.hasPendingPersistence
                && self.controls.frame("subtask.toggle.\(second.id)") != nil
        }
        let repository = CountdownRepository(fileURL: configuration.dataURL)
        let baseline = try await repository.loadRecords()
        let ownerIndex = try value(baseline.firstIndex { $0.id == record.id }, "durable reorder target")
        try await dragSavedSubtask(second, before: first, window: panel, scope: "", snapshotURL: recordsURL)
        try await wait("mini reorder commits to record") {
            !self.store.hasPendingPersistence
                && self.store.records.first(where: { $0.id == record.id })?.subtasks.first?.id == second.id
        }
        var reordered = baseline
        reordered[ownerIndex].subtasks.swapAt(0, 1)
        try await verifyDurableRecordOrder(reordered, calendarBytes: calendarBytes, repository: repository)
        showDesktop()
        try await wait("desktop reflects mini record reorder") {
            guard desktop.isKeyWindow, self.controls.value("desktop.section") == "records",
                  let earlier = self.controls.frame("desktop.record.subtask.toggle.\(second.id)"),
                  let later = self.controls.frame("desktop.record.subtask.toggle.\(first.id)") else { return false }
            return earlier.minY < later.minY
        }
        try await dragSavedSubtask(first, before: second, window: desktop, scope: "desktop.record.", snapshotURL: recordsURL)
        try await wait("desktop reorder commits to record") {
            !self.store.hasPendingPersistence
                && self.store.records.first(where: { $0.id == record.id })?.subtasks == record.subtasks
        }
        try await verifyDurableRecordOrder(baseline, calendarBytes: calendarBytes, repository: repository)
        try await press("desktop.panel")
        try await wait("mini reflects desktop record reorder") {
            guard panel.isKeyWindow, self.controls.value("panel.section") == "records",
                  let earlier = self.controls.frame(firstControl),
                  let later = self.controls.frame("subtask.toggle.\(second.id)") else { return false }
            return earlier.minY < later.minY
        }
    }

    private func verifyDurableRecordOrder(_ expected: [UndatedRecord], calendarBytes: Data,
                                          repository: CountdownRepository) async throws {
        let durable = try await repository.loadRecords()
        let calendarAfter = try Data(contentsOf: configuration.dataURL)
        try require(durable == expected && calendarAfter == calendarBytes,
                    "record reorder failed to persist exactly or changed another record or the calendar")
    }

    private func verifySavedMaterialParity(desktop: NSWindow, panel: NSWindow, eventID: UUID, recordID: UUID) async throws {
        let repository = CountdownRepository(fileURL: configuration.dataURL)
        let alternateEvent = Countdown(title: "Другое событие", date: Day(store.tomorrow), emoji: "")
        let alternateRecord = try value(store.records.first { $0.id != recordID }, "neighbor record")
        let saved = await store.save(alternateEvent, primary: false)
        try require(saved, "could not seed an unselected drop target neighbor")
        let owners: [(section: String, id: SavedMaterialOwnerID, neighbor: UUID)] = [
            ("events", .event(eventID), alternateEvent.id), ("records", .record(recordID), alternateRecord.id)
        ]
        showDesktop()
        try await wait("material parity desktop is active") { desktop.isVisible && desktop.isKeyWindow }
        for (section, owner, neighbor) in owners {
            try await press("desktop.section.\(section)")
            try await expect("desktop.section", section)
            if owner.collection == .events {
                try await verifyCollectionResize(in: desktop, section: section,
                                                 card: "desktop.presentation.\(owner.id)", neighbor: "desktop.presentation.\(neighbor)")
            }
            let cardPrefix = owner.collection == .events ? "desktop.event." : "desktop.record."
            try await press(cardPrefix + neighbor.uuidString)
            try await expect("desktop.inspector", neighbor.uuidString)
            try await verifySavedMaterialDrop(on: "desktop.card", section: section, owner: owner,
                                              repository: repository, unchangedSelection: neighbor)
            // Opening the desktop text composer focuses its saved owner.
            try await expect("desktop.inspector", owner.id.uuidString)
            try await verifySavedMaterialDrop(on: "desktop.detail", section: section, owner: owner, repository: repository)
        }
        try await press("desktop.panel")
        try await wait("material parity panel is active") { panel.isVisible && panel.isKeyWindow }
        for (section, owner, _) in owners {
            try await press("panel.section.\(section)")
            try await expect("panel.section", section)
            try await verifySavedMaterialDrop(on: "panel.card", section: section, owner: owner, repository: repository)
        }
    }

    private func verifySavedMaterialDrop(on surface: String, section: String, owner: SavedMaterialOwnerID,
                                         repository: CountdownRepository, unchangedSelection: UUID? = nil) async throws {
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let otherURL = owner.collection == .events ? recordsURL : configuration.dataURL
        let otherBytes = try Data(contentsOf: otherURL)
        let siblings = try await savedMaterialSiblings(owner, repository: repository)
        let target = "materials.drop.\(surface).\(section).\(owner.id)"
        let name = "\(section)-\(surface.replacingOccurrences(of: ".", with: "-"))"
        let fileURL = configuration.homeURL.appendingPathComponent("\(name).txt")
        let bytes = Data("Synthetic \(name) bytes\n".utf8)
        try bytes.write(to: fileURL)
        let link = "https://example.com/\(name)"
        let fileProvider = NSItemProvider(item: fileURL as NSURL, typeIdentifier: UTType.fileURL.identifier)
        let bookmarkType = try value(webURLsWithTitlesType, "WebKit bookmark pasteboard type")
        let bookmarkTitle = "Bookmark \(name)"
        let bookmarkData = try PropertyListSerialization.data(
            fromPropertyList: [[link], [bookmarkTitle]], format: .binary, options: 0
        )
        let linkProvider = NSItemProvider()
        linkProvider.registerDataRepresentation(forTypeIdentifier: bookmarkType.identifier, visibility: .all) { complete in
            complete(bookmarkData, nil)
            return nil
        }
        try await wait("material target \(target) is ready") {
            self.controls.entries[target]?.isEnabled == true && self.controls.entries[target]?.drop != nil
        }
        try require(controls.drop([fileProvider, linkProvider], on: target), "\(target) rejected a file/link drop")
        try await wait("\(target) file/link drop commits") {
            guard !self.store.hasPendingPersistence, let saved = self.store.savedMaterialOwner(owner) else { return false }
            return saved.attachments.contains { $0.name == fileURL.lastPathComponent }
                && saved.links.contains { $0.address == link && $0.name == bookmarkTitle }
        }
        if let unchangedSelection {
            try await expect("desktop.inspector", unchangedSelection.uuidString)
        }
        let originalFile = (fileURL.lastPathComponent, bytes)
        let untouched = (url: otherURL, bytes: otherBytes, siblings: siblings)
        try await verifyDurableMaterialDrop(owner, repository: repository, link: link, files: [originalFile], untouched: untouched)
        let sourceAfterFile = try Data(contentsOf: fileURL)
        try require(sourceAfterFile == bytes, "\(target) changed the original file")

        let title = "Text \(name)"
        let fragment = title + "\n\nТекст с переносом\n"
        let text = NSItemProvider(item: fragment as NSString, typeIdentifier: UTType.utf8PlainText.identifier)
        try await wait("material target \(target) is ready after saving") {
            self.controls.entries[target]?.isEnabled == true
        }
        try require(controls.drop([text], on: target), "\(target) rejected a plain-text drop")
        try await expect("materials.text.content", fragment)
        try await press("materials.text.create")
        let textName = TextAttachment(text: fragment).filename
        try await wait("\(target) text composer saves and closes") {
            !self.store.hasPendingPersistence && !self.editorSession.hasActiveEditor
                && self.store.savedMaterialOwner(owner)?.attachments.contains { $0.name == textName } == true
        }
        let files = [originalFile, (textName, Data(fragment.utf8))]
        try await verifyDurableMaterialDrop(owner, repository: repository, link: link, files: files, untouched: untouched)
        let sourceAfterText = try Data(contentsOf: fileURL)
        try require(sourceAfterText == bytes, "\(target) changed the original file")
    }

    private func verifyDurableMaterialDrop(_ owner: SavedMaterialOwnerID, repository: CountdownRepository,
                                           link: String, files: [(String, Data)],
                                           untouched: (url: URL, bytes: Data, siblings: Data)) async throws {
        let saved: SavedMaterialOwner?
        switch owner {
        case let .event(id):
            saved = try await repository.load().items.first { $0.id == id }.map(SavedMaterialOwner.init)
        case let .record(id):
            saved = try await repository.loadRecords().first { $0.id == id }.map(SavedMaterialOwner.init)
        }
        let durable = try value(saved, "durable material owner \(owner)")
        try require(durable.links.contains { $0.address == link }, "\(owner) lost the durable link")
        for (fileName, expected) in files {
            let attachment = try value(durable.attachments.first { $0.name == fileName }, "\(owner) durable attachment \(fileName)")
            let owned = try await repository.attachmentURL(for: attachment, in: owner.collection)
            let savedBytes = try Data(contentsOf: owned)
            try require(savedBytes == expected, "\(owner) persisted different attachment bytes")
        }
        let otherSavedBytes = try Data(contentsOf: untouched.url)
        let savedSiblings = try await savedMaterialSiblings(owner, repository: repository)
        try require(otherSavedBytes == untouched.bytes && savedSiblings == untouched.siblings,
                    "drop on \(owner) changed a neighboring item or the other collection")
    }

    private func savedMaterialSiblings(_ owner: SavedMaterialOwnerID, repository: CountdownRepository) async throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        switch owner {
        case let .event(id):
            let events = try await repository.load().items
            return try encoder.encode(events.filter { $0.id != id })
        case let .record(id):
            let records = try await repository.loadRecords()
            return try encoder.encode(records.filter { $0.id != id })
        }
    }

    private func verifyRecordLinkLimit(_ recordID: UUID) async throws {
        var record = try value(store.records.first { $0.id == recordID }, "record link limit fixture")
        record.links = (0..<store.limits.linksPerItem).map { EventLink(address: "https://example.com/existing/\($0)") }
        let saved = await store.saveRecord(record, requireExisting: true)
        try require(saved, "could not seed the record link limit")
        let recordURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let before = try Data(contentsOf: recordURL)
        let target = "materials.drop.panel.card.records.\(recordID)"
        let url = try value(URL(string: "https://example.com/overflow"), "overflow link")
        let provider = NSItemProvider(item: url as NSURL, typeIdentifier: UTType.url.identifier)
        try await wait("record link-limit target is ready") { self.controls.entries[target]?.isEnabled == true }
        try require(controls.drop([provider], on: target), "record did not accept the link provider for validation")
        try await expect("application.error", AppText.string("link.error.limit", String(store.limits.linksPerItem)))
        let after = try Data(contentsOf: recordURL)
        try require(after == before && !store.hasPendingPersistence, "the overflow link changed record storage")
    }
    private func verifyCollectionResize(in window: NSWindow, section: String, card: String, neighbor: String) async throws {
        for (fraction, wrapped) in [(0.45, false), (0.36, true), (0.45, false)] {
            let divider = try await positionDivider(in: window, fraction: fraction)
            let viewport = divider - 48
            try require((viewport < 372) == wrapped, "\(section) resize did not cross the two-column threshold")
            try await wait("\(section) collection cards hold their width at viewport \(viewport)") {
                guard let frame = self.controls.frame(card), abs(frame.width - 180) < 1 else { return false }
                guard let other = self.controls.frame(neighbor), abs(other.width - frame.width) < 1 else { return false }
                if wrapped { return abs(frame.minX - other.minX) < 1 && other.minY > frame.minY }
                return abs(frame.minY - other.minY) < 1 && abs(other.minX - frame.maxX - 12) < 1
            }
        }
        let divider = try value(controls.frame("desktop.overview"), "browser viewport").width
        try await press("desktop.mode")
        try await wait("\(section) feed fills the viewport") {
            guard let frame = self.controls.frame(card) else { return false }
            return abs(frame.width - (divider - 48)) < 2
        }
        try await requireDivider(divider, in: window, after: "\(section) feed switch")
        try await press("desktop.mode")
        try await expect("desktop.mode", "collection")
    }

    private func captureRecordsContrast(_ name: String, window: NSWindow) async throws {
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: true)
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true) }
        visualEnvironment.colorSchemeOverride = .dark
        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(nanoseconds: 150_000_000)
        try capture("\(name)-dark-contrast", window: window)
    }

    private func verifyScopedRecordSearch(recordID: UUID, eventID: UUID) async throws {
        try await replaceFocusedText(control: "desktop.search", text: "Mazda")
        try await wait("record search keeps its matching record") {
            self.controls.frame("desktop.record.\(recordID.uuidString)") != nil
        }
        try require(controls.entries["desktop.event.\(eventID.uuidString)"]?.isEnabled != true, "record search exposed a dated event")
        try await replaceFocusedText(control: "desktop.search", text: "")
        try await press("desktop.section.events")
        try await expect("desktop.section", "events")
        try await expect("desktop.inspector", eventID.uuidString)
        try await replaceFocusedText(control: "desktop.search", text: "Mazda")
        try await wait("event search keeps its matching dated event") {
            self.controls.frame("desktop.event.\(eventID.uuidString)") != nil
        }
        try require(controls.entries["desktop.record.\(recordID.uuidString)"]?.isEnabled != true, "event search exposed a record")
        try await replaceFocusedText(control: "desktop.search", text: "")
    }

    private func verifySubtaskTransfer() async throws {
        try await wait("loaded isolated transfer bootstrap") { !self.store.isLoading }
        try require(store.active.isEmpty, "transfer route requires an empty isolated bootstrap")
        showDesktop()
        try await wait("transfer bootstrap desktop") { self.desktopWindow()?.isVisible == true }
        let bootstrap = try value(desktopWindow(), "transfer bootstrap window")
        bootstrap.orderOut(nil)
        captureFixture = ["scenario": "subtask-transfer", "referenceDay": "2026-11-16",
                          "panelFixture": "Isolated key-capable 390x600 NSPanel; production SwiftUI root"]
        defer { captureFixture = nil }
        let scenario = SubtaskTransferSmokeScenario(configuration: configuration, timer: timer, keepAwake: keepAwake,
            weather: weather, accessibility: accessibilitySettings, visualEnvironment: visualEnvironment,
            captureThemes: { name, window in try await self.captureWindowThemes(name, window: window) })
        passed.append(contentsOf: try await scenario.run())
    }

    private func verifyEventCopy() async throws {
        try await wait("loaded isolated copy bootstrap") { !self.store.isLoading }
        try require(store.active.isEmpty, "copy verification requires an empty isolated bootstrap")
        showDesktop()
        try await wait("copy bootstrap desktop") { self.desktopWindow()?.isVisible == true }
        let bootstrap = try value(desktopWindow(), "copy bootstrap window")
        bootstrap.orderOut(nil)
        let directory = configuration.homeURL.appendingPathComponent("EventCopy", isDirectory: true)
        let fileURL = directory.appendingPathComponent("events.json")
        let suite = "CountdownEventCopy.\(UUID().uuidString)"
        let defaults = try value(UserDefaults(suiteName: suite), "copy fixture preferences")
        var clock = try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 12)), "copy clock")
        let fixture = Store(fileURL: fileURL, disclosureDefaults: defaults, now: { clock }, loginItemManagementIsAvailable: false)
        try await wait("copy fixture loaded") { !fixture.hasPendingPersistence }
        let media = try UISmokeAttachmentMedia.make(in: directory.appendingPathComponent("Sources"))
        let token = UUID()
        let prepared = await fixture.beginAttachmentDraft(token)
        try require(prepared, "copy fixture draft")
        let attachment = try value(await fixture.importAttachment(from: media[1], draftID: token), "copy fixture PDF")
        let favoriteDay = Day(try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 14)), "favorite date"))
        let ordinaryDay = Day(try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 15)), "ordinary date"))
        var favorite = Countdown(title: "Поездка в Суздаль", note: "Выехать утром. Взять документы и распечатанный маршрут.",
            date: favoriteDay, emoji: "🚗", subtasks: [
                try Subtask(text: "Проверить маршрут"),
                try Subtask(text: "Забронировать гостиницу", isCompleted: true),
                try Subtask(text: "Проверить документы", isCompleted: true)
            ], showsWeather: true, keepsAfterDate: true,
            attachments: [attachment], links: [EventLink(name: "Гостиница", address: "https://example.com/hotel")])
        let ordinary = Countdown(title: "Проверить мотоцикл", date: ordinaryDay, emoji: "🏍️", subtasks: [
            try Subtask(text: "Проверить давление в шинах"), try Subtask(text: "Проверить уровень масла", isCompleted: true)
        ], keepsAfterDate: true)
        let favoriteSaved = await fixture.save(favorite, primary: true)
        let ordinarySaved = await fixture.save(ordinary, primary: false)
        try require(favoriteSaved && ordinarySaved, "seed copy events")
        await fixture.discardAttachmentDraft(token)
        fixture.setSubtasksExpanded(false, for: favorite.id)
        fixture.setSubtasksExpanded(false, for: ordinary.id)
        let sourceFile = try value(await fixture.attachmentThumbnailURL(attachment, eventID: favorite.id), "copy source PDF")
        let sourceBytes = try Data(contentsOf: sourceFile)
        let initialData = fixture.data
        let initialJSON = try Data(contentsOf: fileURL)
        let attachmentRoot = directory.appendingPathComponent("Attachments")
        let initialFiles = try FileManager.default.subpathsOfDirectory(atPath: attachmentRoot.path).sorted()
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let appearance = ApplicationPreferences(defaults: defaults)
        let scope = "copy."
        let miniScope = "copy-mini."
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake, weather: weather,
            accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment, appPreferences: appearance,
            showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: scope
        ), editorSession: session)
        let window = try value(controller.window, "copy desktop")
        window.setContentSize(NSSize(width: 1200, height: 760))
        let mini = WeekSmokePanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        mini.isReleasedWhenClosed = false
        mini.contentViewController = NSHostingController(rootView: CountdownManagerRootView(
            timer: timer, store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake, weather: weather,
            accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment, appPreferences: appearance
        ).uiSmokeControlScope(miniScope))
        var completed = false
        defer {
            if !completed { try? capture("event-copy-failure", window: window.attachedSheet ?? (mini.isVisible ? mini : window)) }
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: nil, reduceMotion: nil)
            captureFixture = nil
            mini.close()
            window.close()
            defaults.removePersistentDomain(forName: suite)
        }
        captureFixture = ["scenario": "event-copy", "referenceDay": "2026-11-09",
                          "panelFixture": "Isolated key-capable 390x600 NSPanel; production SwiftUI root",
                          "file": "Generated two-page PDF; app-owned imported bytes"]
        controller.show()
        try await expect(scope + "desktop.inspector", favorite.id.uuidString)
        try await captureWindowThemes("event-copy-desktop-list", window: window)
        mini.makeKeyAndOrderFront(nil)
        try await wait("copy mini key") { mini.isKeyWindow }
        for event in [favorite, ordinary] {
            try await wait("native copy sibling frames") {
                self.controls.frame(miniScope + "event.actions.\(event.id)") != nil
                    && self.controls.frame(miniScope + "event.edit.\(event.id)") != nil
            }
            let copyFrame = try value(controls.frame(miniScope + "event.actions.\(event.id)"), "mini action menu frame")
            let editFrame = try value(controls.frame(miniScope + "event.edit.\(event.id)"), "mini edit frame")
            try require(abs(copyFrame.width - 28) < 1 && abs(copyFrame.height - 28) < 1
                        && abs(editFrame.height - copyFrame.height) < 1 && !copyFrame.intersects(editFrame),
                        "the menu must fit the mini 28pt action group without overlap")
        }
        try await captureWindowThemes("event-copy-mini-list", window: mini)
        try await press(miniScope + "event.copy.\(ordinary.id)")
        try await expect(miniScope + "editor.title", ordinary.title)
        try await expect(miniScope + "editor.date", "2026-11-15")
        try await expect(miniScope + "editor.primary", "Не выбрано")
        try await requireCopyDateFocus(in: mini)
        try await press(miniScope + "editor.cancel")
        try await wait("ordinary copy Cancel") { !session.hasActiveEditor }
        try require(fixture.data == initialData, "ordinary copy Cancel changed data")
        try await press(miniScope + "event.copy.\(favorite.id)")
        try await wait("mini copy editor marker") { self.controls.entries[miniScope + "editor.copy"] != nil }
        try await expect(miniScope + "editor.date", "2026-11-14")
        try await expect(miniScope + "editor.note", favorite.note ?? "")
        try await expect(miniScope + "editor.subtasks", "3")
        try await expect(miniScope + "editor.attachments", "1")
        try await expect(miniScope + "editor.links", "1")
        try require(controls.entries[miniScope + "event.delete"] == nil, "copy editor exposes source deletion")
        try await requireCopyDateFocus(in: mini)
        try await wait("copy mini blocks desktop mutation") { self.controls.entries[scope + "desktop.detail.copy"]?.isEnabled == false }
        try require(!controls.press(scope + "desktop.detail.copy"), "desktop replaced mini copy draft")
        mini.orderOut(nil)
        mini.makeKeyAndOrderFront(nil)
        try await expect(miniScope + "editor.title", favorite.title)
        try await captureWindowThemes("event-copy-mini-editor", window: mini)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: false)
        try await captureWindowThemes("event-copy-mini-editor-contrast", window: mini)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        try await press(miniScope + "editor.cancel")
        try await wait("favorite copy Cancel") { !session.hasActiveEditor }
        let cancelledJSON = try Data(contentsOf: fileURL)
        let cancelledFiles = try FileManager.default.subpathsOfDirectory(atPath: attachmentRoot.path).sorted()
        try require(cancelledJSON == initialJSON && fixture.data == initialData, "copy Cancel changed saved bytes")
        try require(cancelledFiles == initialFiles, "opening or cancelling a copy created owned files")
        passed.append("native mini favorite/ordinary 28pt copy actions, source-date defaults, actual NSDatePicker focus, shared-editor lock, retained hide/show and zero-write/file Cancel")
        mini.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        try await press(scope + "desktop.detail.copy")
        try await wait("copy native sheet") { window.attachedSheet?.isVisible == true && session.desktopIsPresented }
        let sheet = try value(window.attachedSheet, "copy sheet")
        try await expect(scope + "editor.date", "2026-11-14")
        try await expect(scope + "editor.primary", "Не выбрано")
        try await requireCopyDateFocus(in: sheet)
        try await wait("desktop copy blocks mini mutation") { self.controls.entries[miniScope + "event.copy.\(favorite.id)"]?.isEnabled == false }
        try require(!controls.press(miniScope + "event.copy.\(favorite.id)"), "mini replaced desktop copy draft")
        try await captureWindowThemes("event-copy-desktop-editor", window: sheet)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: false)
        try await captureWindowThemes("event-copy-desktop-editor-contrast", window: sheet)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        let selectedDay = Day(try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)), "copy selected date"))
        try await selectCopyDate(selectedDay, window: sheet, scope: scope)
        try await press(scope + "editor.save")
        try await wait("copy durable Save and native dismissal") {
            window.attachedSheet == nil && !session.hasActiveEditor && !fixture.hasPendingPersistence && fixture.active.count == 3
        }
        let created = try value(fixture.active.first { $0.id != favorite.id && $0.id != ordinary.id }, "saved copy")
        try require(created.title == favorite.title && created.date == selectedDay && created.note == favorite.note
                    && created.subtasks.allSatisfy { !$0.isCompleted } && created.subtasks.count == favorite.subtasks.count
                    && Set(created.subtasks.map(\.id)).isDisjoint(with: Set(favorite.subtasks.map(\.id)))
                    && Set(created.links.map(\.id)).isDisjoint(with: Set(favorite.links.map(\.id)))
                    && created.attachments.count == 1 && created.attachments.first?.id != attachment.id
                    && created.links.count == favorite.links.count && fixture.data.primaryID == favorite.id,
                    "copy Save did not preserve content, reset tasks, isolate identities or preserve favorite")
        let copiedFile = try value(await fixture.attachmentThumbnailURL(created.attachments[0], eventID: created.id), "saved independent PDF")
        let copiedBytes = try Data(contentsOf: copiedFile)
        let remainingSourceBytes = try Data(contentsOf: sourceFile)
        try require(copiedFile != sourceFile && copiedBytes == sourceBytes && remainingSourceBytes == sourceBytes
                    && fixture.active.first { $0.id == favorite.id } == favorite, "copy Save changed source or file bytes")
        passed.append("native desktop sheet date edit and Save create one durable independent event/file with new nested identities, reset tasks and intact source")
        let farDate = Day(try value(Day.calendar.date(from: DateComponents(year: 2044, month: 9, day: 15)), "far future date"))
        favorite.date = farDate
        let farSaved = await fixture.save(favorite, primary: true, requireExisting: true)
        try require(farSaved, "far source fixture update")
        try await press(scope + "desktop.event.\(favorite.id)")
        try await press(scope + "desktop.detail.copy")
        try await expect(scope + "editor.date", "2044-9-15")
        try await press(scope + "editor.cancel")
        try await wait("far source Cancel") { window.attachedSheet == nil && !session.hasActiveEditor }
        try await captureWindowThemes("event-copy-far-source", window: window)
        favorite.date = Day(clock)
        let todaySaved = await fixture.save(favorite, primary: true, requireExisting: true)
        try require(todaySaved, "retained source fixture update")
        clock = try value(Day.calendar.date(byAdding: .day, value: 1, to: clock), "past-source controlled midnight")
        fixture.refresh()
        try await wait("retained source crosses its date") { !fixture.hasPendingPersistence && fixture.today == Day(clock) }
        try await press(scope + "desktop.detail.copy")
        try await expect(scope + "editor.date", "2026-11-10")
        try await wait("past source notice") { self.controls.entries[scope + "editor.copy.past-source"] != nil }
        try await press(scope + "editor.cancel")
        try await wait("past source Cancel") { window.attachedSheet == nil && !session.hasActiveEditor }
        passed.append("far-future source keeps 15 September 2044 by default; retained past source clamps to today and displays its date explanation")
        completed = true
    }

    private func copyDatePicker(in root: NSView) -> NSDatePicker? {
        if let picker = root as? NSDatePicker { return picker }
        return root.subviews.lazy.compactMap { self.copyDatePicker(in: $0) }.first
    }

    private func requireCopyDateFocus(in window: NSWindow) async throws {
        try await wait("actual native copy date first responder") {
            guard let content = window.contentView, let picker = self.copyDatePicker(in: content),
                  let responder = window.firstResponder else { return false }
            return responder === picker || picker.currentEditor() === responder
                || (responder as? NSView)?.isDescendant(of: picker) == true
        }
    }

    private func selectCopyDate(_ day: Day, window: NSWindow, scope: String) async throws {
        let root = try value(window.contentView, "copy date root")
        let picker = try value(copyDatePicker(in: root), "native copy date picker")
        picker.dateValue = day.date()
        try require(picker.sendAction(picker.action, to: picker.target), "native copy date action was not delivered")
        try await expect(scope + "editor.date", "\(day.year)-\(day.month)-\(day.day)")
    }

    private func verifyWeekCreation() async throws {
        try await wait("loaded isolated week store") { !self.store.isLoading }
        try require(store.active.isEmpty, "week route must start without production events")
        showDesktop()
        try await wait("week fixture parent window") { self.desktopWindow()?.isVisible == true }
        let retained = try value(desktopWindow(), "week parent window")
        let previousScheme = visualEnvironment.colorSchemeOverride
        let previousContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let previousMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        retained.orderOut(nil)
        defer {
            visualEnvironment.colorSchemeOverride = previousScheme
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: previousContrast, reduceMotion: previousMotion)
            captureFixture = nil
            retained.makeKeyAndOrderFront(nil)
        }
        for (day, count, name) in [(5, 3, "thursday"), (7, 1, "saturday"), (8, 7, "sunday")] {
            try await verifyWeekFixture(dayNumber: day, expectedCount: count, name: name)
        }
        try await verifyWeekFixture(dayNumber: 8, expectedCount: 7, name: "midnight", crossesMidnight: true)
    }

    private func verifyWeekFixture(dayNumber: Int, expectedCount: Int, name: String,
                                   crossesMidnight: Bool = false) async throws {
        let directory = configuration.homeURL.appendingPathComponent("Week-\(name)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("events.json")
        let repository = CountdownRepository(fileURL: fileURL)
        _ = try await repository.save(CountdownData(), revision: 0)
        let suite = "CountdownWeekSmoke.\(UUID().uuidString)"
        let defaults = try value(UserDefaults(suiteName: suite), "week preferences")
        var clock = try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: dayNumber, hour: 12)),
                              "week controlled clock")
        let referenceDay = Day(clock)
        let week = try value(DayCreationWeek(today: referenceDay), "week civil dates")
        let gate = DesktopSmokeWriteGate(fileURL: fileURL)
        let fixture = Store(fileURL: fileURL, disclosureDefaults: defaults,
                            persistenceSaveOverride: { data, revision in try await gate.save(data, revision: revision) },
                            now: { clock }, loginItemManagementIsAvailable: false)
        try await wait("\(name) fixture loaded") { !fixture.hasPendingPersistence }
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let appearance = ApplicationPreferences(defaults: defaults)
        let prefix = "week-\(name)."
        let miniPrefix = "week-\(name)-mini."
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: appearance, showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: prefix
        ), editorSession: session)
        let window = try value(controller.window, "\(name) desktop window")
        window.setContentSize(NSSize(width: 1200, height: 900))
        let mini = WeekSmokePanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        mini.isReleasedWhenClosed = false
        mini.contentViewController = NSHostingController(rootView: CountdownManagerRootView(
            timer: timer, store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: appearance
        ).uiSmokeControlScope(miniPrefix))
        controller.show()
        mini.makeKeyAndOrderFront(nil)
        var scenarioCompleted = false
        defer {
            if !scenarioCompleted {
                try? capture("week-\(name)-failure", window: window.attachedSheet ?? (mini.isVisible ? mini : window))
            }
            mini.close()
            window.close()
            defaults.removePersistentDomain(forName: suite)
        }
        captureFixture = ["scenario": name, "referenceDay": weekDateKey(referenceDay), "clock": "local civil noon",
                          "targetDays": week.days.map { weekDateKey($0) }.joined(separator: ","),
                          "panelFixture": "Isolated 390x600 NSPanel; same canBecomeKey override as production status panel"]
        try require(mini.canBecomeKey, "isolated week mini-panel must preserve the production panel's key capability")
        try await wait("isolated week mini-panel becomes key") { mini.isKeyWindow && NSApp.keyWindow === mini }
        try await wait("\(name) empty week action") { self.controls.entries[miniPrefix + "event.empty.week"]?.isEnabled == true }
        let emptyBytes = try Data(contentsOf: fileURL)
        if name == "thursday" { try await captureWindowThemes("week-mini-empty", window: mini) }
        try await press(miniPrefix + "event.empty.week")
        try await expect(miniPrefix + "creation.week.count", String(expectedCount))
        try await expect(miniPrefix + "creation.week.title", week.isNextWeek ? "На следующую неделю" : "До конца недели")
        try require(session.isPresented && !session.desktopIsPresented, "mini preview must reserve the shared editor session")
        try await requireWeekRows(week, scope: miniPrefix)
        _ = try await requireWeekFooter(scope: miniPrefix, expectedSize: NSSize(width: 390, height: 540))
        if name == "sunday" { try await requireWeekScrolling(week: week, scope: miniPrefix, window: mini) }
        try require(fixture.data.items.isEmpty, "opening preview created events before confirmation")
        let previewWrites = await gate.writeCount()
        try require(previewWrites == 0, "opening preview performed persistence")
        if name == "saturday" || name == "sunday" {
            try await captureWindowThemes("week-\(name)-mini-preview", window: mini)
        }
        if name == "sunday" {
            let footerBefore = try await requireWeekFooter(scope: miniPrefix, expectedSize: NSSize(width: 390, height: 540))
            let priorContrast = accessibilitySettings.isolatedCaptureOverrideValue
            let priorMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: true)
            defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: priorContrast, reduceMotion: priorMotion) }
            try await captureWindowThemes("week-sunday-mini-preview-contrast", window: mini)
            let footerAfter = try await requireWeekFooter(scope: miniPrefix, expectedSize: NSSize(width: 390, height: 540))
            try require(footerBefore.0 == footerAfter.0 && footerBefore.1 == footerAfter.1,
                        "Increase Contrast moved or clipped the seven-day preview footer")
        }
        if crossesMidnight {
            clock = try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 12)),
                              "week Monday clock")
            try await press(miniPrefix + "creation.week.confirm")
            try await expect(miniPrefix + "creation.week.count", "6")
            try await expect(miniPrefix + "creation.week.notice", EventUIStrings.weekDateChanged)
            let writesAfterMidnight = await gate.writeCount()
            let bytesAfterMidnight = try Data(contentsOf: fileURL)
            try require(writesAfterMidnight == 0 && fixture.data.items.isEmpty && bytesAfterMidnight == emptyBytes,
                        "cold stale Sunday confirmation persisted or silently changed its range")
            let reviewedWeek = try value(DayCreationWeek(today: Day(clock)), "reviewed Monday week")
            captureFixture = ["scenario": name, "referenceDay": "2026-11-09", "priorReferenceDay": "2026-11-08",
                              "targetDays": reviewedWeek.days.map { weekDateKey($0) }.joined(separator: ",")]
            try await captureWindowThemes("week-midnight-review", window: mini)
            try await press(miniPrefix + "creation.week.confirm")
            try await wait("explicit Monday confirmation") { !session.hasActiveEditor && !fixture.hasPendingPersistence }
            let durable = try await CountdownRepository(fileURL: fileURL).load()
            try require(durable.items.count == 6 && durable.items.map(\.date) == DayCreationWeek(today: Day(clock))?.days,
                        "reviewed Monday confirmation must create Tuesday through Sunday")
            passed.append("week cold Sunday→Monday confirmation writes nothing, shows six-day re-review notice, then explicit second confirmation persists Tuesday–Sunday")
            scenarioCompleted = true
            return
        }
        try await press(miniPrefix + "creation.week.cancel")
        try await wait("empty preview Cancel releases session") { !session.hasActiveEditor }
        let cancelledBytes = try Data(contentsOf: fileURL)
        try require(fixture.data.items.isEmpty && cancelledBytes == emptyBytes, "Cancel changed the empty snapshot")

        let firstDate = try value(week.days.first, "first target date")
        let ordinaryDate = try value(name == "sunday" ? week.days.last : week.days.first, "ordinary event date")
        let ordinary = Countdown(title: "Стоматолог", note: "Обычное событие на этой дате", date: ordinaryDate, emoji: "")
        let ordinarySaved = await fixture.save(ordinary, primary: true)
        try require(ordinarySaved, "cannot seed same-date ordinary event")
        try await press(miniPrefix + "day.add")
        try await wait("inline week choice") { self.controls.entries[miniPrefix + "creation.day.week"]?.isEnabled == true }
        if name == "thursday" { try await captureWindowThemes("week-mini-action", window: mini) }
        try await press(miniPrefix + "creation.day.week")
        try await expect(miniPrefix + "creation.week.count", String(expectedCount - 1))
        try await expect(miniPrefix + "creation.week.row.0", weekDateKey(firstDate) + (name == "sunday" ? "|new" : "|existing"))
        try await press(miniPrefix + "creation.week.cancel")
        try await wait("ordinary preview Cancel") { !session.hasActiveEditor }
        let missingCount = expectedCount - (name == "saturday" ? 1 : 2)
        if name == "thursday" {
            let renamedDate = try value(week.days.dropFirst().first, "second target date")
            var renamed = EventEditorDraft(day: renamedDate)
            renamed.setTitle("Подготовиться к выходным")
            renamed.note = "Не менять заметку созданного дня"
            renamed.subtasks = [try Subtask(text: "Сохранить выполненное дело", isCompleted: true)]
            let seeded = await fixture.save(renamed.countdown(id: UUID(), date: renamedDate), primary: false)
            try require(seeded, "cannot seed renamed day")
        } else if name == "sunday" {
            var automatic = EventEditorDraft(item: nil)
            automatic.useAutomaticTitle(for: firstDate)
            automatic.subtasks = [try Subtask(text: "Сохранить первую задачу"),
                                  try Subtask(text: "Сохранить вторую задачу"),
                                  try Subtask(text: "Сохранить третью задачу")]
            let existing = automatic.countdown(id: UUID(), date: firstDate)
            try require(!existing.isDay && existing.usesAutomaticTitle, "automatic fixture must retain ordinary origin")
            let seeded = await fixture.save(existing, primary: false)
            try require(seeded, "cannot seed an ordinary automatic Monday with tasks")
        }
        let baseline = fixture.data
        let baselineBytes = try Data(contentsOf: fileURL)
        let baselineWrites = await gate.writeCount()
        try await press(miniPrefix + "day.add")
        try await press(miniPrefix + "creation.day.week")
        try await expect(miniPrefix + "creation.week.count", String(missingCount))
        try await expect(miniPrefix + "creation.week.row.0", weekDateKey(firstDate) + "|existing")
        if name == "sunday" {
            try await expect(miniPrefix + "creation.week.row.6", weekDateKey(ordinaryDate) + "|existing")
        }
        if name == "sunday" { try await captureWindowThemes("week-sunday-existing-auto-mini-preview", window: mini) }
        try await wait("desktop locked by mini week preview") { self.controls.entries[prefix + "desktop.create-week"]?.isEnabled == false }
        try require(!controls.press(prefix + "desktop.create-week"), "desktop replaced a live mini preview")
        let retainedRoot = try value(controls.value(miniPrefix + "root.window"), "retained week mini root identity")
        mini.orderOut(nil)
        mini.makeKeyAndOrderFront(nil)
        try await wait("retained week mini-panel returns as key") { mini.isKeyWindow && NSApp.keyWindow === mini }
        try await expect(miniPrefix + "creation.week.count", String(missingCount))
        try require(controls.value(miniPrefix + "root.window") == retainedRoot && fixture.data == baseline,
                    "mini hide/show replaced the preview or changed event data")
        if name == "thursday" { try await captureWindowThemes("week-thursday-mini-preview", window: mini) }
        try await press(miniPrefix + "creation.week.cancel")
        try await wait("mini review Cancel releases session") { !session.hasActiveEditor }
        mini.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        try await press(prefix + "desktop.create-week")
        try await wait("native week sheet attaches") { window.attachedSheet?.isVisible == true && session.desktopIsPresented }
        try await expect(prefix + "creation.week.count", String(missingCount))
        try await expect(prefix + "creation.week.row.0", weekDateKey(firstDate) + "|existing")
        let sheet = try value(window.attachedSheet, "native week sheet")
        _ = try await requireWeekFooter(scope: prefix, expectedSize: NSSize(width: 430, height: 560))
        try await wait("mini creation locked by desktop preview") { self.controls.entries[miniPrefix + "event.add"]?.isEnabled == false }
        try require(!controls.press(miniPrefix + "event.add"), "mini creation interrupted desktop week preview")
        if name == "thursday" || name == "sunday" {
            try await captureWindowThemes("week-\(name)-desktop-preview", window: sheet)
        }
        if name == "sunday" {
            try await requireWeekScrolling(week: week, scope: prefix, window: sheet,
                                          captureName: "week-sunday-desktop-bottom-light")
        }
        if missingCount == 0 {
            try require(controls.entries[prefix + "creation.week.confirm"]?.isEnabled == false,
                        "an ordinary event occupying the only target date must disable creation")
            try await press(prefix + "creation.week.cancel")
            try await requireWeekSheetDismissal(sheet, host: window, session: session, ownerStore: fixture,
                                                scope: prefix, description: "occupied Saturday preview Cancel")
            let finalBytes = try Data(contentsOf: fileURL)
            let finalWrites = await gate.writeCount()
            try require(finalBytes == baselineBytes && fixture.data == baseline && finalWrites == baselineWrites,
                        "reviewing an occupied single-date week changed existing data")
            passed.append("week saturday: an ordinary Sunday event blocks the sole date on both surfaces; disabled Create and Cancel preserve saved bytes")
            scenarioCompleted = true
            return
        }
        if name == "thursday" {
            await gate.holdNextWrite()
            try await press(prefix + "creation.week.confirm")
            await gate.waitUntilBlocked()
            try await wait("pending batch disables confirmation and Cancel") {
                self.controls.entries[prefix + "creation.week.confirm"]?.isEnabled == false
                    && self.controls.entries[prefix + "creation.week.cancel"]?.isEnabled == false
            }
            try require(!controls.press(prefix + "creation.week.confirm") && !controls.press(prefix + "creation.week.cancel"),
                        "pending batch accepted a repeated confirmation or cancellation")
            await gate.release(failing: true)
            try await wait("failed batch rolls back and retains preview") {
                !fixture.hasPendingPersistence && fixture.data == baseline
                    && self.controls.entries[prefix + "creation.week.confirm"]?.isEnabled == true
                    && self.controls.frame(prefix + "desktop.error") != nil
            }
            let failedBytes = try Data(contentsOf: fileURL)
            try require(failedBytes == baselineBytes && window.attachedSheet === sheet,
                        "failed batch changed durable bytes or dismissed the review")
            try capture("week-desktop-write-failure-light", window: sheet)
            try await press(prefix + "desktop.error.dismiss")
        }
        let writesBeforeConfirm = await gate.writeCount()
        try await press(prefix + "creation.week.confirm")
        try await requireWeekSheetDismissal(sheet, host: window, session: session, ownerStore: fixture,
                                            scope: prefix, description: "week confirmation")
        let durable = try await CountdownRepository(fileURL: fileURL).load()
        let writesAfterConfirm = await gate.writeCount()
        try require(writesAfterConfirm == writesBeforeConfirm + 1 && durable == fixture.data,
                    "batch must persist in one complete write")
        try require(Array(durable.items.prefix(baseline.items.count)) == baseline.items && durable.primaryID == ordinary.id,
                    "week creation changed original events, renamed day or favorite")
        let expectedCreatedDates = name == "thursday" ? Array(week.days.suffix(1)) : Array(week.days.dropFirst().dropLast())
        try require(durable.items.dropFirst(baseline.items.count).map(\.date) == expectedCreatedDates,
                    "week creation must add exactly the missing dates")
        try require(durable.items.suffix(missingCount).allSatisfy {
            $0.isDay && $0.usesAutomaticTitle && $0.showsWeather && !$0.keepsAfterDate
                && $0.subtasks.isEmpty && $0.attachments.isEmpty && $0.links.isEmpty
        }, "new days do not match ordinary day defaults")
        if name == "thursday" { try await captureWindowThemes("week-desktop-result", window: window) }
        let completeBytes = try Data(contentsOf: fileURL)
        try await press(prefix + "desktop.create-week")
        try await wait("completed week review attaches a visible native sheet") {
            window.attachedSheet?.isVisible == true && window.attachedSheet?.sheetParent === window
                && session.desktopIsPresented
        }
        let completedSheet = try value(window.attachedSheet, "completed week review sheet")
        try await expect(prefix + "creation.week.count", "0")
        try require(controls.entries[prefix + "creation.week.confirm"]?.isEnabled == false,
                    "an already-created week offered duplicate creation")
        try await press(prefix + "creation.week.cancel")
        try await requireWeekSheetDismissal(completedSheet, host: window, session: session, ownerStore: fixture,
                                            scope: prefix, description: "completed week review Cancel")
        let finalBytes = try Data(contentsOf: fileURL)
        let finalWrites = await gate.writeCount()
        try require(finalBytes == completeBytes && finalWrites == writesAfterConfirm,
                    "reviewing or cancelling an existing week changed event data")
        passed.append("week \(name): empty/inline entry, \(expectedCount)-date native preview, Cancel, same-date ordinary event, shared editor ownership, retained hide/show, one-write durable confirmation and zero-write repeat\(name == "thursday" ? "; renamed-day skip and failed-write retry" : "")")
        if name == "sunday" { passed.append("existing ordinary automatic Monday is shown as existing on both surfaces and retains all three tasks") }
        scenarioCompleted = true
    }

    private func requireWeekRows(_ week: DayCreationWeek, scope: String) async throws {
        for (index, day) in week.days.enumerated() {
            try await expect(scope + "creation.week.row.\(index)", weekDateKey(day) + "|new")
        }
    }

    private func weekDateKey(_ day: Day) -> String {
        String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }

    private func requireWeekSheetDismissal(_ sheet: NSWindow, host: NSWindow, session: EventEditorSession,
                                           ownerStore: Store, scope: String, description: String) async throws {
        let previewID = scope + "creation.week.preview"
        let cancelID = scope + "creation.week.cancel"
        let confirmID = scope + "creation.week.confirm"
        let createID = scope + "desktop.create-week"
        do {
            try await wait(description + " releases native presentation and editing ownership") {
                guard host.attachedSheet == nil, sheet.sheetParent == nil, !sheet.isVisible, host.isVisible else { return false }
                guard !session.hasActiveEditor, !ownerStore.hasPendingPersistence else { return false }
                return self.controls.entries[createID]?.isEnabled == true
            }
        } catch {
            let entry = controls.entries[cancelID]
            let cancelOwner: String
            if let ownerID = entry?.ownerID { cancelOwner = String(describing: ownerID) }
            else { cancelOwner = "nil" }
            let attachedSheetNumber = host.attachedSheet?.windowNumber ?? -1
            var diagnostic: [String: Any] = [:]
            diagnostic["description"] = description
            diagnostic["scope"] = scope
            diagnostic["retainedSheetNumber"] = sheet.windowNumber
            diagnostic["attachedSheetNumber"] = attachedSheetNumber
            diagnostic["retainedSheetVisible"] = sheet.isVisible
            diagnostic["retainedSheetHasParent"] = sheet.sheetParent != nil
            diagnostic["hostVisible"] = host.isVisible
            diagnostic["session"] = String(describing: session.surface)
            diagnostic["persistencePending"] = ownerStore.hasPendingPersistence
            diagnostic["previewRegistered"] = controls.entries[previewID] != nil
            diagnostic["cancelRegistered"] = entry != nil
            diagnostic["cancelEnabled"] = entry?.isEnabled ?? false
            diagnostic["cancelOwner"] = cancelOwner
            diagnostic["confirmRegistered"] = controls.entries[confirmID] != nil
            try? JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                .write(to: configuration.homeURL.appendingPathComponent("week-sheet-dismissal-\(sheet.windowNumber).json"))
            throw error
        }
    }

    private func requireWeekFooter(scope: String, expectedSize: NSSize) async throws -> (CGRect, CGRect) {
        try await wait("week review footer geometry") {
            guard let preview = self.controls.frame(scope + "creation.week.preview"),
                  let confirm = self.controls.frame(scope + "creation.week.confirm"),
                  let cancel = self.controls.frame(scope + "creation.week.cancel") else { return false }
            return preview.width > 0 && preview.height > 0 && confirm.width > 0 && confirm.height > 0
                && cancel.width > 0 && cancel.height > 0
        }
        let preview = try value(controls.frame(scope + "creation.week.preview"), "week preview frame")
        let confirm = try value(controls.frame(scope + "creation.week.confirm"), "week confirmation frame")
        let cancel = try value(controls.frame(scope + "creation.week.cancel"), "week cancellation frame")
        try require(abs(preview.width - expectedSize.width) < 1 && abs(preview.height - expectedSize.height) < 1,
                    "week preview escaped its established surface size: \(preview), expected=\(expectedSize)")
        try require(preview.insetBy(dx: -1, dy: -1).contains(confirm) && preview.insetBy(dx: -1, dy: -1).contains(cancel)
                    && !confirm.intersects(cancel), "week footer clips or overlaps its confirmation and Cancel controls")
        return (confirm, cancel)
    }

    private func requireWeekScrolling(week: DayCreationWeek, scope: String, window: NSWindow,
                                      captureName: String? = nil) async throws {
        let root = try value(window.contentView, "week scrolling root")
        let scroll = try value(nativeScroll(in: root), "native week preview scroll")
        let document = try value(scroll.documentView, "week preview scroll document")
        try await wait("seven-day review exceeds its actual native clip") {
            document.bounds.height > scroll.contentView.bounds.height + 20
        }
        let confirmBefore = try value(controls.frame(scope + "creation.week.confirm"), "week footer before scroll")
        let cancelBefore = try value(controls.frame(scope + "creation.week.cancel"), "week Cancel before scroll")
        let clip = scroll.contentView
        let originalOrigin = clip.bounds.origin
        let maximum = max(0, document.bounds.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: maximum))
        scroll.reflectScrolledClipView(clip)
        let lastRowID = scope + "creation.week.row.\(week.days.count - 1)"
        try await wait("last week day is visibly inside its native clip after scrolling") {
            guard let row = self.controls.frame(lastRowID) else { return false }
            return clip.convert(clip.bounds, to: root).insetBy(dx: -1, dy: -1).contains(row)
        }
        let confirmAfter = try value(controls.frame(scope + "creation.week.confirm"), "week footer after scroll")
        let cancelAfter = try value(controls.frame(scope + "creation.week.cancel"), "week Cancel after scroll")
        try require(confirmBefore == confirmAfter && cancelBefore == cancelAfter,
                    "scrolling the seven-day list moved its fixed confirmation footer")
        if let captureName { try capture(captureName, window: window) }
        clip.scroll(to: originalOrigin)
        scroll.reflectScrolledClipView(clip)
        try await wait("week scroll returns to its original position") { abs(clip.bounds.minY - originalOrigin.y) < 1 }
    }

    private func verifyOnboarding(_ scenario: UISmokeConfiguration.OnboardingScenario) async throws {
        try await wait("onboarding profile loaded without background UI") { !self.store.isLoading }
        try require(panelWindow()?.isVisible != true && desktopWindow()?.isVisible != true
                    && onboardingLocatorWindow()?.isVisible != true && whatsNewWindow()?.isVisible != true,
                    "background startup automatically opened a window")
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        captureFixture = ["scenario": "onboarding-\(scenario.rawValue)", "data": "Isolated synthetic profile"]
        defer { captureFixture = nil }
        if scenario == .existing {
            try await verifyExistingOnboardingProfile()
            return
        }
        if scenario == .help {
            try await verifyOnboardingHelpAcceptance()
            return
        }
        if scenario == .helpLayout {
            try await captureInactiveOnboardingHelp()
            return
        }

        try require(store.active.isEmpty && store.records.isEmpty, "first run must have no saved content")
        let isDesktop = scenario == .desktop
        let surface = isDesktop ? "desktop" : "panel"
        if isDesktop {
            try await openOnboardingDesktop()
        } else {
            try await wait("status item available for the mini-panel") { self.statusButton()?.window?.screen != nil }
            showPanel()
        }
        try await wait("first-use entry hands off to the selected window") {
            self.onboardingLocatorWindow()?.isVisible != true
                && (isDesktop ? self.desktopWindow() : self.panelWindow())?.isKeyWindow == true
        }
        let window = try value(isDesktop ? desktopWindow() : panelWindow(), "first onboarding window")
        if isDesktop { window.setContentSize(NSSize(width: 1120, height: 720)) }
        try await wait("onboarding choices laid out on \(surface)") {
            ["countdown", "record", "timer", "money", "dismiss"].allSatisfy {
                self.controls.frame("\(surface).onboarding.firstSteps.\($0)") != nil
            }
        }
        let countdownFrame = try value(controls.frame("\(surface).onboarding.firstSteps.countdown"), "two-line choice")
        let recordFrame = try value(controls.frame("\(surface).onboarding.firstSteps.record"), "next choice")
        try require(countdownFrame.height >= 40 && recordFrame.height >= 40 && !countdownFrame.intersects(recordFrame),
                    "first-steps title and subtitle need their own nonoverlapping two-line button bounds")
        try require(whatsNewWindow()?.isVisible != true, "release highlights interrupted first-use onboarding")
        let help = "\(surface).onboarding.help"
        try await captureWindowThemes("onboarding-\(surface)-first-steps", window: window) {
            try self.require(self.controls.value(help) == "neutral", "Help drew an outline on ordinary first opening")
        }
        if !isDesktop {
            try await expect("timer.duration", "\(timer.configuration.defaultMinutes)")
            let focusedPreset = try value(controls.value("timer.duration.focus"), "first-open timer focus observation")
            try require(focusedPreset == "none", "inactive timer took focus on first mini-panel opening: \(focusedPreset)")
            passed.append("first mini-panel opening: 30 minutes selected with no timer preset focused")
        }
        try await verifyMoneyFirstStepCancel(on: surface, returningTo: .events)
        try await verifyOnboardingCancel(on: surface)

        if isDesktop {
            try await verifyOnboardingRecord(in: window)
            try await press("desktop.panel")
            try await wait("the same profile opens mini without a second welcome") {
                self.panelWindow()?.isKeyWindow == true
                    && self.controls.entries["panel.onboarding.firstSteps.record"]?.isEnabled != true
            }
        } else {
            try await verifyOnboardingEvent(in: window)
            try await verifyPanelHelpHitAreas(in: window)
            try await press("desktop.open")
            try await wait("the same profile opens desktop without a second welcome") {
                self.desktopWindow()?.isKeyWindow == true
                    && self.controls.entries["desktop.onboarding.firstSteps.countdown"]?.isEnabled != true
            }
        }
        try require(onboardingLocatorWindow()?.isVisible != true && whatsNewWindow()?.isVisible != true,
                    "switching surfaces duplicated onboarding or highlights")
        passed.append("fresh marked profile: quiet background launch and first \(surface) entry; Cancel restores the choices; Save teaches and completes once across both surfaces")
    }

    private static let helpAcceptanceTopics: [OnboardingHelpTopic] = [.timer, .countdown, .record]

    private func verifyOnboardingHelpAcceptance() async throws {
        try require(store.active.isEmpty && store.records.isEmpty, "help acceptance must start empty")
        try await wait("status item is registered") { self.statusButton()?.window?.screen != nil }
        showPanel()
        try await wait("mini-panel is ready for Help input") { self.panelWindow()?.isKeyWindow == true }
        let mini = try value(panelWindow(), "Help mini-panel")
        try await exerciseOnboardingHelp("panel", in: mini)
        try await verifyMoneyHelp(on: "panel", in: mini)
        try await verifyMoneyFirstStepSave(on: "panel", in: mini)
        try await press("panel.section.events")
        try await press("desktop.open")
        try await wait("desktop is ready for Help input") { self.desktopWindow()?.isKeyWindow == true }
        let desktop = try value(desktopWindow(), "Help desktop")
        // Fit the three simultaneously expanded articles at the narrowest column width.
        desktop.setContentSize(NSSize(width: 960, height: 760))
        try await exerciseOnboardingHelp("desktop", in: desktop)
        let minimum = DesktopWindowController.minimumContentSize
        desktop.setContentSize(minimum)
        try await wait("Help opens at the minimum window size") { desktop.contentView?.bounds.size == minimum }
        try await verifyMoneyHelp(on: "desktop", in: desktop)
        try await verifyMoneyFirstStepSave(on: "desktop", in: desktop)
        try require(store.active.isEmpty && store.records.isEmpty, "help acceptance wrote a saved item")
        passed.append("both windows: pointer input at the Help column edge, native action hit-tests, aligned answers and confirmed focus")
    }

    private func verifyMoneyHelp(on surface: String, in window: NSWindow) async throws {
        let help = "\(surface).onboarding.help"
        let topic = "\(help).topic"
        let action = "\(help).open.money"
        let isDesktop = surface == "desktop"
        let operationsBefore = store.money.operations
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let originalBytes = try? Data(contentsOf: journal)
        try await press(help)
        try await filterHelp(help, to: .money, query: "удалить", in: window)
        try await clickHelpTopic(.money, help: help, in: window)
        try await activateHitTestedHelpButton(action, help: help, in: window)
        try await expect("money.editor.date", MoneyChartPoint.key(store.today))
        try await press("money.editor.cancel")
        try await wait("Money Help returns to the original section, search and native action after Cancel") {
            !self.editorSession.hasActiveEditor && window.attachedSheet == nil
                && self.controls.value("\(surface).section") == "events"
                && (window.firstResponder as? NSButton)?.accessibilityIdentifier() == action
        }
        try await expect("\(help).search", "удалить")
        try await expect("\(topic).money", "expanded")
        try require(store.money.operations == operationsBefore && (try? Data(contentsOf: journal)) == originalBytes,
                    "Cancel from Money Help changed the journal")
        try await press("\(help).dismiss")
        try await press("\(surface).section.money")

        let overview = "desktop.money.overview"
        var overviewWidth: CGFloat?
        if isDesktop {
            try await press("desktop.money.period.thirtyDays")
            overviewWidth = try await helpInputFrame(overview, in: window).width
            try await captureWindowThemes("money-desktop-help-closed", window: window)
        }
        try await press(help)
        let topMoney = try await helpInputFrame("\(topic).money", in: window)
        let timer = try await helpInputFrame("\(topic).timer", in: window)
        try require(topMoney.midY < timer.midY, "Money Help did not prioritize the current section")
        if isDesktop { try await captureWindowThemes("money-desktop-help-topics", window: window) }
        try await filterHelp(help, to: .moneyReport, query: "PDF", in: window)
        try await clickHelpTopic(.moneyReport, help: help, in: window)
        try await replaceFocusedText(control: "\(help).search", text: "траты", inputWindow: window)
        try await press("\(topic).moneyChart")
        try await expect("\(topic).moneyChart", "expanded")
        if let overviewWidth {
            let left = try await helpInputFrame(overview, in: window)
            let right = try await helpInputFrame("\(help).topics", in: window)
            try require(abs(left.width - overviewWidth) < 1 && left.maxX <= right.minX,
                        "Money Help overlapped or resized the graph at the minimum window size")
            let start = CGPoint(x: left.maxX - 4, y: left.midY)
            let shift: CGFloat = left.width > 600 ? -36 : 36
            let end = CGPoint(x: start.x + shift, y: start.y)
            try postReorderMouse(.leftMouseDown, at: start, in: window)
            try postReorderMouse(.leftMouseDragged, at: end, in: window)
            try postReorderMouse(.leftMouseUp, at: end, in: window)
            try await wait("dragging beside Help resizes the Money split") {
                guard let resized = self.controls.inputFrame(overview, in: window) else { return false }
                return abs(resized.width - left.width - shift) < 2
            }
            try await press("desktop.money.period.sevenDays")
            try await expect("desktop.money.period.today", MoneyPeriod.sevenDays.rawValue)
            let previous = try value(MoneyLedger.adjacentDay(store.today, by: -1), "previous day")
            let point = try await helpInputFrame("desktop.money.chart.day.\(MoneyChartPoint.key(previous))", in: window)
            try postReorderMouse(.leftMouseDown, at: CGPoint(x: point.midX, y: point.midY), in: window)
            try postReorderMouse(.leftMouseUp, at: CGPoint(x: point.midX, y: point.midY), in: window)
            try await captureWindowThemes("money-desktop-help-open", window: window)
            try await press("desktop.section.records")
            try await expect("desktop.section", "records")
            try await expect("\(help).search", "траты")
            try await press("desktop.section.money")
            try await expect("desktop.section", "money")
            try await expect("\(help).search", "траты")
            try await press("\(help).dismiss")
            let restored = try await helpInputFrame(overview, in: window)
            try require(abs(restored.width - left.width - shift) < 2, "closing Money Help reset the split")
            try await expect("desktop.money.period.today", MoneyPeriod.sevenDays.rawValue)
            try await expect("desktop.money.day.date", MoneyOperationPresentation.date(previous, locale: AppText.language.locale))
        } else {
            try await captureWindowThemes("money-panel-help", window: window)
            try await press("\(help).dismiss")
        }
        passed.append("\(surface): Money Help search, context order, native Cancel focus, and desktop Chart/Help split behavior")
    }

    private func verifyMoneyFirstStepCancel(on surface: String, returningTo section: PlannerSection) async throws {
        let firstSteps = "\(surface).onboarding.firstSteps"
        let operations = store.money.operations
        try await press("\(firstSteps).money")
        try await press("money.editor.cancel")
        try await expect("\(surface).section", section.rawValue)
        try await expect("\(firstSteps).focus", "money")
        try require(store.money.operations == operations, "Cancel in First Steps changed the Money journal")
    }

    private func verifyMoneyFirstStepSave(on surface: String, in window: NSWindow) async throws {
        let firstSteps = "\(surface).onboarding.firstSteps"
        let existing = store.money.operations
        try await press("\(surface).onboarding.help")
        try await press("\(surface).onboarding.help.firstSteps")
        try await expect("\(surface).section", "money")
        try await verifyMoneyFirstStepCancel(on: surface, returningTo: .money)
        try await press("\(firstSteps).money")
        if surface == "desktop" {
            try await wait("guided Money sheet is attached") { window.attachedSheet?.isKeyWindow == true }
        }
        let editorWindow = surface == "desktop" ? try value(window.attachedSheet, "guided Money sheet") : window
        try await wait("guided Money amount accepts keyboard input") { editorWindow.firstResponder is NSTextView }
        let field = try value(editorWindow.firstResponder as? NSTextView, "guided Money amount")
        field.insertText("123,45", replacementRange: field.selectedRange())
        try await expect("money.editor.amount", "123,45")
        try await press("money.editor.save")
        try await wait("guided Money save returns to the journal") {
            !self.editorSession.hasActiveEditor && window.attachedSheet == nil
                && self.controls.frame("\(firstSteps).money") == nil
                && self.store.money.operations.count == existing.count + 1
                && self.store.money.operations.first?.amount == 12_345
        }
        let operation = try value(store.money.operations.first, "guided Money operation")
        try require(!existing.contains(where: { $0.id == operation.id }), "guided Money save reused an existing ID")
        let journal = configuration.dataURL.deletingLastPathComponent().appendingPathComponent("money.json")
        let persisted = try await MoneyRepository(fileURL: journal).load()
        try require(persisted == [operation] + existing, "guided Money save did not persist exactly one operation")
        try await expect("\(surface).section", "money")
        passed.append("\(surface): Money First Steps replays in place, restores the choice on Cancel and completes on a durable Save")
    }

    private func exerciseOnboardingHelp(_ surface: String, in window: NSWindow) async throws {
        let help = "\(surface).onboarding.help"
        try await press(help)
        for topic in Self.helpAcceptanceTopics {
            try await clickHelpTopic(topic, help: help, in: window)
        }
        captureFixture?["focus"] = "neutral topic headers after pointer expansion"
        try await captureWindowThemes("help-\(surface)-pointer-topic", window: window) {
            try self.require(self.controls.value("\(help).highlighted-topic") == "none",
                             "a pointer-expanded Help topic kept its focus highlight")
        }
        try await clickHelpTopic(.countdown, expanding: false, help: help, in: window)
        if #available(macOS 14.0, *) {
            try await expect("\(help).focused-topic", OnboardingHelpTopic.countdown.rawValue)
            let countdown = "\(help).topic.countdown"
            try postOnboardingKey(" ", code: 0x31, modifiers: .shift, to: window)
            try await Task.sleep(nanoseconds: 120_000_000)
            try require(controls.value(countdown) == "collapsed", "Shift-Space opened the focused Help topic")
            try postOnboardingKey("\r", code: 0x24, modifiers: .option, to: window)
            try await Task.sleep(nanoseconds: 120_000_000)
            try require(controls.value(countdown) == "collapsed", "Option-Return opened the focused Help topic")
            try postOnboardingKey(" ", code: 0x31, repeating: true, to: window)
            try await Task.sleep(nanoseconds: 120_000_000)
            try require(controls.value(countdown) == "collapsed", "Repeated Space opened the focused Help topic")
            try postOnboardingKey(" ", code: 0x31, to: window)
            try await expect(countdown, "expanded")
            try await expect("\(help).highlighted-topic", OnboardingHelpTopic.countdown.rawValue)
            captureFixture?["focus"] = "countdown topic after keyboard expansion"
            try await captureWindowThemes("help-\(surface)-focused-topic", window: window)
            try await clickHelpTopic(.countdown, expanding: false, help: help, in: window)
            try await clickHelpTopic(.countdown, help: help, in: window)
        } else {
            try await clickHelpTopic(.countdown, help: help, in: window)
        }
        try await requireHelpAnswerAlignment(help, in: window)
        try await replaceFocusedText(control: "\(help).search", text: "", inputWindow: window)
        let searchEditor = try value(window.firstResponder as? NSTextView, "Help search field editor")
        let searchOwner = searchEditor.delegate as AnyObject?
        captureFixture?["focus"] = "native search field editor after input"
        try await captureWindowThemes("help-\(surface)-expanded-search", window: window) {
            try self.require(window.firstResponder === searchEditor && (searchEditor.delegate as AnyObject?) === searchOwner,
                             "Help search lost focus before the screenshot")
            try self.requireHelpAnswersInCapture(help, in: window)
        }

        try await filterHelpToRecord(help, in: window)
        let action = "\(help).open.record"
        try await activateHitTestedHelpButton(action, help: help, in: window)
        try await wait("the hit-tested Help action opens a real undated draft") {
            self.editorSession.hasActiveEditor && self.controls.entries["editor.title"]?.isEnabled == true
        }
        try await press("editor.cancel")
        try await wait("Cancel returns focus to the native Help button") {
            !self.editorSession.hasActiveEditor && window.attachedSheet == nil
                && (window.firstResponder as? NSButton)?.accessibilityIdentifier() == action
        }
        try await expect("\(help).search", "чек-лист")
        try await expect("\(help).topic.record", "expanded")
        captureFixture?["focus"] = "confirmed AppKit first responder: Help action after Cancel"
        try await captureWindowThemes("help-\(surface)-return-focus", window: window) {
            try self.require((window.firstResponder as? NSButton)?.accessibilityIdentifier() == action,
                             "Help action lost focus before the screenshot")
        }
        if #available(macOS 14.0, *) {
            try postOnboardingKey("\u{1b}", code: 0x35, to: window)
            try await wait("Escape closes Help and shows keyboard focus on the footer button") {
                self.controls.frame("\(help).search") == nil && self.controls.value(help) == "keyboard-focus"
            }
            captureFixture?["focus"] = "footer Help button after Escape"
            try await captureWindowThemes("help-\(surface)-keyboard-footer", window: window)
            try postOnboardingKey(" ", code: 0x31, to: window)
            try await wait("Space on the focused footer button reopens Help") {
                self.controls.frame("\(help).search") != nil
            }
        }
        let close = try await helpInputFrame("\(help).dismiss", in: window)
        let closePoint = CGPoint(x: close.midX, y: close.midY)
        try postReorderMouse(.leftMouseDown, at: closePoint, in: window)
        try postReorderMouse(.leftMouseUp, at: closePoint, in: window)
        try await wait("clicking Close returns to a neutral footer") {
            self.controls.frame("\(help).search") == nil && self.controls.value(help) == "neutral"
        }
    }

    private func postOnboardingKey(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [],
                                   repeating: Bool = false, to window: NSWindow) throws {
        NSApp.postEvent(try windowKeyDown(characters, code: code, modifiers: modifiers, repeating: repeating, in: window),
                        atStart: false)
    }

    private func windowKeyDown(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags,
                               repeating: Bool = false, in window: NSWindow) throws -> NSEvent {
        try value(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeating, keyCode: code),
            "native window keyboard event")
    }

    private func captureInactiveOnboardingHelp() async throws {
        try require(!NSApp.isActive, "background Help layout requires an inactive app")
        for (surface, width, height) in [("panel", 390.0, 540.0), ("desktop", 321.0, 550.0)] {
            var state = OnboardingHelpState()
            state.expandedTopics = Set(Self.helpAcceptanceTopics)
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            defer { host.close() }
            let hosting = NSHostingController(rootView:
                OnboardingHelpView(onDesktop: surface == "desktop", money: store.money, state: .constant(state), isActive: false,
                                   choose: { _ in }, showFirstSteps: {}, dismiss: {})
                    .environmentObject(accessibilitySettings)
                    .environmentObject(appPreferences)
                    .frame(width: width, height: height)
            )
            hosting.sizingOptions = []
            host.contentViewController = hosting
            let size = NSSize(width: width, height: height)
            host.setContentSize(size)
            host.contentView?.layoutSubtreeIfNeeded()
            host.contentView?.display()
            let help = "\(surface).onboarding.help"
            try await requireHelpAnswerAlignment(help, in: host)
            captureFixture?["focus"] = "none; isolated unordered Help view"
            captureFixture?["viewport"] = "\(Int(width)) x \(Int(height)) pt"
            try await captureWindowThemes("help-\(surface)-background-layout", window: host) {
                let content = try self.value(host.contentView, "offscreen Help drawing view")
                content.layoutSubtreeIfNeeded()
                try self.require(content.bounds.size == size,
                                 "Help capture viewport changed: \(content.bounds.size), expected \(size)")
                try self.require(!host.isVisible && !host.isKeyWindow && !NSApp.isActive,
                                 "background Help capture ordered or activated a window")
                try self.requireHelpAnswersInCapture(help, in: host)
            }
        }
        passed.append("background Help layout: all three answers align at mini and narrow desktop widths")
    }

    private func clickHelpTopic(_ topic: OnboardingHelpTopic, expanding: Bool = true, help: String, in window: NSWindow) async throws {
        let row = "\(help).topic.\(topic.rawValue)"
        try await expect(row, expanding ? "collapsed" : "expanded")
        let column = try await helpInputFrame("\(help).topics", in: window)
        let rowFrame = try await helpInputFrame(row, in: window)
        let title = try await helpInputFrame("\(row).title", in: window)
        let point = try value(onboardingHelpPaddingPoint(column: column, row: rowFrame, title: title),
                              "click outside Help title at the trailing edge of \(row)")
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
        try await expect(row, expanding ? "expanded" : "collapsed")
        try await expect("\(help).highlighted-topic", "none")
    }

    private func requireHelpAnswerAlignment(_ help: String, in window: NSWindow) async throws {
        let column = try await helpInputFrame("\(help).topics", in: window)
        for topic in Self.helpAcceptanceTopics {
            let row = "\(help).topic.\(topic.rawValue)"
            let title = try await helpInputFrame("\(row).title", in: window)
            let answer = try await helpInputFrame("\(row).answer", in: window)
            try require(abs(answer.minX - title.minX) <= 1 && answer.maxX <= column.maxX + 1,
                        "Help answer \(topic.rawValue) is misaligned or wider than the column: \(answer) vs \(title)")
            if let action = topic.action {
                let button = try await helpInputFrame("\(help).open.\(action.rawValue)", in: window)
                try require(abs(button.minX - answer.minX) <= 1 && button.maxX <= column.maxX + 1,
                            "Help action \(action.rawValue) is misaligned or wider than the column: \(button) vs \(answer)")
            }
        }
    }

    private func requireHelpAnswersInCapture(_ help: String, in window: NSWindow) throws {
        let scroll = try value(controls.inputFrame("\(help).viewport", in: window), "Help scroll viewport")
        let viewport = scroll.intersection(CGRect(origin: .zero, size: window.frame.size)).insetBy(dx: -1, dy: -1)
        for topic in Self.helpAcceptanceTopics {
            let id = "\(help).topic.\(topic.rawValue).answer"
            let answer = try value(controls.inputFrame(id, in: window), "visible Help answer \(id)")
            try require(viewport.contains(answer), "Help answer \(id) is outside its capture viewport: \(answer)")
        }
    }

    private func helpInputFrame(_ id: String, in window: NSWindow) async throws -> CGRect {
        try await wait("Help input frame: \(id)") { self.controls.inputFrame(id, in: window) != nil }
        return try value(controls.inputFrame(id, in: window), "Help input frame for \(id)")
    }

    private func openOnboardingDesktop() async throws {
        presentOnboardingLocator()
        try await wait("reopen shows an onboarding locator or its native fallback") {
            (self.onboardingLocatorWindow()?.isVisible == true
                && self.controls.frame("onboarding.launch.message") != nil)
                || self.desktopWindow()?.isKeyWindow == true
        }
        if let locator = onboardingLocatorWindow(), locator.isVisible {
            try await captureWindowThemes("onboarding-launch-guide", window: locator)
            try await press("onboarding.launch.desktop")
            passed.append("explicit native reopen: launch guide hands off to the desktop")
        } else {
            passed.append("explicit native reopen: no admitted anchor; desktop fallback opens without a detached guide")
        }
    }

    private func verifyOnboardingCancel(on surface: String) async throws {
        let firstSteps = "\(surface).onboarding.firstSteps"
        let choice = "\(firstSteps).record"
        try await press(choice)
        try await replaceFocusedText(control: "editor.title", text: "Черновик первой записи")
        try await press("editor.cancel")
        try await wait("Cancel returns to first steps without writing") {
            !self.editorSession.hasActiveEditor && self.desktopWindow()?.attachedSheet == nil
                && self.controls.entries[choice]?.isEnabled == true
                && self.controls.value("\(surface).section") == "events"
        }
        try require(store.active.isEmpty && store.records.isEmpty, "Cancel created a saved onboarding item")
        try await expect("\(firstSteps).focus", "record")
        try await expect("\(firstSteps).focusRequest", "none")

        let opensDesktop = surface == "panel"
        try await press(opensDesktop ? "desktop.open" : "desktop.panel")
        try await wait("the other surface becomes key after Cancel") {
            (opensDesktop ? self.desktopWindow() : self.panelWindow())?.isKeyWindow == true
        }
        try await press(opensDesktop ? "desktop.panel" : "desktop.open")
        try await wait("First Steps can be opened again after Cancel") {
            (opensDesktop ? self.panelWindow() : self.desktopWindow())?.isKeyWindow == true
                && self.controls.entries[choice]?.isEnabled == true
        }
        try await expect("\(firstSteps).focusRequest", "none")
    }

    private func verifyOnboardingEvent(in window: NSWindow) async throws {
        try await press("panel.onboarding.firstSteps.countdown")
        let title = "До поездки"
        try await replaceFocusedText(control: "editor.title", text: title)
        try await press("editor.save")
        try await wait("new event from the mini editor is stored") {
            self.store.active.contains { $0.title == title } && !self.editorSession.hasActiveEditor
        }
        let event = try value(store.active.first { $0.title == title }, "first event")
        let id = event.id.uuidString
        let favorite = "event.primary.\(id)"
        let hint = "panel.onboarding.tip.favorite.message"
        try await wait("favorite hint is adjacent to a real favorite affordance") {
            self.controls.frame(hint) != nil && self.controls.frame(favorite) != nil
        }
        try require(store.data.primaryID == nil, "learning created an automatic favorite")
        try await captureWindowThemes("onboarding-panel-favorite-tip", window: window)
        try await press(favorite)
        try await wait("explicit favorite save removes its hint") {
            self.store.data.primaryID == event.id && self.controls.frame(hint) == nil
        }
        try require(controls.entries["panel.onboarding.firstSteps.countdown"]?.isEnabled != true,
                    "successful Save did not complete onboarding")
    }

    private func verifyOnboardingRecord(in window: NSWindow) async throws {
        try await press("desktop.onboarding.firstSteps.record")
        let title = "Список перед поездкой"
        try await replaceFocusedText(control: "editor.title", text: title)
        try require(controls.entries["editor.date"] == nil, "first-record route has a date field")
        let sheet = try value(window.attachedSheet, "first-record editor sheet")
        let titleEditor = try value(sheet.firstResponder as? NSTextView, "native title field editor")
        let titleField = try value(titleEditor.delegate, "native title field")
        try await press("editor.subtask.add")
        let fieldPrefix = "editor.subtask."
        try await wait("first checklist field is registered and native focus leaves the title") {
            let editor = sheet.firstResponder as? NSTextView
            return sheet.isKeyWindow && editor?.isFieldEditor == true && editor?.delegate !== titleField
                && self.controls.ids(withPrefix: fieldPrefix).contains { id in
                    UUID(uuidString: String(id.dropFirst(fieldPrefix.count))) != nil
                }
        }
        let field = try value(controls.ids(withPrefix: fieldPrefix).first { id in
            UUID(uuidString: String(id.dropFirst(fieldPrefix.count))) != nil
        }, "first checklist field")
        let checklistEditor = try value(sheet.firstResponder as? NSTextView, "native checklist field editor")
        checklistEditor.insertText("Купить билеты", replacementRange: checklistEditor.selectedRange())
        try await expect(field, "Купить билеты")
        try await expect("editor.title", title)
        try await press("editor.save")
        try await wait("first record and real checklist are saved") {
            self.store.records.first?.title == title && self.desktopWindow()?.attachedSheet == nil
        }
        let record = try value(store.records.first, "first undated record")
        let task = try value(record.subtasks.first, "saved first checklist item")
        let toggle = "desktop.record.subtask.toggle.\(task.id)"
        let hint = "desktop.onboarding.tip.checklist.message"
        try await wait("first task hint appears next to the saved checklist") {
            self.controls.frame(hint) != nil && self.controls.frame(toggle) != nil
        }
        try await captureWindowThemes("onboarding-desktop-checklist-tip", window: window)
        try await press(toggle)
        try await expect(toggle, "on")
        try await wait("completed task retires its hint") { self.controls.frame(hint) == nil }
        try require(store.active.isEmpty, "undated onboarding route changed the dated store")
    }

    private func verifyExistingOnboardingProfile() async throws {
        let selectedEvent = try value(store.active.first { $0.title == "Гостиница" }, "existing event")
        let bytes = try Data(contentsOf: configuration.dataURL)
        presentOnboardingLocator()
        try require(onboardingLocatorWindow()?.isVisible != true, "an established profile got the first-run locator")
        try await wait("an existing profile receives release news") { self.whatsNewWindow()?.isVisible == true }
        try await press("whatsnew.dismiss")
        try await wait("release news closes without onboarding") {
            self.desktopWindow()?.isKeyWindow == true
                && self.whatsNewWindow()?.isVisible == false
                && self.controls.entries["desktop.onboarding.firstSteps.countdown"]?.isEnabled != true
        }
        let query = "Командировка"
        try await replaceFocusedText(control: "desktop.search", text: query)
        try await press("desktop.event.\(selectedEvent.id)")
        try await expect("desktop.inspector", selectedEvent.id.uuidString)
        try await verifyOnboardingHelpAndTimer()
        try await expect("desktop.search", query)
        try await expect("desktop.inspector", selectedEvent.id.uuidString)
        try require(whatsNewWindow()?.isVisible != true, "timer return repeated the release news")
        let after = try Data(contentsOf: configuration.dataURL)
        try require(bytes == after && store.records.isEmpty, "learning or help changed saved data")
        timer.delete()
        passed.append("existing profile: release notes once; native help search and replay; timer opens mini and restores the desktop's search and selection")
        try await verifyRejectedOnboardingPanelPresentation(selection: selectedEvent.id, query: query)
        try await verifyOnboardingGuidedSave(in: .events, query: query, title: "Командировка в Казань", expectedQuery: query)
        try await verifyOnboardingGuidedSave(in: .events, query: query, title: "Новая встреча", expectedQuery: "")
        try await verifyOnboardingGuidedSave(in: .records, query: "Покупки", title: "Покупки к поездке", expectedQuery: "Покупки")
        try await verifyOnboardingGuidedSave(in: .records, query: "Покупки", title: "Читать вечером", expectedQuery: "")
        passed.append("Help-guided Save preserves matching event and record search text or clears a nonmatching query to show the selected saved item")
    }

    private func verifyOnboardingGuidedSave(
        in section: PlannerSection, query: String, title: String, expectedQuery: String
    ) async throws {
        let help = "desktop.onboarding.help"
        let topic = section == .events ? "countdown" : "record"
        try await press("desktop.section.\(section.rawValue)")
        try await expect("desktop.section", section.rawValue)
        try await replaceFocusedText(control: "desktop.search", text: query)
        try await press(help)
        try await press("\(help).topic.\(topic)")
        try await press("\(help).open.\(topic)")
        try await replaceFocusedText(control: "editor.title", text: title)
        try await press("editor.save")
        try await wait("guided Save in \(section.rawValue) closes the native editor") {
            !self.editorSession.hasActiveEditor && self.desktopWindow()?.attachedSheet == nil
                && !self.store.hasPendingPersistence
        }
        let savedID = section == .events ? store.active.first { $0.title == title }?.id
            : store.records.first { $0.title == title }?.id
        let id = try value(savedID, "guided Save for \(title)")
        try await expect("desktop.search", expectedQuery)
        try await expect("desktop.inspector", id.uuidString)
        try require(controls.entries["\(help).search"]?.isEnabled != true,
                    "successful guided Save kept Help in front of the saved item")
    }

    private func verifyRejectedOnboardingPanelPresentation(selection: UUID, query: String) async throws {
        let session = EventEditorSession()
        let helpSession = OnboardingSession(defaults: configuration.defaults, isEstablished: true,
                                            releaseID: WhatsNewView.releaseID)
        helpSession.didOpen(.desktop)
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let scope = "rejected-onboarding."
        let help = scope + "desktop.onboarding.help"
        weak var presenter: DesktopWindowController?
        var rejectedAttempts = 0
        var hides = 0
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: store, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: appPreferences, onboarding: helpSession, showPanel: {},
            switchToPanel: { _ in
                _ = presenter?.hideForPanel {
                    rejectedAttempts += 1
                    return false
                }
            },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: scope
        ), editorSession: session, didHide: { hides += 1 })
        presenter = controller
        let window = try value(controller.window, "rejected onboarding presentation desktop")
        controller.show()
        defer {
            window.close()
            showDesktop()
        }
        try await wait("rejected-presentation fixture is key") { window.isVisible && window.isKeyWindow }
        try await replaceFocusedText(control: scope + "desktop.search", text: query, inputWindow: window)
        try await press(scope + "desktop.event.\(selection.uuidString)")
        try await expect(scope + "desktop.inspector", selection.uuidString)
        try await press(help)
        try await replaceFocusedText(control: "\(help).search", text: "Таймер", inputWindow: window)
        try await press("\(help).topic.timer")
        try await press("\(help).open.timer")
        try require(rejectedAttempts == 1 && hides == 0 && window.isVisible && window.isKeyWindow,
                    "a failed panel presentation hid or unfocused the desktop")
        try await expect("\(help).search", "Таймер")
        try await expect("\(help).topic.timer", "expanded")
        try await expect("\(help).editor-return", "none")
        try await expect(scope + "desktop.search", query)
        try await press(scope + "desktop.settings")
        try await wait("Settings opens over Help after a declined timer handoff") { window.attachedSheet?.isKeyWindow == true }
        try await press(scope + "settings.close")
        try await wait("Settings closes back to the same desktop") { window.attachedSheet == nil && NSApp.keyWindow === window }
        try await expect("\(help).search", "Таймер")
        try await expect("\(help).topic.timer", "expanded")
        try require((window.firstResponder as? NSButton)?.accessibilityIdentifier() != "desktop.onboarding.help.open.timer",
                    "closing unrelated Settings focused the declined Help action")
        try await press("\(help).dismiss")
        try await expect(scope + "desktop.inspector", selection.uuidString)
        passed.append("a rejected mini-panel presentation keeps the desktop, Help topic, active query and selection available")
    }

    private func verifyPanelHelpHitAreas(in window: NSWindow) async throws {
        let help = "panel.onboarding.help"
        try await press(help)
        try await filterHelpToRecord(help, in: window)
        try await clickRecordHelpFromPadding(help, in: window)
        try await wait("the hit-tested Help action opens the mini editor") {
            self.editorSession.isPresented && self.controls.entries["editor.title"]?.isEnabled == true
        }
        try await press("editor.cancel")
        try await wait("Cancel restores mini help after the padding click") {
            !self.editorSession.hasActiveEditor && self.controls.entries["\(help).dismiss"]?.isEnabled == true
        }
        try await expect("\(help).topic.record", "expanded")
        try await press("\(help).dismiss")
        try require(store.records.isEmpty, "canceling the record launched from help changed saved data")
        passed.append("native pointer events reach the mini Help topic edge; AppKit hit-testing locates its action bezel")
    }

    private func clickRecordHelpFromPadding(_ help: String, in window: NSWindow) async throws {
        try await clickHelpTopic(.record, help: help, in: window)
        try await activateHitTestedHelpButton("\(help).open.record", help: help, in: window)
    }

    private func filterHelpToRecord(_ help: String, in window: NSWindow) async throws {
        try await filterHelp(help, to: .record, query: "чек-лист", in: window)
    }

    private func filterHelp(_ help: String, to topic: OnboardingHelpTopic, query: String, in window: NSWindow) async throws {
        try await replaceFocusedText(control: "\(help).search", text: query, inputWindow: window)
        try await wait("the filtered \(topic.rawValue) topic is the first visible Help row") {
            guard self.controls.entries["\(help).topic.timer"] == nil,
                  self.controls.entries["\(help).topic.countdown"] == nil,
                  let column = self.controls.inputFrame("\(help).topics", in: window),
                  let row = self.controls.inputFrame("\(help).topic.\(topic.rawValue)", in: window),
                  let viewport = self.controls.inputFrame("\(help).viewport", in: window) else { return false }
            return abs(row.minY - column.minY) <= 1 && viewport.insetBy(dx: -1, dy: -1).contains(row)
        }
    }

    private func activateHitTestedHelpButton(_ id: String, help: String, in window: NSWindow) async throws {
        let content = try value(window.contentView, "native Help content")
        try await wait("enabled native Help button is attached: \(id)") {
            self.nativeViews(NSButton.self, in: content).contains {
                $0.accessibilityIdentifier() == id && $0.isEnabled && $0.window === window
            }
        }
        let button = try value(nativeViews(NSButton.self, in: content).first { $0.accessibilityIdentifier() == id },
                               "native Help button \(id)")
        try require(button.alignment == .center, "expected a centered Help button title")
        let frame = button.bounds
        let click = CGPoint(x: frame.maxX - 5, y: frame.midY)
        let titleRight = frame.midX + ceil(button.attributedTitle.size().width) / 2
        try require(click.x > titleRight, "Help button padding click overlaps the actual title: \(id)")
        let position = button.convert(click, to: nil)
        let clipPoint = CGPoint(x: position.x, y: window.frame.height - position.y)
        let viewport = try await helpInputFrame("\(help).viewport", in: window)
        try require(viewport.contains(clipPoint), "Help button padding point is outside the scroll viewport: \(id)")
        let windowHitPoint = content.superview?.convert(position, from: nil) ?? position
        let windowHit = try value(content.hitTest(windowHitPoint), "Help padding must reach the native host")
        // SwiftUI can resolve window hit-testing to the platform container that
        // hosts the NSButton. Check the actual control's hit separately inside it.
        try require(windowHit === button || button.isDescendant(of: windowHit) || windowHit.isDescendant(of: button),
                    "Help padding hit an unrelated view: \(windowHit), expected host of \(id)")
        let parent = try value(button.superview, "native Help button parent")
        let buttonHit = button.hitTest(parent.convert(position, from: nil))
        try require(buttonHit === button || buttonHit?.isDescendant(of: button) == true,
                    "native button rejected the point outside its title: \(id)")
        button.performClick(nil)
    }

    private func verifyOnboardingHelpAndTimer() async throws {
        let prefix = "desktop.onboarding.help"
        let initialPreset = timer.configuration.defaultMinutes
        let alternatePreset = timer.configuration.presetsMinutes.first { $0 != initialPreset } ?? initialPreset
        let window = try value(desktopWindow(), "desktop Help window")
        try await press("desktop.onboarding.help")
        try await filterHelpToRecord(prefix, in: window)
        try await clickRecordHelpFromPadding(prefix, in: window)
        try await wait("help action opens the actual native editor") { self.desktopWindow()?.attachedSheet?.isKeyWindow == true }
        try await press("editor.cancel")
        try await wait("native Cancel returns to the help topic's original section") {
            self.desktopWindow()?.attachedSheet == nil && self.controls.value("desktop.section") == "events"
        }
        try await expect("\(prefix).search", "чек-лист")
        try await expect("\(prefix).topic.record", "expanded")
        try await replaceFocusedText(control: "\(prefix).search", text: "Таймер")
        try await wait("help search limits native task results") {
            self.controls.entries["\(prefix).topic.timer"]?.isEnabled == true
                && self.controls.entries["\(prefix).topic.record"]?.isEnabled != true
        }
        try await press("\(prefix).firstSteps")
        try await press("desktop.onboarding.firstSteps.dismiss")
        try await press("desktop.onboarding.help")
        try await press("\(prefix).topic.timer")
        try await press("\(prefix).open.timer")
        try await wait("timer instruction opens the actual mini-panel") {
            self.panelWindow()?.isKeyWindow == true && self.controls.entries["timer.start"]?.isEnabled == true
                && self.controls.entries["panel.onboarding.firstSteps.timer"]?.isEnabled != true
        }
        try await expect("timer.duration.focus", "\(initialPreset)")
        let timerPanel = try value(panelWindow(), "timer lesson mini-panel")
        try await captureWindowThemes("onboarding-panel-timer-lesson", window: timerPanel)
        try await press("settings.open")
        try await wait("Settings replaces the guidance") {
            self.controls.entries["settings.back"]?.isEnabled == true
                && self.controls.frame("panel.onboarding.tip.timer.message") == nil
        }
        try await expect("timer.duration.focus", "none")
        try await press("settings.back")
        try await press("panel.onboarding.help")
        try await press("panel.onboarding.help.topic.timer")
        try await press("panel.onboarding.help.open.timer")
        try await expect("timer.duration.focus", "\(initialPreset)")
        try await press("panel.onboarding.help")
        try await expect("timer.duration.focus", "none")
        try await press("panel.onboarding.help.dismiss")
        try await expect("timer.duration.focus", "none")
        try await press("panel.onboarding.help")
        try await press("panel.onboarding.help.firstSteps")
        try await wait("replay replaces the timer lesson") {
            self.controls.entries["panel.onboarding.firstSteps.timer"]?.isEnabled == true
                && self.controls.frame("panel.onboarding.tip.timer.message") == nil
        }
        try await expect("timer.duration.focus", "none")
        try await captureWindowThemes("onboarding-panel-replay-after-timer", window: timerPanel)
        try await press("panel.onboarding.firstSteps.timer")
        try await expect("timer.duration.focus", "\(initialPreset)")
        try await press("panel.onboarding.tip.timer.dismiss")
        try await expect("timer.duration.focus", "none")
        try await press("panel.onboarding.firstSteps.timer")
        try await expect("timer.duration.focus", "\(initialPreset)")
        try require(controls.frame("panel.onboarding.tip.timer.message") == nil, "dismissed timer hint returned")
        try await press("timer.duration.\(alternatePreset)")
        try await expect("timer.duration", "\(alternatePreset)")
        let start = Date()
        try await press("timer.start")
        try await wait("chosen preset started the real timer") {
            guard let deadline = self.timer.deadline else { return false }
            let intendedDuration = TimeInterval(alternatePreset * 60)
            return ((intendedDuration - 1)...(intendedDuration + 6)).contains(deadline.timeIntervalSince(start))
        }
        let runningDeadline = timer.deadline
        try await press("desktop.open")
        try await wait("desktop returns from the timer") { self.desktopWindow()?.isKeyWindow == true }
        try require(timer.deadline == runningDeadline, "moving between windows altered the timer deadline")

        try await press("desktop.onboarding.help")
        try await press("\(prefix).topic.timer")
        try await press("\(prefix).open.timer")
        try await wait("the timer lesson can return to a running timer") { self.panelWindow()?.isKeyWindow == true }
        try await press("timer.delete")
        try await expect("timer.duration.focus", "\(alternatePreset)")
        try await press("desktop.open")
        try await wait("desktop is key after deleting the guided timer") { self.desktopWindow()?.isKeyWindow == true }
        try await press("desktop.panel")
        try await wait("ordinary mini-panel reopen after timer deletion") { self.panelWindow()?.isKeyWindow == true }
        try await expect("timer.duration", "\(alternatePreset)")
        try await expect("timer.duration.focus", "none")
        try await captureWindowThemes("onboarding-panel-reopen-after-timer-deletion", window: timerPanel)
        try await press("desktop.open")
        try await wait("desktop remains available after the timer regression") { self.desktopWindow()?.isKeyWindow == true }
    }

    private func verifyWhatsNew() async throws {
        try await wait("loaded isolated highlights store") { !self.store.isLoading }
        try require(whatsNewWindow()?.isVisible != true, "highlights opened during background startup")
        let event = Countdown(title: "Поездка", date: Day(store.tomorrow), emoji: "")
        let seeded = await store.save(event, primary: false)
        try require(seeded, "cannot seed highlights event")
        try await wait("status item attached to screen") { self.statusButton()?.window?.screen != nil }
        let savedBytes = try Data(contentsOf: configuration.dataURL)
        try require(store.beginMaterialResolution(), "cannot reserve pending material intake")
        showWhatsNew()
        try require(whatsNewWindow()?.isVisible != true, "highlights interrupted pending material intake")
        store.endMaterialResolution()
        try require(editorSession.beginPanelEditor(), "cannot reserve retained draft")
        showPanel()
        try await wait("retained mini editor visible") { self.controls.frame("editor.new") != nil }
        showWhatsNew()
        try require(whatsNewWindow()?.isVisible != true, "highlights interrupted an active editor")
        try await press("editor.cancel")
        try await wait("mini editor Cancel finished cleanup") {
            !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence
        }
        hideDesktop()
        timer.start(minutes: timer.configuration.defaultMinutes)
        let runningDeadline = timer.deadline
        try await wait("mini panel and its status item finish native activation") {
            self.panelWindow()?.occlusionState.contains(.visible) == true
                && self.panelWindow()?.isKeyWindow == true && self.statusButton()?.window?.screen != nil
        }
        pressStatusItem()
        try await wait("mini panel is hidden and its status item has a screen anchor") {
            self.panelWindow()?.isVisible == false && self.panelWindow()?.occlusionState.contains(.visible) == false
                && self.statusButton()?.window?.screen != nil
        }
        pressStatusItem()
        try await wait("automatic highlights visible after safe explicit opening") { self.whatsNewWindow()?.isVisible == true }
        let window = try value(whatsNewWindow(), "native highlights window")
        try require(window.contentView?.bounds.size == NSSize(width: 430, height: 560),
                    "highlights content shrank or clipped instead of 430x560")
        try await expect("whatsnew.content", WhatsNewView.releaseID)
        try require(panelWindow()?.isVisible != true, "mini floats over highlights")
        try require(timer.deadline == runningDeadline, "highlights changed timer deadline")
        let priorContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let priorMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: priorContrast, reduceMotion: priorMotion) }
        for contrast in [false, true] {
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: contrast, reduceMotion: true)
            for scheme in [ColorScheme.light, .dark] {
                visualEnvironment.colorSchemeOverride = scheme
                try await Task.sleep(nanoseconds: 100_000_000)
                try capture("whats-new-\(scheme == .dark ? "dark" : "light")\(contrast ? "-contrast" : "")", window: window)
            }
        }
        try await wait("highlights key window for Escape") { window.isKeyWindow }
        let escape = try value(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 0x35),
            "native Escape event")
        NSApp.sendEvent(escape)
        try await wait("highlights closed normally") { !window.isVisible }
        showDesktop()
        try require(!window.isVisible, "highlights repeated after one presentation")
        try await press("desktop.create")
        try await replaceFocusedText(control: "editor.title", text: "Черновик перед новостями")
        showWhatsNew()
        try require(!window.isVisible && editorSession.hasActiveEditor, "manual highlights replaced an editor")
        try await expect("editor.title", "Черновик перед новостями")
        try await press("editor.cancel")
        try await wait("retained draft cancelled normally") {
            !self.editorSession.hasActiveEditor && self.desktopWindow()?.attachedSheet == nil
        }
        showWhatsNew()
        try await wait("manual highlights reopened") { window.isVisible }
        try require(editorSession.beginPanelEditor(), "cannot reserve work before highlights close")
        hideDesktop()
        try await press("whatsnew.dismiss")
        try await wait("manual highlights dismissed") { !window.isVisible }
        try await Task.sleep(nanoseconds: 100_000_000)
        try require(panelWindow()?.isVisible != true, "highlights close reopened panel over active work")
        editorSession.endPanelEditor()
        try await wait("close-time reservation cleanup finished") { !self.store.hasPendingPersistence }
        showDesktop()
        try await press("desktop.settings")
        try await wait("desktop settings attached") { self.desktopWindow()?.attachedSheet != nil }
        try await press("settings.whats-new")
        try await wait("highlights from desktop Settings after native dismissal") {
            window.isVisible && self.desktopWindow()?.attachedSheet == nil
        }
        try await press("whatsnew.dismiss")
        try await wait("desktop Settings highlights closed") { !window.isVisible }
        hideDesktop()
        showPanel()
        try await press("settings.open")
        try await wait("mini Settings navigation ready") {
            self.controls.frame("settings.back") != nil && self.panelWindow()?.isKeyWindow == true
        }
        try await press("settings.whats-new")
        try await wait("highlights from mini Settings") { window.isVisible }
        try await press("whatsnew.dismiss")
        try await wait("mini Settings restored after highlights") {
            !window.isVisible && self.panelWindow()?.isVisible == true
        }
        try await press("settings.back")
        try require(timer.deadline == runningDeadline, "reopening highlights changed timer")
        let after = try Data(contentsOf: configuration.dataURL)
        try require(savedBytes == after, "highlights changed event bytes")
        timer.delete()
        passed.append("native highlights: background/editor deferral, first safe mini opening, one-time and manual reopen, retained timer/data, four theme/contrast captures")
    }

    private func verifyMaterialIntakeWithoutStatus() async throws {
        try await wait("loaded isolated material store") { !self.store.isLoading }
        try require(store.active.isEmpty, "material fixture must start empty")
        let priorContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let priorMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: priorContrast, reduceMotion: priorMotion) }
        let event = Countdown(title: "Материалы поездки", date: Day(store.tomorrow), emoji: "")
        let seeded = await store.save(event, primary: false)
        try require(seeded, "cannot seed material event")
        showDesktop()
        try await wait("material event rendered in desktop") {
            self.controls.entries["desktop.event.\(event.id)"]?.isEnabled == true
                && self.controls.frame("desktop.event.\(event.id)") != nil
        }
        let host = try value(desktopWindow(), "material desktop")
        let footerBefore = try value(controls.frame("desktop.settings"), "desktop footer before addition")
        let source = configuration.homeURL.appendingPathComponent("MaterialSource.txt")
        let bytes = Data("Материалы поездки\n\nПроверить адрес и документы.\n".utf8)
        try bytes.write(to: source)
        let payload = EventMaterials(files: [source], links: [EventLink(address: "https://example.com/materials")])
        let added = await store.appendMaterials(payload, to: event.id)
        try require(added, "material addition failed")
        try await expect("desktop.attachments.indicator.\(event.id)", "1")
        try await expect("desktop.links.indicator.\(event.id)", "1")
        try require(controls.entries["materials.undo"] == nil && controls.entries["materials.status"] == nil,
                    "saved addition exposes removed undo/status row in desktop")
        let footerAfter = try value(controls.frame("desktop.settings"), "desktop footer after addition")
        try require(abs(footerAfter.minY - footerBefore.minY) < 1, "addition shifts desktop footer")
        for highContrast in [false, true] {
          accessibilitySettings.setIsolatedCaptureOverrides(highContrast: highContrast, reduceMotion: priorMotion)
          for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 100_000_000)
            try capture("desktop-materials-no-status-\(scheme == .dark ? "dark" : "light")\(highContrast ? "-contrast" : "")", window: host)
          }
        }
        showPanel()
        try await expect("panel.attachments.toggle.\(event.id)", "collapsed")
        try await expect("panel.links.toggle.\(event.id)", "collapsed")
        try require(controls.entries["materials.undo"] == nil && controls.entries["materials.status"] == nil,
                    "saved addition exposes removed undo/status row in mini")
        let panel = try value(panelWindow(), "material mini panel")
        try require(panel.frame.width == 390 && panel.frame.height == 600, "mini panel dimensions changed")
        for highContrast in [false, true] {
          accessibilitySettings.setIsolatedCaptureOverrides(highContrast: highContrast, reduceMotion: priorMotion)
          for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 100_000_000)
            try capture("mini-materials-no-status-\(scheme == .dark ? "dark" : "light")\(highContrast ? "-contrast" : "")", window: panel)
          }
        }
        let stored = try value(store.active.first(where: { $0.id == event.id }), "added materials")
        let attachment = try value(stored.attachments.first, "saved material file")
        let copyURL = try value(await store.attachmentThumbnailURL(attachment, eventID: event.id), "owned material URL")
        let copyBytes = try Data(contentsOf: copyURL)
        let originalBytes = try Data(contentsOf: source)
        try require(copyBytes == bytes && originalBytes == bytes, "material bytes differ")
        let reloaded = try await CountdownRepository(fileURL: configuration.homeURL
            .appendingPathComponent("Application Support/CountdownManager/countdowns.json")).load()
        try require(reloaded.items.first(where: { $0.id == event.id }) == stored,
                    "immediate material addition does not survive repository reload")
        let persistedBeforeEditor = try Data(contentsOf: configuration.homeURL
            .appendingPathComponent("Application Support/CountdownManager/countdowns.json"))
        try await press("event.edit.\(event.id)")
        try await wait("material editor visible in mini") {
            self.editorSession.isPresented && self.controls.frame("editor.edit") != nil
        }
        for highContrast in [false, true] {
          accessibilitySettings.setIsolatedCaptureOverrides(highContrast: highContrast, reduceMotion: priorMotion)
          for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 100_000_000)
            try capture("material-editor-\(scheme == .dark ? "dark" : "light")\(highContrast ? "-contrast" : "")", window: panel)
          }
        }
        try await press("editor.cancel")
        try await wait("material editor Cancel returns") { !self.editorSession.hasActiveEditor }
        let persistedAfterEditor = try Data(contentsOf: configuration.homeURL
            .appendingPathComponent("Application Support/CountdownManager/countdowns.json"))
        try require(persistedAfterEditor == persistedBeforeEditor, "editor Cancel changed saved material data")
        for highContrast in [false, true] {
          accessibilitySettings.setIsolatedCaptureOverrides(highContrast: highContrast, reduceMotion: priorMotion)
          for scheme in [ColorScheme.light, .dark] {
            let composer = TextAttachmentComposer(text: "Инструкция к поездке\n\nДокументы и билеты взять с собой.\n",
                eventTitle: event.title, submit: { _ in false }, cancel: {})
                .environmentObject(accessibilitySettings)
                .environment(\.colorScheme, scheme)
                .frame(width: 430, height: 600)
            let controller = NSHostingController(rootView: composer)
            let fixture = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 600),
                                   styleMask: [.titled], backing: .buffered, defer: false)
            fixture.contentViewController = controller
            fixture.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            fixture.makeKeyAndOrderFront(nil)
            try await Task.sleep(nanoseconds: 100_000_000)
            try capture("material-composer-native-fixture-\(scheme == .dark ? "dark" : "light")\(highContrast ? "-contrast" : "")", window: fixture)
            fixture.orderOut(nil)
          }
        }
        passed.append("file/link addition persists owned bytes and original; no addition undo/status controls on desktop or mini; fixed footer/panel and collapsed sections retained")
    }

    private func runAttachmentFocusedChecks() async throws {
        try await wait("loaded isolated attachment store") { !self.store.isLoading }
        try require(store.active.isEmpty, "focused attachment fixture must start empty")
        for title in ["Соседнее событие", "Встреча после проверки файлов"] {
            let event = Countdown(title: title, date: Day(store.tomorrow), emoji: "")
            let saved = await store.save(event, primary: false)
            try require(saved, "cannot seed focused attachment survivor")
        }
        showDesktop()
        try await wait("focused attachment desktop appears") {
            self.desktopWindow()?.isVisible == true && self.controls.entries["desktop.root"] != nil
        }
        try await verifyAttachmentThumbnails()
        try await verifyQuickPreviewWorkflow()
    }

    private func verifyDetailPressFeedback() async throws {
        try await wait("isolated detail store loaded") { !self.store.isLoading && !self.store.isLoadingRecords }
        try require(store.active.isEmpty && store.records.isEmpty, "detail press requires a fresh isolated profile")
        let event = Countdown(title: "Выходные за городом", note: "Встреча в субботу в 10:00.",
                              date: store.today, emoji: "", subtasks: [
                                try Subtask(text: "Уточнить время отправления"),
                                try Subtask(text: "Подготовить маршрут", isCompleted: true)
                              ])
        let record = UndatedRecord(title: "Список покупок", note: "Зайти в магазин по дороге домой.",
                                   subtasks: [try Subtask(text: "Батарейки"), try Subtask(text: "Лампочки")])
        let savedEvent = await store.save(event, primary: true)
        let savedRecord = await store.saveRecord(record)
        try require(savedEvent && savedRecord, "cannot seed detail press fixtures")
        let records = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let originals = try [configuration.dataURL, records].map { try Data(contentsOf: $0) }
        showDesktop()
        let window = try value(desktopWindow(), "detail press window")
        window.setContentSize(DesktopWindowController.minimumContentSize)
        try await expect("desktop.inspector", event.id.uuidString)
        let actions = [("desktop.favorite.\(event.id)", "star.fill"), ("desktop.detail.edit", "pencil"),
                       ("desktop.detail.copy", "doc.on.doc"), ("desktop.detail.exportPDF", EventPDF.symbol),
                       ("desktop.detail.delete", "trash")]
        try await checkHeaderPresses(actions, name: "event", window: window)
        try await press("desktop.section.records")
        try await expect("desktop.inspector", record.id.uuidString)
        try await checkHeaderPresses([("desktop.record.detail.edit", "pencil"), ("desktop.record.detail.delete", "trash")],
                                     name: "record", window: window)
        let final = try [configuration.dataURL, records].map { try Data(contentsOf: $0) }
        try require(originals == final, "cancelling a header press changed saved data")
        passed.append("verifyDetailPressFeedback: seven header actions, held and cancelled, normal and reduced motion")
    }

    private func checkHeaderPresses(_ actions: [(String, String)], name: String, window: NSWindow) async throws {
        let ids = actions.map { $0.0 }
        let content = try value(window.contentView, "detail press content")
        for reduced in [false, true] {
            let scheme: ColorScheme = reduced ? .light : .dark
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: reduced, reduceMotion: reduced)
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: reduced ? .aqua : .darkAqua)
            try await wait("visible \(name) header actions") {
                window.isKeyWindow && ids.allSatisfy { self.controls.inputFrame($0, in: window) != nil }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
            let label = "detail-\(name)-\(reduced ? "reduced" : "normal")"
            let frames = try ids.map { try value(controls.inputFrame($0, in: window), $0) }
            try capture(label + "-before", window: window)
            for (index, id) in ids.enumerated() {
                let frame = frames[index]
                let inside = CGPoint(x: frame.minX + 3, y: frame.midY)
                let outside = CGPoint(x: frame.midX, y: frame.maxY + 36)
                let symbol = "desktop.pressedSymbol." + actions[index].1
                let initial = try value(controls.frame(symbol), "initial glyph frame for " + id)
                let original = try detailSymbolPixels(content, frame: frame, window: window)
                try postReorderMouse(.leftMouseDown, at: inside, in: window)
                try await Task.sleep(nanoseconds: 220_000_000)
                let held = try detailSymbolPixels(content, frame: frame, window: window)
                let heldGlyph = try value(controls.frame(symbol), "held glyph frame for " + id)
                let heldFrames = ids.map { controls.inputFrame($0, in: window) }
                if index == ids.count - 1 { try capture(label + "-held", window: window) }
                try postReorderMouse(.leftMouseDragged, at: outside, in: window)
                try postReorderMouse(.leftMouseUp, at: outside, in: window)
                let scale = heldGlyph.width / initial.width
                let expected: CGFloat = reduced ? 1 : 0.96
                let difference = zip(original, held).reduce(0.0) { $0 + abs($1.0 - $1.1) }
                let originalInk = original.reduce(0, +)
                let observation = "\(id) reduced=\(reduced) scale=\(scale) pixelChange=\(difference / originalInk)"
                try require(heldFrames == frames.map(Optional.some), "hit targets moved during press: " + observation)
                try require(abs(scale - expected) < 0.005 && abs(heldGlyph.height / initial.height - expected) < 0.005,
                            "unexpected transformed label size: " + observation)
                try require(difference > originalInk * 0.02, "no visible press: " + observation)
                if reduced {
                    try require(held.reduce(0, +) < originalInk * 0.95, "expected a dimmed symbol: " + observation)
                }
                try await wait("restore after release: " + observation) {
                    guard self.controls.frame(symbol) == initial,
                          let restored = try? self.detailSymbolPixels(content, frame: frame, window: window) else { return false }
                    return zip(original, restored).reduce(0.0) { $0 + abs($1.0 - $1.1) } < originalInk * 0.02
                }
                try require(window.attachedSheet == nil && !editorSession.hasActiveEditor
                            && controls.entries["desktop.delete.confirm"]?.isEnabled != true
                            && controls.entries["desktop.record.delete.confirm"]?.isEnabled != true,
                            "cancelled press triggered an action: " + observation)
                passed.append(observation)
            }
            try capture(label + "-cancelled", window: window)
        }
    }

    // Font hinting can change ink coverage independently of the transform. Check visible feedback separately.
    private func detailSymbolPixels(_ content: NSView, frame: CGRect, window: NSWindow) throws -> [Double] {
        let windowRect = CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
        let rect = content.convert(windowRect, from: nil)
        let bitmap = try value(content.bitmapImageRepForCachingDisplay(in: rect), "button bitmap")
        content.cacheDisplay(in: rect, to: bitmap)
        let background = try value(bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB), "button background")
        var pixels: [Double] = []
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let weight = abs(pixel.redComponent - background.redComponent)
                    + abs(pixel.greenComponent - background.greenComponent)
                    + abs(pixel.blueComponent - background.blueComponent)
                pixels.append(weight)
            }
        }
        try require(pixels.reduce(0, +) > 1, "header symbol not visible at \(frame)")
        return pixels
    }

    private func captureOffscreenEventPDF() async throws {
        try await wait("isolated event PDF store loaded") { !self.store.isLoading }
        try require(store.active.isEmpty && desktopWindow() == nil && !NSApp.isActive,
                    "event PDF captures require an empty inactive fixture")
        let checklist = try [
            Subtask(text: "Проверить время отправления"),
            Subtask(text: "Взять документы и зарядное устройство"),
            Subtask(text: "Купить билеты", isCompleted: true)
        ]
        let favorite = Countdown(title: "Поездка на выходные", note: "Встречаемся у главного входа.",
                                 date: store.today, emoji: "", subtasks: checklist)
        let ordinary = Countdown(title: "Подготовить материалы к понедельнику и разослать участникам",
                                 date: Day(store.tomorrow), emoji: "")
        let favoriteSaved = await store.save(favorite, primary: true)
        let ordinarySaved = await store.save(ordinary, primary: false)
        try require(favoriteSaved && ordinarySaved, "could not seed event PDF fixtures")

        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: store, updates: updates, editorSession: editorSession,
            keepAwake: keepAwake, weather: weather, accessibilitySettings: accessibilitySettings,
            visualEnvironment: visualEnvironment, appPreferences: appPreferences, showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) }
        ), editorSession: editorSession)
        let desktop = try value(controller.window, "event PDF desktop")
        if desktop.contentMinSize.width > 0 { desktop.setContentSize(desktop.contentMinSize) }
        let mini = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        mini.isReleasedWhenClosed = false
        mini.contentViewController = NSHostingController(rootView: CountdownManagerRootView(
            timer: timer, store: store, updates: updates, editorSession: editorSession, keepAwake: keepAwake, weather: weather,
            accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment, appPreferences: appPreferences
        ).uiSmokeControlScope("event-pdf-mini."))
        defer { mini.close(); controller.close() }
        captureFixture = ["scenario": "event-pdf", "data": "synthetic",
                          "interaction": "layout only; neither fixture was ordered or activated"]
        try await captureWindowThemes("event-pdf-desktop", window: desktop)
        try await captureWindowThemes("event-pdf-mini", window: mini)
        let export = try value(controls.frame("desktop.detail.exportPDF"), "desktop PDF button")
        let copy = try value(controls.frame("desktop.detail.copy"), "desktop copy button")
        let trash = try value(controls.frame("desktop.detail.delete"), "desktop trash button")
        try require(abs(export.width - 28) < 1 && abs(export.height - 28) < 1
                    && copy.maxX <= export.minX && export.maxX <= trash.minX,
                    "the PDF button must fit between copy and trash")
        for event in [favorite, ordinary] {
            let menu = try value(controls.frame("event-pdf-mini.event.actions.\(event.id)"), "mini event actions")
            let edit = try value(controls.frame("event-pdf-mini.event.edit.\(event.id)"), "mini edit button")
            try require(abs(menu.width - 28) < 1 && abs(menu.height - 28) < 1 && edit.maxX <= menu.minX,
                        "the mini event menu must fit its existing 28-point slot")
        }
        let sample = configuration.homeURL.appendingPathComponent("Captures/event-pdf-example.pdf")
        try await EventPDFFileWriter().write(EventPDF(event: favorite), to: sample)
        try require(!NSApp.isActive && !desktop.isVisible && !mini.isVisible, "event PDF captures activated the app")
        passed.append("desktop and mini-panel event PDF controls captured offscreen in both appearances")
    }

    private func captureOffscreenAttachmentReader() async throws {
        try await wait("isolated attachment capture store loaded") { !self.store.isLoading }
        try require(store.active.isEmpty && store.records.isEmpty && desktopWindow() == nil && !NSApp.isActive,
                    "offscreen attachment capture requires an empty inactive desktop fixture")
        let directory = configuration.homeURL.appendingPathComponent("ReaderCaptureMedia", isDirectory: true)
        let sources = try UISmokeAttachmentMedia.make(in: directory, realisticPreview: true)
        let boundarySources = try await Task.detached {
            try UISmokeAttachmentMedia.makeReaderBoundaryMedia(in: directory)
        }.value
        let boundaries = try await seedReaderCaptureRecord(title: "Границы просмотра вложений", sources: boundarySources)
        let form = try UISmokeAttachmentMedia.makeReaderPDFForm(in: directory)
        let formRecord = try await seedReaderCaptureRecord(title: "Форма PDF", sources: [form])
        let record = try await seedReaderCaptureRecord(title: "Подготовить буклет к печати",
                                                       note: "Материалы для сверки с типографией.",
                                                       sources: [sources[1], sources[4], sources[0]])
        let attachments = record.attachments
        let recordsURL = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/records.json")
        let beforeRecords = try Data(contentsOf: recordsURL)
        let beforeCopies = try attachmentTreeSnapshot(in: "RecordAttachments")

        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: store, updates: updates, editorSession: editorSession,
            keepAwake: keepAwake, weather: weather, accessibilitySettings: accessibilitySettings,
            visualEnvironment: visualEnvironment, appPreferences: appPreferences, showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) }
        ), editorSession: editorSession)
        let host = try value(controller.window, "offscreen attachment reader window")
        let content = try value(host.contentView, "offscreen attachment reader content")
        defer { controller.close() }
        host.setContentSize(NSSize(width: 960, height: 640))
        captureFixture = ["scenario": "desktop-attachment-reader-offscreen", "data": "synthetic",
                          "interaction": "in-process controls; window not ordered or activated",
                          "pdfPixels": "cacheDisplay captures PDF chrome only; native viewport printed separately"]
        content.layoutSubtreeIfNeeded()
        content.display()
        try await press("desktop.section.records")
        try await press("desktop.record.\(record.id)")
        try await press("desktop.attachments.open.\(record.id).\(attachments[0].id)")
        try await requireDesktopReaderSelection(attachments[0], index: 0, count: 3, renderer: "pdf", host: host)
        try await captureReaderPDF(host: host, attachmentID: attachments[0].id)
        captureFixture?["pdfPixels"] = nil

        try await press("desktop.attachment.preview.next")
        try await requireDesktopReaderSelection(attachments[1], index: 1, count: 3, renderer: "text", host: host)
        try await captureReaderText(host: host)

        try await press("desktop.attachment.preview.next")
        try await requireDesktopReaderSelection(attachments[2], index: 2, count: 3, renderer: "image", host: host)
        try await requireActualSizeReaderImage(host: host, width: 1280, height: 840)
        try await press("desktop.attachment.document.fit-width")
        try await captureWindowThemes("desktop-attachment-reader-image", window: host)

        try await press("desktop.attachment.preview.back")
        try await requireDesktopReaderReturn(host: host, ownerID: record.id)
        try await verifyReaderBoundaries(record: boundaries, host: host)
        try await verifyReadOnlyReaderForm(record: formRecord, source: form, host: host)
        let afterRecords = try Data(contentsOf: recordsURL)
        let afterCopies = try attachmentTreeSnapshot(in: "RecordAttachments")
        try require(beforeRecords == afterRecords && beforeCopies == afterCopies, "offscreen reader mutated persisted record data")
        try require(!host.isVisible && !host.isKeyWindow && !NSApp.isActive,
                    "offscreen attachment capture ordered or activated a native window")
        passed.append("offscreen production reader opened the record's files, rendered the source raster at 100%, and returned without ordering a window or changing JSON or copies")
    }

    private func seedReaderCaptureRecord(title: String, note: String? = nil, sources: [URL]) async throws -> UndatedRecord {
        let draft = UUID()
        let began = await store.beginRecordAttachmentDraft(draft)
        try require(began, "cannot prepare reader capture fixtures")
        var attachments: [EventAttachment] = []
        for source in sources {
            let imported = await store.importAttachment(from: source, draftID: draft)
            attachments.append(try value(imported, "reader capture attachment"))
        }
        let record = UndatedRecord(title: title, note: note, attachments: attachments)
        let saved = await store.saveRecord(record)
        await store.discardAttachmentDraft(draft)
        try require(saved, "cannot save the isolated reader capture record")
        return record
    }

    private func captureReaderPDF(host: NSWindow, attachmentID: UUID) async throws {
        let preview = "desktop.attachment.preview"
        let document = "desktop.attachment.document"
        let content = try value(host.contentView, "offscreen PDF reader hierarchy")
        let pdf = try value(nativeViews(PDFView.self, in: content).first, "offscreen native PDF view")
        let first = try value(pdf.document?.page(at: 0), "first offscreen PDF page")
        let second = try value(pdf.document?.page(at: 1), "second offscreen PDF page")
        try require(first.string?.contains("Условия печати") == true, "PDFKit did not mount the source document's text")
        try require(first.bounds(for: pdf.displayBox).width == 612 && second.bounds(for: pdf.displayBox).width == 960,
                    "mixed PDF fixture lost its distinct page widths")
        try await wait("document fit already contains the widest page while on the portrait page") {
            self.readerViewportCentersPage(first, in: pdf) && self.pdfPageFitsWidth(second, in: pdf)
        }
        let canvas = try value(controls.frame(preview + ".canvas"), "visible-sidebar PDF viewport")
        let nativeWidth = pdf.bounds.width
        let initialScale = pdf.scaleFactor
        try await press(preview + ".sidebar")
        try await expect(preview + ".sidebar", "hidden")
        try await wait("hiding the sidebar expands the actual PDF reading viewport") {
            (self.controls.frame(preview + ".canvas")?.width ?? 0) > canvas.width + 100
                && pdf.bounds.width > nativeWidth + 100 && pdf.scaleFactor > initialScale + 0.02
        }
        try await expect(preview, attachmentID.uuidString)
        try await press(preview + ".sidebar")
        try await expect(preview + ".sidebar", "visible")
        // The SwiftUI geometry preference can settle before PDFKit fits its AppKit viewport.
        try await wait("showing the sidebar restores both native PDF width and fitting scale") {
            abs((self.controls.frame(preview + ".canvas")?.width ?? 0) - canvas.width) < 1
                && abs(pdf.bounds.width - nativeWidth) < 1 && abs(pdf.scaleFactor - initialScale) < 0.02
        }
        try await press(document + ".zoom-in")
        try await wait("zoom control increases offscreen PDFKit scale") { pdf.scaleFactor > initialScale + 0.02 }
        try await press(document + ".fit-width")
        try await wait("fit width restores native scale") { abs(pdf.scaleFactor - initialScale) < 0.02 }
        pdf.go(to: second)
        try await expect(document + ".page", "2/2")
        try await wait("the landscape page uses the same document fit") {
            self.readerViewportCentersPage(second, in: pdf) && self.pdfPageFitsWidth(second, in: pdf)
                && abs(pdf.scaleFactor - initialScale) < 0.001
        }
        pdf.go(to: first)
        try await expect(document + ".page", "1/2")
        try await wait("returning to the portrait page keeps the document fit") {
            self.readerViewportCentersPage(first, in: pdf) && abs(pdf.scaleFactor - initialScale) < 0.001
        }
        let nativePrint = pdf.dataWithPDF(inside: pdf.bounds)
        let printedPage = PDFDocument(data: nativePrint)?.page(at: 0)?.string
        try require(printedPage?.contains("Условия печати") == true, "native PDF viewport print omitted its fitted text")
        try nativePrint.write(to: configuration.homeURL.appendingPathComponent("desktop-reader-pdf-native-region.pdf"))
        try await captureWindowThemes("desktop-attachment-reader-pdf", window: host)
        passed.append("native PDFKit opened two textual pages; fit width, zoom, page changes, and sidebar width behaved in the offscreen window; its viewport print retained source text")
        try await verifyWideReaderFitBoundary(host: host, pdf: pdf, first: first, second: second)
    }

    private func verifyReaderScrollbarStyle(in pdf: PDFView, page: PDFPage) async throws {
        let scroll = try value(pdf.documentView?.enclosingScrollView, "native PDF scroll view for scrollbar style")
        let original = scroll.scrollerStyle
        let originalAutohidesScrollers = scroll.autohidesScrollers
        // Reserve actual legacy scroller space in the isolated portrait-only fixture.
        scroll.autohidesScrollers = false
        defer {
            scroll.scrollerStyle = original
            scroll.autohidesScrollers = originalAutohidesScrollers
        }
        scroll.scrollerStyle = .overlay
        try await wait("overlay scrollbars complete the document fit") {
            self.pdfPageFitsWidth(page, in: pdf)
        }
        let viewWidth = pdf.bounds.width
        let overlayWidth = readerPDFViewport(in: pdf).width
        let overlayScale = pdf.scaleFactor
        scroll.scrollerStyle = .legacy
        try await wait("legacy scrollbars refit at the narrower clip without resizing the window") {
            abs(pdf.bounds.width - viewWidth) < 1 && self.readerPDFViewport(in: pdf).width < overlayWidth - 5
                && pdf.scaleFactor < overlayScale - 0.005 && self.pdfPageFitsWidth(page, in: pdf)
                && self.readerViewportCentersPage(page, in: pdf)
        }
        scroll.scrollerStyle = .overlay
        try await wait("returning to overlay scrollbars restores the original width and fit") {
            abs(self.readerPDFViewport(in: pdf).width - overlayWidth) < 1 && abs(pdf.scaleFactor - overlayScale) < 0.001
                && self.pdfPageFitsWidth(page, in: pdf) && self.readerViewportCentersPage(page, in: pdf)
        }
    }

    private func verifyWideReaderFitBoundary(host: NSWindow, pdf: PDFView, first: PDFPage, second: PDFPage) async throws {
        let content = try value(host.contentView, "wide PDF reader host")
        let originalSize = content.bounds.size
        defer { host.setContentSize(originalSize) }
        // Match the recording: the landscape width now determines one scale for both pages.
        let viewportSize = NSSize(width: 1_403, height: 968)
        host.setContentSize(NSSize(width: originalSize.width + viewportSize.width - pdf.bounds.width,
                                   height: originalSize.height + viewportSize.height - pdf.bounds.height))
        try await wait("mixed PDF reaches the recorded wide size with a shared landscape fit") {
            abs(pdf.bounds.width - viewportSize.width) < 2 && abs(pdf.bounds.height - viewportSize.height) < 2
                && (1.35..<1.50).contains(pdf.scaleFactor) && self.pdfPageFitsWidth(second, in: pdf)
                && self.readerViewportCentersPage(first, in: pdf)
        }
        try verifyReaderScrollPhaseEncoding()
        try await scrollSequenceThroughReaderPDF(pdf, toward: second, status: "2/2", direction: -1)
        try await scrollSequenceThroughReaderPDF(pdf, toward: first, status: "1/2", direction: 1)
        try require(pdfPageFitsWidth(second, in: pdf), "precise scrolling must keep the widest page fitted")
        passed.append("native precise pixel scrolling traverses mixed PDF pages both ways at one scale during motion and settling; phase encoding checked separately")
    }

    private func verifyReaderScrollPhaseEncoding() throws {
        // Delivering gesture phases to an unordered NSScrollView enters AppKit tracking without
        // a window event stream. Verify their encoding independently of hidden-window movement.
        for (phase, expected) in [(CGScrollPhase.began, NSEvent.Phase.began), (.changed, .changed), (.ended, .ended)] {
            let event = try makePreciseReaderScroll(vertical: -24, phase: phase)
            try require(event.hasPreciseScrollingDeltas && event.phase == expected && event.momentumPhase.isEmpty,
                        "AppKit did not decode the local gesture event phase")
        }
        let continuation = try value(CGMomentumScrollPhase(rawValue: 2), "Core Graphics momentum continuation phase")
        for (phase, expected) in [(CGMomentumScrollPhase.begin, NSEvent.Phase.began), (continuation, .changed), (.end, .ended)] {
            let event = try makePreciseReaderScroll(vertical: -24, momentum: phase)
            try require(event.hasPreciseScrollingDeltas && event.phase.isEmpty && event.momentumPhase == expected,
                        "AppKit did not decode the local momentum event phase")
        }
    }

    private func scrollSequenceThroughReaderPDF(_ pdf: PDFView, toward page: PDFPage, status: String,
                                                direction: Int32) async throws {
        let scroll = try value(pdf.documentView?.enclosingScrollView, "native PDF scroll view for precise inputs")
        let clip = scroll.contentView
        let scale = pdf.scaleFactor
        let start = clip.bounds.minY
        let scrollDirection = -CGFloat(direction)
        var previous = start
        var scaleChanged = false
        let observer = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: pdf, queue: .main) { _ in
            if abs(pdf.scaleFactor - scale) >= 0.001 { scaleChanged = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // A stream of small pixel steps followed by decreasing deltas tests actual movement
        // through the same view without posting input outside this process or starting tracking.
        let magnitudes = Array(repeating: Int32(60), count: 18) + [76, 60, 44, 30, 18, 10, 4]
        for magnitude in magnitudes {
            let event = try makePreciseReaderScroll(vertical: magnitude * direction)
            try require(event.hasPreciseScrollingDeltas && event.phase.isEmpty && event.momentumPhase.isEmpty,
                        "the hidden reader expects a nontracking AppKit pixel event")
            scroll.scrollWheel(with: event)
            pdf.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
            let offset = clip.bounds.minY
            try require(!scaleChanged && abs(pdf.scaleFactor - scale) < 0.001
                        && (offset - previous) * scrollDirection >= -1,
                        "precise PDF scrolling changed zoom or reversed viewport motion")
            previous = offset
        }
        try require((previous - start) * scrollDirection * scale > 300,
                    "precise native PDF scrolling did not actually move the document")
        try await expect("desktop.attachment.document.page", status)
        try await expect("desktop.attachment.document.fit-width", "selected")
        try await Task.sleep(nanoseconds: 500_000_000)
        try require(!scaleChanged && abs(pdf.scaleFactor - scale) < 0.001
                    && abs(clip.bounds.minY - previous) < 1
                    && controls.value("desktop.attachment.document.page") == status && readerViewportCentersPage(page, in: pdf),
                    "precise scrolling did not settle on \(status) at its original scale and position")
    }

    private func makePreciseReaderScroll(vertical: Int32 = 0, horizontal: Int32 = 0, phase: CGScrollPhase? = nil,
                                         momentum: CGMomentumScrollPhase = .none) throws -> NSEvent {
        let event = try value(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                        wheel1: vertical, wheel2: horizontal, wheel3: 0), "local reader pixel event")
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
        return try value(NSEvent(cgEvent: event), "native reader scroll event")
    }

    private func pdfPageFitsWidth(_ page: PDFPage, in pdf: PDFView) -> Bool {
        let viewport = readerPDFViewport(in: pdf)
        let pageRect = pdf.convert(page.bounds(for: pdf.displayBox), from: page)
        return viewport.width > 100 && pageRect.width > viewport.width * 0.92
            && pageRect.minX >= viewport.minX - 1 && pageRect.maxX <= viewport.maxX + 1
    }

    private func verifyReadOnlyReaderForm(record: UndatedRecord, source: URL, host: NSWindow) async throws {
        let attachment = try value(record.attachments.first, "fillable PDF attachment")
        let copy = try value(await store.attachmentThumbnailURL(attachment, recordID: record.id), "owned PDF form copy")
        let originalBytes = try Data(contentsOf: source)
        let original = try value(PDFDocument(data: originalBytes), "fillable PDF source document")
        let originalPage = try value(original.page(at: 1), "second page of source form")
        let originalCheckbox = try value(originalPage.annotations.first { $0.fieldName == "confirmation" }, "editable source checkbox")
        let originalText = try value(originalPage.annotations.first { $0.fieldName == "details" }, "editable source text field")
        let originalValue = try value(originalText.widgetStringValue, "populated source text value")
        try require(!originalCheckbox.isReadOnly && originalCheckbox.buttonWidgetState == .offState,
                    "source fixture must contain an unchecked editable widget on page two")
        try require(original.allowsFormFieldEntry && !originalText.isReadOnly && !originalValue.isEmpty,
                    "source fixture must contain a populated editable text widget on page two")

        let content = try value(host.contentView, "offscreen PDF form hierarchy")
        try await press("desktop.record.\(record.id)")
        for _ in 0..<2 {
            try await press("desktop.attachments.open.\(record.id).\(attachment.id)")
            try await requireDesktopReaderSelection(attachment, index: 0, count: 1, renderer: "pdf", host: host)
            let pdf = try value(nativeViews(PDFView.self, in: content).first, "native PDF form view")
            let page = try value(pdf.document?.page(at: 1), "second page of form preview")
            pdf.go(to: page)
            try await expect("desktop.attachment.document.page", "2/2")
            let widget = try value(page.annotations.first { $0.fieldName == "confirmation" }, "displayed PDF form checkbox")
            let textWidget = try value(page.annotations.first { $0.fieldName == "details" }, "displayed PDF form text field")
            try require(widget.shouldDisplay && textWidget.shouldDisplay && page.string?.contains("Confirmation field") == true,
                        "the PDF preview must preserve the form widgets and page text")
            try await wait("PDF form exposes its native accessibility controls") {
                self.pdfFormElement(in: pdf, role: .checkBox) != nil && self.pdfFormElement(in: pdf, role: .textField) != nil
            }
            let checkbox = try value(pdfFormElement(in: pdf, role: .checkBox), "native PDF accessibility checkbox")
            let pressed = checkbox.accessibilityPerformPress()
            try require(!pressed && widget.isReadOnly && widget.buttonWidgetState == .offState,
                        "native PDF form action changed the unchecked checkbox in the read-only viewer")
            let text = try value(pdfFormElement(in: pdf, role: .textField), "native PDF accessibility text field")
            try require(text.accessibilityValue() as? String == originalValue && textWidget.widgetStringValue == originalValue,
                        "the PDF preview must display the populated source text widget")
            if text.isAccessibilitySelectorAllowed(NSSelectorFromString("setAccessibilityValue:")) {
                text.setAccessibilityValue("Replacement text")
            }
            try require(textWidget.isReadOnly && text.accessibilityValue() as? String == originalValue
                            && textWidget.widgetStringValue == originalValue,
                        "native PDF accessibility action changed the populated text field in the read-only viewer")
            try await press("desktop.attachment.preview.back")
            try await requireDesktopReaderReturn(host: host, ownerID: record.id)
        }
        let sourceAfter = try Data(contentsOf: source)
        let copyAfter = try Data(contentsOf: copy)
        try require(sourceAfter == originalBytes && copyAfter == originalBytes,
                    "viewing and reopening a PDF form must preserve both source and owned file bytes")
        passed.append("visible second-page AcroForm controls reject accessibility press and text replacement before and after reopening")
    }

    private func pdfFormElement(in item: Any, role: NSAccessibility.Role, depth: Int = 0) -> NSAccessibilityProtocol? {
        guard depth < 30, let element = item as? NSAccessibilityProtocol else { return nil }
        if element.accessibilityRole() == role { return element }
        return (element.accessibilityChildren() ?? []).lazy.compactMap {
            self.pdfFormElement(in: $0, role: role, depth: depth + 1)
        }.first
    }

    private func verifyReaderBoundaries(record: UndatedRecord, host: NSWindow) async throws {
        let preview = "desktop.attachment.preview"
        let document = "desktop.attachment.document"
        let files = record.attachments
        let content = try value(host.contentView, "offscreen reader boundary hierarchy")
        try await press("desktop.record.\(record.id)")
        try await press("desktop.attachments.open.\(record.id).\(files[0].id)")
        try await requireDesktopReaderSelection(files[0], index: 0, count: files.count, renderer: "pdf", host: host)
        let pdf = try value(nativeViews(PDFView.self, in: content).first, "panoramic native PDF view")
        let page = try value(pdf.document?.page(at: 0), "panoramic PDF page")
        try require(page.bounds(for: pdf.displayBox).width == 10_040, "panoramic PDF fixture lost its wide page")
        try await wait("panoramic PDF fits the viewport at less than ten percent") {
            pdf.scaleFactor < 0.10 && self.pdfPageFitsWidth(page, in: pdf)
        }

        let manyPages = try value(await store.attachmentThumbnailURL(files[1], recordID: record.id), "many-page PDF copy")
        let fixture = try value(CGPDFDocument(manyPages as CFURL), "many-page PDF fixture")
        try require(fixture.numberOfPages == 20_000 && files[1].byteCount < 8 * 1_024 * 1_024,
                    "many-page PDF fixture must exercise the page budget below the byte budget")
        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[1], index: 1, count: files.count, renderer: "quick-look", host: host)
        try await wait("many-page PDF never mounts a native PDFView") { self.nativeViews(PDFView.self, in: content).isEmpty }

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[2], index: 2, count: files.count, renderer: "image", host: host)
        let image = try value(nativeViews(NSImageView.self, in: content).first { $0.image?.size.width == 10_000 },
                              "panoramic image native view")
        try await wait("panoramic image fits at less than ten percent") { (600..<800).contains(image.frame.width) }
        let fit = image.frame.width
        try await press(document + ".zoom-in")
        try await wait("the first increase still leaves the panoramic image below ten percent") {
            image.frame.width > fit * 1.20 && image.frame.width < 1_000
        }
        try await press(document + ".zoom-out")
        try await wait("the first decrease reverses the panoramic image zoom") { abs(image.frame.width - fit) < 1 }

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[3], index: 3, count: files.count, renderer: "pdf", host: host)
        try await verifyReaderWheelNavigation(host: host, content: content)

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[4], index: 4, count: files.count, renderer: "pdf", host: host)
        let portrait = try value(nativeViews(PDFView.self, in: content).first {
            $0.document?.documentURL?.deletingLastPathComponent().lastPathComponent == files[4].id.uuidString
        }, "equal-width native PDF view")
        let first = try value(portrait.document?.page(at: 0), "equal-width portrait page")
        try await verifyReaderScrollbarStyle(in: portrait, page: first)
        try await press(preview + ".back")
        try await requireDesktopReaderReturn(host: host, ownerID: record.id)
        passed.append("panoramic PDF fits below ten percent, twenty-thousand-page PDF uses Quick Look, and initial panoramic image zoom is reversible")
    }

    private func verifyReaderWheelNavigation(host: NSWindow, content: NSView) async throws {
        let document = "desktop.attachment.document"
        let pdf = try value(nativeViews(PDFView.self, in: content).first { $0.document?.pageCount == 3 },
                            "three-page scrolling PDF view")
        let first = try value(pdf.document?.page(at: 0), "first tall portrait page")
        let panorama = try value(pdf.document?.page(at: 1), "short panorama page")
        let last = try value(pdf.document?.page(at: 2), "last tall portrait page")
        try require(first.bounds(for: pdf.displayBox).size == CGSize(width: 612, height: 1_200)
                    && panorama.bounds(for: pdf.displayBox).size == CGSize(width: 5_000, height: 500)
                    && last.bounds(for: pdf.displayBox).size == first.bounds(for: pdf.displayBox).size,
                    "scrolling PDF must place a short panorama between two tall portrait pages")
        try await expect(document + ".page", "1/3")
        try await wait("shared fit includes the widest panorama while on the portrait page") {
            self.pdfPageFitsWidth(panorama, in: pdf) && self.readerViewportCentersPage(first, in: pdf)
        }
        try await wheelThroughReaderPDF(pdf, toward: panorama, status: "2/3", delta: -120)

        let fittedScale = pdf.scaleFactor
        try await press(document + ".zoom-in")
        try await wait("manual zoom stays on the short panorama") {
            pdf.scaleFactor > fittedScale + 0.02 && self.readerViewportCentersPage(panorama, in: pdf)
        }
        let zoomedScale = pdf.scaleFactor
        let initialSize = content.bounds.size
        let initialPDFWidth = pdf.bounds.width
        host.setContentSize(NSSize(width: initialSize.width + 120, height: initialSize.height))
        try await wait("resizing at manual zoom stays on the short panorama") {
            pdf.bounds.width > initialPDFWidth + 100 && abs(pdf.scaleFactor - zoomedScale) < 0.001
                && self.readerViewportCentersPage(panorama, in: pdf)
        }
        host.setContentSize(initialSize)
        try await wait("restoring the narrow reader at manual zoom stays on the short panorama") {
            abs(pdf.bounds.width - initialPDFWidth) < 1 && abs(pdf.scaleFactor - zoomedScale) < 0.001
                && self.readerViewportCentersPage(panorama, in: pdf)
        }
        try await wheelThroughReaderPDF(pdf, toward: last, status: "3/3", delta: -120, manualScale: zoomedScale)
        try await wheelThroughReaderPDF(pdf, toward: panorama, status: "2/3", delta: 120, manualScale: zoomedScale)
        try await press(document + ".fit-width")
        try await wait("refitting after manual zoom stays on the short panorama") {
            self.readerViewportCentersPage(panorama, in: pdf) && self.pdfPageFitsWidth(panorama, in: pdf)
        }

        try await wheelThroughReaderPDF(pdf, toward: last, status: "3/3", delta: -120)
        try await wheelThroughReaderPDF(pdf, toward: panorama, status: "2/3", delta: 120)
        try await wheelThroughReaderPDF(pdf, toward: first, status: "1/3", delta: 120)
        passed.append("native wheel scroll traverses the short panorama at fitted and manual zoom; zoom and resize keep the active panorama")
    }

    private func wheelThroughReaderPDF(_ pdf: PDFView, toward page: PDFPage, status: String, delta: Int32,
                                       manualScale: CGFloat? = nil) async throws {
        let scroll = try value(pdf.documentView?.enclosingScrollView, "native PDF scroll view")
        let expectedScale = manualScale ?? pdf.scaleFactor
        let expectedFit = manualScale == nil ? "selected" : "unselected"
        let graphicsEvent = try value(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                               wheel1: delta, wheel2: 0, wheel3: 0), "isolated PDF wheel event")
        let wheel = try value(NSEvent(cgEvent: graphicsEvent), "AppKit PDF wheel event")
        func reachedPage() -> Bool {
            controls.value("desktop.attachment.document.page") == status && readerViewportCentersPage(page, in: pdf)
        }
        // Deliver through the native scroll view in the unshown window and let its page notifications settle.
        for _ in 0..<32 where !reachedPage() {
            scroll.scrollWheel(with: wheel)
            pdf.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 50_000_000)
            try require(abs(pdf.scaleFactor - expectedScale) < 0.001
                        && controls.value("desktop.attachment.document.fit-width") == expectedFit,
                        "wheel changed PDF scale or fit mode while approaching page \(status)")
        }
        let currentStatus = controls.value("desktop.attachment.document.page") ?? "unavailable"
        try require(reachedPage(), "wheel did not reach PDF page \(status) at scale \(expectedScale); got \(currentStatus), scale \(pdf.scaleFactor)")
    }

    private func readerViewportCentersPage(_ page: PDFPage, in pdf: PDFView) -> Bool {
        let viewport = readerPDFViewport(in: pdf)
        let pageRect = pdf.convert(page.bounds(for: pdf.displayBox), from: page)
        return (pageRect.minY...pageRect.maxY).contains(viewport.midY)
    }

    private func readerPDFViewport(in pdf: PDFView) -> NSRect {
        let clip = pdf.documentView?.enclosingScrollView?.contentView
        // Magnified clip bounds are in document units. Convert to PDFView points before measuring on-screen geometry.
        return clip.map { pdf.convert($0.bounds, from: $0) } ?? pdf.bounds
    }

    private func captureReaderText(host: NSWindow) async throws {
        let content = try value(host.contentView, "offscreen text reader hierarchy")
        let txt = try value(nativeViews(NSTextView.self, in: content).first { $0.string.contains("Заказ 0412") },
                            "offscreen correspondence text view")
        try require(txt.isSelectable && !txt.isEditable && txt.textContainer?.widthTracksTextView == true
                    && txt.font?.pointSize == 16, "native correspondence must be selectable, read-only, and wrapped at 16 pt")
        let search = try value(nativeViews(NSTextField.self, in: content).first {
            $0.accessibilityIdentifier() == "desktop.attachment.document.text-search"
        }, "offscreen attachment search field")
        // Standard Russian layouts translate this key to Latin f only while Command is held.
        let find = try value(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: host.windowNumber, context: nil, characters: "f",
                                            charactersIgnoringModifiers: "а", isARepeat: false, keyCode: 3),
                             "Russian-layout attachment search shortcut")
        try require(host.performKeyEquivalent(with: find) && search.currentEditor() != nil,
                    "Command-F must focus TXT search when the unmodified key produces a Cyrillic character")
        _ = host.makeFirstResponder(nil)
        try await press("desktop.attachment.document.zoom-in")
        try await wait("offscreen text scales to 18 pt") { txt.font?.pointSize == 18 }
        try await captureWindowThemes("desktop-attachment-reader-text", window: host)
        let contrast = accessibilitySettings.isolatedCaptureOverrideValue
        let motion = accessibilitySettings.isolatedReduceMotionOverrideValue
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: contrast, reduceMotion: motion) }
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: motion)
        try await captureWindowThemes("desktop-attachment-reader-text-contrast", window: host)
        passed.append("offscreen TXT uses a native selectable, wrapped and read-only text view and enlarges from 16 to 18 pt; standard and increased contrast captured")
    }

    private func verifyQuickPreviewWorkflow() async throws {
        let sources = try UISmokeAttachmentMedia.make(in: configuration.homeURL.appendingPathComponent("QuickPreviewMedia"),
                                                      realisticPreview: true)
        let originals = try sources.map { try Data(contentsOf: $0) }
        let token = UUID()
        let began = await store.beginAttachmentDraft(token)
        try require(began, "cannot prepare quick preview media")
        var files: [EventAttachment] = []
        for source in sources {
            files.append(try value(await store.importAttachment(from: source, draftID: token), "quick preview copied file"))
        }
        var event = Countdown(title: "Фото, документы и видео для поездки с длинным названием", note: "Проверка просмотра без изменения файлов.",
                              date: store.today, emoji: "", attachments: files)
        let saved = await store.save(event, primary: true)
        try require(saved, "cannot save quick preview event")
        await store.discardAttachmentDraft(token)
        try await press("desktop.event.\(event.id)")
        let host = try value(desktopWindow(), "quick preview desktop host")
        let dataURL = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/countdowns.json")
        let before = try Data(contentsOf: dataURL)
        let ownedTreeBefore = try attachmentTreeSnapshot()

        try await verifyDesktopReaderDocuments(event: event, host: host)
        try await verifyDesktopReaderSidebar(event: event, host: host)
        let afterDesktop = try Data(contentsOf: dataURL)
        try require(afterDesktop == before, "desktop reader changed event JSON")

        try await press("desktop.panel")
        if controls.value("panel.attachments.toggle.\(event.id)") != "expanded" {
            try await press("panel.attachments.toggle.\(event.id)")
        }
        try await requireAttachmentShelf(eventID: event.id, attachments: Array(files.prefix(3)), surface: "panel")
        let mini = try value(panelWindow(), "quick preview mini host")
        try await press("panel.attachments.open.\(event.id).\(files[0].id)")
        try await requireNativePreview(event: event, attachment: files[0], index: 0, surface: "panel", window: mini)
        try require(mini.attachedSheet == nil, "mini quick preview acquired another native sheet")
        try await captureWindowThemes("mini-quick-preview-photo", window: mini)
        let miniContent = try value(mini.contentView, "mini preview renderer content")
        let oldRenderer = try value(nativeQuickLookViews(in: miniContent).first, "renderer before panel hide")
        var visibilityObservations: [[String: Any]] = []
        func visibilityObservation(_ phase: String) -> [String: Any] {
            ["phase": phase, "visible": mini.isVisible, "key": mini.isKeyWindow,
             "keyWindowIsMini": NSApp.keyWindow === mini, "appActive": NSApp.isActive,
             "onActiveSpace": mini.isOnActiveSpace, "occlusion": mini.occlusionState.rawValue,
             "nativeRendererCount": self.nativeQuickLookViews(in: miniContent).count,
             "oldRendererItemCleared": oldRenderer.previewItem == nil,
             "previewIdentity": self.controls.value("panel.attachment.preview") ?? "nil"]
        }
        visibilityObservations.append(visibilityObservation("before-status-hide"))
        do {
            pressStatusItem()
            try await wait("status-routed mini hide settles before reopening and releases its renderer") {
                !mini.isVisible && !mini.isKeyWindow && !mini.occlusionState.contains(.visible)
                    && self.nativeQuickLookViews(in: miniContent).isEmpty && oldRenderer.previewItem == nil
            }
            visibilityObservations.append(visibilityObservation("hidden-occlusion-settled"))
            pressStatusItem()
            try await wait("status-routed mini reopen is active, key and visible to WindowServer") {
                mini.isVisible && mini.isKeyWindow && NSApp.keyWindow === mini && NSApp.isActive
                    && mini.occlusionState.contains(.visible)
            }
            try await requireNativePreview(event: event, attachment: files[0], index: 0, surface: "panel", window: mini)
            let replacement = try value(nativeQuickLookViews(in: miniContent).first, "renderer after panel reopen")
            try require(replacement !== oldRenderer && !replacement.autostarts,
                        "mini reopen reused a closed renderer or enabled media autoplay")
            visibilityObservations.append(visibilityObservation("reopened-occlusion-settled"))
        } catch {
            visibilityObservations.append(visibilityObservation("failure"))
            try? JSONSerialization.data(withJSONObject: visibilityObservations, options: [.prettyPrinted, .sortedKeys])
                .write(to: configuration.homeURL.appendingPathComponent("mini-quick-preview-hide-reopen.json"))
            throw error
        }
        try JSONSerialization.data(withJSONObject: visibilityObservations, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent("mini-quick-preview-hide-reopen.json"))
        try await press("panel.attachment.preview.back")
        try await expect("panel.attachments.toggle.\(event.id)", "expanded")
        try await press("panel.attachments.all.\(event.id)")
        try await replaceFocusedText(control: "panel.attachments.list.search.\(event.id)", text: "материал 15")
        try await press("panel.attachments.list.open.\(event.id).\(files[14].id)")
        try await requireNativePreview(event: event, attachment: files[14], index: 14, surface: "panel", window: mini)
        try await press("panel.attachment.preview.previous")
        try await requireNativePreview(event: event, attachment: files[13], index: 13, surface: "panel", window: mini)
        try await press("panel.attachment.preview.back")
        try await expect("panel.attachments.list.search.\(event.id)", "материал 15")
        try await expect("panel.attachments.list.\(event.id)", "1/15")
        try await press("panel.attachments.list.back.\(event.id)")
        let afterMini = try Data(contentsOf: dataURL)
        try require(afterMini == before, "mini quick preview changed event JSON")
        let ownedTreeAfter = try attachmentTreeSnapshot()
        try require(ownedTreeAfter == ownedTreeBefore,
                    "read-only native preview changed owned attachment bytes, markers or file inventory")
        passed.append("quick preview photo/PDF/video requests, bounded saved-order navigation, independent mini return and retained filtered library query preserve event JSON")
        passed.append("hidden mini releases its native renderer/item; reopening creates a new non-autostart renderer for the same identity; owned file bytes and inventory remain unchanged")

        try await press("desktop.open")
        try await press("desktop.attachments.all.\(event.id)")
        try await requireDesktopReaderSelection(files[0], index: 0, count: files.count, renderer: "image", host: host)
        event.attachments.removeFirst()
        let removed = await store.save(event, primary: true, requireExisting: true)
        try require(removed, "cannot remove previewed owned copy through the shared Store")
        try await requireDesktopReaderReturn(host: host, ownerID: event.id)
        try await press("desktop.attachments.all.\(event.id)")
        try await requireDesktopReaderSelection(files[1], index: 0, count: event.attachments.count, renderer: "pdf", host: host)
        let deleted = await store.delete(event.id)
        try require(deleted, "cannot delete preview owner")
        let attachmentRoot = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/Attachments")
        let ownedFolders = files.map { attachmentRoot.appendingPathComponent($0.id.uuidString) }
        do {
            try await wait("owner deletion releases reader, identity and all owned copies") {
                let selected = self.controls.value("desktop.inspector").flatMap(UUID.init(uuidString:))
                let active = self.store.active
                let selectionIsValid = active.isEmpty ? selected == nil : active.contains { $0.id == selected }
                return self.desktopReaderIsAbsent(host: host)
                    && !self.store.data.items.contains(where: { $0.id == event.id })
                    && !active.contains(where: { $0.id == event.id }) && selectionIsValid
                    && ownedFolders.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
            }
        } catch {
            try? writePreviewOwnerCleanupReceipt(name: "desktop-preview-owner-deletion", eventID: event.id,
                                                  ownerStore: store, host: host, ownedFolders: ownedFolders)
            throw error
        }
        let afterSources = try sources.map { try Data(contentsOf: $0) }
        try require(afterSources == originals, "quick preview workflow modified original media")
        try writePreviewOwnerCleanupReceipt(name: "desktop-preview-owner-deletion", eventID: event.id,
                                              ownerStore: store, host: host,
                                              ownedFolders: ownedFolders, sourceBytesUnchanged: afterSources == originals)
        passed.append("current-file removal restores the same mounted card; owner deletion releases renderer and owned copies while preserving originals")
        try await verifyPreviewExpiryFixture(source: sources[0])
        try await verifyRecordAttachmentReader(source: sources[4], host: host)
    }

    private func verifyDesktopReaderDocuments(event: Countdown, host: NSWindow) async throws {
        let preview = "desktop.attachment.preview"
        let document = "desktop.attachment.document"
        let files = event.attachments
        try await press("desktop.attachments.open.\(event.id).\(files[0].id)")
        try await requireDesktopReaderSelection(files[0], index: 0, count: files.count, renderer: "image", host: host)
        try require(!controls.press(preview + ".previous"), "previous file escaped the first position")
        let original = try value(await store.attachmentThumbnailURL(files[0], eventID: event.id), "owned image file")
        let imageSource = try value(CGImageSourceCreateWithURL(original as CFURL, nil), "image fixture source")
        let dimensions = try value(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any], "image size")
        let width = try value(dimensions[kCGImagePropertyPixelWidth] as? Int, "image pixel width")
        let height = try value(dimensions[kCGImagePropertyPixelHeight] as? Int, "image pixel height")
        try await requireActualSizeReaderImage(host: host, width: width, height: height)
        try await press(document + ".fit-width")
        try await captureWindowThemes("desktop-attachment-reader-image", window: host)

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[1], index: 1, count: files.count, renderer: "pdf", host: host)
        let content = try value(host.contentView, "desktop attachment reader native content")
        let pdf = try value(nativeViews(PDFView.self, in: content).first, "PDFKit view")
        try await expect(document + ".page", "1/2")
        let firstPage = try value(pdf.document?.page(at: 0), "native PDF first page")
        let secondPage = try value(pdf.document?.page(at: 1), "native PDF second page")
        let nativeText = try value(firstPage.string, "PDF native page text")
        try require(nativeText.contains("Условия печати"), "PDF reader lost the actual indexed text")
        try await wait("PDF fits the wider landscape page from the start of the document") {
            self.readerViewportCentersPage(firstPage, in: pdf) && self.pdfPageFitsWidth(secondPage, in: pdf)
        }
        let fitScale = pdf.scaleFactor
        try await press(document + ".zoom-in")
        try await wait("PDF zoom increases the actual native PDF scale") { pdf.scaleFactor > fitScale + 0.02 }
        try await press(document + ".fit-width")
        try await wait("PDF fit width restores the native reading scale") { abs(pdf.scaleFactor - fitScale) < 0.03 }
        try await captureWindowThemes("desktop-attachment-reader-pdf", window: host)
        pdf.go(to: secondPage)
        try await expect(document + ".page", "2/2")
        try require(abs(pdf.scaleFactor - fitScale) < 0.001, "page navigation changed the document-wide PDF fit")

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[2], index: 2, count: files.count, renderer: "quick-look", host: host)
        try await requireQuickLookBinding(for: files[2], eventID: event.id, in: host)
        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[3], index: 3, count: files.count, renderer: "quick-look", host: host)
        try await requireQuickLookBinding(for: files[3], eventID: event.id, in: host)

        try await press(preview + ".next")
        try await requireDesktopReaderSelection(files[4], index: 4, count: files.count, renderer: "text", host: host)
        let reader = try value(nativeViews(NSTextView.self, in: content).first { !$0.isFieldEditor && $0.string.contains("Заказ 0412") },
                               "native correspondence text view")
        try require(!reader.isEditable && reader.isSelectable && reader.textContainer?.widthTracksTextView == true,
                    "text needs to wrap at the reader width and support selection without editing")
        let selection = (reader.string as NSString).range(of: "Заказ 0412")
        reader.setSelectedRange(selection)
        try require(reader.selectedRange() == selection, "read-only selection could not select actual source text")
        let initialSize = try value(Double(controls.value(document + ".scale") ?? ""), "rendered text size")
        try require(initialSize >= 14, "text opens below a legible default size")
        try await press(document + ".zoom-in")
        try await wait("larger reading text reports increased size") {
            (Double(self.controls.value(document + ".scale") ?? "") ?? 0) > initialSize
        }
        try await replaceFocusedText(control: document + ".text-search", text: "экземпляр", inputWindow: host)
        try await expect(document + ".match-status", "1/3")
        try await press(document + ".next-match")
        try await expect(document + ".match-status", "2/3")
        try await press(document + ".previous-match")
        try await expect(document + ".match-status", "1/3")
        try await captureWindowThemes("desktop-attachment-reader-text", window: host)
        try await press(preview + ".back")
        try await requireDesktopReaderReturn(host: host, ownerID: event.id)
        passed.append("desktop reader uses the full window and displays native PDF text with fit width, zoom and page navigation; full-size scrollable raster; selectable wrapped text with font scaling/search; and non-autostart Quick Look fallback")
    }

    private func requireActualSizeReaderImage(host: NSWindow, width: Int, height: Int) async throws {
        try await press("desktop.attachment.document.actual-size")
        try await expect("desktop.attachment.document.scale", "100")
        func imageScroll() -> NSScrollView? {
            guard let content = host.contentView else { return nil }
            return self.nativeScrolls(in: content).first { scroll in
                guard let canvas = scroll.documentView,
                      let image = self.nativeViews(NSImageView.self, in: canvas).first else { return false }
                return abs(image.frame.width - CGFloat(width)) < 1 && abs(image.frame.height - CGFloat(height)) < 1
                    && scroll.contentSize.width < image.frame.width && scroll.contentSize.height < image.frame.height
            }
        }
        try await wait("100% shows the full raster at actual size inside a scrollable viewport") { imageScroll() != nil }
        let scroll = try value(imageScroll(), "actual-size raster scroll view")
        try await requireImageAxisMovement(scroll, horizontal: true)
        try await requireImageAxisMovement(scroll, horizontal: false)
        try await expect("desktop.attachment.document.scale", "100")
    }

    private func requireImageAxisMovement(_ scroll: NSScrollView, horizontal: Bool) async throws {
        let clip = scroll.contentView
        func offset() -> CGFloat { horizontal ? clip.bounds.minX : clip.bounds.minY }
        let baseline = offset()
        // Depending on the retained position an axis can start against either edge.
        for direction: Int32 in [-60, 60] {
            let event = try makePreciseReaderScroll(vertical: horizontal ? 0 : direction, horizontal: horizontal ? direction : 0)
            for _ in 0..<3 {
                scroll.scrollWheel(with: event)
                try await Task.sleep(nanoseconds: 20_000_000)
                if abs(offset() - baseline) > 1 { return }
            }
        }
        try require(false, "native pixel scrolling did not move the actual-size image on the \(horizontal ? "horizontal" : "vertical") axis")
    }

    private func verifyDesktopReaderSidebar(event: Countdown, host: NSWindow) async throws {
        let preview = "desktop.attachment.preview"
        let document = "desktop.attachment.document"
        let list = "desktop.attachments.list"
        let files = event.attachments
        try await press("desktop.attachments.all.\(event.id)")
        try await requireDesktopReaderSelection(files[0], index: 0, count: files.count, renderer: "image", host: host)
        try await expect("\(list).\(event.id)", "15/15")
        let beforeWidth = try value(controls.frame(preview + ".canvas"), "reader canvas before sidebar collapse").width
        try await press(preview + ".sidebar")
        try await expect(preview + ".sidebar", "hidden")
        try await wait("sidebar collapse widens the document canvas and removes sidebar controls") {
            (self.controls.frame(preview + ".canvas")?.width ?? 0) > beforeWidth + 100
                && self.controls.entries["\(list).search.\(event.id)"]?.isEnabled != true
        }
        try await press(preview + ".sidebar")
        try await expect(preview + ".sidebar", "visible")
        try await verifyReaderSidebarScrollRetention(event: event, host: host)
        try await replaceFocusedText(control: "\(list).search.\(event.id)", text: "материал 15", inputWindow: host)
        try await expect("\(list).\(event.id)", "1/15")
        try await press("\(list).open.\(event.id).\(files[14].id)")
        try await requireDesktopReaderSelection(files[14], index: 14, count: files.count, renderer: "text", host: host)
        try require(!controls.press(preview + ".next"), "next file escaped the last position")
        try await press(preview + ".previous")
        try await requireDesktopReaderSelection(files[13], index: 13, count: files.count, renderer: "text", host: host)
        try await expect("\(list).search.\(event.id)", "материал 15")
        try await expect("\(list).\(event.id)", "1/15")
        try require(controls.entries["\(list).search.\(event.id)"]?.isEnabled == true,
                    "file switching left the visible sidebar inactive")
        try await expect(document, "text")
        try await press(preview + ".back")
        try await requireDesktopReaderReturn(host: host, ownerID: event.id)
        passed.append("collapse expands document area; filename filter stays active while reading; previous/next span the full saved order and stop at its ends")
    }

    private func verifyReaderSidebarScrollRetention(event: Countdown, host: NSWindow) async throws {
        let list = "desktop.attachments.list"
        let viewportID = "\(list).scroll.\(event.id)"
        let content = try value(host.contentView, "reader host content")
        try await wait("reader mounts the sidebar scroll area") {
            (self.controls.frame(viewportID)?.height ?? 0) > 0
        }
        let viewport = try value(controls.frame(viewportID), "reader sidebar viewport")
        let sidebar = try value(nativeScrolls(in: content).first { scroll in
            abs(scroll.bounds.width - viewport.width) < 3 && abs(scroll.bounds.height - viewport.height) < 3
        }, "reader sidebar scroll")
        let last = try value(event.attachments.last, "last saved attachment in reader")
        let openID = "\(list).open.\(event.id).\(last.id)"
        try scrollBrowser(sidebar, toEnd: true)
        try await wait("last file mounts at a nonzero sidebar offset") {
            sidebar.contentView.bounds.minY > 1 && self.controls.entries[openID]?.isEnabled == true
        }
        let offset = sidebar.contentView.bounds.minY
        try await press(openID)
        try await requireDesktopReaderSelection(last, index: event.attachments.count - 1,
                                                count: event.attachments.count, renderer: "text", host: host)
        try require(sidebar.window === host && abs(sidebar.contentView.bounds.minY - offset) < 1,
                    "choosing a file replaced or reset the sidebar: \(offset) → \(sidebar.contentView.bounds.minY)")
    }

    private func verifyRecordAttachmentReader(source: URL, host: NSWindow) async throws {
        let draft = UUID()
        let began = await store.beginRecordAttachmentDraft(draft)
        try require(began, "cannot prepare undated attachment fixture")
        let file = try value(await store.importAttachment(from: source, draftID: draft), "record text attachment")
        let record = UndatedRecord(title: "Переписка о тираже", attachments: [file])
        let saved = await store.saveRecord(record)
        await store.discardAttachmentDraft(draft)
        try require(saved, "cannot save an undated owner with an attachment")
        let copy = try value(await store.attachmentThumbnailURL(file, recordID: record.id), "record-owned reader copy")
        let before = try Data(contentsOf: copy)
        let recordsURL = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/records.json")
        let beforeRecords = try Data(contentsOf: recordsURL)
        try await press("desktop.section.records")
        try await press("desktop.record.\(record.id)")
        try await press("desktop.attachments.open.\(record.id).\(file.id)")
        try await requireDesktopReaderSelection(file, index: 0, count: 1, renderer: "text", host: host)
        try await captureWindowThemes("desktop-record-attachment-reader", window: host)
        try await press("desktop.attachment.preview.back")
        try await requireDesktopReaderReturn(host: host, ownerID: record.id)
        let copiedBytes = try Data(contentsOf: copy)
        let recordBytes = try Data(contentsOf: recordsURL)
        try require(copiedBytes == before && recordBytes == beforeRecords,
                    "record reading changed its owned file or saved record")
        try await press("desktop.section.events")
        passed.append("same desktop reader opens an undated record's own file and returns to its record without touching JSON or file bytes")
    }

    private func verifyPreviewExpiryFixture(source: URL) async throws {
        let retainedWindow = try value(desktopWindow(), "retained expiry-preview window")
        let fixtureURL = configuration.homeURL.appendingPathComponent("PreviewExpiry/events.json")
        let suite = configuration.defaultsSuiteName + ".preview-expiry"
        let defaults = try value(UserDefaults(suiteName: suite), "preview expiry defaults")
        var now = store.today.date()
        let fixture = Store(fileURL: fixtureURL, disclosureDefaults: defaults, now: { now },
                            loginItemManagementIsAvailable: false)
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let prefix = "expiry-fixture."
        try await wait("controlled-clock preview store loads") { !fixture.isLoading }
        let token = UUID()
        let began = await fixture.beginAttachmentDraft(token)
        try require(began, "cannot prepare controlled-clock attachment")
        let attachment = try value(await fixture.importAttachment(from: source, draftID: token), "expiring copied photo")
        let expiring = Countdown(title: "Просмотр перед полуночью", date: fixture.today, emoji: "", attachments: [attachment])
        let futureDate = Day(try value(Day.calendar.date(byAdding: .day, value: 2, to: now), "expiry survivor date"))
        let survivor = Countdown(title: "Событие после полуночи", date: futureDate, emoji: "")
        for event in [expiring, survivor] {
            let saved = await fixture.save(event, primary: event.id == expiring.id)
            try require(saved, "cannot seed controlled-clock preview event")
        }
        await fixture.discardAttachmentDraft(token)
        let copy = try value(await fixture.attachmentThumbnailURL(attachment, eventID: expiring.id), "expiring owned copy URL")
        let sourceBytes = try Data(contentsOf: source)
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: ApplicationPreferences(defaults: defaults), showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: prefix
        ), editorSession: session)
        let window = try value(controller.window, "controlled-clock preview host")
        retainedWindow.orderOut(nil)
        controller.show()
        defer {
            window.close()
            retainedWindow.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
        }
        try await wait("controlled-clock expiring event renders") {
            self.controls.entries[prefix + "desktop.detail.\(expiring.id)"] != nil
        }
        try await press(prefix + "desktop.attachments.open.\(expiring.id).\(attachment.id)")
        try await requireDesktopReaderSelection(attachment, index: 0, count: 1, renderer: "image", host: window, scope: prefix)
        try await captureWindowThemes("desktop-attachment-reader-before-controlled-expiry", window: window)
        now = try value(Day.calendar.date(byAdding: .day, value: 1, to: now), "advanced civil-day clock")
        fixture.refresh()
        let ownedFolders = [copy.deletingLastPathComponent()]
        do {
            try await wait("clock expiry removes the owner, renderer and in-window reader") {
                !fixture.hasPendingPersistence && !fixture.active.contains(where: { $0.id == expiring.id })
                    && !fixture.data.items.contains(where: { $0.id == expiring.id })
                    && self.desktopReaderIsAbsent(host: window, scope: prefix)
                    && self.controls.value(prefix + "desktop.inspector") == survivor.id.uuidString
                    && ownedFolders.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
            }
        } catch {
            try? writePreviewOwnerCleanupReceipt(name: "desktop-preview-controlled-expiry", eventID: expiring.id,
                                                  ownerStore: fixture, host: window, scope: prefix,
                                                  ownedFolders: ownedFolders)
            throw error
        }
        let durable = try await CountdownRepository(fileURL: fixtureURL).load()
        let afterSource = try Data(contentsOf: source)
        try require(durable.items == [survivor] && afterSource == sourceBytes,
                    "controlled-clock expiry changed survivor metadata or the original photo")
        try writePreviewOwnerCleanupReceipt(name: "desktop-preview-controlled-expiry", eventID: expiring.id,
                                              ownerStore: fixture, host: window, scope: prefix,
                                              ownedFolders: ownedFolders, sourceBytesUnchanged: afterSource == sourceBytes)
        try await captureWindowThemes("desktop-attachment-reader-after-controlled-expiry", window: window)
        passed.append("hosted native injected-clock expiry closes the real preview and cleans only expired owned copies; system-midnight/Spaces remain separate manual acceptance")
    }

    private func requireNativePreview(event: Countdown, attachment: EventAttachment, index: Int,
                                      surface: String, window: NSWindow) async throws {
        let prefix = surface + ".attachment.preview"
        try await expect(prefix, attachment.id.uuidString)
        try await expect(prefix + ".name", attachment.name)
        try await expect(prefix + ".position", "\(index + 1)/\(event.attachments.count)")
        try await expect(prefix + ".canvas", "native-preview-requested")
        try await requireQuickLookBinding(for: attachment, eventID: event.id, in: window)
        try require(controls.entries[prefix + ".external"]?.isEnabled == true,
                    "valid resolved file does not expose explicit external opening")
    }

    private func requireDesktopReaderSelection(
        _ attachment: EventAttachment, index: Int, count: Int, renderer: String, host: NSWindow, scope: String = ""
    ) async throws {
        let preview = scope + "desktop.attachment.preview"
        try await expect(preview, attachment.id.uuidString)
        try await expect(preview + ".name", attachment.name)
        try await expect(preview + ".position", "\(index + 1)/\(count)")
        try await expect(preview + ".canvas", "ready")
        try await expect(scope + "desktop.attachment.document", renderer)
        if renderer == "pdf" {
            try await wait("selected PDF mounts its native view") {
                guard let content = host.contentView else { return false }
                return self.nativeViews(PDFView.self, in: content).contains {
                    $0.document?.documentURL?.deletingLastPathComponent().lastPathComponent == attachment.id.uuidString
                }
            }
        }
        try await wait("reader fills the existing desktop window and exposes explicit external opening") {
            guard let root = self.controls.frame(scope + "desktop.attachments.reader"),
                  let content = host.contentView else { return false }
            return host.attachedSheet == nil && root.width > content.bounds.width * 0.9
                && root.height > content.bounds.height * 0.8 && self.controls.entries[preview + ".external"]?.isEnabled == true
        }
    }

    private func requireDesktopReaderReturn(host: NSWindow, ownerID: UUID) async throws {
        try await wait("Back restores the same mounted owner and releases desktop document controls") {
            let eventRestored = self.controls.value("desktop.inspector") == ownerID.uuidString
                && self.controls.entries["desktop.detail.edit"]?.isEnabled == true
            let recordRestored = self.controls.frame("desktop.record.detail.\(ownerID)") != nil
                && self.controls.entries["desktop.record.detail.edit"]?.isEnabled == true
            return self.desktopReaderIsAbsent(host: host) && (eventRestored || recordRestored)
                && self.controls.entries["desktop.settings"]?.isEnabled == true
                && self.controls.entries["desktop.panel"]?.isEnabled == true
        }
    }

    private func requireQuickLookBinding(for attachment: EventAttachment, eventID: UUID, in window: NSWindow) async throws {
        let expectedURL = await store.attachmentThumbnailURL(attachment, eventID: eventID)
        try await wait("one native Quick Look view is bound to the current local copy") {
            guard let content = window.contentView else { return false }
            let previews = self.nativeQuickLookViews(in: content)
            guard previews.count == 1, let preview = previews.first,
                  let url = preview.previewItem as? NSURL else { return false }
            return (url as URL).standardizedFileURL == expectedURL?.standardizedFileURL
                && !preview.autostarts && preview.bounds.width > 0 && preview.bounds.height > 0
        }
    }

    private func nativeViews<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        let own = (view as? View).map { [$0] } ?? []
        return own + view.subviews.flatMap { nativeViews(type, in: $0) }
    }

    private func nativeQuickLookViews(in view: NSView) -> [QLPreviewView] {
        nativeViews(QLPreviewView.self, in: view)
    }

    private func desktopReaderIsAbsent(host: NSWindow, scope: String = "") -> Bool {
        host.attachedSheet == nil && controls.entries[scope + "desktop.attachments.reader"] == nil
            && controls.value(scope + "desktop.attachment.preview") == nil
            && controls.entries[scope + "desktop.attachment.document"] == nil
            && host.contentView.map { nativeQuickLookViews(in: $0).isEmpty && nativeViews(PDFView.self, in: $0).isEmpty } == true
    }

    private func writePreviewOwnerCleanupReceipt(
        name: String, eventID: UUID, ownerStore: Store,
        host: NSWindow, scope: String = "",
        ownedFolders: [URL], sourceBytesUnchanged: Bool? = nil
    ) throws {
        var observation: [String: Any] = [
            "ownerID": eventID.uuidString, "ownerInData": ownerStore.data.items.contains { $0.id == eventID },
            "ownerActive": ownerStore.active.contains { $0.id == eventID },
            "activeIDs": ownerStore.active.map { $0.id.uuidString },
            "selectedID": controls.value(scope + "desktop.inspector") ?? "nil",
            "hasPendingPersistence": ownerStore.hasPendingPersistence,
            "presentationAbsent": desktopReaderIsAbsent(host: host, scope: scope),
            "hostVisible": host.isVisible, "hostHasAttachedSheet": host.attachedSheet != nil,
            "hostNativeRendererCount": host.contentView.map { nativeQuickLookViews(in: $0).count } ?? 0,
            "previewIdentity": controls.value(scope + "desktop.attachment.preview") ?? "nil",
            "cachedPreviewRegistryRecord": controls.entries[scope + "desktop.attachment.preview"] != nil,
            "cachedLibraryRegistryRecord": controls.entries[scope + "desktop.attachments.list.\(eventID)"] != nil,
            "ownedFolders": ownedFolders.map { ["id": $0.lastPathComponent,
                                                   "exists": FileManager.default.fileExists(atPath: $0.path)] }
        ]
        if let sourceBytesUnchanged { observation["sourceBytesUnchanged"] = sourceBytesUnchanged }
        try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent(name + ".json"))
    }

    private func attachmentTreeSnapshot(in directory: String = "Attachments") throws -> [String: Data] {
        let root = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager")
            .appendingPathComponent(directory, isDirectory: true)
        let enumerator = try value(FileManager.default.enumerator(at: root,
                                                                  includingPropertiesForKeys: [.isRegularFileKey]),
                                   "owned attachment file inventory")
        var snapshot: [String: Data] = [:]
        for case let file as URL in enumerator {
            if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                snapshot[file.resolvingSymlinksInPath().standardizedFileURL.path] = try Data(contentsOf: file)
            }
        }
        return snapshot
    }

    private func run() async throws {
        try await wait("loaded isolated store") { !self.store.isLoading }
        try require(store.active.isEmpty, "desktop fixture must start empty")
        try require(NSApp.activationPolicy() == .accessory, "menu-only startup unexpectedly appears in Dock")
        let tomorrow = Day(store.tomorrow)
        let later = Day(Day.calendar.date(byAdding: .day, value: 3, to: store.today.date())!)
        let remainingTask = try Subtask(text: "Подготовить документы")
        let today = Countdown(title: "Планы на сегодня", note: "Всё нужное для спокойного дня.",
                              date: store.today, emoji: "", subtasks: [try Subtask(text: "Проверить планы", isCompleted: true), remainingTask], showsWeather: true)
        let favorite = Countdown(title: "Поездка на выходные", note: "Маршрут, экипировка и немного свободного времени.",
                                 date: later, emoji: "🏍️", subtasks: [try Subtask(text: "Проверить маршрут"), try Subtask(text: "Подготовить экипировку")], showsWeather: true)
        let meeting = Countdown(title: "Встреча с друзьями и прогулка по городу", date: tomorrow, emoji: "☕️",
                                subtasks: [try Subtask(text: "Договориться о времени", isCompleted: true)])
        for item in [today, meeting, favorite] {
            let saved = await store.save(item, primary: item.id == favorite.id)
            try require(saved, "cannot save desktop synthetic fixture")
        }
        weather.selectLocation(.city(.moscow))
        weather.setEnabled(true)
        weather.updateEvents(store.active)
        showDesktop()
        try await wait("native desktop shown") {
            self.desktopWindow()?.isVisible == true && self.controls.entries["desktop.root"] != nil
        }
        let window = try value(desktopWindow(), "desktop window")
        let retainedContent = try value(window.contentView, "desktop content")
        try require(NSApp.activationPolicy() == .regular, "desktop did not use regular activation")
        try require(!window.collectionBehavior.contains(.moveToActiveSpace)
                    && !window.collectionBehavior.contains(.canJoinAllSpaces),
                    "desktop overrides the standard user-controlled Spaces behavior")
        try await wait("desktop default selection") { self.controls.entries["desktop.detail.\(favorite.id)"] != nil }
        try await expect("desktop.date.detail.\(favorite.id)", "\(favorite.emoji) \(humanDateLabel(favorite.date))")
        try await wait("shared weather available") { self.weather.forecast(for: self.store.today) != nil }
        let divider = try await positionDivider(in: window, fraction: 0.58)
        try await checkFavorite(favorite.id)
        try await requireCollectionFooters([today.id, meeting.id])
        try require(controls.entries["desktop.favorite-filter"] == nil, "redundant favorite-only filter remains visible")
        try await captureThemes("desktop-collection")
        try await press("desktop.mode")
        try await expect("desktop.mode", "feed")
        try await requireDivider(divider, in: window, after: "view mode switch")
        try await checkFavorite(favorite.id)
        try require(controls.entries["desktop.favorite-filter"] == nil, "feed still exposes a favorite-only filter")
        try await captureThemes("desktop-feed")
        passed.append("collection/feed retain one explicit favorite and use the same shared events/weather")

        try await press("desktop.event.\(today.id)")
        try await wait("today details") { self.controls.entries["desktop.detail.\(today.id)"] != nil }
        try await requireDivider(divider, in: window, after: "event selection")
        try await expect("desktop.date.detail.\(today.id)", humanDateLabel(today.date))
        let completedTask = try value(today.subtasks.first { $0.isCompleted }, "completed grouping fixture")
        try await requireTaskOrder(first: remainingTask.id, second: completedTask.id)
        try await press("desktop.mode")
        try await requireTaskOrder(first: remainingTask.id, second: completedTask.id)
        try await captureThemes("desktop-mixed-checklist")
        try await press("desktop.mode")
        let originalMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        let originalContrast = accessibilitySettings.isolatedCaptureOverrideValue
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: originalContrast, reduceMotion: false)
        try await captureChecklistToggle("desktop-checklist-complete-motion", item: today,
                                         taskID: remainingTask.id, window: window)
        try await wait("desktop checklist completed") {
            self.store.active.first { $0.id == today.id }?.subtasks.allSatisfy(\.isCompleted) == true
                && self.controls.entries["desktop.checklist.complete"] != nil
        }
        try await captureChecklistToggle("desktop-checklist-reopen-motion", item: today,
                                         taskID: remainingTask.id, window: window)
        try await expect("desktop.subtask.toggle.\(remainingTask.id)", "off")
        try await requireTaskOrder(first: remainingTask.id, second: completedTask.id)
        try require(store.active.first { $0.id == today.id }?.subtasks.map(\.id) == today.subtasks.map(\.id),
                    "display grouping reordered persisted subtask identities")
        try await press("desktop.subtask.toggle.\(remainingTask.id)")
        try await expect("desktop.subtask.toggle.\(remainingTask.id)", "on")
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: originalContrast, reduceMotion: true)
        try await captureChecklistToggle("desktop-checklist-reopen-reduced", item: today,
                                         taskID: remainingTask.id, window: window)
        try await expect("desktop.subtask.toggle.\(remainingTask.id)", "off")
        try await requireTaskOrder(first: remainingTask.id, second: completedTask.id)
        try await captureChecklistToggle("desktop-checklist-complete-reduced", item: today,
                                         taskID: remainingTask.id, window: window)
        try await expect("desktop.subtask.toggle.\(remainingTask.id)", "on")
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: originalContrast, reduceMotion: originalMotion)
        try await requireDivider(divider, in: window, after: "checklist changes")
        passed.append("mixed checklist groups active before completed in both views; reopening regroups without changing stored order")
        showPanel()
        try await expect("subtask.toggle.\(remainingTask.id)", "completed")
        try await expect("subtasks.progress.\(today.id)", "2/2")
        try await wait("panel renders completed checklist") {
            self.controls.entries["subtasks.complete.\(today.id)"] != nil
        }
        let linkedPanel = try value(panelWindow(), "linked menu panel")
        linkedPanel.appearance = NSAppearance(named: .aqua)
        try capture("desktop-linked-panel", window: linkedPanel)
        try await press("event.primary.\(favorite.id)")
        try await wait("panel clears shared favorite") { self.store.data.primaryID == nil }
        showDesktop()
        try await checkFavorite(nil)
        try await requireDivider(divider, in: window, after: "shared favorite change")
        try await captureThemes("desktop-unfavorited")
        passed.append("desktop checklist and panel favorite changes propagate without a second store or fallback featured card")

        for size in [NSSize(width: 960, height: 640), NSSize(width: 1200, height: 800)] {
            window.setContentSize(size)
            try await wait("split pane minimum thirds") {
                guard let content = window.contentView else { return false }
                content.layoutSubtreeIfNeeded()
                guard let split = self.nativeSplit(in: content), split.arrangedSubviews.count == 2 else { return false }
                let overview = split.arrangedSubviews[0].frame
                let inspector = split.arrangedSubviews[1].frame
                let minimum = desktopMinimumPaneWidth(contentWidth: split.bounds.width)
                return overview.width >= minimum - 1 && inspector.width >= minimum - 1
                    && overview.maxX <= inspector.minX + 2
            }
            try requireDetailHeaderBounds()
        }
        passed.append("native split panes retain a third of content width and 320pt floor at minimum/large window sizes")
        let resizedDivider = try await positionDivider(in: window, fraction: 0.42)
        passed.append("divider grip covers a 12pt band at native divider positions and passes pane content through")

        try await press("desktop.detail.edit")
        try await wait("desktop owns editor") { self.editorSession.desktopIsPresented && window.attachedSheet != nil }
        try require(window.attachedSheet?.preventsApplicationTerminationWhenModal == true,
                    "editable desktop draft lost its native termination protection")
        try await replaceFocusedText(control: "editor.title", text: "Черновик большого окна")
        let before = store.data
        try require(!controls.press("desktop.panel") && window.isVisible,
                    "compact-mode button hid an active desktop draft")
        window.performClose(nil)
        hideDesktop()
        try require(window.isVisible && editorSession.desktopIsPresented, "desktop close discarded an active editor")
        showPanel()
        try await wait("panel mutations blocked") { self.controls.entries["event.add"]?.isEnabled == false }
        try require(!controls.press("event.add") && store.data == before, "panel stole the desktop draft")
        showDesktop()
        try await expect("editor.title", "Черновик большого окна")
        try await press("editor.cancel")
        try await wait("desktop editor cancelled") { !self.editorSession.hasActiveEditor && window.attachedSheet == nil }
        try require(store.data == before, "desktop Cancel changed stored events")
        try await requireDivider(resizedDivider, in: window, after: "editor open and Cancel")
        try await press("desktop.detail.edit")
        try await replaceFocusedText(control: "editor.title", text: "Сегодня: всё готово")
        try await press("editor.save")
        try await wait("desktop Save is shared and durable") {
            !self.editorSession.hasActiveEditor
                && self.store.active.contains { $0.id == today.id && $0.title == "Сегодня: всё готово" }
                && !self.store.hasPendingPersistence
        }
        let persisted = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: configuration.dataURL))
        try require(persisted == store.data, "desktop Save did not persist the shared state")
        try await requireDivider(resizedDivider, in: window, after: "editor Save")
        let savedToday = try value(store.active.first { $0.id == today.id }, "saved selected event")
        let previousToday = try value(before.items.first { $0.id == today.id }, "pre-edit selected event")
        try require(savedToday.subtasks == previousToday.subtasks && savedToday.note == previousToday.note
                    && savedToday.date == previousToday.date && savedToday.emoji == previousToday.emoji
                    && savedToday.showsWeather == previousToday.showsWeather
                    && store.data.primaryID == before.primaryID,
                    "title editing overwrote a newer shared checklist or another event field")
        passed.append("one editor owner protects drafts across surfaces; native close veto, Cancel and durable Save preserve identity")

        showPanel()
        try await press("event.edit.\(today.id)")
        try await wait("panel editor ownership") { self.editorSession.isPresented }
        try await replaceFocusedText(control: "editor.title", text: "Черновик мини-панели")
        showDesktop()
        try await wait("desktop blocked by panel editor") { self.controls.entries["desktop.editor-busy"] != nil }
        try require(controls.entries["desktop.create"]?.isEnabled == false, "desktop create remained enabled with a panel draft")
        showPanel()
        try await expect("editor.title", "Черновик мини-панели")
        try await press("editor.cancel")
        try await wait("panel editor released") { !self.editorSession.hasActiveEditor }
        showDesktop()
        passed.append("reverse panel-to-desktop editor exclusion keeps the original draft owner")

        try await press("desktop.settings")
        let settingsSheet = try await requireNativeSheet(host: window, paneID: "desktop.settings.pane",
                                                        size: NSSize(width: 430, height: 560))
        try require(!NSApp.windows.contains { $0.identifier?.rawValue == "settings.window" },
                    "desktop settings created a separate settings window")
        try await wait("desktop settings close button registered") { self.controls.entries["settings.close"] != nil }
        try require(controls.entries["settings.back"] == nil,
                    "desktop settings retained panel-only Back navigation")
        try require(!controls.press("desktop.event.\(meeting.id)") && !controls.press("desktop.panel"),
                    "settings sheet left background events or compact navigation interactive")
        let settingsBeforeEdit = store.data
        try await checkSharedAppearance(window: window, divider: resizedDivider)
        try await press("settings.close")
        try await requireNativeSheetDismissal(settingsSheet, host: window, description: "settings close")
        try require(store.data == settingsBeforeEdit && controls.entries["desktop.detail.\(today.id)"] != nil,
                    "settings dismissal activated an underlying event or changed data")
        try await requireDivider(resizedDivider, in: window, after: "settings sheet dismissal")
        try await press("desktop.detail.edit")
        try await wait("event editor remains a protected native sheet") {
            self.editorSession.desktopIsPresented && window.attachedSheet?.isVisible == true
        }
        let sharedEditorSheet = try value(window.attachedSheet, "editor after settings")
        try require(sharedEditorSheet.sheetParent === window, "event editor detached from its desktop owner")
        try require(sharedEditorSheet.preventsApplicationTerminationWhenModal,
                    "opening an editor after read-only Settings retained the wrong quit policy")
        try await replaceFocusedText(control: "editor.title", text: "Черновик после настроек")
        try await captureEditorThemes(window: window)
        try await press("editor.cancel")
        try await requireNativeSheetDismissal(sharedEditorSheet, host: window, description: "editor Cancel after settings")
        try await wait("editor ownership released after settings") { !self.editorSession.hasActiveEditor }
        try require(store.data == settingsBeforeEdit, "settings/editor Cancel changed events")
        try await press("desktop.settings")
        let diagnosticCaptureOverride = visualEnvironment.colorSchemeOverride
        visualEnvironment.colorSchemeOverride = nil
        appPreferences.setSelection(.dark)
        let diagnosticHost = try await requireNativeSheet(host: window, paneID: "desktop.settings.pane",
                                                         size: NSSize(width: 430, height: 560))
        try await wait("settings sheet becomes the diagnostic input host") {
            diagnosticHost.isKeyWindow && NSApp.keyWindow === diagnosticHost
        }
        try await press("settings.diagnostics")
        try await wait("diagnostic Save dialog belongs to settings sheet") { diagnosticHost.attachedSheet is NSSavePanel }
        let diagnosticPanel = try value(diagnosticHost.attachedSheet as? NSSavePanel, "settings diagnostic Save dialog")
        try await wait("diagnostic Save inherits the selected dark theme") {
            diagnosticPanel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        try require(diagnosticPanel.appearanceSource === diagnosticHost,
                    "diagnostic Save does not follow its settings host")
        try capture("desktop-diagnostics-dialog-dark", window: diagnosticPanel)
        try require(window.attachedSheet === diagnosticHost && diagnosticHost.isVisible,
                    "diagnostic Save detached or hid its settings host")
        try await press("settings.close")
        try require(window.attachedSheet === diagnosticHost && diagnosticHost.isVisible
                    && diagnosticHost.attachedSheet === diagnosticPanel,
                    "settings close dismissed the host of an active diagnostic Save dialog")
        diagnosticPanel.cancel(nil)
        try await wait("diagnostic Cancel releases settings") {
            diagnosticHost.attachedSheet == nil && !self.store.isExportingDiagnostics
                && window.attachedSheet === diagnosticHost && diagnosticHost.isVisible
        }
        try require(store.data == settingsBeforeEdit, "diagnostic Cancel changed event data")
        visualEnvironment.colorSchemeOverride = diagnosticCaptureOverride
        try await press("settings.weather.enabled")
        try await wait("weather disabled in shared settings") { !self.weather.enabled }
        try await press("settings.close")
        try await requireNativeSheetDismissal(diagnosticHost, host: window, description: "settings close after diagnostic Cancel")
        try await requireDivider(resizedDivider, in: window, after: "settings open and close")
        try require(weather.forecast(for: store.today) == nil, "disabled shared weather still supplies a forecast")
        try capture("desktop-weather-off")
        passed.append("settings and editor attach native sheets to the retained desktop; settings close preserves selection/divider and nested diagnostic Cancel releases its guard")
        passed.append("read-only desktop Settings opts out of native termination blocking while editable sheets retain protection")
        passed.append("desktop settings disable forecast supply through the shared weather owner")
        showPanel()
        try await press("settings.open")
        try await expect("settings.appearance", appPreferences.selection.rawValue)
        appPreferences.setSelection(.dark)
        try await expect("settings.appearance", "dark")
        try await press("settings.back")
        showDesktop()
        appPreferences.setSelection(.system)
        passed.append("system, light and dark preferences propagate through both native windows and both settings hosts")

        try await press("desktop.event.\(today.id)")
        try await wait("restore today selection after settings dismissal check") {
            self.controls.entries["desktop.detail.\(today.id)"] != nil
        }
        timer.start(minutes: timer.configuration.defaultMinutes)
        try require(timer.deadline != nil, "cannot start shared timer")
        try await wait("shared timer rendered in status item before panel interaction") {
            guard let button = self.statusButton(), let title = self.timer.statusTitle else { return false }
            return button.title == title && button.toolTip == self.timer.statusToolTip
                && self.controls.entries["timer.running"] != nil
        }
        try require(controls.ids(withPrefix: "desktop.timer.").isEmpty,
                    "desktop still exposes timer controls")
        try capture("desktop-no-timer-running")
        let savedDeadline = timer.deadline
        try await wait("previous panel dismissal reached WindowServer before status interaction") {
            guard let panel = self.panelWindow() else { return false }
            return !panel.isVisible && !panel.occlusionState.contains(.visible)
        }
        pressStatusItem()
        try await wait("status item opens panel without hiding desktop") {
            self.panelWindow()?.isVisible == true && self.panelWindow()?.isKeyWindow == true
                && window.isVisible && NSApp.isActive
        }
        try await requirePanelStaysVisible()
        try await requireTimerDeleteSpacing(prefix: "timer", label: "running", adjacent: false)
        pressStatusItem()
        try await wait("status item hides only panel") {
            self.panelWindow()?.isVisible == false && window.isVisible
        }
        let searchText = "всё готово"
        try await replaceFocusedText(control: "desktop.search", text: searchText, inputWindow: window)
        for _ in 0..<5 {
            try await press("desktop.panel")
            try await wait("explicit compact-mode transition") {
                !window.isVisible && self.panelWindow()?.isVisible == true
                    && self.panelWindow()?.isKeyWindow == true && NSApp.isActive
            }
            try await requirePanelStaysVisible()
            try require(NSApp.activationPolicy() == .regular, "compact transition changed the desktop application role")
            try await press("desktop.open")
            try await wait("compact-mode return retains window, selection and query") {
                window.isVisible && window.isKeyWindow && window.contentView === retainedContent
                    && self.panelWindow()?.isVisible == false
                    && self.controls.entries["desktop.detail.\(today.id)"] != nil
                    && self.controls.value("desktop.mode") == "feed" && self.controls.value("desktop.search") == searchText
            }
            try require(timer.deadline == savedDeadline, "compact-mode transition reset the shared timer")
        }
        try await requireDivider(resizedDivider, in: window, after: "repeated compact-mode return")
        try await replaceFocusedText(control: "desktop.search", text: "", inputWindow: window)
        try await press("desktop.panel")
        try await wait("second compact-mode transition") {
            !window.isVisible && self.panelWindow()?.isKeyWindow == true
        }
        pressStatusItem()
        try await wait("compact panel dismissal preserves desktop application role") {
            self.panelWindow()?.isVisible == false && NSApp.activationPolicy() == .regular
        }
        showDesktop()
        try await wait("desktop returns after compact panel dismissal") { window.isVisible }
        passed.append("explicit compact-mode transition hides only desktop; status-item toggling preserves it and return retains selection/view/timer")
        hideDesktop()
        try await wait("desktop close retains application role") { !window.isVisible && NSApp.activationPolicy() == .regular }
        showPanel()
        try await press("desktop.open")
        try await wait("desktop reopened with retained content") { window.isVisible && window.contentView === retainedContent }
        try require(timer.deadline == savedDeadline, "desktop close/reopen replaced the shared timer")
        timer.delete()
        let deleted = await store.delete(today.id)
        try require(deleted, "cannot delete selected isolated event")
        try await wait("deleted selection reconciled") {
            self.controls.entries["desktop.detail.\(today.id)"] == nil
                && self.controls.entries["desktop.detail.\(meeting.id)"] != nil
        }
        passed.append("menu-only startup promotes once; close/reopen and compact dismissal retain desktop role, hierarchy and timer; selection reconciles")
        try await checkFilteredCreation(divider: resizedDivider, window: window)
        try await requireDivider(resizedDivider, in: window, after: "search empty state and creation")
        passed.append("nondefault native divider positions survive selection, mode, checklist, favorite, editor, settings and search-empty transitions")
        try await verifyEventLinks()
        try await verifyAttachments()
        try await verifyAttachmentThumbnails()
        try await verifyPendingDesktopActions()
        try await verifyMonthlyBrowsing()
        try await verifyWeatherGeometry()
        try await verifyRetainedEvents()
    }

    private func verifySubtaskReorder() async throws {
        try await wait("loaded isolated reorder store") { !self.store.isLoading }
        try require(store.active.isEmpty, "reorder fixture requires an empty profile")
        let first = try Subtask(text: "Отправить документы")
        let second = try Subtask(text: "Проверить адрес, маршрут и документы для поездки")
        let third = try Subtask(text: "Разобрать фотографии")
        let doneFirst = try Subtask(text: "Купить билеты", isCompleted: true)
        let doneSecond = try Subtask(text: "Зарядить телефон", isCompleted: true)
        let event = Countdown(title: "Подготовка к поездке", note: "Сверить маршрут перед выездом.",
                              date: store.today, emoji: "", subtasks: [first, doneFirst, second, third, doneSecond])
        let seeded = await store.save(event, primary: true)
        try require(seeded, "cannot seed reorder fixture")
        let neighbor = Countdown(title: "Другое событие", date: Day(store.tomorrow), emoji: "")
        let neighborRecord = UndatedRecord(title: "Независимая запись", subtasks: [try Subtask(text: "Сверить смету")])
        let neighborSaved = await store.save(neighbor, primary: false)
        let neighborRecordSaved = await store.saveRecord(neighborRecord)
        try require(neighborSaved && neighborRecordSaved, "cannot seed neighboring event and record")
        let repository = CountdownRepository(fileURL: configuration.dataURL)
        var expected = try await repository.load()
        let eventIndex = try value(expected.items.firstIndex { $0.id == event.id }, "durable event reorder target")
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let recordBytes = try Data(contentsOf: recordsURL)
        store.setSubtasksExpanded(true, for: event.id)
        showDesktop()
        let window = try value(desktopWindow(), "reorder desktop")
        window.setContentSize(NSSize(width: 960, height: 680))
        try await wait("desktop checklist and exact row positions") {
            self.controls.frame("desktop.subtask.text.\(second.id)") != nil && window.isKeyWindow
        }
        let font = NSFont.systemFont(ofSize: 13)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        for task in [first, second] {
            let text = try value(controls.frame("desktop.subtask.text.\(task.id)"), "task label")
            let arrow = try value(controls.frame("subtask.transfer.open.\(task.id)"), "task transfer target")
            try require(abs(text.minY + lineHeight / 2 - arrow.midY) < 2 && abs(arrow.height - 28) < 1,
                        "desktop transfer arrow does not align with the first text line (\(text), \(arrow))")
            if task == second { try require(text.height > lineHeight + 5, "expected a wrapped fixture task") }
        }
        try await dragSavedSubtask(third, before: first, window: window, scope: "desktop.", sampleName: "subtask-reorder-moving")
        expected.items[eventIndex].subtasks = [third, doneFirst, first, second, doneSecond]
        try await requireSavedEventOrder(expected, eventIndex: eventIndex, recordBytes: recordBytes, repository: repository)
        try await captureWindowThemes("subtask-reorder-desktop", window: window)
        try await verifyReorderCancelsOutside(second, first: third, window: window, scope: "desktop.")
        passed.append("Desktop drag stays within its column and group, cancels outside, moves neighbors before mouse-up and preserves arrow alignment")

        try await press("desktop.panel")
        let mini = try value(panelWindow(), "reorder mini-panel")
        try await wait("mini checklist and exact row positions") {
            self.controls.frame("subtask.toggle.\(second.id)") != nil && mini.isKeyWindow
        }
        try await dragSavedSubtask(second, before: third, window: mini, scope: "", sampleName: "subtask-reorder-mini-moving")
        expected.items[eventIndex].subtasks = [second, doneFirst, third, first, doneSecond]
        try await requireSavedEventOrder(expected, eventIndex: eventIndex, recordBytes: recordBytes, repository: repository)
        try await dragSavedSubtask(doneSecond, before: doneFirst, window: mini, scope: "")
        let final = [second, doneSecond, third, first, doneFirst]
        expected.items[eventIndex].subtasks = final
        try await requireSavedEventOrder(expected, eventIndex: eventIndex, recordBytes: recordBytes, repository: repository)
        try await captureWindowThemes("subtask-reorder-mini", window: mini)
        try await verifyReorderCancelsOutside(first, first: second, window: mini, scope: "")
        try await press("desktop.open")
        try await wait("reordered data is shared with desktop") {
            guard let top = self.controls.frame("desktop.subtask.toggle.\(second.id)"),
                  let next = self.controls.frame("desktop.subtask.toggle.\(third.id)") else { return false }
            return top.minY < next.minY
        }
        passed.append("Mini-panel drag is bounded and cancels outside; repeated active/completed reordering saves a shared checklist")
        try await verifyReorderedEditor(eventID: event.id, displayed: [second, third, first, doneSecond, doneFirst], stored: final)
        try await verifyClippedChecklistReorder(in: window)
        passed.append("A release over a checklist row clipped by its scroll viewport preserves the saved order")
    }

    private func verifyClippedChecklistReorder(in window: NSWindow) async throws {
        let tasks = try (1...10).map { try Subtask(text: "Проверка \($0). Сверить размеры, адрес и документы.") }
        let links = (1...8).map { EventLink(name: "Материал \($0)", address: "https://example.org/\($0)") }
        let event = Countdown(title: "Длинный список", note: "Проверка прокрутки.", date: store.today, emoji: "",
                              subtasks: tasks, links: links)
        let saved = await store.save(event, primary: false)
        try require(saved, "could not seed the clipped checklist")
        try await press("desktop.event.\(event.id)")
        let hiddenID = "desktop.subtask.toggle.\(tasks[0].id)"
        let sourceID = "desktop.subtask.toggle.\(tasks[4].id)"
        try await wait("long checklist position is measured") {
            self.controls.inputFrame(hiddenID, in: window) != nil && self.controls.inputFrame(sourceID, in: window) != nil
        }
        let titleFrame = try value(controls.inputFrame(hiddenID, in: window), "first row before scrolling")
        let root = try value(window.contentView, "checklist window view")
        let candidates = nativeScrolls(in: root).map { scroll -> (NSScrollView, CGRect) in
            let frame = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
            let topDown = CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
            return (scroll, topDown)
        }
        let (scroll, viewport) = try value(candidates.first {
            $0.1.contains(CGPoint(x: titleFrame.midX, y: titleFrame.midY))
        }, "checklist scroll viewport")
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + titleFrame.midY - viewport.minY + 16))
        scroll.reflectScrolledClipView(clip)
        try await wait("clip the first row while keeping the source visible") {
            guard let hidden = self.controls.inputFrame(hiddenID, in: window),
                  let source = self.controls.inputFrame(sourceID, in: window) else { return false }
            return hidden.midY < viewport.minY - 5 && viewport.contains(source)
        }
        let hidden = try value(controls.inputFrame(hiddenID, in: window), "clipped checklist row")
        let source = try value(controls.inputFrame(sourceID, in: window), "visible checklist row")
        let before = try Data(contentsOf: configuration.dataURL)
        let from = CGPoint(x: source.minX + 55, y: source.midY)
        let to = CGPoint(x: from.x, y: hidden.midY)
        try await beginReorderMouse(at: from, in: window)
        try postReorderMouse(.leftMouseDragged, at: to, in: window)
        do {
            try await wait("the held checklist row lifts before the clipped release") {
                guard let lifted = self.controls.inputFrame(sourceID, in: window) else { return false }
                return lifted.minY < source.minY - 12
            }
        } catch {
            try? postReorderMouse(.leftMouseUp, at: to, in: window)
            throw error
        }
        try postReorderMouse(.leftMouseUp, at: to, in: window)
        try await wait("release over the clipped row returns the source to its slot") {
            guard let restored = self.controls.inputFrame(sourceID, in: window) else { return false }
            return abs(restored.minY - source.minY) < 1 && !self.store.hasPendingPersistence
        }
        let after = try Data(contentsOf: configuration.dataURL)
        try require(after == before, "a clipped checklist row accepted a drop")
    }

    private func requireSavedEventOrder(_ expected: CountdownData, eventIndex: Int, recordBytes: Data,
                                        repository: CountdownRepository) async throws {
        let target = expected.items[eventIndex]
        try await requireSavedTaskOrder(target.subtasks, eventID: target.id)
        let durable = try await repository.load()
        let recordsURL = CountdownRepository.recordsFileURL(beside: configuration.dataURL)
        let recordsAfter = try Data(contentsOf: recordsURL)
        try require(durable == expected && recordsAfter == recordBytes,
                    "event reorder failed to persist exactly or changed another event or the records")
    }

    private func verifyReorderedEditor(eventID: UUID, displayed: [Subtask], stored: [Subtask]) async throws {
        let fields = displayed.map { "editor.subtask.\($0.id)" }
        let before = try Data(contentsOf: configuration.dataURL)
        try await press("desktop.panel")
        try await press("event.edit.\(eventID)")
        try await requireEditorFieldOrder(fields)
        try await press("editor.subtask.add")
        try await expect("editor.subtasks", String(fields.count + 1))
        try await wait("new subtask gets editor focus") {
            guard let focused = self.controls.focusedID else { return false }
            return focused.hasPrefix("editor.subtask.") && !fields.contains(focused)
        }
        let added = try value(controls.focusedID, "added editor row")
        var fieldsWithAdded = fields
        fieldsWithAdded.insert(added, at: displayed.prefix { !$0.isCompleted }.count)
        try await requireEditorFieldOrder(fieldsWithAdded)
        try await press("editor.cancel")
        try await wait("mini editor cancelled") { !self.editorSession.hasActiveEditor }
        let afterCancel = try Data(contentsOf: configuration.dataURL)
        try require(afterCancel == before, "viewing and cancelling the grouped editor changed saved bytes")

        try await press("desktop.open")
        try await press("desktop.detail.edit")
        try await requireEditorFieldOrder(fields)
        let edited = try value(displayed.last, "completed editor row")
        let text = "Купить билеты заранее"
        try await replaceFocusedText(control: "editor.subtask.\(edited.id)", text: text)
        try await press("editor.save")
        try await wait("desktop editor saved") { !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence }
        let saved = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: configuration.dataURL))
        var expected = stored
        let index = try value(expected.firstIndex { $0.id == edited.id }, "stored editor row")
        expected[index].text = text
        try require(saved.items.first(where: { $0.id == eventID })?.subtasks == expected,
                    "grouped editor Save changed task identities, order or completion")
        passed.append("Mini and desktop editors match the reordered checklist; new-row focus, Cancel and text Save preserve stored order")
    }

    private func requireEditorFieldOrder(_ ids: [String]) async throws {
        try await wait("editor fields match checklist order") {
            let frames = ids.compactMap { self.controls.frame($0) }
            return frames.count == ids.count && zip(frames, frames.dropFirst()).allSatisfy { $0.0.minY < $0.1.minY }
        }
    }

    private func verifySubtaskMutationChain() async throws {
        try await wait("isolated checklist chain loaded") { !self.store.isLoading }
        try require(store.active.isEmpty, "checklist chain requires an empty isolated profile")
        let first = try Subtask(text: "Отправить документы")
        let completed = try Subtask(text: "Купить билеты", isCompleted: true)
        let moving = try Subtask(text: "Проверить маршрут")
        var source = Countdown(title: "Подготовка к поездке", date: store.today, emoji: "",
                               subtasks: [first, completed, moving])
        var receiver = Countdown(title: "Поездка", date: Day(store.tomorrow), emoji: "", subtasks: [
            try Subtask(text: "Зарядить телефон"),
            try Subtask(text: "Собрать сумку", isCompleted: true)
        ])
        let sourceSaved = await store.save(source, primary: true)
        let receiverSaved = await store.save(receiver, primary: false)
        try require(sourceSaved && receiverSaved, "cannot seed checklist chain")
        showDesktop()
        let window = try value(desktopWindow(), "checklist chain desktop")
        try await wait("checklist chain source rows ready") {
            window.isKeyWindow && self.controls.frame("desktop.subtask.toggle.\(moving.id)") != nil
        }
        try await dragSavedSubtask(moving, before: first, window: window, scope: "desktop.")
        source.subtasks = [moving, completed, first]
        try await requireSavedTaskOrder(source.subtasks, eventID: source.id)
        try await verifyReorderedTaskTransfer(moving, to: receiver)
        source.subtasks.removeAll { $0.id == moving.id }
        receiver.subtasks.append(moving)
        try await requireSavedEventChain([source, receiver], primary: source.id)
        passed.append("Reordered subtask moves once to the default receiver and retains its UUID; Cancel preserves the file")

        try await press("desktop.event.\(receiver.id)")
        try await expect("desktop.inspector", receiver.id.uuidString)
        try await press("desktop.detail.copy")
        try await expect("editor.subtasks", String(receiver.subtasks.count))
        try await press("editor.cancel")
        try await wait("chain copy cancelled") { !self.editorSession.hasActiveEditor && window.attachedSheet == nil }
        try await requireSavedEventChain([source, receiver], primary: source.id)
        try await press("desktop.detail.copy")
        try await wait("chain copy sheet open") { self.editorSession.desktopIsPresented && window.attachedSheet != nil }
        try await press("editor.save")
        try await wait("chain copy saved") { !self.store.hasPendingPersistence && self.store.active.count == 3 }
        var copy = try value(store.active.first { $0.id != source.id && $0.id != receiver.id }, "chain copy")
        try require(copy.title == receiver.title && copy.date == receiver.date
                    && copy.subtasks.map(\.text) == receiver.subtasks.map(\.text)
                    && copy.subtasks.allSatisfy { !$0.isCompleted }
                    && Set(copy.subtasks.map(\.id)).isDisjoint(with: receiver.subtasks.map(\.id)),
                    "copy changed date or checklist order, retained completion, or reused task identifiers")
        try await requireSavedEventChain([source, receiver, copy], primary: source.id)
        try await press("desktop.event.\(copy.id)")
        try await expect("desktop.inspector", copy.id.uuidString)
        let copiedMove = try value(copy.subtasks.last, "copied moved task")
        let copiedFirst = try value(copy.subtasks.first, "first copy task")
        try await wait("copied checklist ready") {
            window.isKeyWindow && self.controls.frame("desktop.subtask.toggle.\(copiedMove.id)") != nil
        }
        try await dragSavedSubtask(copiedMove, before: copiedFirst, window: window, scope: "desktop.")
        copy.subtasks = [copiedMove] + copy.subtasks.dropLast()
        try await requireSavedTaskOrder(copy.subtasks, eventID: copy.id)
        try await verifyChainCopyRowDeletion(copiedMove, copy: copy, window: window)
        copy.subtasks.removeAll { $0.id == copiedMove.id }
        try await requireSavedEventChain([source, receiver, copy], primary: source.id)
        passed.append("Same-date repeatable copy holds independent UUIDs, resets checkboxes and saves drag; draft row deletion preserves the source")

        try await clickChainDeleteButton(in: window)
        try await expect("desktop.delete.confirmation", copy.title)
        try await press("desktop.delete.cancel")
        try await wait("copy delete cancelled") { self.controls.entries["desktop.delete.confirm"]?.isEnabled != true }
        try await requireSavedEventChain([source, receiver, copy], primary: source.id)
        try await clickChainDeleteButton(in: window)
        try await expect("desktop.delete.confirmation", copy.title)
        try await press("desktop.delete.confirm")
        try await requireSavedEventChain([source, receiver], primary: source.id)
        passed.append("Cancel preserves the copied event; confirmation deletes only that copy and leaves its same-date source and transferred row intact on reload")
    }

    private func clickChainDeleteButton(in window: NSWindow) async throws {
        showDesktop()
        let id = "desktop.detail.delete"
        try await wait("chain delete button ready after editor") {
            window.isKeyWindow && window.attachedSheet == nil && self.controls.entries[id]?.isEnabled == true
        }
        let root = try value(window.contentView, "chain delete content view")
        let frame = try value(controls.frame(id), "chain delete button frame")
        let center = root.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        let point = CGPoint(x: center.x, y: window.frame.height - center.y)
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try postReorderMouse(.leftMouseUp, at: point, in: window)
    }

    private func verifyReorderedTaskTransfer(_ task: Subtask, to receiver: Countdown) async throws {
        let arrow = "subtask.transfer.open.\(task.id)"
        let before = try Data(contentsOf: configuration.dataURL)
        try await press(arrow)
        try await expect("subtask.transfer.target", receiver.id.uuidString)
        try await press("subtask.transfer.cancel")
        try await wait("chain transfer cancelled") { !self.editorSession.hasActiveEditor }
        let after = try Data(contentsOf: configuration.dataURL)
        try require(after == before, "cancelled chain transfer changed saved bytes")
        try await press(arrow)
        try await expect("subtask.transfer.target", receiver.id.uuidString)
        try await press("subtask.transfer.confirm")
        try await wait("chain transfer saved") { !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence }
    }

    private func verifyChainCopyRowDeletion(_ task: Subtask, copy: Countdown, window: NSWindow) async throws {
        let before = try Data(contentsOf: configuration.dataURL)
        try await press("desktop.detail.edit")
        try await press("editor.subtask.delete.\(task.id)")
        try await expect("editor.subtasks", String(copy.subtasks.count - 1))
        try await press("editor.cancel")
        try await wait("copy row delete cancelled") { !self.editorSession.hasActiveEditor && window.attachedSheet == nil }
        let after = try Data(contentsOf: configuration.dataURL)
        try require(after == before, "cancelled copy row deletion changed saved bytes")
        try await press("desktop.detail.edit")
        try await press("editor.subtask.delete.\(task.id)")
        try await expect("editor.subtasks", String(copy.subtasks.count - 1))
        try await press("editor.save")
        try await wait("copy row delete saved") {
            !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence && window.attachedSheet == nil
        }
    }

    private func requireSavedEventChain(_ events: [Countdown], primary: UUID) async throws {
        let expected = Dictionary(uniqueKeysWithValues: events.map { ($0.id, $0) })
        try await wait("checklist chain saved exact events") {
            !self.store.hasPendingPersistence && self.store.data.primaryID == primary
                && Dictionary(uniqueKeysWithValues: self.store.active.map { ($0.id, $0) }) == expected
        }
        let reloaded = try await CountdownRepository(fileURL: configuration.dataURL).load()
        try require(reloaded == store.data, "checklist chain did not survive a fresh repository load")
    }

    private func verifySubtaskCompletionLayout() async throws {
        try await wait("loaded isolated completion store") { !self.store.isLoading }
        try require(store.active.isEmpty, "completion fixture requires an empty profile")
        let completed = try Subtask(text: "Купить билеты", isCompleted: true)
        let long = try Subtask(text: "Проверить адрес, маршрут и документы для поездки")
        let tasks = [completed, long, try Subtask(text: "Проверить маршрут")]
        let event = Countdown(title: "Подготовка к поездке", date: store.today, emoji: "", subtasks: tasks)
        let seeded = await store.save(event, primary: true)
        try require(seeded, "cannot seed completion fixture")
        store.setSubtasksExpanded(true, for: event.id)
        showPanel()
        let mini = try value(panelWindow(), "completion mini-panel")
        let controlID = "subtask.toggle.\(completed.id)"
        let headingID = "panel.subtasks.heading.\(event.id)"
        let neighborID = "subtask.toggle.\(tasks[1].id)"
        try await wait("mini checklist is rendered") {
            self.controls.frame(headingID) != nil && self.controls.frame(neighborID) != nil
        }
        let heading = try value(controls.frame(headingID), "checklist heading before completion")
        try capture("subtask-completion-mini-before", window: mini)
        try await press(controlID)
        try await Task.sleep(nanoseconds: 45_000_000)
        try capture("subtask-completion-mini-early", window: mini)
        try await wait("reopened row is above the adjacent incomplete row") {
            guard let row = self.controls.frame(controlID), let neighbor = self.controls.frame(neighborID) else { return false }
            return row.maxY <= neighbor.minY + 1
        }
        var expected = event.subtasks
        expected[0].isCompleted = false
        try await requireSavedTaskOrder(expected, eventID: event.id)
        let persisted = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: configuration.dataURL))
        try require(persisted.items.first?.subtasks == expected && controls.frame(headingID) == heading,
                    "completion did not preserve neighbor tasks and checklist heading")
        try capture("subtask-completion-mini-saved", window: mini)
        passed.append("Mini completion regroup preserves the heading and saved neighbors; sampled early and saved frames record row placement")

        // Task order stays the same when the middle row changes group: the following row is already completed.
        try await press("subtask.toggle.\(tasks[2].id)")
        try await expect("subtask.toggle.\(tasks[2].id)", "completed")
        try await verifyStableCompletionFrames(target: long, following: tasks[2], heading: headingID, desktop: false)
        try await press("desktop.open")
        let desktop = try value(desktopWindow(), "completion desktop")
        desktop.setContentSize(NSSize(width: 960, height: 680))
        try await verifyStableCompletionFrames(target: long, following: tasks[2],
                                               heading: "desktop.subtasks.heading.\(event.id)", desktop: true)
    }

    private func verifyStableCompletionFrames(target: Subtask, following: Subtask, heading: String, desktop: Bool) async throws {
        let scope = desktop ? "desktop." : ""
        let toggle = "\(scope)subtask.toggle.\(target.id)"
        let next = "\(scope)subtask.toggle.\(following.id)"
        let label = desktop ? "desktop.subtask.text.\(target.id)" : toggle
        let transfer = "subtask.transfer.open.\(target.id)"
        func relativeFrame(_ id: String) throws -> CGRect {
            let origin = try value(controls.frame(heading), "completion checklist heading").origin
            let frame = try value(controls.frame(id), "completion row \(id)")
            return frame.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        try await wait("completion geometry ready (\(scope))") {
            self.controls.frame(label) != nil && self.controls.frame(next) != nil
                && self.controls.frame(heading) != nil
                && (desktop || self.controls.entries[transfer]?.isEnabled == true)
        }
        let before = try relativeFrame(label)
        let nextBefore = try relativeFrame(next)
        if desktop { try require(before.height > 20, "desktop completion fixture should wrap") }
        for isCompleted in [true, false] {
            try await press(toggle)
            try await expect(toggle, desktop ? (isCompleted ? "on" : "off") : (isCompleted ? "completed" : "active"))
            // The retained panel can still register the same transfer ID while desktop is visible.
            if !desktop {
                try await wait("panel transfer follows completion (\(isCompleted))") {
                    (self.controls.entries[transfer] != nil) == !isCompleted
                }
            }
            // Observe the settled desktop frame after its completion animation.
            if desktop { try await Task.sleep(nanoseconds: 180_000_000) }
            let after = try relativeFrame(label)
            let nextAfter = try relativeFrame(next)
            try require(abs(before.minX - after.minX) < 1 && abs(before.minY - after.minY) < 1
                        && abs(before.width - after.width) < 1 && abs(before.height - after.height) < 1
                        && abs(nextBefore.minY - nextAfter.minY) < 1,
                        "completion shifted rows (\(scope), \(isCompleted)): label \(before) → \(after), next \(nextBefore) → \(nextAfter)")
        }
        passed.append("\(desktop ? "Desktop" : "Mini-panel") completion and reopening preserve label and next-row geometry")
    }

    private func verifyReorderCancelsOutside(_ source: Subtask, first: Subtask, window: NSWindow, scope: String) async throws {
        let sourceID = scope + "subtask.toggle.\(source.id)"
        let firstID = scope + "subtask.toggle.\(first.id)"
        let (sourceFrame, firstFrame) = try await reorderInputFrames(sourceID, firstID, in: window)
        // Keep native input inside its owning window so AppKit does not deactivate the app.
        let outside = CGPoint(x: 18, y: max(96, firstFrame.minY - 280))
        let savedBytes = try Data(contentsOf: configuration.dataURL)
        try await beginReorderMouse(at: CGPoint(x: sourceFrame.minX + 62, y: sourceFrame.minY + 10), in: window)
        try postReorderMouse(.leftMouseDragged, at: outside, in: window)
        do {
            try await wait("outside pointer leaves the lifted row bounded (\(scope))") {
                guard let moved = self.controls.inputFrame(sourceID, in: window) else { return false }
                return abs(moved.minX - sourceFrame.minX) < 1 && abs(moved.minY - firstFrame.minY) < 2
            }
        } catch {
            try? postReorderMouse(.leftMouseUp, at: outside, in: window)
            throw error
        }
        try postReorderMouse(.leftMouseUp, at: outside, in: window)
        try await wait("outside drop restores the original row position (\(scope))") {
            guard let restored = self.controls.inputFrame(sourceID, in: window) else { return false }
            return abs(restored.minY - sourceFrame.minY) < 1 && !self.store.hasPendingPersistence
        }
        let after = try Data(contentsOf: configuration.dataURL)
        try require(after == savedBytes, "an outside drop changed event bytes")
    }

    private func dragSavedSubtask(_ source: Subtask, before target: Subtask, window: NSWindow,
                                  scope: String, sampleName: String? = nil, snapshotURL: URL? = nil) async throws {
        let sourceID = scope + "subtask.toggle.\(source.id)"
        let targetID = scope + "subtask.toggle.\(target.id)"
        let (sourceFrame, targetFrame) = try await reorderInputFrames(sourceID, targetID, in: window)
        let from = CGPoint(x: sourceFrame.minX + 62, y: sourceFrame.minY + min(10, sourceFrame.height / 2))
        let to = CGPoint(x: from.x + 40, y: targetFrame.minY + 4)
        let dataURL = snapshotURL ?? configuration.dataURL
        let baseline = try Data(contentsOf: dataURL)
        try await beginReorderMouse(at: from, in: window)
        try postReorderMouse(.leftMouseDragged, at: to, in: window)
        do {
            try await wait("dragged row and neighbor move before mouse-up (\(scope))") {
                guard let moved = self.controls.inputFrame(sourceID, in: window),
                      let neighbor = self.controls.inputFrame(targetID, in: window) else { return false }
                let expectedY = max(targetFrame.minY, sourceFrame.minY + to.y - from.y)
                return abs(moved.minX - sourceFrame.minX) < 1 && abs(moved.minY - expectedY) < 4
                    && neighbor.minY > targetFrame.minY + 8
            }
            let whileDragging = try Data(contentsOf: dataURL)
            try require(baseline == whileDragging, "an intermediate pointer position wrote to disk")
            if let sampleName { try capture(sampleName, window: window) }
        } catch {
            let moved = controls.inputFrame(sourceID, in: window)
            let neighbor = controls.inputFrame(targetID, in: window)
            let observed = "source \(String(describing: moved)) and neighbor \(String(describing: neighbor))"
            try? capture("subtask-reorder-unsettled", window: window)
            try? postReorderMouse(.leftMouseUp, at: .zero, in: window)
            throw Failure("\(error.localizedDescription). Start \(sourceFrame), target \(targetFrame), observed \(observed)")
        }
        try postReorderMouse(.leftMouseUp, at: to, in: window)
    }

    private func reorderInputFrames(_ sourceID: String, _ targetID: String, in window: NSWindow) async throws -> (CGRect, CGRect) {
        try await wait("mounted reorder controls inside their input window") {
            guard window.isKeyWindow, let source = self.controls.inputFrame(sourceID, in: window),
                  let target = self.controls.inputFrame(targetID, in: window) else { return false }
            let bounds = CGRect(origin: .zero, size: window.frame.size)
            return bounds.contains(source) && bounds.contains(target)
        }
        return (try value(controls.inputFrame(sourceID, in: window), "drag source frame"),
                try value(controls.inputFrame(targetID, in: window), "drag target frame"))
    }

    private func beginReorderMouse(at point: CGPoint, in window: NSWindow) async throws {
        try postReorderMouse(.leftMouseDown, at: point, in: window)
        try await Task.sleep(nanoseconds: 70_000_000)
        try postReorderMouse(.leftMouseDragged, at: CGPoint(x: point.x, y: point.y - 10), in: window)
        try await Task.sleep(nanoseconds: 70_000_000)
    }

    private func postReorderMouse(_ type: NSEvent.EventType, at topDown: CGPoint, in window: NSWindow) throws {
        NSApp.postEvent(try reorderMouseEvent(type, at: topDown, in: window), atStart: false)
    }

    private func reorderMouseEvent(_ type: NSEvent.EventType, at topDown: CGPoint, in window: NSWindow) throws -> NSEvent {
        // The input measurements use top-down window coordinates. NSEvent uses bottom-up window coordinates.
        let location = CGPoint(x: topDown.x, y: window.frame.height - topDown.y)
        let isMouseMove = type == .mouseMoved
        return try value(NSEvent.mouseEvent(with: type, location: location,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: isMouseMove ? 0 : 1,
            pressure: isMouseMove || type == .leftMouseUp ? 0 : 1), "native reorder input")
    }

    private func requireSavedTaskOrder(_ expected: [Subtask], eventID: UUID) async throws {
        try await wait("reordered checklist committed") {
            !self.store.hasPendingPersistence && self.store.active.first(where: { $0.id == eventID })?.subtasks == expected
        }
    }

    private func verifySubtaskSearch() async throws {
        let parent = try value(desktopWindow(), "search parent window")
        let directory = configuration.homeURL.appendingPathComponent("SubtaskSearch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = configuration.defaultsSuiteName + ".subtask-search"
        let defaults = try value(UserDefaults(suiteName: suite), "search preferences")
        var now = try value(Day.calendar.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 12)), "search clock")
        let fixture = Store(fileURL: directory.appendingPathComponent("events.json"), disclosureDefaults: defaults,
                            now: { now }, loginItemManagementIsAvailable: false)
        try await wait("search fixture loads") { !fixture.isLoading }
        let today = Day(try value(Day.calendar.date(byAdding: .day, value: 2, to: now), "search today"))
        let tomorrow = Day(try value(Day.calendar.date(byAdding: .day, value: 3, to: now), "search tomorrow"))
        let task = try Subtask(text: "Продлить страховку")
        let first = Countdown(title: "Вторник", note: "Спокойно закрыть бытовые дела.", date: today, emoji: "",
                              subtasks: [task, try Subtask(text: "Забрать посылку"),
                                         try Subtask(text: "Записаться на сервис", isCompleted: true)])
        let ticketSource = directory.appendingPathComponent("Билеты.txt")
        try Data("Демонстрационный билет".utf8).write(to: ticketSource)
        let draftID = UUID()
        let began = await fixture.beginAttachmentDraft(draftID)
        try require(began, "cannot prepare search attachment")
        let ticket = try value(await fixture.importAttachment(from: ticketSource, draftID: draftID), "search attachment")
        let link = EventLink(name: "Схема вокзала", address: "https://rail.example/visitors/platform-map")
        let trip = Countdown(title: "Подготовка к поездке", note: "Проверить документы перед выездом.", date: tomorrow, emoji: "",
                             subtasks: [try Subtask(text: "Проверить страховку перед поездкой"), try Subtask(text: "Скачать билеты")],
                             attachments: [ticket], links: [link])
        let completed = try Subtask(text: "Сохранить страховку в телефон", isCompleted: true)
        let past = Countdown(title: "Подготовка мотоцикла", date: fixture.today, emoji: "", subtasks: [completed], keepsAfterDate: true)
        let long = try Subtask(text: "Проверить все документы и продлить страховку")
        let dense = Countdown(title: "Пятница", date: tomorrow, emoji: "",
                              subtasks: try (1...9).map { try Subtask(text: "Подготовить вещь \($0)") } + [long])
        for event in [first, trip, dense, past] {
            let saved = await fixture.save(event, primary: false)
            try require(saved, "cannot seed search fixture")
        }
        await fixture.discardAttachmentDraft(draftID)
        now = today.date().addingTimeInterval(12 * 60 * 60)
        fixture.refresh()
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let scope = "search-fixture."
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: ApplicationPreferences(defaults: defaults), showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: scope
        ), editorSession: session)
        let window = try value(controller.window, "search window")
        let previousScheme = visualEnvironment.colorSchemeOverride
        let previousContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let previousMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        parent.orderOut(nil)
        window.setContentSize(NSSize(width: 1200, height: 780))
        controller.show()
        var succeeded = false
        defer {
            if !succeeded {
                try? capture("subtask-search-failure", window: window)
                let diagnostic: [String: Any] = [
                    "query": controls.value(scope + "desktop.search") ?? "unregistered",
                    "appActive": NSApp.isActive, "fixtureKey": window.isKeyWindow,
                    "keyIsFixture": NSApp.keyWindow === window,
                    "responder": String(describing: NSApp.keyWindow?.firstResponder),
                    "fixtureResponder": String(describing: window.firstResponder)
                ]
                try? JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                    .write(to: configuration.homeURL.appendingPathComponent("subtask-search-failure.json"))
            }
            controller.close()
            parent.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
            visualEnvironment.colorSchemeOverride = previousScheme
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: previousContrast, reduceMotion: previousMotion)
            captureFixture = nil
        }
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        captureFixture = ["scenario": "subtask-search", "referenceDay": "2026-11-17", "data": "synthetic",
                          "highlight": "foreground color only; inherited font and metrics"]
        try await wait("search fixture shown") { self.controls.entries[scope + "desktop.detail.\(first.id)"] != nil }
        let divider = try await positionDivider(in: window, fraction: 2.0 / 3.0, controlScope: scope)
        let initialBytes = try Data(contentsOf: directory.appendingPathComponent("events.json"))
        let geometryIDs = [scope + "desktop.detail.identity", scope + "desktop.detail.note", scope + "desktop.detail.checklist"]
            + first.subtasks.map { scope + "desktop.subtask.toggle.\($0.id)" }
        let baseline = try geometryIDs.map { try value(controls.frame($0), "unhighlighted detail geometry") }
        for query in ["в", "вто", "ВТОРНИК", "страх", "страховку", ""] {
            try await replaceFocusedText(control: scope + "desktop.search", text: query, inputWindow: window)
            try await wait("color-only highlighting preserves detail geometry") {
                zip(geometryIDs, baseline).allSatisfy { identifier, before in
                    guard let after = self.controls.frame(identifier) else { return false }
                    return abs(after.minY - before.minY) < 0.5 && abs(after.height - before.height) < 0.5
                        && abs(after.minX - before.minX) < 0.5 && abs(after.width - before.width) < 0.5
                }
            }
        }
        passed.append("search typing preserves native detail geometry with inherited font metrics and color-only highlighting")
        try await replaceFocusedText(control: scope + "desktop.search", text: "страховку", inputWindow: window)
        for event in [first, trip, dense, past] {
            let search = DesktopEventSearch("страховку")
            let task = try value(search.firstSubtask(in: event), "matched task")
            let snippet = try value(search.snippet(in: task.text), "matched task snippet")
            try await expect(scope + "desktop.search.snippet.\(event.id)", snippet.context)
        }
        try await captureWindowThemes("subtask-search-collection", window: window)
        try await press(scope + "desktop.mode")
        try await expect(scope + "desktop.mode", "feed")
        try await captureWindowThemes("subtask-search-feed", window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: true, reduceMotion: true)
        try await captureWindowThemes("subtask-search-feed-contrast", window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        try await press(scope + "desktop.event.\(dense.id)")
        try await wait("all ten search-context tasks remain mounted") {
            dense.subtasks.allSatisfy { self.controls.entries[scope + "desktop.subtask.toggle.\($0.id)"] != nil }
        }
        let split = try value(window.contentView.flatMap { nativeSplit(in: $0) }, "search detail split")
        let detailScroll = try value(nativeScroll(in: split.arrangedSubviews[1]), "search detail scroll")
        try scrollBrowser(detailScroll, toEnd: true)
        try await captureWindowThemes("subtask-search-long", window: window)
        try await press(scope + "desktop.event.\(trip.id)")
        try await press(scope + "desktop.favorite.\(trip.id)")
        try await wait("matching favorite remains separate") {
            fixture.data.primaryID == trip.id && self.controls.value(scope + "desktop.presentation.\(trip.id)") == "favorite"
                && !fixture.hasPendingPersistence
        }
        try await captureWindowThemes("subtask-search-favorite", window: window)
        try await press(scope + "desktop.favorite.\(trip.id)")
        try await wait("search favorite toggle restores original selection") { fixture.data.primaryID == nil && !fixture.hasPendingPersistence }
        try await press(scope + "desktop.event.\(past.id)")
        try await expect(scope + "desktop.subtask.toggle.\(completed.id)", "on")
        try await captureWindowThemes("subtask-search-completed", window: window)
        try await replaceFocusedText(control: scope + "desktop.search", text: "продлить", inputWindow: window)
        try await press(scope + "desktop.event.\(first.id)")
        try await press(scope + "desktop.subtask.toggle.\(task.id)")
        try await expect(scope + "desktop.subtask.toggle.\(task.id)", "on")
        try require(controls.entries[scope + "desktop.event.\(first.id)"] != nil,
                    "completing a matched task removed its event from search")
        try await press(scope + "desktop.subtask.toggle.\(task.id)")
        try await expect(scope + "desktop.subtask.toggle.\(task.id)", "off")
        try await replaceFocusedText(control: scope + "desktop.search", text: "неизвестное дело", inputWindow: window)
        try await wait("search empty result") {
            self.controls.ids(withPrefix: scope + "desktop.event.").isEmpty
                && self.controls.value(scope + "desktop.inspector") == nil
        }
        try await captureWindowThemes("subtask-search-empty", window: window)
        try await replaceFocusedText(control: scope + "desktop.search", text: "", inputWindow: window)
        try await wait("clear removes every search snippet") { self.controls.ids(withPrefix: scope + "desktop.search.snippet.").isEmpty }
        try await verifyMaterialSearch(trip: trip, ticket: ticket, link: link, in: window, scope: scope)
        try await requireDivider(divider, in: window, after: "search changes", controlScope: scope)
        let finalBytes = try Data(contentsOf: directory.appendingPathComponent("events.json"))
        try require(finalBytes == initialBytes, "search or reversible completion altered saved fixture bytes")
        passed.append("subtask search renders collection/feed, retained completed matches, ten-task context, completion retention and empty/clear without changing saved event bytes")
        succeeded = true
    }

    private func verifyMaterialSearch(trip: Countdown, ticket: EventAttachment, link: EventLink,
                                      in window: NSWindow, scope: String) async throws {
        func search(_ query: String, snippet: String) async throws {
            try await replaceFocusedText(control: scope + "desktop.search", text: query, inputWindow: window)
            try await wait("only the event with the matching material is visible") {
                self.controls.ids(withPrefix: scope + "desktop.event.") == [scope + "desktop.event.\(trip.id)"]
            }
            try await expect(scope + "desktop.search.snippet.\(trip.id)", snippet)
            try await wait("material search reveals the matching event's details") {
                self.controls.entries[scope + "desktop.detail.\(trip.id)"] != nil
            }
        }

        try await press(scope + "desktop.mode")
        try await expect(scope + "desktop.mode", "collection")
        try await search("  бИЛЕТЫ.TXT ", snippet: ticket.name)
        try await captureWindowThemes("material-search-file", window: window)
        try await press(scope + "desktop.mode")
        try await expect(scope + "desktop.mode", "feed")
        try await search("вокзала", snippet: link.name)
        try await search("PLATFORM-MAP", snippet: "…isitors/platform-map")
        try await captureWindowThemes("material-search-link", window: window)
        try await replaceFocusedText(control: scope + "desktop.search", text: "", inputWindow: window)
        try await wait("clearing material search restores the events and removes the snippet") {
            self.controls.ids(withPrefix: scope + "desktop.event.").count == 4
                && self.controls.ids(withPrefix: scope + "desktop.search.snippet.").isEmpty
        }
        passed.append("desktop material search finds one event by stored filename, link name and address in grid and feed and clears cleanly")
    }

    private func verifyRetainedEvents() async throws {
        let retainedWindow = try value(desktopWindow(), "retention parent window")
        let directory = configuration.homeURL.appendingPathComponent("RetainedEvents", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("events.json")
        let suite = "CountdownRetentionSmoke.\(UUID().uuidString)"
        let defaults = try value(UserDefaults(suiteName: suite), "retention preferences")
        var now = store.today.date()
        let fixture = Store(fileURL: fileURL, disclosureDefaults: defaults, now: { now },
                            loginItemManagementIsAvailable: false)
        try await wait("retention fixture loads") { !fixture.isLoading }
        let source = directory.appendingPathComponent("Маршрут.txt")
        let sourceBytes = Data("Маршрут и заметки о поездке.".utf8)
        try sourceBytes.write(to: source)
        let token = UUID()
        let began = await fixture.beginAttachmentDraft(token)
        try require(began, "cannot begin retention attachment import")
        let attachment = try value(await fixture.importAttachment(from: source, draftID: token), "retained attachment")
        let recentDay = Day(try value(Day.calendar.date(byAdding: .day, value: 1, to: now), "recent day"))
        let futureDay = Day(try value(Day.calendar.date(byAdding: .day, value: 5, to: now), "future day"))
        let favorite = Countdown(title: "Поездка в Суздаль", note: "Маршрут и документы остались рядом с датой.",
                                 date: fixture.today, emoji: "", subtasks: [try Subtask(text: "Проверить маршрут", isCompleted: true)],
                                 keepsAfterDate: true, attachments: [attachment])
        let recent = Countdown(title: "Встреча с друзьями", date: recentDay, emoji: "", keepsAfterDate: true)
        let ordinary = Countdown(title: "Забрать посылку", date: fixture.today, emoji: "")
        let future = Countdown(title: "Поездка за город", date: futureDay, emoji: "")
        for event in [ordinary, recent, favorite, future] {
            let saved = await fixture.save(event, primary: event.id == favorite.id)
            try require(saved, "cannot seed retained event fixture")
        }
        await fixture.discardAttachmentDraft(token)
        let copy = try value(await fixture.attachmentThumbnailURL(attachment, eventID: favorite.id), "retained attachment copy")
        now = try value(Day.calendar.date(byAdding: .day, value: 2, to: now), "retention midnight clock")
        fixture.refresh()
        try await wait("retention expiry commits") {
            !fixture.hasPendingPersistence && fixture.active.map(\.id) == [favorite.id, future.id, recent.id]
        }
        let retainedBytes = try Data(contentsOf: copy)
        try require(retainedBytes == sourceBytes, "retention expiry removed attachment bytes")
        let session = EventEditorSession()
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let appearance = ApplicationPreferences(defaults: defaults)
        let prefix = "retention."
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: appearance, showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: prefix
        ), editorSession: session)
        let window = try value(controller.window, "retention desktop")
        window.setContentSize(NSSize(width: 1200, height: 900))
        let mini = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        let miniPrefix = "retention-mini."
        mini.contentViewController = NSHostingController(rootView: CountdownManagerRootView(
            timer: timer, store: fixture, updates: updates, editorSession: session,
            keepAwake: keepAwake, weather: weather, accessibilitySettings: accessibilitySettings,
            visualEnvironment: visualEnvironment, appPreferences: appearance
        ).uiSmokeControlScope(miniPrefix))
        retainedWindow.orderOut(nil)
        controller.show()
        defer {
            mini.close()
            window.close()
            retainedWindow.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
        }
        try await expect(prefix + "desktop.inspector", favorite.id.uuidString)
        try await expect(prefix + "desktop.past", "Прошедшие")
        try await expect(prefix + "desktop.collection.remaining.\(recent.id)", "Вчера")
        try await captureWindowThemes("retention-desktop-collection", window: window)
        try await press(prefix + "desktop.mode")
        try await expect(prefix + "desktop.mode", "feed")
        let content = try value(window.contentView, "retention desktop content")
        let split = try value(nativeSplit(in: content), "retention desktop split")
        let browserScroll = try value(nativeScroll(in: split.arrangedSubviews[0]), "retention browser scroll")
        try await waitForFeedLayoutBeforeScrolling(lastID: recent.id, scroll: browserScroll, controlScope: prefix)
        try await captureWindowThemes("retention-desktop-feed", window: window)
        mini.makeKeyAndOrderFront(nil)
        try await expect(miniPrefix + "event.relative.\(favorite.id)", "2 дня назад")
        try await expect(miniPrefix + "event.relative.\(recent.id)", "Вчера")
        try await captureWindowThemes("retention-mini-list", window: mini)
        mini.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        passed.append("retained events survive civil-day expiry with copied files; past favorite and bottom group render in desktop collection/feed and mini")
        try await press(prefix + "desktop.detail.edit")
        try await expect(prefix + "editor.keep", "on")
        try await expect(prefix + "editor.attachments.expiry", "retained")
        try await press(prefix + "editor.keep")
        try await expect(prefix + "editor.attachments.expiry", "expires")
        try await press(prefix + "editor.cancel")
        try await wait("retention Cancel closes editor") { window.attachedSheet == nil }
        try require(fixture.active.first { $0.id == favorite.id }?.keepsAfterDate == true,
                    "retention checkbox Cancel changed stored flag")
        try await press(prefix + "desktop.detail.edit")
        try await expect(prefix + "editor.keep", "on")
        let editor = try value(window.attachedSheet, "retention editor sheet")
        try await captureWindowThemes("retention-editor", window: editor)
        try await press(prefix + "editor.save")
        try await wait("past retained Save closes editor") { window.attachedSheet == nil }
        try await press(prefix + "desktop.detail.edit")
        try await wait("retention confirmation editor is attached and key") {
            window.attachedSheet?.isKeyWindow == true && session.desktopIsPresented
        }
        let retentionSheet = try value(window.attachedSheet, "retention confirmation sheet")
        try await expect(prefix + "editor.keep", "on")
        try await press(prefix + "editor.keep")
        try await expect(prefix + "editor.keep", "off")
        try await press(prefix + "editor.save")
        do {
            try await expect(prefix + "event.delete.explanation", "past-retention")
            try require(fixture.active.contains { $0.id == favorite.id }, "unchecked retained event deleted without confirmation")
            try await press(prefix + "event.delete.cancel")
        } catch {
            try? capture("retention-confirmation-unready", window: retentionSheet)
            throw Failure("\(error.localizedDescription); retention sheet isKey=\(retentionSheet.isKeyWindow) "
                + "attached=\(window.attachedSheet === retentionSheet) editor=\(session.desktopIsPresented)")
        }
        try await expect(prefix + "editor.keep", "on")
        try await press(prefix + "editor.keep")
        try await expect(prefix + "editor.keep", "off")
        try await press(prefix + "editor.save")
        try await press(prefix + "event.delete.confirm")
        try await wait("confirmed retained event deletion commits") {
            !fixture.hasPendingPersistence && !fixture.active.contains { $0.id == favorite.id }
                && window.attachedSheet == nil && !FileManager.default.fileExists(atPath: copy.path)
        }
        let originalBytes = try Data(contentsOf: source)
        try require(originalBytes == sourceBytes, "retained deletion changed original source")
        let disk = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: fileURL))
        try require(disk == fixture.data && disk.primaryID == nil, "retained deletion not durable or favorite remained")
        passed.append("native retention checkbox Cancel/Save preserve past event; unchecking requires explicit confirmation, cancellation restores flag, confirmed deletion removes only owned copy")
    }

    private func verifyEventLinks() async throws {
        let host = try value(desktopWindow(), "links desktop host")
        let first = EventLink(name: "Маршрут до отеля", address: "https://example.com/route")
        let fallback = EventLink(address: "https://tickets.example.com/order/123")
        let event = Countdown(title: "Поездка: билеты и полезные ссылки", date: Day(store.tomorrow), emoji: "",
                              links: [first, fallback])
        let saved = await store.save(event, primary: true)
        try require(saved, "cannot seed links fixture")
        let source = configuration.homeURL.appendingPathComponent("LinkSummaryFixture.txt")
        try Data("Материалы для тестового события".utf8).write(to: source)
        let token = UUID()
        let began = await store.beginAttachmentDraft(token)
        try require(began, "cannot prepare summary file fixture")
        let files = await store.importAttachments(from: [source, source], draftID: token, currentAttachments: [])
        try require(files.count == 2, "cannot import summary files")
        let many = Countdown(title: "Десять ссылок, дела и два файла", date: Day(store.tomorrow), emoji: "",
                             subtasks: [try Subtask(text: "Проверить материалы"), try Subtask(text: "Собрать вещи")],
                             attachments: files,
                             links: (0..<10).map { EventLink(name: "Ссылка \($0 + 1)", address: "https://example.com/\($0)") })
        let manySaved = await store.save(many, primary: false)
        try require(manySaved, "cannot seed many-material summary")
        await store.discardAttachmentDraft(token)
        let empty = Countdown(title: "Без ссылок и вложений", date: Day(store.tomorrow), emoji: "")
        let emptySaved = await store.save(empty, primary: false)
        try require(emptySaved, "cannot seed zero-material summary")
        host.setContentSize(NSSize(width: 960, height: 850))
        try await press("desktop.event.\(event.id)")
        try await expect("desktop.links.\(event.id)", "2")
        try await expect("desktop.links.count.\(event.id)", "2")
        try await expect("desktop.links.open.\(fallback.id)", "tickets.example.com")
        for mode in ["collection", "feed"] {
            if controls.value("desktop.mode") != mode { try await press("desktop.mode") }
            try await expect("desktop.mode", mode)
            if mode == "feed" {
                try await wait("material summary feed rows finish reflow without overlap") {
                    guard let first = self.controls.frame("desktop.event.\(many.id)"),
                          let second = self.controls.frame("desktop.event.\(empty.id)") else { return false }
                    return abs(first.minX - second.minX) < 1 && abs(first.width - second.width) < 1
                        && (first.maxY <= second.minY + 1 || second.maxY <= first.minY + 1)
                }
            }
            try await expect("desktop.links.indicator.\(event.id)", "2")
            try await expect("desktop.links.indicator.\(many.id)", "10")
            try require(controls.entries["desktop.links.indicator.\(empty.id)"] == nil,
                        "zero-link event has a summary placeholder")
            try await expect("desktop.attachments.indicator.\(many.id)", "2")
            try await wait("link count fits the existing summary host in \(mode)") {
                guard let count = self.controls.frame("desktop.links.indicator.\(many.id)"),
                      let host = self.controls.frame("desktop.card.completion.\(many.id)") else { return false }
                return count.width > 0 && count.height > 0
                    && count.minX >= host.minX - 1 && count.maxX <= host.maxX + 1
                    && count.minY >= host.minY - 1 && count.maxY <= host.maxY + 1
            }
            try await wait("summary values precede their native symbols in \(mode)") {
                var symbolEdges: [CGFloat] = []
                for kind in ["tasks", "attachments", "links"] {
                    let prefix = "desktop.summary.\(kind).\(many.id)"
                    guard let value = self.controls.frame(prefix + ".value"),
                          let symbol = self.controls.frame(prefix + ".icon"),
                          value.width > 0, symbol.width > 0, value.maxX <= symbol.minX + 1 else { return false }
                    symbolEdges.append(symbol.maxX)
                }
                return mode == "feed" || (symbolEdges.max()! - symbolEdges.min()! < 1)
            }
            for scheme in [ColorScheme.light, .dark] {
                visualEnvironment.colorSchemeOverride = scheme
                host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                try await Task.sleep(nanoseconds: 120_000_000)
                let prefix = mode == "collection" ? "desktop-links" : "desktop-links-feed"
                try capture("\(prefix)-\(scheme == .dark ? "dark" : "light")", window: host)
            }
        }
        try await press("desktop.event.\(many.id)")
        try await expect("desktop.links.count.\(many.id)", "10")
        try await expect("desktop.attachments.count.\(many.id)", "2")
        try await wait("saved material counts share a trailing column in details") {
            guard let links = self.controls.frame("desktop.links.count.\(many.id)"),
                  let files = self.controls.frame("desktop.attachments.count.\(many.id)") else { return false }
            return abs(links.maxX - files.maxX) < 1
        }
        try await wait("details section summaries share value-symbol ordering and alignment") {
            var edges: [CGFloat] = []
            for kind in ["tasks", "paperclip", "link"] {
                let prefix = "desktop.summary.details.\(kind).\(many.id)"
                guard let value = self.controls.frame(prefix + ".value"),
                      let icon = self.controls.frame(prefix + ".icon"), value.maxX <= icon.minX + 1 else { return false }
                edges.append(icon.maxX)
            }
            return edges.max()! - edges.min()! < 1
        }
        for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            try capture("desktop-material-headings-\(scheme == .dark ? "dark" : "light")", window: host)
        }
        try await press("desktop.event.\(event.id)")
        showPanel()
        try await expect("panel.links.\(event.id)", "2")
        let toggle = "panel.links.toggle.\(event.id)"
        let dataBeforeDisclosure = try Data(contentsOf: configuration.dataURL)
        try await expect(toggle, "collapsed")
        try require(controls.entries["panel.links.open.\(first.id)"] == nil,
                    "collapsed links expose an interactive row")
        let panel = try value(panelWindow(), "links mini panel")
        for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 120_000_000)
            try capture("mini-links-collapsed-\(scheme == .dark ? "dark" : "light")", window: panel)
        }
        let headingID = "panel.links.heading.\(event.id)"
        let countID = "panel.links.count.\(event.id)"
        let collapsedHeading = try value(controls.frame(headingID), "collapsed link heading frame")
        let collapsedCount = try value(controls.frame(countID), "collapsed link count frame")
        try await press(toggle)
        try await expect(toggle, "expanded")
        try await expect("panel.links.open.\(first.id)", first.displayName)
        try await wait("link heading/count retain horizontal alignment") {
            guard let heading = self.controls.frame(headingID), let count = self.controls.frame(countID) else { return false }
            return abs(heading.minX - collapsedHeading.minX) < 1 && abs(count.maxX - collapsedCount.maxX) < 1
        }
        for _ in 0..<3 {
            try await press(toggle)
            try await expect(toggle, "collapsed")
            try await wait("collapsed link rows removed") { self.controls.entries["panel.links.open.\(first.id)"] == nil }
            try await press(toggle)
            try await expect(toggle, "expanded")
        }
        let dataAfterDisclosure = try Data(contentsOf: configuration.dataURL)
        try require(dataBeforeDisclosure == dataAfterDisclosure, "link disclosure changed saved JSON")
        for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 120_000_000)
            try capture("mini-links-\(scheme == .dark ? "dark" : "light")", window: panel)
        }
        showDesktop()
        try await wait("link desktop temporarily hides mini") { self.panelWindow()?.isVisible == false }
        showPanel()
        try await expect(toggle, "expanded")
        try await press(toggle)
        try await expect(toggle, "collapsed")
        showDesktop()
        try await wait("link desktop return") { self.desktopWindow()?.isVisible == true && self.panelWindow()?.isVisible == false }
        let before = try Data(contentsOf: configuration.dataURL)
        try await press("desktop.detail.edit")
        try await expect("editor.links", "2")
        try await wait("links editor finishes its initial title-focus task") {
            self.controls.focusedID == "editor.title" && host.attachedSheet?.isKeyWindow == true
                && NSApp.keyWindow?.firstResponder is NSTextView
        }
        try await replaceFocusedText(control: "editor.links.address.\(first.id)", text: "file:///tmp/not-a-web-link")
        try await replaceFocusedText(control: "editor.links.name.\(first.id)", text: "Маршрут до отеля")
        try await wait("invalid link has inline error and blocks Save") {
            self.controls.entries["editor.links.error.\(first.id)"] != nil
                && self.controls.entries["editor.save"]?.isEnabled == false
        }
        let editor = try value(host.attachedSheet, "link editor sheet")
        for scheme in [ColorScheme.light, .dark] {
            visualEnvironment.colorSchemeOverride = scheme
            editor.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let scroll = try value(editor.contentView.flatMap { nativeScroll(in: $0) }, "links editor scroll")
            try scrollBrowser(scroll, toEnd: true)
            try await Task.sleep(nanoseconds: 120_000_000)
            try capture("editor-links-error-\(scheme == .dark ? "dark" : "light")", window: editor)
        }
        try await press("editor.cancel")
        try await requireNativeSheetDismissal(editor, host: host, description: "link Cancel")
        let after = try Data(contentsOf: configuration.dataURL)
        try require(before == after, "link Cancel changed durable JSON")
        passed.append("native link rendering in desktop/mini Light/Dark, collapsed default, repeated disclosure and hidden-row removal, retained hide/show state, unchanged disclosure JSON, domain fallback, inline invalid-address Save guard and unchanged JSON after Cancel; ordinary Save/reopen/delete input is external XCUITest evidence")
    }

    private func verifyAttachments() async throws {
        let window = try value(desktopWindow(), "attachment desktop window")
        let sources = configuration.homeURL.appendingPathComponent("AttachmentSources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let source = sources.appendingPathComponent("Переписка.txt")
        let secondSource = sources.appendingPathComponent("Документы для встречи.txt")
        let bytes = Data("Изолированный пример переписки для события.".utf8)
        try bytes.write(to: source)
        try Data("Список документов: заявление и подтверждение.".utf8).write(to: secondSource)
        let token = UUID()
        let began = await store.beginAttachmentDraft(token)
        try require(began, "cannot start isolated attachment import")
        let first = try value(await store.importAttachment(from: source, draftID: token), "first imported attachment")
        let second = try value(await store.importAttachment(from: secondSource, draftID: token), "second imported attachment")
        let event = Countdown(title: "Документы к встрече", note: "Переписка и нужные файлы рядом с событием.",
                              date: store.today, emoji: "📎", attachments: [first, second])
        let saved = await store.save(event, primary: true)
        try require(saved, "cannot save isolated event with attachments")
        await store.discardAttachmentDraft(token)
        let copies = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/Attachments")
        let firstCopy = copies.appendingPathComponent(first.id.uuidString).appendingPathComponent(first.name)
        let secondCopy = copies.appendingPathComponent(second.id.uuidString).appendingPathComponent(second.name)
        try require(FileManager.default.fileExists(atPath: firstCopy.path), "saved attachment copy missing")
        try await press("desktop.event.\(event.id)")
        try await expect("desktop.attachments.\(event.id)", "2")
        try await verifyAttachmentIndicators(event: event, window: window)
        try await requireSingleEditorEntry(eventID: event.id)
        try await captureThemes("desktop-attachments")
        let dataURL = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/countdowns.json")
        let beforeCancel = try Data(contentsOf: dataURL)
        try await press("desktop.detail.edit")
        try await expect("editor.attachments", "2")
        try await expect("editor.note", event.note ?? "")
        try await expect("editor.subtasks", "0")
        let editor = try value(window.attachedSheet, "attachment editor sheet")
        let editorContent = try value(editor.contentView, "attachment editor content")
        let editorScroll = try value(nativeScroll(in: editorContent), "attachment editor scroll")
        try scrollBrowser(editorScroll, toEnd: true)
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            editor.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            try capture("desktop-attachments-editor-\(scheme == .dark ? "dark" : "light")", window: editor)
        }
        try await press("editor.attachments.remove.\(first.id)")
        try await expect("editor.attachments", "1")
        try require(FileManager.default.fileExists(atPath: firstCopy.path), "draft removal deleted a saved copy")
        try await press("editor.cancel")
        try await wait("attachment editor cancel") { !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence }
        let afterCancel = try Data(contentsOf: dataURL)
        try require(beforeCancel == afterCancel, "attachment Cancel changed durable JSON")
        try await expect("desktop.attachments.\(event.id)", "2")
        try await press("desktop.panel")
        try await wait("attachment mini-panel shown") { self.panelWindow()?.isVisible == true && !window.isVisible }
        let panel = try value(panelWindow(), "attachment mini-panel window")
        try await expect("panel.attachments.\(event.id)", "2")
        try await verifyAttachmentDisclosureAlignment(eventID: event.id, panel: panel)
        try require(controls.entries["panel.attachments.edit.\(event.id)"] == nil,
                    "mini-panel exposes a duplicate attachment edit action outside the pencil editor")
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            try capture("mini-attachments-\(scheme == .dark ? "dark" : "light")", window: panel)
        }
        try await press("event.edit.\(event.id)")
        try await expect("editor.attachments", "2")
        try await press("editor.attachments.remove.\(first.id)")
        try await expect("editor.attachments", "1")
        try await press("editor.save")
        try await wait("attachment panel Save committed") {
            !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence
                && self.store.active.first(where: { $0.id == event.id })?.attachments == [second]
        }
        try require(!FileManager.default.fileExists(atPath: firstCopy.path)
                    && FileManager.default.fileExists(atPath: secondCopy.path), "attachment Save removed the wrong copy")
        try await press("desktop.open")
        try await expect("desktop.attachments.\(event.id)", "1")
        for mode in ["collection", "feed"] {
            if controls.value("desktop.mode") != mode { try await press("desktop.mode") }
            try await expect("desktop.mode", mode)
            try await expect("desktop.attachments.indicator.\(event.id)", "1")
        }
        let deleted = await store.delete(event.id)
        try require(deleted && !FileManager.default.fileExists(atPath: secondCopy.path), "event deletion retained its attachment copy")
        let original = try Data(contentsOf: source)
        try require(original == bytes && FileManager.default.fileExists(atPath: secondSource.path),
                    "attachment workflow modified an original source")
        passed.append("shared desktop/mini attachment rows, editor Cancel and Save, durable copy removal and original-file preservation")
    }

    private func requireNativeSheet(host: NSWindow, paneID: String, size: NSSize) async throws -> NSWindow {
        try await wait("native \(paneID) sheet attached and laid out") {
            guard let sheet = host.attachedSheet, sheet.isVisible, sheet.sheetParent === host,
                  let pane = self.controls.frame(paneID) else { return false }
            return abs(pane.width - size.width) < 1 && abs(pane.height - size.height) < 1
        }
        let sheet = try value(host.attachedSheet, "native \(paneID) sheet")
        let content = try value(sheet.contentView, "native \(paneID) content")
        try require(content.bounds.width >= size.width - 1 && content.bounds.height >= size.height - 1,
                    "native sheet clips its required content size")
        try require(!sheet.preventsApplicationTerminationWhenModal,
                    "read-only \(paneID) sheet blocks application termination before the restart-safety delegate")
        return sheet
    }

    private func requireNativeSheetDismissal(_ sheet: NSWindow, host: NSWindow, description: String) async throws {
        try await wait(description + " detaches and hides retained native sheet") {
            host.attachedSheet == nil && sheet.sheetParent == nil && !sheet.isVisible && host.isVisible
                && self.controls.entries["desktop.settings"]?.isEnabled == true
        }
    }

    private func verifyAttachmentDisclosureAlignment(eventID: UUID, panel: NSWindow) async throws {
        let content = try value(panel.contentView, "attachment disclosure panel content")
        try scrollBrowser(try value(nativeScroll(in: content), "attachment disclosure scroll"), toEnd: false)
        let toggleID = "panel.attachments.toggle.\(eventID)"
        let headingID = "panel.attachments.heading.\(eventID)"
        try await expect(toggleID, "collapsed")
        try await wait("collapsed attachment heading laid out") { self.controls.frame(headingID) != nil }
        let heading = try value(controls.frame(headingID), "collapsed attachment heading")
        let row = try value(controls.frame(toggleID), "collapsed attachment disclosure row")
        let oldMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        let oldContrast = accessibilitySettings.isolatedCaptureOverrideValue
        defer { accessibilitySettings.setIsolatedCaptureOverrides(highContrast: oldContrast, reduceMotion: oldMotion) }
        for reduced in [false, true] {
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: oldContrast, reduceMotion: reduced)
            for expanded in [true, false, true, false] {
                try await press(toggleID)
                try await expect(toggleID, expanded ? "expanded" : "collapsed")
                content.layoutSubtreeIfNeeded()
                content.display()
                try await Task.sleep(nanoseconds: 20_000_000)
                try await wait("attachment disclosure retains heading and counter-row geometry") {
                    guard let currentHeading = self.controls.frame(headingID),
                          let currentRow = self.controls.frame(toggleID) else { return false }
                    return abs(currentHeading.minX - heading.minX) < 0.75
                        && abs(currentHeading.midY - heading.midY) < 0.75
                        && abs(currentRow.minX - row.minX) < 0.75 && abs(currentRow.width - row.width) < 0.75
                }
            }
        }
        try await press(toggleID)
        try await expect(toggleID, "expanded")
    }

    private func verifyAttachmentThumbnails() async throws {
        let window = try value(desktopWindow(), "thumbnail desktop window")
        let limit = store.limits.attachmentsPerItem
        try require(limit >= 6, "thumbnail coverage needs at least six attachment slots")
        let sources = try UISmokeAttachmentMedia.make(in: configuration.homeURL.appendingPathComponent("ThumbnailMedia"),
                                                       minimumCount: limit)
        let originalBytes = try sources.map { try Data(contentsOf: $0) }
        let token = UUID()
        let began = await store.beginAttachmentDraft(token)
        try require(began, "cannot prepare isolated thumbnail draft")
        var attachments: [EventAttachment] = []
        for source in sources {
            attachments.append(try value(await store.importAttachment(from: source, draftID: token), "thumbnail import"))
        }
        let task = try Subtask(text: "Проверить документы перед встречей")
        var event = Countdown(title: "Файлы к встрече", note: "Фото, PDF и видео остаются рядом с подготовкой.",
                              date: store.today, emoji: "📎", subtasks: [task])
        let initialSaved = await store.save(event, primary: true)
        try require(initialSaved, "cannot save empty thumbnail fixture")
        try await press("desktop.event.\(event.id)")
        try await wait("empty desktop attachment section hidden") {
            self.controls.entries["desktop.attachments.\(event.id)"] == nil
        }
        try await requireAttachmentShelf(eventID: event.id, attachments: [])
        try await press("desktop.panel")
        try await wait("empty panel attachment section hidden") {
            self.controls.entries["panel.attachments.\(event.id)"] == nil
        }
        try await press("desktop.open")

        for count in [1, 3, 4, 6, limit] {
            event.attachments = Array(attachments.prefix(count))
            let saved = await store.save(event, primary: true, requireExisting: true)
            try require(saved, "cannot save thumbnail count boundary")
            try await expect("desktop.attachments.\(event.id)", String(count))
            try await requireAttachmentShelf(eventID: event.id, attachments: Array(attachments.prefix(min(4, count))))
            for attachment in attachments.prefix(min(3, count)) {
                try await expect("desktop.attachment.thumbnail.\(event.id).\(attachment.id)", "ready")
            }
            if count >= 4 {
                try await expect("desktop.attachment.thumbnail.\(event.id).\(attachments[3].id)", "fallback")
            }
            try await requireAttachmentSectionOrder(eventID: event.id, surface: "desktop")
            try await requireSingleEditorEntry(eventID: event.id)
            if count == 3 { try await captureThemes("desktop-single-edit-filled") }
            try require((controls.entries["desktop.attachments.all.\(event.id)"] != nil) == (count > 4),
                        "desktop All must appear exactly beyond the first four saved files")
            try await press("desktop.panel")
            try await expect("panel.attachments.\(event.id)", String(count))
            if controls.value("panel.attachments.toggle.\(event.id)") != "expanded" {
                try await press("panel.attachments.toggle.\(event.id)")
            }
            try await expect("panel.attachments.toggle.\(event.id)", "expanded")
            try await requireAttachmentShelf(eventID: event.id,
                                             attachments: Array(attachments.prefix(min(3, count))), surface: "panel")
            try require((controls.entries["panel.attachments.all.\(event.id)"] != nil) == (count > 3),
                        "mini All must appear exactly beyond the first three saved files")
            try await press("desktop.open")
        }
        await store.discardAttachmentDraft(token)
        let dataURL = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/countdowns.json")
        let durableBytes = try Data(contentsOf: dataURL)
        let content = try value(window.contentView, "attachment summary content")
        let split = try value(nativeSplit(in: content), "attachment summary split")
        let inspector = try value(split.arrangedSubviews.last, "attachment summary inspector")
        try scrollBrowser(try value(nativeScroll(in: inspector), "attachment summary scroll"), toEnd: true)
        try await captureThemes("desktop-attachment-previews-four")
        try await verifyDesktopAttachmentLibrary(event: event, host: window)
        try await requireAttachmentShelf(eventID: event.id, attachments: Array(attachments.prefix(4)))
        let afterDesktopSearch = try Data(contentsOf: dataURL)
        try require(afterDesktopSearch == durableBytes && store.active.first(where: { $0.id == event.id }) == event,
                    "read-only desktop attachment search changed the event or preparation")
        let dropTarget = "materials.drop.desktop.card.events.\(event.id)"
        let text = NSItemProvider(item: "No room for another attachment" as NSString,
                                  typeIdentifier: UTType.utf8PlainText.identifier)
        try await wait("full card admits a drop for validation") { self.controls.entries[dropTarget]?.isEnabled == true }
        try require(controls.drop([text], on: dropTarget), "full card did not read the dropped text for validation")
        try await expect("desktop.error", AppText.string("store.attachmentLimit", String(limit)))
        let afterRejectedText = try Data(contentsOf: dataURL)
        try require(!editorSession.hasActiveEditor && afterRejectedText == durableBytes,
                    "text dropped above the quota opened a composer or changed durable files")
        try await press("desktop.error.dismiss")

        let alignmentFiles = [attachments[0], attachments[1], attachments[2], attachments[4], attachments[5]]
        try await press("desktop.detail.edit")
        try await expect("editor.attachments", String(limit))
        try await expect("editor.note", event.note ?? "")
        try await expect("editor.subtasks", "1")
        try await expect("editor.attachments.count", "\(limit)/\(limit)")
        try await expect("editor.attachments.limit", String(limit))
        try await wait("editor retains the attachment expiry policy") {
            self.controls.entries["editor.attachments.expiry"] != nil
        }
        try await wait("attachment Add disabled at the limit") { self.controls.entries["editor.attachments.add"]?.isEnabled == false }
        try require(!controls.press("editor.attachments.add"), "full attachment draft opened the native picker")
        try await requireAttachmentSectionOrder(eventID: event.id, surface: "editor")
        try await requireCompactAttachmentAlignment(attachments: alignmentFiles, prefix: "editor.attachment.label.")
        try await requireEditorThumbnails(attachments: Array(attachments.prefix(6)), surface: "desktop")
        let editor = try value(window.attachedSheet, "compact attachment editor")
        let editorContent = try value(editor.contentView, "compact attachment editor content")
        let editorTasks = try value(controls.frame("editor.subtasks.heading"), "editor preparation heading")
        let editorViewport = try value(controls.frame("editor.scroll"), "editor limit viewport")
        let editorScroll = try value(nativeScroll(in: editorContent), "editor limit native scroll")
        editorScroll.contentView.scroll(to: CGPoint(
            x: 0, y: editorScroll.contentView.bounds.minY + max(0, editorTasks.minY - editorViewport.minY - 16)
        ))
        editorScroll.reflectScrolledClipView(editorScroll.contentView)
        try await captureWindowThemes("editor-attachment-limit-and-order", window: editor)
        try await captureCompactAttachmentAlignment(attachments: alignmentFiles, prefix: "editor.attachment.label.",
                                                   viewportID: "editor.scroll", content: editorContent,
                                                   window: editor, name: "editor-attachment-alignment")
        try await press("editor.attachments.remove.\(attachments[limit - 1].id)")
        try await expect("editor.attachments.count", "\(limit - 1)/\(limit)")
        try await wait("removing a file restores attachment admission") {
            self.controls.entries["editor.attachments.add"]?.isEnabled == true
                && self.controls.entries["editor.attachments.limit"] == nil
        }
        let overflowDraft = UUID()
        let overflowBegan = await store.beginAttachmentDraft(overflowDraft)
        try require(overflowBegan, "cannot prepare isolated batch-rejection check")
        let rejected = await store.importAttachments(from: Array(sources.prefix(2)), draftID: overflowDraft,
                                                    currentAttachments: Array(attachments.prefix(limit - 1)))
        try require(rejected.isEmpty, "a two-file selection exceeded the single remaining slot")
        try await expect("desktop.error", "Выбрано файлов: 2. Свободных мест: 1. Ничего не добавлено — уменьшите выбор.")
        try await wait("foreground editor overflow banner laid out") {
            (self.controls.frame("desktop.error")?.width ?? 0) > 0
        }
        let foregroundError = try value(controls.frame("desktop.error"), "foreground editor overflow explanation")
        try require(foregroundError.width > 0 && foregroundError.width <= 430,
                    "batch overflow explanation belongs to the background desktop instead of the editor sheet")
        try await expect("editor.attachments.count", "\(limit - 1)/\(limit)")
        try await captureWindowThemes("editor-batch-overflow", window: editor)
        try await press("desktop.error.dismiss")
        await store.discardAttachmentDraft(overflowDraft)
        try await expect("editor.attachments.count", "\(limit - 1)/\(limit)")
        try await press("editor.cancel")
        try await wait("editor Cancel hides its retained sheet and restores the saved owner") {
            window.attachedSheet == nil && !editor.isVisible && !self.editorSession.hasActiveEditor
                && window.isVisible && self.controls.value("desktop.inspector") == event.id.uuidString
                && self.controls.value("desktop.attachments.\(event.id)") == String(limit)
        }
        let editorObservation: [String: Any] = [
            "sheetAttached": window.attachedSheet != nil, "retainedEditorVisible": editor.isVisible,
            "editorOwnerActive": editorSession.hasActiveEditor,
            "retainedExpiryRegistryEntry": controls.entries["editor.attachments.expiry"] != nil,
            "savedOwnerRestored": controls.value("desktop.inspector") == event.id.uuidString
        ]
        try JSONSerialization.data(withJSONObject: editorObservation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent("desktop-editor-cancel-observation.json"))
        let afterCancel = try Data(contentsOf: dataURL)
        try require(afterCancel == durableBytes, "Cancel committed the reduced draft")
        try await expect("desktop.attachments.\(event.id)", String(limit))
        try await captureThemes("desktop-saved-no-expiry")

        try await press("desktop.panel")
        try await expect("panel.attachments.\(event.id)", String(limit))
        if controls.value("panel.attachments.toggle.\(event.id)") != "expanded" {
            try await press("panel.attachments.toggle.\(event.id)")
        }
        try await expect("panel.attachments.toggle.\(event.id)", "expanded")
        try await requireAttachmentShelf(eventID: event.id, attachments: Array(attachments.prefix(3)), surface: "panel")
        try await requireAttachmentSectionOrder(eventID: event.id, surface: "panel")
        let mini = try value(panelWindow(), "attachment mini-panel")
        try await captureWindowThemes("mini-attachment-previews-three", window: mini)
        try await press("event.edit.\(event.id)")
        try await expect("editor.attachments", String(limit))
        try await requireEditorThumbnails(attachments: Array(attachments.prefix(6)), surface: "mini")
        let miniContent = try value(mini.contentView, "mini editor thumbnail content")
        try await captureCompactAttachmentAlignment(attachments: alignmentFiles, prefix: "editor.attachment.label.",
                                                   viewportID: "editor.scroll", content: miniContent,
                                                   window: mini, name: "mini-editor-attachment-previews")
        try await press("editor.cancel")
        try await wait("mini thumbnail editor Cancel preserves saved owner") {
            !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence
                && self.controls.value("panel.attachments.\(event.id)") == String(limit)
        }
        let afterMiniEditorCancel = try Data(contentsOf: dataURL)
        try require(afterMiniEditorCancel == durableBytes,
                    "mini thumbnail editor Cancel changed durable attachment data")
        try await verifyMiniAttachmentLibrary(event: event, host: mini)
        try await expect("panel.attachments.toggle.\(event.id)", "expanded")
        try await requireAttachmentShelf(eventID: event.id, attachments: Array(attachments.prefix(3)), surface: "panel")
        let afterMiniSearch = try Data(contentsOf: dataURL)
        try require(afterMiniSearch == durableBytes && store.active.first(where: { $0.id == event.id })?.subtasks == [task],
                    "Back from the mini file library lost the event or its preparation")
        try await press("panel.attachments.all.\(event.id)")
        try await expect("panel.attachments.list.\(event.id)", "\(limit)/\(limit)")
        let deleted = await store.delete(event.id)
        try require(deleted, "cannot delete the mini-library owner")
        try await wait("mini library closes when its owning event disappears") {
            self.controls.entries["panel.attachments.list.\(event.id)"] == nil
                && self.controls.entries["event.list"]?.isEnabled == true
        }
        try await press("desktop.open")
        try await verifyRemovedDesktopLibraryOwner(sources: Array(sources.prefix(5)))
        let unchanged = try sources.map { try Data(contentsOf: $0) }
        try require(originalBytes == unchanged, "thumbnail/list workflow modified source media")
        passed.append("empty, shelf and full attachment boundaries: hidden empty sections, desktop two-column/mini three-column shelves and searchable desktop reader sidebar with close/reopen, mini Back and owner-removal cleanup")
        passed.append("note/preparation/files order and matching headings; both editors show 36pt previews and aligned names, while editor admission guard, last-slot retry and Cancel preserve all saved files")
    }

    private func verifyDesktopAttachmentLibrary(event: Countdown, host: NSWindow) async throws {
        let count = event.attachments.count
        let list = "desktop.attachments.list"
        let search = "\(list).search.\(event.id)"
        let first = try value(event.attachments.first, "first saved attachment")
        let last = try value(event.attachments.last, "matching saved attachment")
        try await press("desktop.attachments.all.\(event.id)")
        try await requireDesktopReaderSelection(first, index: 0, count: count, renderer: "image", host: host)
        try await expect("\(list).\(event.id)", "\(count)/\(count)")
        try await expect("\(list).summary.\(event.id)", "Файлов: \(count)")
        let otherEvent = try value(store.active.first { $0.id != event.id }, "event behind attachment reader")
        try require(!controls.press("desktop.event.\(otherEvent.id)") && !controls.press("desktop.panel")
                    && !controls.press("desktop.settings") && !controls.press("desktop.detail.edit"),
                    "reader left background event, editor or navigation controls interactive")
        try await replaceFocusedText(control: search, text: "   ", inputWindow: host)
        try await expect("\(list).\(event.id)", "\(count)/\(count)")
        try await expect("\(list).summary.\(event.id)", "Файлов: \(count)")
        try await replaceFocusedText(control: search, text: "материал \(count)", inputWindow: host)
        try await expect("\(list).\(event.id)", "1/\(count)")
        try await expect("\(list).summary.\(event.id)", "Найдено: 1 из \(count)")
        try await wait("desktop sidebar exposes the matching file row") {
            self.controls.entries["\(list).open.\(event.id).\(last.id)"]?.isEnabled == true
        }
        try await verifyMissingReaderCopy(eventID: event.id, attachment: last, count: count, window: host)
        try await replaceFocusedText(control: search, text: "Несуществующий файл ZZZ", inputWindow: host)
        try await expect("\(list).\(event.id)", "0/\(count)")
        try await expect("\(list).summary.\(event.id)", "Найдено: 0 из \(count)")
        try await wait("desktop sidebar shows the empty filename-search state") {
            self.controls.entries["\(list).empty.\(event.id)"] != nil
        }
        try await press("\(list).clear.\(event.id)")
        try await expect(search, "")
        try await expect("\(list).\(event.id)", "\(count)/\(count)")
        try await expect("\(list).summary.\(event.id)", "Файлов: \(count)")
        let before = store.data
        try await press("desktop.attachment.preview.back")
        try await requireDesktopReaderReturn(host: host, ownerID: event.id)
        try await press("desktop.attachments.all.\(event.id)")
        try await requireDesktopReaderSelection(first, index: 0, count: count, renderer: "image", host: host)
        try await expect(search, "")
        try await press("desktop.attachment.preview.back")
        try await requireDesktopReaderReturn(host: host, ownerID: event.id)
        try require(store.data == before, "attachment close/reopen changed stored events")
    }

    private func verifyMiniAttachmentLibrary(event: Countdown, host: NSWindow) async throws {
        let count = event.attachments.count
        let prefix = "panel.attachments.list"
        try await press("panel.attachments.all.\(event.id)")
        try await expect("\(prefix).\(event.id)", "\(count)/\(count)")
        try await expect("\(prefix).summary.\(event.id)", "Файлов: \(count)")
        try await expect("\(prefix).title.\(event.id)", "Вложения")
        try require(controls.entries["\(prefix).back.\(event.id)"] != nil
                    && controls.entries["\(prefix).close.\(event.id)"] == nil,
                    "mini attachment header changed its title or Back navigation")
        try await captureWindowThemes("panel-attachment-library-all", window: host)
        try await replaceFocusedText(control: "\(prefix).search.\(event.id)", text: "   ")
        try await expect("\(prefix).\(event.id)", "\(count)/\(count)")
        try await expect("\(prefix).summary.\(event.id)", "Файлов: \(count)")
        try await replaceFocusedText(control: "\(prefix).search.\(event.id)", text: "материал \(count)")
        try await expect("\(prefix).\(event.id)", "1/\(count)")
        try await expect("\(prefix).summary.\(event.id)", "Найдено: 1 из \(count)")
        let last = try value(event.attachments.last, "search target attachment")
        try await wait("mini search exposes the matching real file row") {
            self.controls.entries["\(prefix).open.\(event.id).\(last.id)"] != nil
        }
        let thumbnailID = "panel.attachment.list.thumbnail.\(event.id).\(last.id)"
        try await wait("mini search thumbnail completes a bounded preview attempt") {
            ["ready", "fallback"].contains(self.controls.value(thumbnailID) ?? "")
        }
        let thumbnail = try value(controls.frame(thumbnailID), "mini search thumbnail")
        try require(abs(thumbnail.width - 36) < 1 && abs(thumbnail.height - 36) < 1,
                    "mini library thumbnail must retain its 36-point size")
        try await captureWindowThemes("panel-attachment-library-search", window: host)
        try await replaceFocusedText(control: "\(prefix).search.\(event.id)", text: "Несуществующий файл ZZZ")
        try await expect("\(prefix).\(event.id)", "0/\(count)")
        try await expect("\(prefix).summary.\(event.id)", "Найдено: 0 из \(count)")
        try await wait("mini attachment-search empty result is visible") {
            self.controls.entries["\(prefix).empty.\(event.id)"] != nil
        }
        try await captureWindowThemes("panel-attachment-library-empty", window: host)
        try await press("\(prefix).clear.\(event.id)")
        try await expect("\(prefix).search.\(event.id)", "")
        try await expect("\(prefix).\(event.id)", "\(count)/\(count)")
        try await expect("\(prefix).summary.\(event.id)", "Файлов: \(count)")
        try await press("\(prefix).back.\(event.id)")
    }

    private func verifyMissingReaderCopy(eventID: UUID, attachment: EventAttachment, count: Int, window: NSWindow) async throws {
        let manager = FileManager.default
        let ownedCopy = configuration.homeURL.appendingPathComponent("Application Support/CountdownManager/Attachments")
            .appendingPathComponent(attachment.id.uuidString).appendingPathComponent(attachment.name)
        let originalBytes = try Data(contentsOf: ownedCopy)
        let backupDirectory = configuration.homeURL.appendingPathComponent("ReaderMissingCopyBackup", isDirectory: true)
        try manager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let backup = backupDirectory.appendingPathComponent(attachment.id.uuidString)
        let row = "desktop.attachments.list.open.\(eventID).\(attachment.id)"
        try await press(row)
        try await expect("desktop.attachment.preview", attachment.id.uuidString)
        try await expect("desktop.attachment.preview.canvas", "ready")
        try manager.moveItem(at: ownedCopy, to: backup)
        do {
            try require(!manager.fileExists(atPath: ownedCopy.path), "missing-copy fixture still exists before external open")
            try await press("desktop.attachment.preview.external")
            try await expect("desktop.attachment.preview.canvas", "unavailable")
            try await press("desktop.attachment.preview.previous")
            try await expect("desktop.attachment.preview.canvas", "ready")
            try await press(row)
            try await expect("desktop.attachment.preview", attachment.id.uuidString)
            try await expect("desktop.attachment.preview.name", attachment.name)
            try await expect("desktop.attachment.preview.canvas", "unavailable")
            try await wait("missing copy keeps its preview identity but disables external opening") {
                self.controls.entries["desktop.attachment.preview.external"]?.isEnabled == false
                    && (self.controls.frame("desktop.attachment.preview.canvas")?.width ?? 0) > 0
            }
            let errorFrame = try value(controls.frame("desktop.attachment.preview.canvas"), "unavailable preview canvas")
            let readerFrame = try value(controls.frame("desktop.attachments.reader"), "desktop attachment reader")
            try require(readerFrame.insetBy(dx: -1, dy: -1).contains(errorFrame),
                        "unavailable preview state must stay inside the visible reader")
            try await captureWindowThemes("desktop-attachment-preview-missing", window: window)
            try await expect("desktop.attachments.list.\(eventID)", "1/\(count)")
            try await expect("desktop.attachments.list.search.\(eventID)", "материал \(count)")
        } catch {
            let verificationError = error
            do { try manager.moveItem(at: backup, to: ownedCopy) }
            catch { throw Failure("Cannot restore isolated missing-copy fixture; backup remains retained") }
            throw verificationError
        }
        try manager.moveItem(at: backup, to: ownedCopy)
        let restoredBytes = try Data(contentsOf: ownedCopy)
        try require(restoredBytes == originalBytes, "reader open-error fixture damaged the owned file copy")
        try await press("desktop.attachment.preview.previous")
        try await expect("desktop.attachment.preview.canvas", "ready")
        try await press(row)
        try await expect("desktop.attachment.preview", attachment.id.uuidString)
        try await expect("desktop.attachment.preview.canvas", "ready")
        try await expect("desktop.attachments.list.search.\(eventID)", "материал \(count)")
    }

    private func verifyRemovedDesktopLibraryOwner(sources: [URL]) async throws {
        let token = UUID()
        let began = await store.beginAttachmentDraft(token)
        try require(began, "cannot prepare desktop library removal fixture")
        var attachments: [EventAttachment] = []
        for source in sources {
            attachments.append(try value(await store.importAttachment(from: source, draftID: token), "owner-removal import"))
        }
        let event = Countdown(title: "Проверка владельца списка", date: store.today, emoji: "", attachments: attachments)
        let saved = await store.save(event, primary: false)
        try require(saved, "cannot save desktop library owner")
        await store.discardAttachmentDraft(token)
        try await press("desktop.event.\(event.id)")
        try await press("desktop.attachments.all.\(event.id)")
        try await expect("desktop.attachments.list.\(event.id)", "5/5")
        let host = try value(desktopWindow(), "desktop library owner window")
        try await requireDesktopReaderSelection(attachments[0], index: 0, count: attachments.count,
                                                renderer: "image", host: host)
        let deleted = await store.delete(event.id)
        try require(deleted, "cannot delete desktop library owner")
        try await wait("desktop library closes when its owning event disappears") {
            guard let selected = self.controls.value("desktop.inspector"), let selectedID = UUID(uuidString: selected) else {
                return false
            }
            return self.desktopReaderIsAbsent(host: host) && host.isVisible
                && !self.store.active.contains(where: { $0.id == event.id }) && selectedID != event.id
                && self.store.active.contains(where: { $0.id == selectedID })
        }
        let observation: [String: Any] = [
            "sheetAttached": host.attachedSheet != nil,
            "readerAbsent": desktopReaderIsAbsent(host: host),
            "retainedRegistryEntry": controls.entries["desktop.attachments.list.\(event.id)"] != nil,
            "deletedOwnerAbsent": !store.active.contains(where: { $0.id == event.id }),
            "selectionReconciled": controls.value("desktop.inspector") != event.id.uuidString
        ]
        try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent("desktop-library-owner-removal-observation.json"))
    }

    private func requireAttachmentSectionOrder(eventID: UUID, surface: String) async throws {
        let tasksID = surface == "editor" ? "editor.subtasks.heading" : "\(surface).subtasks.heading.\(eventID)"
        let filesID = surface == "editor" ? "editor.attachments.heading" : "\(surface).attachments.heading.\(eventID)"
        let noteID = surface == "desktop" ? "desktop.detail.note" : (surface == "panel" ? "event.note.\(eventID)" : "editor.note")
        try await wait("ordered note, preparation and attachment headings") {
            guard let note = self.controls.frame(noteID), let tasks = self.controls.frame(tasksID),
                  let files = self.controls.frame(filesID) else { return false }
            return note.maxY < tasks.minY && tasks.maxY < files.minY
        }
        let tasks = try value(controls.frame(tasksID), "preparation heading")
        let files = try value(controls.frame(filesID), "attachment heading")
        try require(abs(tasks.height - files.height) < 1.5, "preparation/attachment headings have inconsistent native type size")
    }

    private func captureWindowThemes(
        _ name: String, window: NSWindow, beforeCapture: (() throws -> Void)? = nil
    ) async throws {
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            if window is WeekSmokePanel {
                try require(window.canBecomeKey && window.isKeyWindow && NSApp.keyWindow === window,
                            "week mini capture is not the key-capable active panel")
            }
            try beforeCapture?()
            try capture("\(name)-\(scheme == .dark ? "dark" : "light")", window: window)
        }
    }

    private func requireEditorThumbnails(attachments: [EventAttachment], surface: String) async throws {
        for (index, attachment) in attachments.enumerated() {
            let identifier = "editor.attachment.thumbnail." + attachment.id.uuidString
            if index < 3 {
                try await expect(identifier, "ready")
            } else if index == 3 {
                try await expect(identifier, "fallback")
            } else {
                try await wait("editor document preview completes a bounded attempt") {
                    ["ready", "fallback"].contains(self.controls.value(identifier) ?? "")
                }
            }
            let frame = try value(controls.frame(identifier), "editor thumbnail frame")
            try require(abs(frame.width - 36) < 1 && abs(frame.height - 36) < 1,
                        "editor thumbnail does not use the mini-panel's 36pt preview size")
        }
        let observation = attachments.map { attachment in
            ["name": attachment.name, "state": controls.value("editor.attachment.thumbnail." + attachment.id.uuidString) ?? "missing"]
        }
        try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent(surface + "-editor-thumbnail-observation.json"))
    }

    private func requireCompactAttachmentAlignment(attachments: [EventAttachment], prefix: String) async throws {
        try await wait("compact attachment name and size frames") {
            attachments.allSatisfy {
                (self.controls.frame("editor.attachment.thumbnail." + $0.id.uuidString)?.width ?? 0) > 0
                    && (self.controls.frame(prefix + $0.id.uuidString + ".text")?.height ?? 0) > 0
            }
        }
        let first = try value(attachments.first, "compact alignment first attachment")
        let baseline = try value(controls.frame(prefix + first.id.uuidString + ".text"), "compact filename baseline")
        for attachment in attachments {
            let icon = try value(controls.frame("editor.attachment.thumbnail." + attachment.id.uuidString), "compact file icon frame")
            let text = try value(controls.frame(prefix + attachment.id.uuidString + ".text"), "compact name and size frame")
            try require(abs(icon.width - 36) < 1 && abs(icon.height - 36) < 1
                        && abs(text.minX - baseline.minX) < 0.75 && abs(text.minX - icon.maxX - 8) < 0.75,
                        "editor preview size or shared name/size column alignment changed with file type")
        }
        let long = try value(attachments.last, "two-line attachment")
        let longText = try value(controls.frame(prefix + long.id.uuidString + ".text"), "two-line filename frame")
        try require(longText.height > baseline.height + 8, "alignment fixture did not exercise a two-line filename")
    }

    private func captureCompactAttachmentAlignment(
        attachments: [EventAttachment], prefix: String,
        viewportID: String, content: NSView, window: NSWindow, name: String
    ) async throws {
        let first = try value(attachments.first, "capture alignment attachment")
        let thumbnailID = "editor.attachment.thumbnail." + first.id.uuidString
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            let observation = try await scrollEditorPreviewIntoView(thumbnailID: thumbnailID, viewportID: viewportID,
                                                                    content: content, window: window)
            let captureName = "\(name)-\(scheme == .dark ? "dark" : "light")"
            try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
                .write(to: configuration.homeURL.appendingPathComponent(captureName + "-scroll-observation.json"))
            try await requireCompactAttachmentAlignment(attachments: attachments, prefix: prefix)
            let preview = try value(controls.frame(thumbnailID), "captured editor preview")
            let viewport = try value(controls.frame(viewportID), "captured editor viewport")
            try require(viewport.insetBy(dx: -1, dy: -1).contains(preview),
                        "editor preview scrolled out of its viewport before capture")
            try capture(captureName, window: window)
        }
    }

    private func scrollEditorPreviewIntoView(
        thumbnailID: String, viewportID: String, content: NSView, window: NSWindow
    ) async throws -> [String: Any] {
        let root = try value(window.contentView, "current editor window content")
        var selectedScroll: NSScrollView?
        try await wait("current editor scroll matches its registered viewport") {
            guard let viewport = self.controls.frame(viewportID) else { return false }
            selectedScroll = self.nativeScrolls(in: content).first { scroll in
                guard scroll.window === window else { return false }
                let frame = scroll.convert(scroll.bounds, to: root)
                return abs(frame.minX - viewport.minX) < 1 && abs(frame.minY - viewport.minY) < 1
                    && abs(frame.width - viewport.width) < 1 && abs(frame.height - viewport.height) < 1
            }
            return selectedScroll != nil
        }
        let scroll = try value(selectedScroll, "matched editor native scroll")
        let icon = try value(controls.frame(thumbnailID), "alignment capture first row")
        let viewport = try value(controls.frame(viewportID), "alignment capture viewport")
        let before = editorScrollObservation(scroll: scroll, root: root, viewportID: viewportID, thumbnailID: thumbnailID)
        let targetY = max(0, scroll.contentView.bounds.minY + icon.minY - viewport.minY - 30)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: targetY))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await wait("first editor preview is visible in the matched viewport") {
            guard let preview = self.controls.frame(thumbnailID),
                  let viewport = self.controls.frame(viewportID) else { return false }
            return viewport.insetBy(dx: -1, dy: -1).contains(preview)
        }
        return ["before": before,
                "after": editorScrollObservation(scroll: scroll, root: root, viewportID: viewportID, thumbnailID: thumbnailID)]
    }

    private func editorScrollObservation(scroll: NSScrollView, root: NSView, viewportID: String, thumbnailID: String) -> [String: Any] {
        let rect = { (value: CGRect) in [value.minX, value.minY, value.width, value.height] }
        return ["scrollFrame": rect(scroll.convert(scroll.bounds, to: root)),
                "clipBounds": rect(scroll.contentView.bounds),
                "documentBounds": scroll.documentView.map { rect($0.bounds) } ?? [],
                "viewport": controls.frame(viewportID).map(rect) ?? [],
                "firstThumbnail": controls.frame(thumbnailID).map(rect) ?? [],
                "scrollWindowMatchesCapture": scroll.window === root.window]
    }

    private func nativeScrolls(in view: NSView) -> [NSScrollView] {
        let own = (view as? NSScrollView).map { [$0] } ?? []
        return own + view.subviews.flatMap { nativeScrolls(in: $0) }
    }

    private func requireAttachmentShelf(
        eventID: UUID, attachments: [EventAttachment], surface: String = "desktop"
    ) async throws {
        let prefix = "\(surface).attachment.thumbnail.\(eventID)."
        let expected = Set(attachments.map { prefix + $0.id.uuidString })
        guard !attachments.isEmpty else {
            try await wait("empty saved event has no shelf or thumbnail controls") {
                self.controls.ids(withPrefix: prefix).isEmpty
                    && self.controls.entries["\(surface).attachments.shelf.\(eventID)"] == nil
            }
            return
        }
        let columns = surface == "panel" ? 3 : 2
        let gap: CGFloat = surface == "panel" ? 8 : 10
        let height: CGFloat = surface == "panel" ? 68 : 88
        let shelfID = "\(surface).attachments.shelf.\(eventID)"
        var observedViewport: CGRect?
        func observation() -> [[String: Any]] {
            let rect = { (value: CGRect?) in value.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? [] }
            return attachments.map { attachment in
                let identity = "\(eventID).\(attachment.id)"
                return ["surface": surface, "attachmentID": attachment.id.uuidString,
                        "expectedThumbnailIDs": expected.sorted(),
                        "actualThumbnailIDs": self.controls.ids(withPrefix: prefix),
                        "thumbnail": rect(self.controls.frame(prefix + attachment.id.uuidString)),
                        "openButton": rect(self.controls.frame("\(surface).attachments.open.\(identity)")),
                        "scrollViewport": rect(observedViewport),
                        "shelf": rect(self.controls.frame(shelfID)),
                        "preview": rect(self.controls.frame("\(surface).attachment.preview-area.\(identity)")),
                        "tile": rect(self.controls.frame("\(surface).attachment.tile.\(identity)"))]
            }
        }
        do {
            observedViewport = try await revealAttachmentShelf(shelfID: shelfID, surface: surface)
            try await wait("saved shelf settles with exact saved identities and contained preview areas") {
                guard Set(self.controls.ids(withPrefix: prefix)) == expected,
                      let shelf = self.controls.frame(shelfID), shelf.width > 0 else { return false }
                let width = (shelf.width - CGFloat(columns - 1) * gap) / CGFloat(columns)
                return attachments.allSatisfy { attachment in
                    let identity = "\(eventID).\(attachment.id)"
                    guard let preview = self.controls.frame("\(surface).attachment.preview-area.\(identity)"),
                          let tile = self.controls.frame("\(surface).attachment.tile.\(identity)"),
                          let thumbnail = self.controls.frame(prefix + attachment.id.uuidString) else { return false }
                    return abs(preview.width - width) < 1 && abs(preview.height - height) < 1
                        && tile.insetBy(dx: -1, dy: -1).contains(preview)
                        && preview.insetBy(dx: -1, dy: -1).contains(thumbnail)
                        && shelf.insetBy(dx: -1, dy: -1).contains(tile)
                }
            }
        } catch {
            try? JSONSerialization.data(withJSONObject: observation(), options: [.prettyPrinted, .sortedKeys])
                .write(to: configuration.homeURL.appendingPathComponent(surface + "-attachment-shelf-failure.json"))
            throw error
        }
        let shelf = try value(controls.frame(shelfID), "saved attachment shelf")
        try require(surface == "panel" || shelf.width <= 491, "desktop shelf exceeds its bounded 490pt reading width")
        var frames: [CGRect] = []
        for attachment in attachments {
            let identity = "\(eventID).\(attachment.id)"
            frames.append(try value(controls.frame("\(surface).attachment.tile.\(identity)"), "saved attachment tile"))
        }
        let first = try value(frames.first, "first saved file tile")
        try require(abs(first.minX - shelf.minX) < 1,
                    "a single attachment must use the first column without centering or stretching")
        for (index, frame) in frames.enumerated() {
            try require(abs(frame.width - first.width) < 1 && abs(frame.height - first.height) < 1,
                        "mixed filename lengths changed shelf column width or reserved caption height")
            let column = index % columns
            let expectedX = first.minX + CGFloat(column) * (first.width + gap)
            try require(abs(frame.minX - expectedX) < 1, "saved attachment order does not follow shelf columns")
            if index < columns {
                try require(abs(frame.minY - first.minY) < 1, "first shelf row is not top-aligned")
            } else {
                try require(frame.minY > first.maxY, "second desktop shelf row overlaps the first")
            }
        }
    }

    private func revealAttachmentShelf(shelfID: String, surface: String) async throws -> CGRect {
        let window = try value(surface == "panel" ? panelWindow() : desktopWindow(), "shelf scroll host")
        let root = try value(window.contentView, "shelf scroll root")
        let scroll: NSScrollView
        if surface == "desktop" {
            let split = try value(nativeSplit(in: root), "shelf inspector split")
            let inspector = try value(split.arrangedSubviews.last, "shelf inspector")
            scroll = try value(nativeScroll(in: inspector), "shelf inspector native scroll")
        } else {
            scroll = try value(nativeScroll(in: root), "mini event list native scroll")
        }
        let document = try value(scroll.documentView, "shelf scroll document")
        try await wait("saved shelf has a scroll target before checking lazy cells") {
            guard let shelf = self.controls.frame(shelfID) else { return false }
            return shelf.width > 0 && shelf.height > 0
        }
        document.layoutSubtreeIfNeeded()
        let shelf = try value(controls.frame(shelfID), "saved shelf scroll target")
        let target = document.convert(shelf, from: root)
        let clip = scroll.contentView
        let visible = clip.bounds
        var targetY = visible.minY
        if target.minY < visible.minY + 8 { targetY = target.minY - 8 }
        if target.maxY > visible.maxY - 8 { targetY = target.maxY - visible.height + 8 }
        let maximum = max(0, document.bounds.height - visible.height)
        clip.scroll(to: CGPoint(x: visible.minX, y: min(maximum, max(0, targetY))))
        scroll.reflectScrolledClipView(clip)
        try await wait("user-scrolled saved shelf is fully within its actual native viewport") {
            guard let current = self.controls.frame(shelfID) else { return false }
            let viewport = clip.convert(clip.bounds, to: root)
            return viewport.insetBy(dx: -1, dy: -1).contains(current)
        }
        return clip.convert(clip.bounds, to: root)
    }

    private func verifyAttachmentIndicators(event: Countdown, window: NSWindow) async throws {
        let empty = try value(store.active.first { $0.id != event.id && $0.attachments.isEmpty && $0.subtasks.isEmpty },
                              "zero-attachment event")
        let originalMode = try value(controls.value("desktop.mode"), "initial attachment card mode")
        window.setContentSize(NSSize(width: 960, height: 760))
        _ = try await positionDivider(in: window, fraction: 0.34)
        var withChecklist = event
        withChecklist.subtasks = try (1...10).map { try Subtask(text: "Подготовить пункт \($0)", isCompleted: $0 <= 4) }
        let checklistSaved = await store.save(withChecklist, primary: true, requireExisting: true)
        try require(checklistSaved, "cannot seed attachment/checklist card signals")
        for mode in ["collection", "feed"] {
            if controls.value("desktop.mode") != mode { try await press("desktop.mode") }
            try await expect("desktop.mode", mode)
            try await expect("desktop.attachments.indicator.\(event.id)", "2")
            try require(controls.entries["desktop.attachments.indicator.\(empty.id)"] == nil,
                        "ordinary zero-attachment event shows an indicator")
            await store.makePrimary(empty.id)
            try require(store.data.primaryID == empty.id, "cannot select zero-attachment favorite fixture")
            try await expect("desktop.attachments.indicator.\(event.id)", "2")
            try require(controls.entries["desktop.attachments.indicator.\(empty.id)"] == nil,
                        "favorite zero-attachment event shows an indicator")
            try await wait("visible attachment indicator in \(mode)") {
                guard let frame = self.controls.frame("desktop.attachments.indicator.\(event.id)") else { return false }
                return frame.width > 0 && frame.height > 0
            }
            try await captureThemes("desktop-attachment-indicators-\(mode)")
            if mode == "feed" {
                try requireFeedCardGeometry(eventID: event.id)
                try await captureThemes("desktop-feed-inline-narrow")
                window.setContentSize(NSSize(width: 1200, height: 800))
                _ = try await positionDivider(in: window, fraction: 0.66)
                try await captureThemes("desktop-feed-inline-wide")
                try requireFeedCardGeometry(eventID: event.id)
                window.setContentSize(NSSize(width: 960, height: 760))
                _ = try await positionDivider(in: window, fraction: 0.34)
            }
            await store.makePrimary(event.id)
            try require(store.data.primaryID == event.id, "cannot select attachment favorite fixture")
            try await expect("desktop.attachments.indicator.\(event.id)", "2")
        }
        let restored = await store.save(event, primary: false, requireExisting: true)
        try require(restored, "cannot restore attachment-only event")
        await store.clearPrimary()
        try require(store.data.primaryID == nil, "cannot clear favorite for attachment-only ordinary fixture")
        for mode in ["collection", "feed"] {
            if controls.value("desktop.mode") != mode { try await press("desktop.mode") }
            try await expect("desktop.mode", mode)
            try await expect("desktop.attachments.indicator.\(event.id)", "2")
        }
        await store.makePrimary(event.id)
        try await press("desktop.event.\(event.id)")
        if controls.value("desktop.mode") != originalMode { try await press("desktop.mode") }
        try await expect("desktop.mode", originalMode)
        passed.append("attachment indicators cover favorite/grid/feed, zero absence, attachment-only and ten-subtask coexistence at minimum pane width")
    }

    private func nativeSplit(in view: NSView) -> NSSplitView? {
        guard let grip = dividerGrip(in: view) else { return nil }
        grip.refreshSplitView()
        return grip.splitView
    }

    private func verifyWeatherGeometry() async throws {
        let retainedWindow = try value(desktopWindow(), "retained weather geometry window")
        let suite = configuration.defaultsSuiteName + ".weather-geometry"
        let defaults = try value(UserDefaults(suiteName: suite), "weather geometry defaults")
        let fixture = Store(fileURL: configuration.homeURL.appendingPathComponent("WeatherGeometry/events.json"),
                            disclosureDefaults: defaults, loginItemManagementIsAvailable: false)
        let gate = DesktopSmokeForecastGate()
        let fixtureWeather = WeatherController(defaults: defaults, provider: { _ in await gate.load() },
                                               allowLocationRequests: false)
        let session = EventEditorSession()
        let fixtureUpdates = ApplicationUpdates(info: [:], enabled: false) { nil }
        try await wait("weather geometry store loaded") { !fixture.isLoading }
        let favorite = Countdown(title: "Главная поездка", note: "Заметка остаётся на месте при загрузке погоды.",
                                 date: fixture.today, emoji: "", subtasks: [try Subtask(text: "Подготовить вещи")], showsWeather: true)
        let ordinary = Countdown(title: "Встреча с друзьями с длинным названием для узкой карточки",
                                 date: Day(fixture.tomorrow), emoji: "☕️", showsWeather: true)
        let missingDate = Day(try value(Day.calendar.date(byAdding: .day, value: 3, to: fixture.today.date()), "missing forecast day"))
        let missing = Countdown(title: "Событие без прогноза", date: missingDate, emoji: "", showsWeather: true)
        for event in [favorite, ordinary, missing] {
            let saved = await fixture.save(event, primary: event.id == favorite.id)
            try require(saved, "cannot seed weather geometry fixture")
        }
        fixtureWeather.selectLocation(.city(.moscow))
        fixtureWeather.updateEvents(fixture.active)
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: fixtureUpdates, editorSession: session, keepAwake: keepAwake,
            weather: fixtureWeather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: ApplicationPreferences(defaults: defaults), showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: fixtureUpdates, weather: fixtureWeather) },
            smokeControlScope: "weather-fixture."
        ), editorSession: session)
        let window = try value(controller.window, "weather geometry fixture window")
        window.setContentSize(NSSize(width: 960, height: 800))
        retainedWindow.orderOut(nil)
        let contrast = accessibilitySettings.isolatedCaptureOverrideValue
        let motion = accessibilitySettings.isolatedReduceMotionOverrideValue
        // Forecast changes should preserve settled geometry. A separate scenario checks animated layout transitions.
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: contrast, reduceMotion: true)
        controller.show()
        var succeeded = false
        defer {
            if !succeeded { try? capture("failure-weather-fixture", window: window) }
            fixtureWeather.shutdown()
            Task { await gate.release([:]) }
            window.close()
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: contrast, reduceMotion: motion)
            retainedWindow.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
        }
        try await wait("weather geometry detail rendered") {
            self.controls.entries[self.weatherControlID("desktop.detail.\(favorite.id)")] != nil
        }
        let identifiers = (["desktop.overview.header", "desktop.overview.date", "desktop.weather.overview",
                           "desktop.detail.identity", "desktop.detail.note", "desktop.detail.checklist",
                           "desktop.favorite.identity.\(favorite.id)", "desktop.favorite.metadata.\(favorite.id)",
                           "desktop.date.browser.\(favorite.id)", "desktop.weather.browser.\(favorite.id)"]
            + [favorite, ordinary, missing].map { "desktop.presentation.\($0.id)" }).map(weatherControlID)
        try requireOverviewWeatherRow(after: "initial weather OFF")
        try requireFavoriteWeatherRow(eventID: favorite.id, after: "initial weather OFF")
        let baseline = try weatherGeometry(identifiers)
        fixtureWeather.setEnabled(true)
        let requestDeadline = ProcessInfo.processInfo.systemUptime + 6
        while !(await gate.hasRequest()) {
            try require(ProcessInfo.processInfo.systemUptime < requestDeadline, "synthetic weather request did not start")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await requireDetailWeather(eventID: favorite.id, available: false)
        try await requireWeatherGeometry(baseline, favoriteID: favorite.id, after: "pending forecast")
        try capture("desktop-weather-pending", window: window)
        let forecast = try value(DailyWeatherForecast(weatherCode: 1, maximumTemperature: 14), "synthetic daily forecast")
        await gate.release([weatherDayKey(favorite.date): forecast, weatherDayKey(ordinary.date): forecast])
        try await requireDetailWeather(eventID: favorite.id, available: true)
        try await expect(weatherControlID("desktop.weather.browser.\(missing.id)"), "absent")
        try await requireWeatherGeometry(baseline, favoriteID: favorite.id, after: "pending to available forecast")
        try capture("desktop-weather-loaded", window: window)
        for fraction in [CGFloat(0.34), 0.66] {
            let divider = try await positionDivider(in: window, fraction: fraction, controlScope: "weather-fixture.")
            for mode in ["collection", "feed"] {
                if controls.value(weatherControlID("desktop.mode")) != mode { try await press(weatherControlID("desktop.mode")) }
                try await expect(weatherControlID("desktop.mode"), mode)
                try await Task.sleep(nanoseconds: 180_000_000)
                try requireOverviewWeatherRow(after: "divider resize in \(mode) at \(fraction)")
                try requireFavoriteWeatherRow(eventID: favorite.id, after: "divider resize in \(mode) at \(fraction)")
                let feedIdentifiers = mode == "feed" ? ["desktop.card.leaf.", "desktop.card.title.",
                    "desktop.card.metadata.", "desktop.card.completion.", "desktop.collection.remaining.",
                    "desktop.date.browser.", "desktop.weather.browser."].map { weatherControlID($0 + ordinary.id.uuidString) } : []
                let stable = try weatherGeometry(identifiers + feedIdentifiers)
                if mode == "feed" { try requireFeedCardGeometry(eventID: ordinary.id, scope: "weather-fixture.") }
                fixtureWeather.setEnabled(false)
                try await expect(weatherControlID("desktop.weather.overview"), "absent")
                try await requireDetailWeather(eventID: favorite.id, available: false)
                try await requireWeatherGeometry(stable, favoriteID: favorite.id, after: "global weather OFF in \(mode) at \(fraction)")
                fixtureWeather.setEnabled(true)
                try await requireDetailWeather(eventID: favorite.id, available: true)
                try await requireWeatherGeometry(stable, favoriteID: favorite.id, after: "global weather ON in \(mode) at \(fraction)")
                if mode == "feed" { try requireFeedCardGeometry(eventID: ordinary.id, scope: "weather-fixture.") }
                var hiddenWeather = favorite
                hiddenWeather.showsWeather = false
                let hiddenSaved = await fixture.save(hiddenWeather, primary: true)
                try require(hiddenSaved, "cannot disable isolated per-event weather")
                fixtureWeather.updateEvents(fixture.active)
                try await requireDetailWeather(eventID: favorite.id, available: false)
                try await expect(weatherControlID("desktop.weather.browser.\(favorite.id)"), "absent")
                try await requireWeatherGeometry(stable, favoriteID: favorite.id, after: "per-event weather OFF in \(mode) at \(fraction)")
                let restored = await fixture.save(favorite, primary: true)
                try require(restored, "cannot restore isolated per-event weather")
                fixtureWeather.updateEvents(fixture.active)
                try await requireDetailWeather(eventID: favorite.id, available: true)
                try await requireWeatherGeometry(stable, favoriteID: favorite.id, after: "per-event weather ON in \(mode) at \(fraction)")
                try await requireDivider(divider, in: window, after: "weather visibility changes", controlScope: "weather-fixture.")
                try capture("desktop-weather-stable-\(mode)-\(Int(fraction * 100))", window: window)
            }
        }
        try require(fixture.data.items == [favorite, ordinary, missing] && fixture.data.primaryID == favorite.id,
                    "weather presentation checks altered event fields or identities")
        passed.append("synthetic pending/loaded, missing, global and per-event weather preserve overview/card/detail geometry in narrow/wide collection and feed")
        passed.append("overview and favorite date/weather share unclipped horizontal rows with stable pending/loaded/off geometry in narrow/wide collection and feed")
        succeeded = true
    }

    private func requireFeedCardGeometry(eventID: UUID, scope: String = "") throws {
        let frame = { (role: String) throws -> CGRect in
            try self.value(self.controls.frame(scope + role + eventID.uuidString), "feed geometry " + role)
        }
        let card = try frame("desktop.event.")
        let leaf = try frame("desktop.card.leaf.")
        let title = try frame("desktop.card.title.")
        let metadata = try frame("desktop.card.metadata.")
        let signals = try frame("desktop.card.completion.")
        let remaining = try frame("desktop.collection.remaining.")
        let date = try frame("desktop.date.browser.")
        let weather = try frame("desktop.weather.browser.")
        let observation: [String: Any] = [
            "eventID": eventID.uuidString, "scope": scope,
            "frames": ["card": card, "leaf": leaf, "title": title, "metadata": metadata,
                       "signals": signals, "remaining": remaining, "date": date, "weather": weather]
                .mapValues { [$0.minX, $0.minY, $0.width, $0.height] }
        ]
        let observationName = "feed-geometry-\(scope.isEmpty ? "primary" : "weather")-\(Int(card.width.rounded()))-\(eventID).json"
        try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent(observationName))
        try require(abs(leaf.minY - title.minY) < 2 && abs(title.minY - remaining.minY) < 2,
                    "feed calendar, title and remaining label are not top-aligned: leaf=\(leaf), title=\(title), remaining=\(remaining)")
        try require(title.minX >= leaf.maxX + 8 && title.maxX <= remaining.minX - 7,
                    "feed title overlaps its calendar or remaining label")
        try require(metadata.minY >= max(title.maxY, remaining.maxY) + 4
                    && date.minX >= title.minX - 1 && abs(date.midY - weather.midY) < 4
                    && weather.minX >= date.maxX + 6,
                    "feed date/weather are not a separate inline metadata row")
        try require(metadata.insetBy(dx: -1, dy: -1).contains(date)
                    && metadata.insetBy(dx: -1, dy: -1).contains(weather)
                    && date.height <= 22 && weather.width >= 51,
                    "feed metadata wraps, clips or lacks stable forecast space")
        if signals.height > 0 {
            try require(signals.minY >= metadata.maxY + 4 && signals.height <= 18,
                        "feed progress/file indicators do not fit one row below metadata")
            if let attachment = controls.frame(scope + "desktop.attachments.indicator." + eventID.uuidString) {
                try require(signals.insetBy(dx: -1, dy: -1).contains(attachment)
                            && abs(attachment.midY - signals.midY) < 2,
                            "feed paperclip left the shared progress row")
            }
        }
        for content in [leaf, title, metadata, signals, remaining] where content.height > 0 {
            try require(card.insetBy(dx: -1, dy: -1).contains(content), "feed content escaped its card bounds")
        }
    }

    private func weatherGeometry(_ identifiers: [String]) throws -> [String: CGRect] {
        try Dictionary(uniqueKeysWithValues: identifiers.map { identifier in
            (identifier, try value(controls.frame(identifier), "weather geometry \(identifier)"))
        })
    }

    private func weatherControlID(_ identifier: String) -> String { "weather-fixture." + identifier }

    private func requireDetailWeather(eventID: UUID, available: Bool) async throws {
        let weatherID = weatherControlID("desktop.weather.detail.\(eventID)")
        let separatorID = weatherControlID("desktop.detail.weather.separator.\(eventID)")
        let metadataID = weatherControlID("desktop.detail.metadata.\(eventID)")
        let dateID = weatherControlID("desktop.date.detail.\(eventID)")
        try await wait("compact detail has inline forecast only when it is available") {
            guard let metadata = self.controls.frame(metadataID), let date = self.controls.frame(dateID),
                  metadata.insetBy(dx: -1, dy: -1).contains(date), abs(metadata.height - 18) < 1 else { return false }
            if !available {
                return self.controls.entries[weatherID] == nil && self.controls.entries[separatorID] == nil
            }
            guard self.controls.value(weatherID) == "available",
                  let forecast = self.controls.frame(weatherID),
                  self.controls.entries[separatorID] == nil else { return false }
            return metadata.insetBy(dx: -1, dy: -1).contains(forecast)
                && abs(date.midY - forecast.midY) < 4
                && forecast.minX >= date.maxX + 4 && forecast.minX <= date.maxX + 10 && date.height <= 18
        }
    }

    private func requireWeatherGeometry(_ expected: [String: CGRect], favoriteID: UUID, after action: String) async throws {
        for _ in 0..<3 {
            try await Task.sleep(nanoseconds: 20_000_000)
            for (identifier, frame) in expected {
                let current = try value(controls.frame(identifier), "retained weather geometry \(identifier)")
                if identifier.hasPrefix(weatherControlID("desktop.card.completion.")), frame.isEmpty {
                    try require(current.isEmpty, "weather revealed an empty card's progress row after \(action)")
                    continue
                }
                try require(abs(current.minX - frame.minX) < 1 && abs(current.minY - frame.minY) < 1
                            && abs(current.width - frame.width) < 1 && abs(current.height - frame.height) < 1,
                            "weather changed \(identifier) geometry after \(action): expected \(frame), actual \(current)")
            }
            try requireOverviewWeatherRow(after: action)
            try requireFavoriteWeatherRow(eventID: favoriteID, after: action)
        }
    }

    private func requireFavoriteWeatherRow(eventID: UUID, after action: String) throws {
        let frame = { (role: String) throws -> CGRect in
            try self.value(self.controls.frame(self.weatherControlID(role + eventID.uuidString)), "favorite geometry " + role)
        }
        let card = try frame("desktop.presentation.")
        let identity = try frame("desktop.favorite.identity.")
        let metadata = try frame("desktop.favorite.metadata.")
        let date = try frame("desktop.date.browser.")
        let weather = try frame("desktop.weather.browser.")
        try require(metadata.minY >= identity.maxY + 4 && abs(date.midY - weather.midY) < 4
                    && weather.minX >= date.maxX + 6 && date.height <= 22 && weather.width >= 51,
                    "favorite date/weather fail their shared row below the calendar/title after \(action)")
        try require(metadata.insetBy(dx: -1, dy: -1).contains(date)
                    && metadata.insetBy(dx: -1, dy: -1).contains(weather)
                    && card.insetBy(dx: -1, dy: -1).contains(metadata),
                    "favorite date/weather clip or escape their full-width metadata row after \(action)")
    }

    private func requireOverviewWeatherRow(after action: String) throws {
        let header = try value(controls.frame(weatherControlID("desktop.overview.header")), "overview header after \(action)")
        let date = try value(controls.frame(weatherControlID("desktop.overview.date")), "overview date after \(action)")
        let weather = try value(controls.frame(weatherControlID("desktop.weather.overview")), "overview weather after \(action)")
        let label = try value(controls.value(weatherControlID("desktop.overview.date")), "overview date label after \(action)")
        let naturalDate = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        try require(date.width >= naturalDate.width - 1 && date.height <= naturalDate.height + 2,
                    "overview date wraps or clips after \(action): \(date)")
        try require(abs(date.midY - weather.midY) < 4 && abs(weather.minX - date.maxX - 10) < 1,
                    "overview date and weather do not share one spaced row after \(action): date=\(date), weather=\(weather), header=\(header)")
        try require(header.insetBy(dx: -1, dy: -1).contains(date)
                    && header.insetBy(dx: -1, dy: -1).contains(weather) && weather.width >= 64,
                    "overview date/weather row escapes the header or lacks forecast space after \(action)")
    }

    private func verifyMonthlyBrowsing() async throws {
        let retainedWindow = try value(desktopWindow(), "retained monthly window")
        let fixtureURL = configuration.homeURL.appendingPathComponent("MonthlyBrowsing/events.json")
        let suite = configuration.defaultsSuiteName + ".monthly-browsing"
        let defaults = try value(UserDefaults(suiteName: suite), "monthly browsing defaults")
        let fixture = Store(fileURL: fixtureURL, disclosureDefaults: defaults,
                            loginItemManagementIsAvailable: false)
        let session = EventEditorSession()
        // The hidden parent keeps its hierarchy and may have headings for the same calendar months.
        let scope = "monthly."
        let updates = ApplicationUpdates(info: [:], enabled: false) { nil }
        let originalMotion = accessibilitySettings.isolatedReduceMotionOverrideValue
        let originalContrast = accessibilitySettings.isolatedCaptureOverrideValue
        let originalScheme = visualEnvironment.colorSchemeOverride
        try await wait("monthly fixture loaded") { !fixture.isLoading }
        let anchor = try value(Day.calendar.date(from: DateComponents(year: fixture.today.year,
                                                                     month: fixture.today.month, day: 1)),
                               "monthly date anchor")
        let future = { (months: Int, day: Int) throws -> Day in
            let month = try self.value(Day.calendar.date(byAdding: .month, value: months, to: anchor),
                                       "monthly date")
            return Day(try self.value(Day.calendar.date(byAdding: .day, value: day - 1, to: month),
                                      "monthly day"))
        }
        let favorite = Countdown(title: "Главная поездка", note: "Отдельная карточка, не ещё одна группа месяца.",
                                 date: try future(1, 12), emoji: "🏍️")
        let sparse = [
            Countdown(title: "Подготовить материалы для обсуждения итогов и планов на следующую рабочую неделю",
                      date: fixture.today, emoji: ""),
            Countdown(title: "Вечер с друзьями", date: fixture.today, emoji: "☕️"),
            Countdown(title: "Зимняя прогулка", date: try future(2, 10), emoji: "❄️"),
            Countdown(title: "Семейный обед", date: try future(2, 24), emoji: ""),
            Countdown(title: "Путешествие в новом году", date: try future(14, 15), emoji: "✈️")
        ]
        for event in sparse + [favorite] {
            let saved = await fixture.save(event, primary: event.id == favorite.id)
            try require(saved, "cannot seed monthly fixture")
        }
        let controller = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: updates, editorSession: session, keepAwake: keepAwake,
            weather: weather, accessibilitySettings: accessibilitySettings, visualEnvironment: visualEnvironment,
            appPreferences: ApplicationPreferences(defaults: defaults), showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: self.timer, updates: updates, weather: self.weather) },
            smokeControlScope: scope
        ), editorSession: session)
        let window = try value(controller.window, "monthly browsing window")
        window.setContentSize(NSSize(width: 1200, height: 900))
        retainedWindow.orderOut(nil)
        controller.show()
        defer {
            window.close()
            retainedWindow.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
            accessibilitySettings.setIsolatedCaptureOverrides(highContrast: originalContrast, reduceMotion: originalMotion)
            visualEnvironment.colorSchemeOverride = originalScheme
        }
        try await wait("monthly fixture rendered") { self.controls.entries[scope + "desktop.detail.\(favorite.id)"] != nil }
        let divider = try await positionDivider(in: window, fraction: 0.61, controlScope: scope)
        let expected = DesktopEventCollection(orderedEvents: fixture.active, today: fixture.today, primaryID: favorite.id, query: "")
        try require(expected.monthSections.count == 3, "sparse fixture does not cross three months and years")
        try require(expected.monthSections.contains { $0.weeks.count == 2 }, "fixture lacks two weeks in one month")
        for section in expected.monthSections {
            try await expect(scope + "desktop.month.\(section.id)", section.title)
        }
        try await requireWeekHeadings(expected.monthSections, scope: scope)
        try await wait("favorite precedes chronologically ordered month headings") {
            let frames = expected.monthSections.compactMap { self.controls.frame(scope + "desktop.month.\($0.id)") }
            guard frames.count == expected.monthSections.count,
                  let first = frames.first,
                  let favoriteFrame = self.controls.frame(scope + "desktop.event.\(favorite.id)") else { return false }
            return favoriteFrame.maxY < first.minY && zip(frames, frames.dropFirst()).allSatisfy { pair in
                pair.0.maxY < pair.1.minY
            }
        }
        let favoriteMonth = favorite.date.year * 12 + favorite.date.month
        try require(controls.entries[scope + "desktop.month.\(favoriteMonth)"] == nil,
                    "favorite-only month leaves an empty ordinary section")
        try await expect(scope + "desktop.presentation.\(favorite.id)", "favorite")
        try await captureMonthlyThemes("desktop-monthly-collection", window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        try await captureModeSwitch("desktop-mode-to-feed", window: window, events: sparse, controlScope: scope)
        try await expect(scope + "desktop.presentation.\(favorite.id)", "favorite")
        try require(controls.entries[scope + "desktop.detail.\(favorite.id)"] != nil, "mode switch changed the selected event")
        passed.append("mode changes snap to complete rows and retain the same calendar, title, metadata and completion owners")
        try await captureMonthlyThemes("desktop-monthly-feed", window: window)
        for section in expected.monthSections {
            try await expect(scope + "desktop.month.\(section.id)", section.title)
        }
        try await requireWeekHeadings(expected.monthSections, scope: scope)
        try await requireDivider(divider, in: window, after: "monthly collection/feed transition", controlScope: scope)
        passed.append("ordinary native events have ordered monthly and weekly headings in both views; favorite remains separate")

        try await captureModeSwitch("desktop-mode-to-collection", window: window, events: sparse, controlScope: scope)
        for _ in 0..<7 {
            try require(controls.press(scope + "desktop.mode"), "rapid view switch rejected")
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await requireBrowsingMode("feed", events: sparse, controlScope: scope)
        try await requireDivider(divider, in: window, after: "rapid alternating modes", controlScope: scope)
        try capture("desktop-mode-rapid-last-feed", window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: true)
        try require(accessibilitySettings.prefersReducedMotion, "monthly Reduce Motion override was not applied")
        try await captureModeSwitch("desktop-mode-reduced", window: window, events: sparse, controlScope: scope)
        try await requireDivider(divider, in: window, after: "Reduce Motion mode switch", controlScope: scope)
        passed.append("rapid alternating modes accept the final tap and Reduce Motion uses the same immediate layout switch")

        let beforeSearch = fixture.data
        try await replaceFocusedText(control: scope + "desktop.search", text: "Не существующая группа месяца")
        try await wait("monthly search removes fixture cards and headings") {
            (sparse + [favorite]).allSatisfy { self.controls.entries[scope + "desktop.event.\($0.id)"] == nil }
                && expected.monthSections.allSatisfy { month in
                    self.controls.entries[scope + "desktop.month.\(month.id)"] == nil
                        && month.weeks.allSatisfy { self.controls.entries[scope + month.headingID(for: $0)] == nil }
                }
        }
        try await requireDivider(divider, in: window, after: "monthly search no results", controlScope: scope)
        try capture("desktop-monthly-search-empty", window: window)
        try await replaceFocusedText(control: scope + "desktop.search", text: "")
        try await requireBrowsingMode("collection", events: sparse, controlScope: scope)
        try require(fixture.data == beforeSearch, "monthly browsing changed persisted events")
        passed.append("search no-results removes empty month headings and restoration preserves events, favorite and split position")

        for index in 0..<40 {
            let date = Day(try value(Day.calendar.date(byAdding: .day, value: index * 2,
                                                      to: try future(3, 1).date()), "long-list date"))
            let event = Countdown(title: "План \(index + 1): подготовить всё необходимое", date: date, emoji: "")
            let saved = await fixture.save(event, primary: false)
            try require(saved, "cannot seed long monthly fixture")
        }
        let ordinary = DesktopEventCollection(orderedEvents: fixture.active, today: fixture.today,
                                              primaryID: favorite.id, query: "").ordinary
        try await requireBrowsingMode("collection", events: ordinary, controlScope: scope)
        let content = try value(window.contentView, "long-list content")
        let split = try value(nativeSplit(in: content), "long-list split")
        let scroll = try value(nativeScroll(in: split.arrangedSubviews[0]), "native browser scroll")
        try await wait("long-list scroll overflow") {
            (scroll.documentView?.bounds.height ?? 0) > scroll.contentView.bounds.height * 2
        }
        try scrollBrowser(scroll, toEnd: true)
        let last = try value(ordinary.last, "last monthly event")
        try await requireVisibleBrowserEvent(last.id, window: window, scroll: scroll, controlScope: scope)
        try await press(scope + "desktop.event.\(last.id)")
        try await wait("last long-list event selected") { self.controls.entries[scope + "desktop.detail.\(last.id)"] != nil }
        try capture("desktop-monthly-long-end-collection", window: window)
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        try await captureModeSwitch("desktop-mode-long-to-feed", window: window, events: ordinary, controlScope: scope)
        try require(controls.entries[scope + "desktop.detail.\(last.id)"] != nil, "mode switch lost the last selected event")
        try await waitForFeedLayoutBeforeScrolling(lastID: last.id, scroll: scroll, controlScope: scope)
        try scrollBrowser(scroll, toEnd: true)
        try await requireVisibleBrowserEvent(last.id, window: window, scroll: scroll, controlScope: scope)
        try capture("desktop-monthly-long-end-feed", window: window)
        try await requireDivider(divider, in: window, after: "long-list scroll, selection and view change", controlScope: scope)
        for _ in 0..<7 {
            try require(controls.press(scope + "desktop.mode"), "rapid long-list switch rejected")
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await requireBrowsingMode("collection", events: ordinary, controlScope: scope)
        try await requireDivider(divider, in: window, after: "rapid long-list mode switching", controlScope: scope)
        try scrollBrowser(scroll, toEnd: false)
        try await expect(scope + "desktop.presentation.\(favorite.id)", "favorite")
        passed.append("forty additional events remain scrollable through the final month in grid/list, selectable at the end and retain favorite and divider")
        try await verifyPlannerBrowserPositions(in: window, fixture: fixture, event: last, scope: scope)
    }

    private func verifyPlannerBrowserPositions(in window: NSWindow, fixture: Store, event: Countdown, scope: String) async throws {
        let eventBrowser = scope + "desktop.browser.content"
        let recordBrowser = scope + "desktop.record.browser.content"
        let section = scope + "desktop.section."
        let events = try value(controls.entries[eventBrowser]?.enclosingScrollView?(), "Events native browser")
        try scrollBrowser(events, toEnd: true)
        try await requireVisibleBrowserEvent(event.id, window: window, scroll: events, controlScope: scope)
        let eventY = events.contentView.bounds.minY
        try require(eventY > 100 && fixture.records.isEmpty, "scroll fixture must have long Events and empty Records")
        try await press(section + "records")
        try await wait("only the empty Records browser is interactive") {
            self.controls.entries[scope + "desktop.record.empty.create"]?.isEnabled == true
                && self.controls.entries[scope + "desktop.event.\(event.id)"]?.isEnabled == false
        }
        let records = try value(controls.entries[recordBrowser]?.enclosingScrollView?(), "Records native browser")
        try require(records !== events, "desktop sections share a native browser")
        try await press(section + "events")
        try require(abs(events.contentView.bounds.minY - eventY) < 1, "empty Records reset Events' position")
        try await requireVisibleBrowserEvent(event.id, window: window, scroll: events, controlScope: scope)
        try await expect(scope + "desktop.inspector", event.id.uuidString)

        for index in 1...24 {
            let item = UndatedRecord(title: "Заметка \(index) для проверки прокрутки",
                                     note: "Длинный текст проверяет перенос слов при смене сетки и списка.")
            let saved = await fixture.saveRecord(item)
            try require(saved, "cannot seed the record browsing fixture")
        }
        let before = fixture.records
        try await press(section + "records")
        try await expect(scope + "desktop.section", "records")
        let ids = before.prefix(2).map { scope + "desktop.record.\($0.id.uuidString)" }
        try await verifyRecordModeFrames(ids, in: window, scroll: records, scope: scope)
        // The shared mode selector also reflows the hidden browser. Establish both saved positions
        // in the final layout before checking that switching sections alone preserves them.
        try await press(section + "events")
        try await expect(scope + "desktop.section", "events")
        try scrollBrowser(events, toEnd: true)
        try await requireVisibleBrowserEvent(event.id, window: window, scroll: events, controlScope: scope)
        let eventAfterMode = events.contentView.bounds.minY
        try await press(section + "records")
        try await expect(scope + "desktop.section", "records")
        try scrollBrowser(records, toEnd: true)
        let recordY = records.contentView.bounds.minY
        try require(recordY > 60, "record fixture must have nontrivial scrolling")
        for next in ["money", "events", "records"] {
            try await press(section + next)
            try await expect(scope + "desktop.section", next)
        }
        try require(controls.entries[recordBrowser]?.enclosingScrollView?() === records && records.window === window
                    && controls.entries[eventBrowser]?.enclosingScrollView?() === events && events.window === window,
                    "switching sections replaced a retained native browser")
        try await wait("switching across Money preserves both planner viewport positions") {
            abs(records.contentView.bounds.minY - recordY) < 1 && abs(events.contentView.bounds.minY - eventAfterMode) < 1
        }
        try require(fixture.records == before, "changing Record layouts and sections changed persisted order")
        passed.append("Events and Records retain separate scroll positions through empty Records and Money")
    }

    private func verifyRecordModeFrames(_ ids: [String], in window: NSWindow, scroll: NSScrollView, scope: String) async throws {
        accessibilitySettings.setIsolatedCaptureOverrides(highContrast: false, reduceMotion: false)
        try await wait("two native record cards are mounted") {
            ids.allSatisfy { self.controls.inputFrame($0, in: window) != nil }
        }
        for mode in ["feed", "collection"] {
            try await press(scope + "desktop.mode")
            try await expect(scope + "desktop.mode", mode)
            let feedWidth = scroll.contentView.bounds.width - 48
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 8_000_000)
                let frames = try ids.map { try value(controls.inputFrame($0, in: window), "record transition frame") }
                let wholeGrid = frames.allSatisfy { abs($0.width - 180) < 1 }
                let wholeFeed = frames.allSatisfy { abs($0.width - feedWidth) < 1 }
                let overlap = frames[0].intersection(frames[1])
                try require((wholeGrid || wholeFeed) && (overlap.isNull || overlap.isEmpty),
                            "Records showed intermediate widths or overlapped during a layout switch: \(frames)")
            }
            let finalWidth = mode == "feed" ? feedWidth : 180
            try await wait("Records end in the requested native layout") {
                ids.allSatisfy { id in
                    self.controls.inputFrame(id, in: window).map { abs($0.width - finalWidth) < 1 } == true
                }
            }
            try capture("desktop-records-switch-\(mode)", window: window)
        }
        passed.append("Records grid and feed use complete nonoverlapping layouts during both mode switches")
    }

    private func requireWeekHeadings(_ months: [DesktopEventMonthSection], scope: String) async throws {
        for month in months {
            for week in month.weeks {
                try await expect(scope + month.headingID(for: week), week.title)
            }
        }
        try await wait("weekly headings precede their own cards in separate rows") {
            for month in months {
                guard let monthFrame = self.controls.frame(scope + "desktop.month.\(month.id)") else { return false }
                var previousBottom = monthFrame.maxY
                for week in month.weeks {
                    guard let heading = self.controls.frame(scope + month.headingID(for: week)),
                          heading.minY > previousBottom else { return false }
                    let cards = week.items.compactMap { self.controls.frame(scope + "desktop.event.\($0.id)") }
                    guard cards.count == week.items.count,
                          cards.allSatisfy({ $0.minY > heading.maxY }),
                          let bottom = cards.map(\.maxY).max() else { return false }
                    previousBottom = bottom
                }
            }
            return true
        }
    }

    private func captureMonthlyThemes(_ name: String, window: NSWindow) async throws {
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 300_000_000)
            try capture("\(name)-\(scheme == .dark ? "dark" : "light")", window: window)
        }
    }

    private func captureChecklistToggle(_ name: String, item: Countdown, taskID: UUID, window: NSWindow) async throws {
        let identifiers = item.subtasks.map { "desktop.subtask.toggle.\($0.id)" }
        let owners = try Dictionary(uniqueKeysWithValues: identifiers.map { identifier in
            (identifier, try value(controls.entries[identifier]?.ownerID, "checklist row owner \(identifier)"))
        })
        let started = ProcessInfo.processInfo.systemUptime
        try require(controls.press("desktop.subtask.toggle.\(taskID)"), "sampled checklist action rejected")
        let offsets = accessibilitySettings.prefersReducedMotion ? [0, 30] : [0, 40, 90, 180]
        for milliseconds in offsets {
            let delay = started + Double(milliseconds) / 1_000 - ProcessInfo.processInfo.systemUptime
            try await Task.sleep(nanoseconds: UInt64(max(0.001, delay) * 1_000_000_000))
            for identifier in identifiers {
                try require(controls.entries[identifier]?.ownerID == owners[identifier],
                            "checklist reorder replaced a stable row owner \(identifier)")
            }
            try capture("\(name)-\(milliseconds)ms", window: window)
            captures[captures.count - 1]["requestedOffsetMilliseconds"] = milliseconds
            captures[captures.count - 1]["elapsedMilliseconds"] = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            captures[captures.count - 1]["checklistRowY"] = Dictionary(uniqueKeysWithValues: identifiers.map {
                ($0, controls.frame($0)?.minY ?? -1)
            })
        }
    }

    private func captureModeSwitch(_ name: String, window: NSWindow, events: [Countdown], controlScope: String) async throws {
        let current = controls.value(controlScope + "desktop.mode") == "collection" ? "collection" : "feed"
        let expected = current == "collection" ? "feed" : "collection"
        let owners = try cardContentOwners(events, controlScope: controlScope)
        let content = try value(window.contentView, "mode switch content")
        let split = try value(nativeSplit(in: content), "mode switch split")
        let scroll = try value(nativeScroll(in: split.arrangedSubviews[0]), "mode switch browser")
        let started = ProcessInfo.processInfo.systemUptime
        var observedModes: [[String: Any]] = []
        var lastObservedMode = current
        try require(controls.press(controlScope + "desktop.mode"), "sampled mode switch rejected")
        for milliseconds in [0, 16, 32, 48, 80, 150] {
            let delay = started + Double(milliseconds) / 1_000 - ProcessInfo.processInfo.systemUptime
            try await Task.sleep(nanoseconds: UInt64(max(0.001, delay) * 1_000_000_000))
            let currentOwners = try cardContentOwners(events, controlScope: controlScope)
            try require(currentOwners == owners, "view mode replaced a card's content hierarchy")
            let cardFrames = try events.map { event in
                try value(controls.frame(controlScope + "desktop.event.\(event.id)"), "mode switch frame \(event.id)")
            }
            let feedWidth = scroll.contentView.bounds.width - 48
            let gridWidth = min(180, feedWidth)
            try require(feedWidth > gridWidth + 10, "mode-switch fixture must distinguish grid and feed widths")
            let widths = ["collection": gridWidth, "feed": feedWidth]
            let mode = widths.first { _, width in cardFrames.allSatisfy { abs($0.width - width) < 1 } }?.key
            let sampled = try value(mode, "complete layout width at the sampled \(milliseconds) ms offset")
            try require(lastObservedMode != expected || sampled == expected,
                        "a sampled layout returned to the old mode after the switch")
            lastObservedMode = sampled
            for (index, frame) in cardFrames.enumerated() {
                try require(cardFrames.dropFirst(index + 1).allSatisfy {
                    let overlap = frame.intersection($0)
                    return overlap.isNull || overlap.width <= 1 || overlap.height <= 1
                }, "event cards overlap during \(name) at the sampled \(milliseconds) ms offset")
            }
            observedModes.append(["mode": sampled, "requestedOffsetMilliseconds": milliseconds,
                                  "elapsedMilliseconds": (ProcessInfo.processInfo.systemUptime - started) * 1_000])
        }
        try await requireBrowsingMode(expected, events: events, controlScope: controlScope)
        try require(lastObservedMode == expected, "mode switch never reached the requested geometry")
        try capture(name, window: window)
        captures[captures.count - 1]["modeGeometrySamples"] = observedModes
    }

    private func cardContentOwners(_ events: [Countdown], controlScope: String) throws -> [String: ObjectIdentifier] {
        let identifiers = events.flatMap { event in
            ["leaf", "title", "metadata", "completion"].map { controlScope + "desktop.card.\($0).\(event.id)" }
                + [controlScope + "desktop.collection.remaining.\(event.id)"]
        }
        return try Dictionary(uniqueKeysWithValues: identifiers.map { identifier in
            (identifier, try value(controls.entries[identifier]?.ownerID, "card content owner \(identifier)"))
        })
    }

    private func requireBrowsingMode(_ expected: String, events: [Countdown], controlScope: String) async throws {
        try await wait("monthly browser reaches \(expected) without losing event identities") {
            self.controls.value(controlScope + "desktop.mode") == expected && events.allSatisfy {
                self.controls.value(controlScope + "desktop.presentation.\($0.id)") == expected
                    && self.controls.entries[controlScope + "desktop.event.\($0.id)"]?.isEnabled == true
            }
        }
    }

    private func nativeScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.nativeScroll(in: $0) }.first
    }

    private func waitForFeedLayoutBeforeScrolling(lastID: UUID, scroll: NSScrollView, controlScope: String) async throws {
        var previousHeight: CGFloat?
        var stableSamples = 0
        var samples: [[String: Any]] = []
        // Wait for the native scroll view to publish the new extent before scrolling to its end.
        try await wait("full-width feed rows and stable scroll extent") {
            guard let height = scroll.documentView?.bounds.height,
                  let row = self.controls.frame(controlScope + "desktop.event.\(lastID)") else { return false }
            let expectedWidth = scroll.contentView.bounds.width - 48
            samples.append(["uptime": ProcessInfo.processInfo.systemUptime, "documentHeight": height,
                            "lastRowWidth": row.width, "expectedRowWidth": expectedWidth])
            if abs(row.width - expectedWidth) < 1 {
                stableSamples = previousHeight.map { abs($0 - height) < 0.25 } == true ? stableSamples + 1 : 1
            } else {
                stableSamples = 0
            }
            previousHeight = height
            return stableSamples >= 3
        }
        try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent("feed-scroll-layout-settled.json"))
    }

    private func requireVisibleBrowserEvent(_ id: UUID, window: NSWindow, scroll: NSScrollView, controlScope: String) async throws {
        let mode = controls.value(controlScope + "desktop.mode") ?? "unknown"
        var samples: [[String: Any]] = []
        func observation() -> [String: Any] {
            let rect = { (frame: CGRect?) -> [CGFloat] in
                guard let frame else { return [] }
                return [frame.minX, frame.minY, frame.width, frame.height]
            }
            return [
                "uptime": ProcessInfo.processInfo.systemUptime,
                "event": rect(controls.frame(controlScope + "desktop.event.\(id)")),
                "viewport": rect(controls.frame(controlScope + "desktop.browser")),
                "documentBounds": rect(scroll.documentView?.bounds),
                "documentFrame": rect(scroll.documentView?.frame),
                "clipBounds": rect(scroll.contentView.bounds), "scrollFrame": rect(scroll.frame),
                "nativeViewport": rect(window.contentView.map { scroll.contentView.convert(scroll.contentView.bounds, to: $0) }),
                "rootIsFlipped": window.contentView?.isFlipped ?? false,
                "documentIsFlipped": scroll.documentView?.isFlipped ?? false
            ]
        }
        do {
            try await wait("last monthly event is rendered inside browser viewport") {
                samples.append(observation())
                guard let viewport = self.controls.frame(controlScope + "desktop.browser"),
                      let event = self.controls.frame(controlScope + "desktop.event.\(id)") else { return false }
                return event.intersection(viewport).height >= min(event.height, viewport.height) - 2
            }
        } catch {
            try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
                .write(to: configuration.homeURL.appendingPathComponent("browser-visibility-\(mode)-failure.json"))
            try capture("failure-monthly-visibility-\(mode)", window: window)
            throw error
        }
        try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent("browser-visibility-\(mode).json"))
    }

    private func scrollBrowser(_ scroll: NSScrollView, toEnd: Bool) throws {
        let document = try value(scroll.documentView, "browser scroll document")
        document.layoutSubtreeIfNeeded()
        let maximum = max(0, document.bounds.height - scroll.contentView.bounds.height)
        let atMaximum = toEnd == document.isFlipped
        scroll.contentView.scroll(to: NSPoint(x: 0, y: atMaximum ? maximum : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try require(abs(scroll.contentView.bounds.minY - (atMaximum ? maximum : 0)) < 2,
                    "native browser did not reach requested scroll endpoint")
    }

    private func checkSharedAppearance(window: NSWindow, divider: CGFloat) async throws {
        let originalOverride = visualEnvironment.colorSchemeOverride
        let statusAppearance = statusButton()?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        visualEnvironment.colorSchemeOverride = nil
        for selection in [ApplicationAppearanceSelection.dark, .light, .system] {
            appPreferences.setSelection(selection)
            try await expect("settings.appearance", selection.rawValue)
            try await wait("shared native appearance \(selection.rawValue)") {
                let expected = self.appPreferences.nativeAppearance(overriding: nil)?.name
                return NSApp.appearance?.name == expected && window.appearance?.name == expected
                    && self.panelWindow()?.appearance?.name == expected
            }
            try require(statusButton()?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == statusAppearance,
                        "application theme changed the system status-item appearance")
            try await requireDivider(divider, in: window, after: "appearance \(selection.rawValue)")
            let settingsSheet = try value(window.attachedSheet, "settings sheet for appearance capture")
            try require(settingsSheet.sheetParent === window && settingsSheet.isVisible,
                        "shared appearance detached the settings sheet")
            try capture("desktop-settings-\(selection.rawValue)", window: settingsSheet)
        }
        visualEnvironment.colorSchemeOverride = originalOverride
    }

    private func captureEditorThemes(window: NSWindow) async throws {
        let originalOverride = visualEnvironment.colorSchemeOverride
        let editor = try value(window.attachedSheet, "editor sheet for palette captures")
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            try await wait("editor theme propagated") {
                window.appearance?.name == (scheme == .dark ? NSAppearance.Name.darkAqua : .aqua)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            try capture("desktop-editor-\(scheme == .dark ? "dark" : "light")", window: editor)
        }
        visualEnvironment.colorSchemeOverride = originalOverride
    }

    private func positionDivider(in window: NSWindow, fraction: CGFloat, controlScope: String = "") async throws -> CGFloat {
        let content = try value(window.contentView, "split content")
        content.layoutSubtreeIfNeeded()
        let split = try value(nativeSplit(in: content), "native horizontal split")
        let position = ((split.bounds.width - split.dividerThickness) * fraction).rounded()
        split.setPosition(position, ofDividerAt: 0)
        try await wait("native divider accepts nondefault position") {
            abs(split.arrangedSubviews[0].frame.maxX - position) < 2
        }
        try requireDividerGrip(in: window, controlScope: controlScope)
        return split.arrangedSubviews[0].frame.maxX
    }

    private func requireDivider(_ position: CGFloat, in window: NSWindow, after action: String, controlScope: String = "") async throws {
        for _ in 0..<3 {
            try await Task.sleep(nanoseconds: 20_000_000)
            let content = try value(window.contentView, "retained split content")
            content.layoutSubtreeIfNeeded()
            let split = try value(nativeSplit(in: content), "retained native horizontal split")
            try require(abs(split.arrangedSubviews[0].frame.maxX - position) < 2,
                        "divider reset after \(action): expected \(position), actual \(split.arrangedSubviews[0].frame.maxX)")
            try requireDividerGrip(in: window, after: action, controlScope: controlScope)
        }
    }

    private func requireDividerGrip(in window: NSWindow, after action: String = "divider positioning", controlScope: String = "") throws {
        let content = try value(window.contentView, "divider grip content")
        let grip = try value(dividerGrip(in: content), "desktop divider grip")
        grip.refreshSplitView()
        let rect = grip.gripRect
        let hasNativeSheet = window.attachedSheet != nil
        try require(abs(rect.width - 12) < 0.5 && rect.height > 200, "divider grip must span a 12pt full-height band")
        for height in [CGFloat(0.15), 0.5, 0.85] {
            for offset in [CGFloat(-5), 0, 5] {
                let localPoint = NSPoint(x: rect.midX + offset, y: rect.minY + rect.height * height)
                let point = grip.convert(localPoint, to: content.superview)
                let hit = content.hitTest(point)
                // Native drop/context-menu registration may retain the hosting view as an inert
                // fallback hit. No background control or divider may receive that sheet's input.
                let routesAsExpected = hasNativeSheet ? (hit == nil || hit === content) : hit === grip
                if hasNativeSheet {
                    for id in ["desktop.mode", "desktop.create", "desktop.detail.edit", "desktop.settings"] {
                        if let control = controls.entries[controlScope + id] {
                            try require(!control.isEnabled, "background action enabled under native sheet: \(id)")
                        }
                    }
                }
                try require(routesAsExpected, "unexpected expanded divider hit routing after \(action); "
                            + "expected=\(hasNativeSheet ? "blocked by native sheet" : "divider grip"), "
                            + "height=\(height), offset=\(offset), localPoint=\(localPoint), point=\(point), gripRect=\(rect), "
                            + "hit=\(dividerViewDescription(hit)), content=\(dividerViewDescription(content)), "
                            + "gripHierarchy=\(dividerHierarchyDescription(grip))")
            }
        }
        for offset in [CGFloat(-8), 8] {
            let point = grip.convert(NSPoint(x: rect.midX + offset, y: rect.midY), to: content.superview)
            try require(content.hitTest(point) !== grip, "divider grip intercepts pane content outside its band after \(action)")
        }
    }

    private func dividerViewDescription(_ view: NSView?) -> String {
        guard let view else { return "nil" }
        return "\(type(of: view))(frame=\(view.frame), bounds=\(view.bounds), hidden=\(view.isHidden))"
    }

    private func dividerHierarchyDescription(_ grip: NSView) -> String {
        var ancestor: NSView? = grip
        var hierarchy: [String] = []
        while let view = ancestor, hierarchy.count < 6 {
            hierarchy.append(dividerViewDescription(view))
            ancestor = view.superview
        }
        return hierarchy.joined(separator: " → ")
    }

    private func dividerGrip(in view: NSView, target: DesktopDividerTarget = .planner) -> DesktopDividerGripView? {
        if let grip = view as? DesktopDividerGripView, grip.target == target { return grip }
        return view.subviews.lazy.compactMap { self.dividerGrip(in: $0, target: target) }.first
    }

    private func requireCollectionFooters(_ ids: [UUID]) async throws {
        try await wait("collection cards align countdown footers despite weather and wrapped titles") {
            let cards = ids.compactMap { self.controls.frame("desktop.presentation.\($0)") }
            let footers = ids.compactMap { self.controls.frame("desktop.collection.remaining.\($0)") }
            guard cards.count == ids.count, footers.count == ids.count,
                  let rowTop = cards.first?.minY, let baseline = footers.first?.maxY else { return false }
            return cards.allSatisfy { abs($0.minY - rowTop) < 2 }
                && footers.allSatisfy { abs($0.maxY - baseline) < 2 }
        }
    }

    private func requireTimerDeleteSpacing(prefix: String, label: String, adjacent: Bool) async throws {
        try await wait("\(prefix) timer delete-button spacing") {
            guard let text = self.controls.frame("\(prefix).\(label)"),
                  let button = self.controls.frame("\(prefix).delete") else { return false }
            let gap = button.minX - text.maxX
            return abs(button.midY - text.midY) < 3 && (adjacent ? abs(gap - 8) < 2 : gap > 100)
        }
    }

    private func verifyPendingDesktopActions() async throws {
        let retainedWindow = try value(desktopWindow(), "pending-action desktop window")
        let fixtureURL = configuration.homeURL.appendingPathComponent("PendingActions/events.json")
        let gate = DesktopSmokeWriteGate(fileURL: fixtureURL)
        let suite = configuration.defaultsSuiteName + ".pending-actions"
        let defaults = try value(UserDefaults(suiteName: suite), "pending-action defaults")
        defaults.set(Date().addingTimeInterval(-1).timeIntervalSince1970, forKey: CountdownTimer.deadlineKey)
        let finishedTimer = CountdownTimer(defaults: defaults)
        let fixture = Store(fileURL: fixtureURL, disclosureDefaults: defaults,
                            persistenceSaveOverride: { data, revision in try await gate.save(data, revision: revision) },
                            loginItemManagementIsAvailable: false)
        let session = EventEditorSession()
        let fixtureUpdates = ApplicationUpdates(info: [:], enabled: false) { nil }
        try await wait("pending fixture loaded") { !fixture.isLoading }
        let first = try Subtask(text: "Первое действие")
        let second = try Subtask(text: "Второе действие")
        let event = Countdown(title: "Проверка быстрых действий", note: "Сохранённая заметка",
                              date: Day(store.tomorrow), emoji: "", subtasks: [first, second])
        let saved = await fixture.save(event, primary: false)
        try require(saved, "cannot seed pending fixture")
        let fixtureController = DesktopWindowController(rootView: DesktopRootView(
            store: fixture, updates: fixtureUpdates, editorSession: session,
            keepAwake: keepAwake, weather: weather, accessibilitySettings: accessibilitySettings,
            visualEnvironment: visualEnvironment, appPreferences: ApplicationPreferences(defaults: defaults),
            showPanel: {}, switchToPanel: { _ in },
            diagnosticsContext: { makeDiagnosticExportContext(timer: finishedTimer, updates: fixtureUpdates, weather: self.weather) }
        ), editorSession: session)
        let window = try value(fixtureController.window, "controlled pending-action window")
        let fixtureHost = try value(window.contentViewController, "controlled pending-action host")
        retainedWindow.orderOut(nil)
        fixtureController.show()
        defer {
            window.close()
            retainedWindow.makeKeyAndOrderFront(nil)
            defaults.removePersistentDomain(forName: suite)
            Task { await gate.release() }
        }
        try await wait("pending fixture rendered") { self.controls.entries["desktop.detail.\(event.id)"] != nil }
        try require(controls.ids(withPrefix: "desktop.timer.").isEmpty,
                    "desktop exposes finished-timer controls")
        try require(finishedTimer.phase == .finished, "removing desktop timer UI lost its finished state")
        try capture("desktop-no-timer-finished", window: window)
        let firstControl = "desktop.subtask.toggle.\(first.id)"
        let secondControl = "desktop.subtask.toggle.\(second.id)"
        let stableIDs = ["desktop.create", "desktop.detail.edit",
                         "desktop.favorite.\(event.id)", firstControl, secondControl]
        let frames = try Dictionary(uniqueKeysWithValues: stableIDs.map { id in
            (id, try value(controls.frame(id), "stable control frame \(id)"))
        })
        try capture("desktop-checklist-before-write", window: window)
        await gate.holdNextWrite()
        try await press(firstControl)
        await gate.waitUntilBlocked()
        try await expect(firstControl, "on")
        try require(fixture.hasPendingPersistence, "write gate did not hold persistence")
        for _ in 0..<6 {
            for id in stableIDs {
                try require(controls.entries[id]?.isEnabled == true, "pending checklist write disabled unrelated control \(id)")
            }
            for id in ["desktop.create", "desktop.detail.edit"] {
                try require(controls.frame(id) == frames[id], "pending checklist write moved unrelated control \(id)")
            }
            fixtureHost.view.layoutSubtreeIfNeeded()
            fixtureHost.view.display()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try capture("desktop-checklist-write-held", window: window)
        try require(controls.press(secondControl) && controls.press(firstControl), "rapid checklist input was rejected")
        try require(controls.press("desktop.detail.edit"), "editor intent was rejected during a local write")
        try require(session.desktopIsPresented && window.attachedSheet == nil,
                    "queued editor did not reserve ownership before persistence settled")
        try await wait("reserved editor disables compact switching") { self.controls.entries["desktop.panel"]?.isEnabled == false }
        try require(!controls.press("desktop.panel"), "compact switch accepted a reserved editor")
        window.performClose(nil)
        let couldHide = fixtureController.hideForPanel(afterPresenting: { true })
        try require(window.isVisible && !couldHide, "reserved editor allowed its parent window to hide")
        await gate.release()
        try await wait("queued editor after rapid writes") { window.attachedSheet != nil && !fixture.hasPendingPersistence }
        let expected = try value(fixture.active.first, "rapid-action result")
        try require(expected.subtasks.map(\.isCompleted) == [false, true], "rapid toggle intentions were lost or duplicated")
        try await press("editor.save")
        try await wait("queued fresh editor Save") { !session.hasActiveEditor && !fixture.hasPendingPersistence }
        try require(fixture.active.first?.subtasks == expected.subtasks, "queued editor overwrote newer checklist state")
        let durable = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: fixtureURL))
        try require(durable == fixture.data, "rapid checklist actions were not durable")
        await gate.holdNextWrite()
        try await press(firstControl)
        await gate.waitUntilBlocked()
        try require(controls.press(secondControl), "second accepted action was rejected before owner handoff")
        try require(session.beginPanelEditor(), "cannot model external editor owner")
        await gate.release()
        try await wait("first write finishes behind external editor") { !fixture.hasPendingPersistence }
        try require(fixture.active.first?.subtasks.map(\.isCompleted) == [true, true],
                    "queued action mutated data while another surface owned an editor")
        try await wait("external editor disables desktop mutation") { self.controls.entries[firstControl]?.isEnabled == false }
        session.endPanelEditor()
        try await wait("queued action resumes after owner release") {
            !fixture.hasPendingPersistence && fixture.active.first?.subtasks.map(\.isCompleted) == [true, false]
        }
        let beforeFailure = fixture.data
        await gate.holdNextWrite()
        try await press(firstControl)
        await gate.waitUntilBlocked()
        try require(controls.press(secondControl) && controls.press("desktop.detail.edit"), "cannot queue failure follow-up intentions")
        await gate.release(failing: true)
        try await wait("failed write reports unapplied queued intentions") {
            !fixture.hasPendingPersistence && fixture.error?.contains("Оставшиеся действия не выполнены") == true
                && self.controls.entries["desktop.error"] != nil
        }
        try require(fixture.data == beforeFailure && !session.hasActiveEditor,
                    "failed write opened an editor or applied queued actions to rolled-back data")
        passed.append("held checklist writes keep rendered sibling controls enabled; rapid actions serialize, editor snapshots wait, external ownership pauses, failures report cancelled follow-ups")
        try await verifyDesktopDeletion(fixture: fixture, session: session, gate: gate, window: window,
                                        event: event, firstControl: firstControl)
    }

    private func requireDetailHeaderBounds() throws {
        let header = try value(controls.frame("desktop.detail.header"), "desktop detail header")
        let edit = try value(controls.frame("desktop.detail.edit"), "desktop edit action")
        let copy = try value(controls.frame("desktop.detail.copy"), "desktop copy action")
        let delete = try value(controls.frame("desktop.detail.delete"), "desktop delete action")
        let eventID = try value(controls.value("desktop.inspector"), "selected detail identity")
        let favorite = try value(controls.frame("desktop.favorite.\(eventID)"), "desktop favorite action")
        let frames = [favorite, edit, copy, delete]
        let diagnostic = "header=\(header), favorite=\(favorite), edit=\(edit), copy=\(copy), delete=\(delete)"
        let observation: [String: Any] = [
            "eventID": eventID, "measurement": "live NSView bounds converted to the window content view",
            "expectedOrder": ["favorite", "edit", "copy", "delete"],
            "expectedTargetSize": 28, "expectedAdjacentGap": 8,
            "frames": ["header": header, "favorite": favorite, "edit": edit, "copy": copy, "delete": delete]
                .mapValues { [$0.minX, $0.minY, $0.width, $0.height] }
        ]
        let receipt = "desktop-detail-header-\(Int(header.width.rounded()))-\(eventID).json"
        try JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
            .write(to: configuration.homeURL.appendingPathComponent(receipt))
        try require(frames.allSatisfy { header.contains($0) },
                    "desktop header actions escape the narrow header: \(diagnostic)")
        for (index, frame) in frames.enumerated() {
            for other in frames.dropFirst(index + 1) {
                try require(!frame.intersects(other), "desktop header actions overlap: \(diagnostic)")
            }
        }
        try require(frames.allSatisfy {
            abs($0.width - 28) < 1 && abs($0.height - 28) < 1
                && abs($0.midY - edit.midY) < 1
        }, "desktop header actions do not retain equal icon-only targets: \(diagnostic)")
        try require(zip(frames, frames.dropFirst()).allSatisfy { previous, next in
            abs(next.minX - previous.maxX - 8) < 1
        }, "desktop header icon order or spacing is incorrect: \(diagnostic)")
    }

    private func verifyDesktopDeletion(
        fixture: Store, session: EventEditorSession, gate: DesktopSmokeWriteGate,
        window: NSWindow, event: Countdown, firstControl: String
    ) async throws {
        fixture.error = nil
        let replacement = Countdown(title: "Следующее событие", date: Day(store.tomorrow), emoji: "")
        let saved = await fixture.save(replacement, primary: false)
        try require(saved, "cannot seed deletion neighbor")
        await fixture.makePrimary(event.id)
        try await wait("deletion target selected") { self.controls.entries["desktop.detail.\(event.id)"] != nil }
        let divider = try await positionDivider(in: window, fraction: 0.61)
        let beforeCancel = fixture.data
        let fileURL = configuration.homeURL.appendingPathComponent("PendingActions/events.json")
        let beforeCancelFile = try Data(contentsOf: fileURL)
        try require(session.beginPanelEditor(), "cannot model external editor before delete")
        try await wait("external editor blocks direct deletion") { self.controls.entries["desktop.detail.delete"]?.isEnabled == false }
        try require(!controls.press("desktop.detail.delete") && fixture.data == beforeCancel,
                    "desktop deletion bypassed external editor ownership")
        session.endPanelEditor()
        try await press("desktop.detail.delete")
        try await expect("desktop.delete.confirmation", event.title)
        try require(!session.hasActiveEditor && window.attachedSheet == nil, "direct delete unnecessarily opened an editor or sheet")
        try await press("desktop.delete.cancel")
        try await wait("direct deletion cancelled") { self.controls.entries["desktop.delete.confirm"]?.isEnabled != true }
        let afterCancelFile = try Data(contentsOf: fileURL)
        try require(fixture.data == beforeCancel && afterCancelFile == beforeCancelFile,
                    "delete cancellation changed saved data")
        try requireDetailHeaderBounds()
        try capture("desktop-delete-header", window: window)
        try await press("desktop.detail.delete")
        try await expect("desktop.delete.confirmation", event.title)
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 150_000_000)
            try capture("desktop-delete-confirmation-\(scheme == .dark ? "dark" : "light")", window: window)
        }
        try await press("desktop.event.\(replacement.id)")
        try await wait("selection switch drops old confirmation") {
            self.controls.entries["desktop.detail.\(replacement.id)"] != nil
                && self.controls.entries["desktop.delete.confirm"]?.isEnabled != true
        }
        try require(fixture.data == beforeCancel, "switching delete target changed data")
        try await requireDivider(divider, in: window, after: "deletion confirmation selection switch")
        try await press("desktop.event.\(event.id)")
        await gate.holdNextWrite()
        try await press(firstControl)
        await gate.waitUntilBlocked()
        try await press("desktop.detail.delete")
        try await expect("desktop.delete.confirmation", event.title)
        try await wait("explicit confirmation enabled") { self.controls.entries["desktop.delete.confirm"]?.isEnabled == true }
        let duplicateConfirm = try value(controls.entries["desktop.delete.confirm"]?.action, "captured confirm action")
        try await press("desktop.delete.confirm")
        duplicateConfirm()
        try require(fixture.active.contains { $0.id == event.id }, "delete ran before earlier held checklist write")
        await gate.release()
        try await wait("confirmed exact target deleted after write") {
            !fixture.hasPendingPersistence && !fixture.active.contains { $0.id == event.id }
                && self.controls.entries["desktop.detail.\(replacement.id)"] != nil
        }
        duplicateConfirm()
        try await requireDivider(divider, in: window, after: "confirmed deletion selects neighbor")
        try require(fixture.active.map(\.id) == [replacement.id] && fixture.data.primaryID == nil
                    && !session.hasActiveEditor && window.attachedSheet == nil,
                    "duplicate confirmation deleted the next event, retained favorite or opened an editor")
        let deletedSnapshot = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: fileURL))
        try require(deletedSnapshot == fixture.data, "direct deletion was not durable")
        await gate.holdNextWrite()
        try await press("desktop.detail.delete")
        try await press("desktop.delete.confirm")
        await gate.waitUntilBlocked()
        try require(fixture.active.isEmpty, "last delete did not stage an empty collection")
        await gate.release(failing: true)
        try await wait("failed direct deletion rolls back") {
            !fixture.hasPendingPersistence && fixture.data == deletedSnapshot && fixture.error != nil
                && self.controls.entries["desktop.detail.\(replacement.id)"] != nil
        }
        let failedSnapshot = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: fileURL))
        try await requireDivider(divider, in: window, after: "last deletion empty staging and rollback")
        try require(failedSnapshot == deletedSnapshot && !session.hasActiveEditor,
                    "failed deletion changed the durable file or retained an editor lock")
        fixture.error = nil
        try await press("desktop.detail.delete")
        try await press("desktop.delete.confirm")
        try await wait("last event deleted directly") {
            !fixture.hasPendingPersistence && fixture.active.isEmpty
                && self.controls.entries["desktop.event.\(event.id)"] == nil
                && self.controls.entries["desktop.event.\(replacement.id)"] == nil
                && self.controls.entries["desktop.detail.\(replacement.id)"] == nil
                && self.controls.frame("desktop.inspector") != nil
        }
        let emptySnapshot = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: fileURL))
        try await requireDivider(divider, in: window, after: "last deletion leaves empty details")
        try require(emptySnapshot == fixture.data && emptySnapshot.items.isEmpty && emptySnapshot.primaryID == nil,
                    "last direct deletion did not persist the genuine empty state")
        passed.append("desktop inline deletion Cancel preserves data; selection changes dismiss confirmation; confirmed exact targets serialize after writes, clear favorites, survive duplicate delivery, roll back failures and reach durable empty state")
    }

    private func requireTaskOrder(first: UUID, second: UUID) async throws {
        try await wait("unfinished checklist row precedes completed row") {
            guard let firstFrame = self.controls.frame("desktop.subtask.toggle.\(first)"),
                  let secondFrame = self.controls.frame("desktop.subtask.toggle.\(second)") else { return false }
            return firstFrame.maxY <= secondFrame.minY
        }
    }

    private func checkFilteredCreation(divider: CGFloat, window: NSWindow) async throws {
        let original = store.data
        try await replaceFocusedText(control: "desktop.search", text: "Несуществующий поиск")
        try await wait("search hides nonmatching events") {
            self.controls.ids(withPrefix: "desktop.event.").isEmpty
        }
        try await requireDivider(divider, in: window, after: "search removes selected details")
        try await press("desktop.create")
        try await replaceFocusedText(control: "editor.title", text: "Отменённое новое событие")
        try await press("editor.cancel")
        try await wait("filtered creation Cancel releases editor") { !self.editorSession.hasActiveEditor }
        try require(store.data == original, "filtered creation Cancel persisted a draft")
        try await expect("desktop.search", "Несуществующий поиск")
        try await press("desktop.create")
        try await replaceFocusedText(control: "editor.title", text: "Создано из поиска")
        try await press("editor.save")
        try await wait("new event saved from search") {
            !self.editorSession.hasActiveEditor && !self.store.hasPendingPersistence
                && self.store.active.contains { $0.title == "Создано из поиска" }
        }
        let created = try value(store.active.first { $0.title == "Создано из поиска" }, "new filtered event")
        try await expect("desktop.search", "")
        try await wait("saved event selected outside old filters") {
            self.controls.entries["desktop.detail.\(created.id)"] != nil
        }
        try require(created.date == Day(store.tomorrow) && created.emoji.isEmpty && created.subtasks.isEmpty,
                    "desktop ordinary creation used unexpected field defaults")
        let persisted = try JSONDecoder().decode(CountdownData.self, from: Data(contentsOf: configuration.dataURL))
        try require(persisted == store.data && store.data.items.count == original.items.count + 1,
                    "new desktop event was not durably saved once")
        showPanel()
        try await wait("new desktop event visible in panel") {
            self.controls.entries["event.edit.\(created.id)"] != nil
        }
        showDesktop()
        try await requireSingleEditorEntry(eventID: created.id)
        try await captureThemes("desktop-single-edit-empty")
        let beforePencil = try Data(contentsOf: configuration.dataURL)
        try await press("desktop.detail.edit")
        try await expect("editor.note", "")
        try await expect("editor.subtasks", "0")
        try await expect("editor.attachments", "0")
        try await press("editor.cancel")
        try await wait("empty detail pencil Cancel restores the saved event") {
            !self.editorSession.hasActiveEditor && window.attachedSheet == nil
                && self.controls.value("desktop.inspector") == created.id.uuidString
        }
        let afterPencil = try Data(contentsOf: configuration.dataURL)
        try require(beforePencil == afterPencil, "empty-section editor entry changed saved event data")
        try await requireSingleEditorEntry(eventID: created.id)
        passed.append("search creation Cancel preserves query/data; Save clears search and reveals one durable new event on both surfaces")
    }

    private func requireSingleEditorEntry(eventID: UUID) async throws {
        try await wait("saved details expose their header pencil") {
            self.controls.value("desktop.inspector") == eventID.uuidString
                && self.controls.entries["desktop.detail.edit"]?.isEnabled == true
        }
        try require(controls.entries["desktop.checklist.edit"] == nil
                    && controls.entries["desktop.attachments.edit.\(eventID)"] == nil,
                    "saved details retained a redundant checklist or attachment editor shortcut")
    }

    private func checkFavorite(_ expected: UUID?) async throws {
        try await wait("desktop presentation follows explicit favorite") {
            self.store.active.allSatisfy { item in
                let actual = self.controls.value("desktop.presentation.\(item.id)")
                return item.id == expected ? actual == "favorite" : ["collection", "feed"].contains(actual ?? "")
            }
        }
        for event in store.active {
            let prefix = eventListEmoji(event.emoji).map { $0 + " " } ?? ""
            try await expect("desktop.date.browser.\(event.id)", prefix + humanDateLabel(event.date))
        }
    }

    private func captureThemes(_ name: String) async throws {
        for scheme in [ColorScheme.dark, .light] {
            visualEnvironment.colorSchemeOverride = scheme
            desktopWindow()?.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 300_000_000)
            if name == "desktop-collection" || name == "desktop-unfavorited" {
                try requireDetailActionPalette(scheme: scheme)
            }
            try capture("\(name)-\(scheme == .dark ? "dark" : "light")")
        }
    }

    private func requireDetailActionPalette(scheme: ColorScheme) throws {
        let content = try value(desktopWindow()?.contentView, "detail palette content")
        let split = try value(nativeSplit(in: content), "detail palette native split")
        let inspector = try value(split.arrangedSubviews.last, "detail palette inspector")
        let inspectorFrame = inspector.convert(inspector.bounds, to: content)
        let headerTop = content.isFlipped ? inspectorFrame.minY : content.bounds.maxY - inspectorFrame.maxY
        let selectedID = try value(controls.value("desktop.inspector"), "detail palette selected event")
        let isFavorite = store.data.primaryID?.uuidString == selectedID
        let highContrast = accessibilitySettings.prefersHighContrast
        let palette = accessibilitySettings.palette.desktop.withContrast(highContrast)
        let ink = palette.ink(for: scheme)
        let favoriteColor = isFavorite
            ? palette.color("buttons.favorite_selected.icon", for: scheme, highContrast: highContrast,
                            fallback: palette.accent(for: scheme, highContrast: highContrast)) : ink
        content.layoutSubtreeIfNeeded()
        let bitmap = try value(content.bitmapImageRepForCachingDisplay(in: content.bounds), "detail palette bitmap")
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / content.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / content.bounds.height
        let actions = [("desktop.favorite.\(selectedID)", favoriteColor),
                       ("desktop.detail.edit", ink), ("desktop.detail.copy", ink), ("desktop.detail.delete", ink)]
        for (index, action) in actions.enumerated() {
            let (identifier, color) = action
            let frame = CGRect(x: inspectorFrame.maxX - 24 - 28 - CGFloat(actions.count - 1 - index) * 36,
                               y: headerTop + (54 - 28) / 2, width: 28, height: 28)
            let expected = try value(NSColor(color).usingColorSpace(.sRGB), "expected detail action color")
            let minX = max(0, Int(floor(frame.minX * scaleX)))
            let maxX = min(bitmap.pixelsWide, Int(ceil(frame.maxX * scaleX)))
            let minY = max(0, Int(floor(frame.minY * scaleY)))
            let maxY = min(bitmap.pixelsHigh, Int(ceil(frame.maxY * scaleY)))
            try require(minX < maxX && minY < maxY, "detail action palette bounds are empty")
            var matchingPixels = 0
            for pixelY in minY..<maxY {
                for pixelX in minX..<maxX {
                    guard let actual = bitmap.colorAt(x: pixelX, y: pixelY)?.usingColorSpace(.sRGB) else { continue }
                    let difference = max(abs(actual.redComponent - expected.redComponent),
                                         abs(actual.greenComponent - expected.greenComponent),
                                         abs(actual.blueComponent - expected.blueComponent))
                    if difference < 0.12 && actual.alphaComponent > 0.9 { matchingPixels += 1 }
                }
            }
            try require(matchingPixels >= 4,
                        "\(identifier) lacks its expected \(isFavorite ? "favorite" : "neutral") action palette in \(scheme); "
                            + "frame=\(frame), inspector=\(inspectorFrame), matchingPixels=\(matchingPixels)")
        }
    }

    private func capture(_ name: String, window requestedWindow: NSWindow? = nil) throws {
        let window = try value(requestedWindow ?? desktopWindow(), "capture window")
        let content = try value(window.contentView?.superview ?? window.contentView, "capture view")
        content.layoutSubtreeIfNeeded()
        content.display()
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw Failure("cannot allocate desktop capture")
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let observedAt = ProcessInfo.processInfo.systemUptime
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure("cannot encode desktop PNG") }
        let destination = configuration.homeURL.appendingPathComponent("Captures", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try png.write(to: destination.appendingPathComponent("\(name).png"), options: .atomic)
        var record: [String: Any] = [
            "file": "\(name).png", "width": bitmap.pixelsWide, "height": bitmap.pixelsHigh,
            "scale": window.backingScaleFactor,
            "isKeyWindow": window.isKeyWindow, "canBecomeKey": window.canBecomeKey,
            "appearanceName": window.effectiveAppearance.name.rawValue,
            "colorSchemeOverride": visualEnvironment.colorSchemeOverride == .dark ? "dark" : "light",
            "highContrast": accessibilitySettings.prefersHighContrast,
            "reduceMotion": accessibilitySettings.prefersReducedMotion,
            "observationUptime": observedAt,
            "captureMethod": "NSView.cacheDisplay; in-process render, not compositor presentation capture"
        ]
        if let captureFixture { record["fixture"] = captureFixture }
        captures.append(record)
    }

    private func writeManifest() throws {
        let executable = try value(Bundle.main.executableURL, "capture executable")
        let digest = SHA256.hash(data: try Data(contentsOf: executable)).map { String(format: "%02x", $0) }.joined()
        var manifest: [String: Any] = [
            "applicationVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "applicationBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            "executableSHA256": digest, "captures": captures, "syntheticData": true,
            "scope": "Unreleased native desktop implementation; retained AppKit window render, not external desktop capture"
        ]
        if let scenario = UISmokeConfiguration.onboardingScenario, scenario == .help || scenario == .helpLayout {
            manifest["scope"] = "Countdown Manager onboarding Help acceptance"
            manifest["helpAcceptance"] = [
                "topicPointerEvents": scenario == .help ? "passed" : "not run; background layout only",
                "buttonPadding": scenario == .help
                    ? "AppKit host and native button hit tests outside title; native target/action passed" : "not run",
                "answerAlignment": "passed",
                "keyboardFocusReturn": scenario == .help ? "passed" : "not run; unordered windows",
                "visualAcceptance": "pending review",
                "visualCriteria": "Both widths and themes: common leading edge, focus indicated by a tinted surface"
            ]
        }
        let recordsMonkey = ProcessInfo.processInfo.arguments.contains("--ui-smoke-records-monkey")
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-records") || recordsMonkey {
            manifest["scope"] = "Unreleased native records in the desktop and mini-panel"
            if let url = Bundle.main.url(forResource: "NativeBuildProvenance", withExtension: "json") {
                manifest["nativeBuildProvenance"] = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            }
            if recordsMonkey {
                manifest["recordsMonkey"] = [
                    "actions": "Production registry actions, AppKit field editor, retained native windows",
                    "limits": "No physical click, compositor timing, Spaces or VoiceOver claim"
                ]
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-deletion") {
            manifest["scope"] = "Unreleased inline deletion confirmations in the desktop details and shared editor"
            manifest["deletionConfirmation"] = [
                "actions": "Production registry actions, native editor input and an in-process AppKit Escape event",
                "limits": "Settled native layout; no physical click, compositor timing, Spaces or VoiceOver claim"
            ]
            if let url = Bundle.main.url(forResource: "NativeBuildProvenance", withExtension: "json") {
                manifest["nativeBuildProvenance"] = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-subtask-transfer") {
            manifest["scope"] = "Unreleased native single-subtask transfer; isolated mini-panel and desktop inline controls"
            manifest["subtaskTransfer"] = [
                "referenceDay": "2026-11-16", "clock": "Injected Store civil clock; system clock unchanged",
                "miniPanelFixture": "Isolated key-capable NSPanel at 390x600 with production SwiftUI root",
                "actions": "Registry invokes production arrow/Cancel/confirm actions; target/date changes use EventEditorSession API",
                "failure": "Injected repository write error checks unchanged JSON and explicit retry through native confirm action",
                "limitations": "No physical menu/date input, status-item, app-switch, Spaces, VoiceOver or compositor timing claim"
            ]
            if let url = Bundle.main.url(forResource: "NativeBuildProvenance", withExtension: "json"),
               let provenance = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] {
                manifest["nativeBuildProvenance"] = provenance
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-event-copy") {
            manifest["scope"] = "Unreleased native event-copy actions and shared editor; isolated in-process rendering and actions"
            manifest["eventCopy"] = [
                "referenceDay": "2026-11-09", "initialEventDates": ["2026-11-14", "2026-11-15"],
                "clock": "Injected Store civil clock; system clock unchanged",
                "miniPanelFixture": "Isolated key-capable NSPanel at390x600 with production SwiftUI root",
                "nativeInput": "NSDatePicker first responder and target/action date edit; registry invokes production buttons",
                "file": "Generated PDF imported through the normal draft pipeline; copy bytes and identity checked after native Save",
                "limitations": "No physical status-item, app-switch, Spaces, VoiceOver or compositor timing claim; deterministic failures covered separately"
            ] as [String: Any]
            if let url = Bundle.main.url(forResource: "NativeBuildProvenance", withExtension: "json"),
               let provenance = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] {
                manifest["nativeBuildProvenance"] = provenance
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-week-creation") {
            manifest["scope"] = "Unreleased week-creation native mini-panel and desktop sheets; isolated in-process render and actions"
            manifest["weekCreation"] = [
                "syntheticReferenceDays": ["2026-11-05", "2026-11-07", "2026-11-08", "2026-11-09"],
                "clockChanges": "Injected Store clock only; system clock unchanged",
                "miniPanelFixture": "Isolated key-capable NSPanel at 390x600; same canBecomeKey override as production, not status-item lifecycle",
                "menuActionLimit": "Desktop Menu header registry invokes the production action; physical menu selection belongs to separate XCUITest",
                "scrolling": "Native NSScrollView/NSClipView reveal the seventh day while both footer controls remain fixed",
                "sheetRetention": "SwiftUI may retain hidden, detached sheet content and registry entries; dismissal checks native visibility, parent detachment and released editing ownership",
                "lifecycleLimit": "Retained NSWindow hide/show is in process; no physical status-item, app-switch or Spaces claim"
            ]
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-smoke-editor-stability") {
            manifest["scope"] = "Isolated ordinary desktop editor appearance stability; twelve generic events and generated materials"
            manifest["editorStability"] = [
                "referenceDay": "2026-11-05", "windowContentSize": "1400x640", "dividerFraction": "2/3", "browserOffset": "80pt",
                "comparison": "Actual root cacheDisplay opaque card interior and baseline known-title-ink mask; mean RGB delta at most one byte",
                "geometry": "Native window, split panes, browser clip, card and title remain within 0.5pt",
                "transitions": "Two ordinary editor open/Cancel cycles in Light and Dark; requested 0/33/100/240ms samples plus attached-modal peak",
                "accessibility": editorStabilityAXInspectable == true
                    ? "Native NSAccessibilityProtocol baseline card identifier is present, absent under modal editor; no VoiceOver or keyboard-delivery claim"
                    : "GAP: native NSAccessibilityProtocol baseline card is unsupported; external AX acceptance is required, not passed here",
                "renderLimit": "NSView.cacheDisplay excludes WindowServer-wide modal dimming; samples establish local card drawing, not compositor timing or perception"
            ]
            manifest["editorStabilityNativeAXValidated"] = editorStabilityAXInspectable == true
        }
        let destination = configuration.homeURL.appendingPathComponent("Captures/manifest.json")
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: destination)
    }

    private func replaceFocusedText(control: String, text: String, inputWindow: NSWindow? = nil) async throws {
        let editsDesktopSheet = control.hasPrefix("editor.") && editorSession.desktopIsPresented
        if editsDesktopSheet {
            try await wait("native input sheet becomes key before focusing \(control)") {
                guard let sheet = self.desktopWindow()?.attachedSheet else { return false }
                return sheet.isVisible && sheet.isKeyWindow && NSApp.keyWindow === sheet
            }
        }
        try await press(control)
        await Task.yield()
        try await wait("focused native text editor for \(control)") {
            (inputWindow ?? NSApp.keyWindow)?.firstResponder is NSTextView
                && (!control.hasPrefix("editor.") || self.controls.focusedID == control)
        }
        let textView = try value((inputWindow ?? NSApp.keyWindow)?.firstResponder as? NSTextView, "native field editor")
        if let inputWindow { try require(textView.window === inputWindow, "field editor escaped its fixture window") }
        textView.selectAll(nil)
        textView.insertText(text, replacementRange: textView.selectedRange())
        try await expect(control, text)
    }

    private func press(_ id: String) async throws {
        do {
            try await wait("enabled \(id)") { self.controls.entries[id]?.isEnabled == true }
        } catch {
            let entry = controls.entries[id]
            throw Failure("control \(id): registered=\(entry != nil) enabled=\(String(describing: entry?.isEnabled)) "
                          + "pending=\(store.hasPendingPersistence) editor=\(String(describing: editorSession.surface)) "
                          + "sheet=\(desktopWindow()?.attachedSheet != nil)")
        }
        try require(controls.press(id), "cannot activate \(id)")
    }

    private func expect(_ id: String, _ text: String) async throws {
        try await wait("\(id) = \(text)") { self.controls.value(id) == text }
    }

    private func wait(_ description: String, condition: @escaping () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure("timeout: \(description)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func requirePanelStaysVisible() async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        while ProcessInfo.processInfo.systemUptime < deadline {
            try require(panelWindow()?.isVisible == true && panelWindow()?.isKeyWindow == true && NSApp.isActive,
                        "panel disappeared after native activation handoff")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message) }
    }

    private func value<Value>(_ value: Value?, _ message: String) throws -> Value {
        guard let value else { throw Failure("missing \(message)") }
        return value
    }

    private func finish(_ message: String, status: Int32) {
        try? message.write(to: configuration.resultURL, atomically: true, encoding: .utf8)
        fputs(message + "\n", stderr)
        DiagnosticLog.shared.flush()
        configuration.defaults.removePersistentDomain(forName: configuration.defaultsSuiteName)
        Darwin.exit(status)
    }

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

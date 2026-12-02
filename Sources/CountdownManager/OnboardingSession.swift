import CountdownCore
import Foundation
import SwiftUI

package enum OnboardingSurface: Equatable {
    case panel, desktop
}

package enum OnboardingTimerFocus: Equatable {
    case presets(UUID)
    case countdown
}

package enum OnboardingTip: Equatable {
    case favorite(UUID)
    case checklist(recordID: UUID, subtaskID: UUID)
    case timer

    var targetID: UUID? {
        switch self {
        case let .favorite(id), let .checklist(id, _): id
        case .timer: nil
        }
    }

    fileprivate var preferenceValue: String {
        switch self {
        case .favorite: "favorite"
        case .checklist: "checklist"
        case .timer: "timer"
        }
    }
}

@MainActor
package final class OnboardingSession: ObservableObject {
    private static let firstReleaseKey = "onboarding.firstRelease"
    private static let launchGuideKey = "onboarding.launchGuidePresented"
    private static let completedKey = "onboarding.firstStepsCompleted"
    private static let learnedKey = "onboarding.learnedTips"

    static let inactive = OnboardingSession()

    private let defaults: UserDefaults?
    private let firstRelease: String?
    private let releaseID: String
    private var learned: Set<String>
    @Published private var surface: OnboardingSurface?
    @Published private var firstStepsCompleted: Bool
    @Published private var replaying = false
    @Published private var showingTimerLesson = false
    @Published package private(set) var timerFocusRequest: OnboardingTimerFocus?
    @Published package private(set) var tip: OnboardingTip?

    package init(defaults: UserDefaults, isEstablished: Bool, releaseID: String) {
        self.defaults = defaults
        self.releaseID = releaseID
        firstRelease = defaults.string(forKey: Self.firstReleaseKey) ?? (isEstablished ? nil : releaseID)
        firstStepsCompleted = defaults.bool(forKey: Self.completedKey)
        learned = Set(defaults.stringArray(forKey: Self.learnedKey) ?? [])
        if let firstRelease, defaults.string(forKey: Self.firstReleaseKey) == nil {
            defaults.set(firstRelease, forKey: Self.firstReleaseKey)
        }
    }

    private init() {
        defaults = nil
        releaseID = ""
        firstRelease = nil
        firstStepsCompleted = true
        learned = []
    }

    var isAvailable: Bool { defaults != nil }

    package static func hasEstablishedProfile(defaults: UserDefaults, dataLocations: [URL]) -> Bool {
        let legacyPreferences = ["whatsNew.lastPresentedRelease", "keepAwake.enabled", "weather.enabled",
                                 "weather.location", "expandedSubtasksByRecord", "expandedSubtasksByEvent"]
        return dataLocations.contains { FileManager.default.fileExists(atPath: $0.path) }
            || AppLanguage.selection(in: defaults) != nil
            || defaults.object(forKey: ApplicationPreferences.preferenceKey) != nil
            || defaults.object(forKey: CountdownTimer.deadlineKey) != nil
            || legacyPreferences.contains { defaults.object(forKey: $0) != nil }
    }

    private var needsFirstSteps: Bool { firstRelease != nil && !firstStepsCompleted }

    package var suppressAutomaticWhatsNew: Bool { firstRelease == releaseID || needsFirstSteps }

    package var shouldOfferLaunchGuide: Bool {
        needsFirstSteps && surface == nil
            && defaults?.bool(forKey: Self.launchGuideKey) == false
    }

    package func didPresentLaunchGuide() {
        defaults?.set(true, forKey: Self.launchGuideKey)
    }

    package func didOpen(_ surface: OnboardingSurface) {
        guard isAvailable, self.surface != surface else { return }
        move(to: surface)
        // An explicit entry already taught how to open the application.
        if needsFirstSteps { didPresentLaunchGuide() }
    }

    package func didClose(_ surface: OnboardingSurface, returningTo other: OnboardingSurface? = nil) {
        guard self.surface == surface else { return }
        move(to: other)
    }

    private func move(to surface: OnboardingSurface?) {
        endTimerLesson()
        tip = nil
        self.surface = surface
    }

    func isOpen(on surface: OnboardingSurface) -> Bool {
        self.surface == surface
    }

    package func showsFirstSteps(on surface: OnboardingSurface) -> Bool {
        self.surface == surface && !showingTimerLesson && (replaying || needsFirstSteps)
    }

    func isReplaying(on surface: OnboardingSurface) -> Bool {
        self.surface == surface && replaying
    }

    package func skipFirstSteps() {
        finishFirstSteps()
    }

    package func replayFirstSteps(on surface: OnboardingSurface) {
        guard self.surface == surface else { return }
        endTimerLesson()
        tip = nil
        replaying = true
    }

    package func savedEvent(id: UUID, isNew: Bool, favoriteID: UUID?, on surface: OnboardingSurface) {
        let canTeach = canTeachOnSave && self.surface == surface
        finishFirstSteps()
        if favoriteID == id { learnedFavorite() }
        if canTeach, isNew, favoriteID == nil { offer(.favorite(id)) }
    }

    package func savedRecord(id: UUID, firstTaskID: UUID?, hasCompletedTask: Bool, on surface: OnboardingSurface) {
        let canTeach = canTeachOnSave && self.surface == surface
        finishFirstSteps()
        if hasCompletedTask { learnedChecklist() }
        if canTeach, let firstTaskID, !hasCompletedTask {
            offer(.checklist(recordID: id, subtaskID: firstTaskID))
        }
    }

    package func revealTimer() {
        guard surface == .panel else { return }
        showingTimerLesson = true
        timerFocusRequest = .presets(UUID())
        offer(.timer)
    }

    package func showExistingTimer() {
        guard showingTimerLesson else { return }
        endTimerLesson()
        timerFocusRequest = .countdown
    }

    private func endTimerLesson() {
        if tip == .timer { tip = nil }
        if timerFocusRequest != nil { timerFocusRequest = nil }
        if showingTimerLesson { showingTimerLesson = false }
    }

    package func timerStarted() {
        guard isAvailable else { return }
        let wasGuided = showingTimerLesson
        remember("timer")
        finishFirstSteps()
        if wasGuided { timerFocusRequest = .countdown }
    }

    package func timerDeleted() {
        guard timerFocusRequest == .countdown else { return }
        timerFocusRequest = .presets(UUID())
    }

    func releaseRestoredTimerFocus(_ request: UUID) {
        guard !showingTimerLesson, timerFocusRequest == .presets(request) else { return }
        timerFocusRequest = nil
    }

    package func tip(on surface: OnboardingSurface) -> OnboardingTip? {
        self.surface == surface ? tip : nil
    }

    package func dismissTip(_ tip: OnboardingTip) {
        guard self.tip == tip else { return }
        remember(tip.preferenceValue)
        if tip == .timer {
            endTimerLesson()
        } else {
            self.tip = nil
        }
    }

    package func learnedFavorite() {
        remember("favorite")
        if case .favorite = tip { tip = nil }
    }

    package func learnedChecklist() {
        remember("checklist")
        if case .checklist = tip { tip = nil }
    }

    package func abandonTip(on surface: OnboardingSurface) {
        guard self.surface == surface else { return }
        endTimerLesson()
        if tip != nil { tip = nil }
    }

    private var canTeachOnSave: Bool { suppressAutomaticWhatsNew || replaying }

    private func offer(_ tip: OnboardingTip) {
        self.tip = learned.contains(tip.preferenceValue) ? nil : tip
    }

    func finishFirstSteps() {
        guard isAvailable else { return }
        if replaying { replaying = false }
        endTimerLesson()
        if !firstStepsCompleted {
            firstStepsCompleted = true
            defaults?.set(true, forKey: Self.completedKey)
        }
    }

    private func remember(_ key: String) {
        guard let defaults, learned.insert(key).inserted else { return }
        defaults.set(learned.sorted(), forKey: Self.learnedKey)
    }
}

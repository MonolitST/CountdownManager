import CountdownManagerUI
import Foundation

@MainActor
func testOnboardingProfiles(in directory: URL) throws {
    let suite = "CountdownOnboarding.Checks.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let firstRelease = "onboarding-initial"
    let nextRelease = "onboarding-followup"
    let events = directory.appendingPathComponent("countdowns.json")
    let records = directory.appendingPathComponent("records.json")
    let locations = [events, records]
    defaults.set(true, forKey: "fixture.unrelated")
    precondition(!OnboardingSession.hasEstablishedProfile(defaults: defaults, dataLocations: locations))

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data().write(to: records)
    precondition(OnboardingSession.hasEstablishedProfile(defaults: defaults, dataLocations: locations),
                 "an existing records store is established even when empty")
    try FileManager.default.removeItem(at: records)
    WhatsNewHistory(defaults: defaults, releaseID: firstRelease).markPresented()
    precondition(OnboardingSession.hasEstablishedProfile(defaults: defaults, dataLocations: locations))
    let existing = OnboardingSession(defaults: defaults, isEstablished: true, releaseID: nextRelease)
    precondition(!existing.shouldOfferLaunchGuide && !existing.suppressAutomaticWhatsNew)
    existing.didOpen(.desktop)
    precondition(!existing.showsFirstSteps(on: .desktop))
    existing.savedEvent(id: UUID(), isNew: true, favoriteID: nil, on: .desktop)
    precondition(existing.tip(on: .desktop) == nil, "established workflow must not inject first-use tips")

    defaults.removePersistentDomain(forName: suite)
    defaults.set(true, forKey: "fixture.unrelated")
    let fresh = OnboardingSession(defaults: defaults, isEstablished: false, releaseID: firstRelease)
    let launchPreferences = defaults.persistentDomain(forName: suite) ?? [:]
    precondition(fresh.shouldOfferLaunchGuide && fresh.suppressAutomaticWhatsNew)
    precondition(!fresh.showsFirstSteps(on: .panel) && !fresh.showsFirstSteps(on: .desktop))
    precondition(NSDictionary(dictionary: launchPreferences).isEqual(
        to: defaults.persistentDomain(forName: suite) ?? [:]), "state reads changed the profile")
    fresh.didPresentLaunchGuide()
    precondition(!fresh.shouldOfferLaunchGuide)
    fresh.didOpen(.panel)
    precondition(fresh.showsFirstSteps(on: .panel) && !fresh.showsFirstSteps(on: .desktop))
    fresh.didClose(.panel)
    fresh.didOpen(.desktop)
    precondition(fresh.showsFirstSteps(on: .desktop), "closing without a choice does not complete onboarding")
    fresh.skipFirstSteps()
    precondition(!fresh.showsFirstSteps(on: .desktop))

    let reopenedDefaults = UserDefaults(suiteName: suite)!
    let restarted = OnboardingSession(defaults: reopenedDefaults, isEstablished: true, releaseID: firstRelease)
    restarted.didOpen(.panel)
    precondition(!restarted.shouldOfferLaunchGuide && restarted.suppressAutomaticWhatsNew
                 && !restarted.showsFirstSteps(on: .panel))
    restarted.replayFirstSteps(on: .panel)
    precondition(restarted.showsFirstSteps(on: .panel))
    restarted.skipFirstSteps()
    precondition(reopenedDefaults.bool(forKey: "fixture.unrelated"))

    let upgraded = OnboardingSession(defaults: reopenedDefaults, isEstablished: true, releaseID: nextRelease)
    upgraded.didOpen(.desktop)
    precondition(!upgraded.shouldOfferLaunchGuide && !upgraded.suppressAutomaticWhatsNew
                 && !upgraded.showsFirstSteps(on: .desktop), "same-release suppression escaped into a later update")

    defaults.removePersistentDomain(forName: suite)
    _ = OnboardingSession(defaults: defaults, isEstablished: false, releaseID: firstRelease)
    let upgradedBeforeFirstOpen = OnboardingSession(defaults: defaults, isEstablished: true, releaseID: nextRelease)
    precondition(upgradedBeforeFirstOpen.shouldOfferLaunchGuide && upgradedBeforeFirstOpen.suppressAutomaticWhatsNew,
                 "upgrading after only a background launch must preserve first-use guidance")
    upgradedBeforeFirstOpen.didOpen(.panel)
    precondition(upgradedBeforeFirstOpen.showsFirstSteps(on: .panel) && !upgradedBeforeFirstOpen.shouldOfferLaunchGuide)
    upgradedBeforeFirstOpen.skipFirstSteps()
    precondition(!upgradedBeforeFirstOpen.showsFirstSteps(on: .panel) && !upgradedBeforeFirstOpen.suppressAutomaticWhatsNew,
                 "an upgrade's highlights become eligible after the outstanding introduction is completed")
    print("PASS Onboarding profiles: fresh, pre-existing stores and preferences, shared skip with recreation, manual replay and future release")
}

@MainActor
func testOnboardingActionsAndHints() {
    testOnboardingTimerFocusLifetime()
    let suite = "CountdownOnboarding.Actions.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let release = "onboarding-actions"
    let owner = OnboardingSession(defaults: defaults, isEstablished: false, releaseID: release)
    owner.didOpen(.panel)
    let beforeExistingTimer = defaults.persistentDomain(forName: suite) ?? [:]
    owner.revealTimer()
    owner.showExistingTimer()
    precondition(owner.tip == nil && owner.showsFirstSteps(on: .panel) && owner.timerFocusRequest == .countdown,
                 "focusing a running timer must not finish first steps or retain the idle lesson")
    precondition(NSDictionary(dictionary: beforeExistingTimer).isEqual(
        to: defaults.persistentDomain(forName: suite) ?? [:]), "focusing an existing timer changed durable progress")
    let eventID = UUID()
    let favorite = OnboardingTip.favorite(eventID)
    owner.savedEvent(id: eventID, isNew: true, favoriteID: nil, on: .panel)
    precondition(!owner.showsFirstSteps(on: .panel))
    precondition(owner.tip(on: .panel) == favorite && owner.tip(on: .desktop) == nil)
    owner.dismissTip(.favorite(UUID()))
    precondition(owner.tip == favorite, "a stale dismissal must not consume the active tip")
    owner.learnedFavorite()
    precondition(owner.tip == nil)

    owner.didOpen(.desktop)
    let recordID = UUID()
    owner.savedRecord(id: recordID, firstTaskID: nil, hasCompletedTask: false, on: .desktop)
    precondition(owner.tip == nil, "an ordinary note should not offer a checklist lesson")
    let taskID = UUID()
    let checklist = OnboardingTip.checklist(recordID: recordID, subtaskID: taskID)
    owner.savedRecord(id: recordID, firstTaskID: taskID, hasCompletedTask: false, on: .desktop)
    precondition(owner.tip(on: .desktop) == checklist && owner.tip(on: .panel) == nil)
    owner.dismissTip(checklist)
    precondition(owner.tip == nil)

    owner.didOpen(.panel)
    owner.replayFirstSteps(on: .panel)
    precondition(owner.showsFirstSteps(on: .panel))
    owner.revealTimer()
    precondition(owner.tip(on: .panel) == .timer && !owner.showsFirstSteps(on: .panel),
                 "timer practice cannot display over a duplicate welcome")
    owner.timerStarted()
    precondition(owner.tip == nil && !owner.showsFirstSteps(on: .panel))

    let restarted = OnboardingSession(defaults: UserDefaults(suiteName: suite)!, isEstablished: true, releaseID: release)
    restarted.didOpen(.panel)
    restarted.savedEvent(id: UUID(), isNew: true, favoriteID: nil, on: .panel)
    precondition(restarted.tip == nil, "favorite tip repeated after successful use")
    restarted.savedRecord(id: UUID(), firstTaskID: UUID(), hasCompletedTask: false, on: .panel)
    precondition(restarted.tip == nil, "dismissed checklist tip repeated after defaults reopening")
    restarted.revealTimer()
    precondition(restarted.tip == nil, "timer tip repeated after successful use")
    print("PASS Onboarding actions: real completion boundaries, task relevance, surface and identity checks, learned and dismissed state")
}

@MainActor
private func testOnboardingTimerFocusLifetime() {
    let suite = "CountdownOnboarding.TimerFocus.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = OnboardingSession(defaults: defaults, isEstablished: false, releaseID: "timer-focus")
    owner.didOpen(.panel)
    let beforeTimerLesson = defaults.persistentDomain(forName: suite) ?? [:]

    owner.revealTimer()
    let firstRequest = owner.timerFocusRequest
    precondition(firstRequest != nil && owner.tip(on: .panel) == .timer)
    owner.didOpen(.panel)
    owner.didClose(.desktop)
    precondition(owner.timerFocusRequest == firstRequest,
                 "a repeated open or another window closing must preserve an active lesson")

    owner.abandonTip(on: .panel)
    precondition(owner.showsFirstSteps(on: .panel) && owner.timerFocusRequest == nil && owner.tip == nil,
                 "leaving a timer lesson for Help or another flow must release its focus request")
    owner.revealTimer()
    owner.replayFirstSteps(on: .panel)
    precondition(owner.showsFirstSteps(on: .panel) && owner.timerFocusRequest == nil && owner.tip == nil,
                 "replaying the welcome must end the timer lesson's focus request")
    owner.revealTimer()
    precondition(owner.timerFocusRequest != nil && owner.timerFocusRequest != firstRequest,
                 "a fresh timer lesson needs a new request in the same presentation")
    owner.didClose(.panel, returningTo: .desktop)
    precondition(owner.timerFocusRequest == nil && owner.tip == nil)
    owner.didOpen(.panel)
    precondition(owner.timerFocusRequest == nil, "ordinary reopening must not restore focus from a previous presentation")
    precondition(NSDictionary(dictionary: beforeTimerLesson).isEqual(to: defaults.persistentDomain(forName: suite) ?? [:]),
                 "replay and surface transitions must not change durable progress")

    owner.revealTimer()
    owner.dismissTip(.timer)
    precondition(owner.showsFirstSteps(on: .panel) && owner.timerFocusRequest == nil && owner.tip == nil,
                 "dismissing the timer hint must not keep a hidden lesson or request preset focus again")
    owner.revealTimer()
    owner.showExistingTimer()
    owner.timerDeleted()
    guard case .presets? = owner.timerFocusRequest else { preconditionFailure("guided deletion should return to the presets") }
    owner.abandonTip(on: .panel)
    precondition(owner.timerFocusRequest == nil, "an in-panel route must retire focus restored after deletion")
    owner.timerStarted()
    precondition(owner.timerFocusRequest == nil, "ordinary timer start must not take keyboard focus")
    owner.revealTimer()
    owner.skipFirstSteps()
    precondition(owner.timerFocusRequest == nil && owner.tip == nil && !owner.showsFirstSteps(on: .panel),
                 "skipping must retire an outstanding timer request")
    owner.revealTimer()
    let eventID = UUID()
    owner.savedEvent(id: eventID, isNew: true, favoriteID: nil, on: .panel)
    precondition(owner.timerFocusRequest == nil && owner.tip(on: .panel) == .favorite(eventID),
                 "a completed task must release timer focus and still offer its relevant hint")
}

func testOnboardingHelpPaddingPoint() {
    let column = CGRect(x: 16, y: 72, width: 280, height: 350)
    let row = CGRect(x: 16, y: 80, width: 280, height: 26)
    let title = CGRect(x: 33, y: 84, width: 150, height: 18)

    precondition(onboardingHelpPaddingPoint(column: column, row: row, title: title) == CGPoint(x: 288, y: 93))
    precondition(onboardingHelpPaddingPoint(column: column, row: title, title: title) == nil,
                 "a text-only hit target must not move the click inward")
    let clippedRow = CGRect(x: 16, y: 80, width: 260, height: 26)
    precondition(onboardingHelpPaddingPoint(column: column, row: clippedRow, title: title) == nil,
                 "a row that falls short of the Help column edge must be rejected")
    print("PASS Help padding probe: full row accepted; text-only and shortened hit targets rejected")
}

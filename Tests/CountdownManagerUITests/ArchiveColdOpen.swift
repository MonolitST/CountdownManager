import AppKit
import CountdownCore
import CountdownManagerUI

/// LaunchServices drops arguments supplied by sandboxed callers. This explicit,
/// unsandboxed integration route targets only the isolated Xcode application.
@MainActor
func checkArchiveColdOpen(_ bundle: URL) async throws {
    let identifier = "local.countdownmanager.ui-test"
    guard Bundle(url: bundle)?.bundleIdentifier == identifier,
          NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty,
          AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw ArchiveFailure.unavailable }
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent("Countdown-Cold-\(UUID().uuidString)")
    let support = home.appendingPathComponent("Application Support/CountdownManager")
    let events = support.appendingPathComponent("countdowns.json")
    let defaultsName = "ArchiveColdCheck." + UUID().uuidString
    let defaults = UserDefaults(suiteName: defaultsName)!
    try manager.createDirectory(at: support, withIntermediateDirectories: true)
    defer {
        let previewName = "local.countdownmanager.ui-smoke.\(home.deletingLastPathComponent().lastPathComponent).\(home.lastPathComponent)"
        defaults.removePersistentDomain(forName: previewName)
        defaults.removePersistentDomain(forName: defaultsName)
        try? manager.removeItem(at: home)
    }
    try Data().write(to: home.appendingPathComponent(".countdown-visual-preview-environment"))
    try Data("version: 1\n".utf8).write(to: ApplicationConfiguration.file(in: support))
    let archive = home.appendingPathComponent("Cold.countdown")
    var data = CountdownData()
    data.items = [Countdown(title: "From the archive", date: Day(Date()), emoji: "", keepsAfterDate: true)]
    try JSONEncoder().encode(data).write(to: events)
    let engine = CountdownArchive(directory: support, appVersion: "1", validate: {
        try ArchivePreferences.validate($0, configuration: $1)
    })
    let profile = ArchiveProfile(preferences: try JSONEncoder().encode(ArchivePreferences(defaults)), events: data,
                                 records: [], operations: [], balance: nil)
    _ = try await engine.export(profile, to: archive)
    data.items = [Countdown(title: "Expired", date: Day(Date(timeIntervalSince1970: 0)), emoji: "")]
    try JSONEncoder().encode(data).write(to: events)

    let launch = Process()
    launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launch.arguments = ["-n", "-a", bundle.path, "--env", "COUNTDOWN_MANAGER_TEST_HOME=" + home.path,
                        "--stderr", home.appendingPathComponent("cold.stderr").path, archive.path,
                        "--args", "--visual-preview", "--desktop-preview", "-CountdownLaunchLanguage", "ru"]
    try launch.run()
    launch.waitUntilExit()
    guard launch.terminationStatus == 0 else { throw ArchiveFailure.unavailable }
    var instance: NSRunningApplication?
    for _ in 0..<100 {
        instance = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first {
            $0.bundleURL?.resolvingSymlinksInPath().path == bundle.resolvingSymlinksInPath().path
        }
        if instance != nil { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard let instance else { throw ArchiveFailure.unavailable }
    defer {
        // A failed assertion can leave this disposable test process in a blocking alert.
        if !instance.isTerminated { instance.forceTerminate() }
    }
    let app = AXUIElementCreateApplication(instance.processIdentifier)
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    func containsConfirmation(_ element: AXUIElement, depth: Int) -> Bool {
        guard depth < 18 else { return false }
        if (attribute(element, kAXTitleAttribute) as? String) == "Восстановить и выйти" { return true }
        let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.contains { containsConfirmation($0, depth: depth + 1) }
    }
    func waitingForConfirmation() -> Bool {
        let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.contains { containsConfirmation($0, depth: 0) }
    }
    func active() -> Bool { (attribute(app, kAXFrontmostAttribute) as? Bool) == true }
    func focused() -> Bool {
        guard let focus = attribute(app, kAXFocusedWindowAttribute) else { return false }
        let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.contains { CFEqual(focus, $0) && containsConfirmation($0, depth: 0) }
    }
    for _ in 0..<70 {
        if focused() && active() { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    print("Cold open confirmation=\(waitingForConfirmation()) active=\(active()) focused=\(focused())")
    guard focused() && active() else { throw ArchiveFailure.unavailable }
    let normalized = try Data(contentsOf: events)
    let current = try JSONDecoder().decode(CountdownData.self, from: normalized)
    guard current.items.isEmpty else { throw ArchiveFailure.changed }
    for down in [true, false] {
        guard let key = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down) else { throw ArchiveFailure.unavailable }
        key.flags = []
        key.postToPid(instance.processIdentifier)
    }
    var settled = 0
    for _ in 0..<50 {
        try await Task.sleep(nanoseconds: 100_000_000)
        settled = waitingForConfirmation() ? 0 : settled + 1
        if settled >= 5 { break }
    }
    let unchanged = try Data(contentsOf: events)
    let backup = manager.fileExists(atPath: home.appendingPathComponent("Application Support/CountdownManager Backups").path)
    print("Return settled=\(settled) unchanged=\(unchanged == normalized) running=\(!instance.isTerminated) backup=\(backup)")
    guard settled >= 5, unchanged == normalized, !instance.isTerminated, !backup else {
        throw ArchiveFailure.changed
    }
    instance.terminate()
    func stopped() -> Bool {
        instance.isTerminated || NSRunningApplication(processIdentifier: instance.processIdentifier) == nil
    }
    for _ in 0..<40 {
        if stopped() { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard stopped() else { throw ArchiveFailure.unavailable }
    print("PASS cold .countdown launch: isolated application, automatic expiry finished, Return canceled, no replacement or backup")
}

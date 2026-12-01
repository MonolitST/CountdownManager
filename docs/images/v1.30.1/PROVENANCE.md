# Inline deletion confirmation captures

Captured on 1 December 2026 from the development branch `codex/delete-confirmation`, based
on `3b60d21`. The preflight Release build reports version 1.30.1 / build 59 and uses the
macOS 27.2 compiler SDK with macOS 13.0 linked compatibility. The native deletion scenario
ran through an XCUITest launcher with a marked profile containing synthetic events, records
and attachments. The launcher started a copy signed with the isolated bundle identifier
`local.countdownmanager.deletion-qa-IUIxH4`.

- Extracted preflight executable SHA-256 `ee3c499c53f4b46bd1132d52805fbac277be37223e59565b16eef22a42995d04`.
- QA copy executable SHA-256 `0618fb37d3ec8f2305d8046c7dab01f9b995d88469210acc16653d9e2fb41e7a`.
- The bytes of the Mach-O `__TEXT,__text` section match between the original and the QA copy,
  with SHA-256 `232529b271e5915ac4b8e9af46b27947e144f06c23424b8665cff36e8d61a6e6`.

- [Desktop event confirmation](desktop-event-deletion-dark.png) in Graphite, 2080 × 1336.
  SHA-256 `65f8ec848ac96369401cbad123f8be373d2ecbbeb11b5bceb6f4c47b2a40d752`.
- [Record confirmation in the mini-panel editor](editor-record-deletion-dark.png)
  in Graphite, 780 × 1200 with an isolated Reduce Motion override.
  SHA-256 `5f98681c0abf72bf3f2be3ef2cf8fdd83d2f34c4d5121f887c3567457c79ab49`.

The focused native checks passed all five scenarios. AppKit render samples showed an
intermediate desktop position between the closed and open states. The two images show
the settled appearance before keyboard input. The sample times do not measure compositor
timing.

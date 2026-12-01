# Countdown Manager 1.30.1 captures

Release version 1.30.1 / build 59 was built from clean `main` at `5d812c5d4043ecd97976f31244531fbf502dced1`
using the macOS 27.2 compiler SDK and macOS 13.0 linked compatibility. The native runner
used synthetic data and a separately signed copy of the app extracted from the verified ZIP.
The QA bundle identifier was `local.countdownmanager.deletion-qa-wCMHhW`.

- Extracted executable SHA-256 `30c94bdca4e1867f7fb17e9c01c563b32b77bbdf0cdcba3ce1dc3ba64250c03b`.
- QA copy executable SHA-256 `f29081a826c26a76def6e6f39a893a8026504dc01337c556ab0e0ff8014e8f76`.
- Both Mach-O `__TEXT,__text` sections have SHA-256 `232529b271e5915ac4b8e9af46b27947e144f06c23424b8665cff36e8d61a6e6`.

- [Desktop event confirmation](desktop-event-deletion-dark.png) in Graphite, 2080 × 1336. SHA-256 `65f8ec848ac96369401cbad123f8be373d2ecbbeb11b5bceb6f4c47b2a40d752`.
- [Mini-panel record confirmation](editor-record-deletion-dark.png) in Graphite, 780 × 1200. SHA-256 `5f98681c0abf72bf3f2be3ef2cf8fdd83d2f34c4d5121f887c3567457c79ab49`.

The native deletion route passed five scenarios. Release-help checks passed in Russian and
English. The deletion route and English help passed on a targeted retry after focus and
visibility timeouts on the initial run. The two homepage images show the settled pointer appearance. Native render samples
show an intermediate desktop position during opening. The sample times do not measure
compositor timing. [Native results](native-results.json) and [package audit](artifact-audit.json).

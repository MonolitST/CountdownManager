# Countdown Manager 1.28.3 screenshots

Both README images were reproduced byte for byte using the app extracted from the signed
1.28.3 / build 56 ZIP. The executable SHA-256 is
`1968d46d9abd160174c269241cc0098ed889460edd3a9392f8188a031ef3dd43`.
The ordinary build path used Xcode SDK 27.2 with macOS 13.0 link compatibility.

The `--ui-smoke-desktop --ui-smoke-records` route passed 4/4 on an isolated demonstration profile.
The rendered images were inspected for the README at 900 and 390 pixels respectively.
Both release-help languages passed on the ZIP. Russian needed a fresh-profile retry after
a window-admission timeout.

| Image | Surface | Pixels | SHA-256 |
| --- | --- | --- | --- |
| `desktop-records-dark.png` | Records in the desktop window, graphite | 2240 × 1496 | `777706ed6d8a145a8647363af3a7b3462779b101cd33db974418c5976c2c1d8e` |
| `mini-events-light.png` | Events in the mini-panel, light | 780 × 1200 | `458ff701a73055d7dd4ad34031b1094473bf0942e3bc9589f1b980e08b16a14b` |

[Package audit](artifact-audit.json), [public verification](publication.json) and [handoff](handoff.json)
record the signed assets and the previous installed and running release.

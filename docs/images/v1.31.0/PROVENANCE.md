# Countdown Manager 1.31.0 · Onboarding screenshots

These screenshots were captured on 2 December 2026 from the exact app extracted from the
signed 1.31.0 ZIP. Version 1.31.0, build 60, was built from
`ea6d6ae0082ab932bcaf75f6d72fb33831269620` on `main` with Xcode 27.2 on macOS 27.2.1. It links
for macOS 13. The executable SHA-256 is
`d45a49713392c8861fa970b8d6176b86bc581f2b28dd6f015938f06195f54417`.

- [First Steps in the mini-panel](onboarding-panel-first-steps-light.png) uses Aqua, 780 × 1200.
  SHA-256 `01707332ae29e104cea899f4dead2739b629d2342562cb55afb5f0913eca380b`.
- [Checklist hint in the main window](onboarding-desktop-checklist-tip-dark.png) uses Dark Aqua,
  2240 × 1496. SHA-256 `8d785522fc69e9ae34692f9ce332cee36d2bb4b96fb442c89925ee8fa8f34497`.

Both images use isolated synthetic profiles, the Russian localization, a 2× in-process AppKit view
render of the key window, Reduce Motion enabled and Increase Contrast disabled. The native run
passed entry on both surfaces, the checklist save, and the established-profile onboarding route.

The first-entry mini-panel capture shows the neutral Help footer and default 30-minute timer
selection. The desktop scenario entered the task through the native field editor and verified
the saved checklist and its hint. The outline on the browser card marks the selected record.

[Package audit](artifact-audit.json) · [Native results](native-results.json)

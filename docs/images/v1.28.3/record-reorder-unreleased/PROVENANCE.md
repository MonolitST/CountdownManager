# Countdown Manager record order screenshots

The 30 November 2026 Records capture used an isolated Release build of the unreleased
record-order change on the 1.28.3 / build 56 base with the macOS 27.2 SDK and macOS
13.0 link compatibility. Both README images matched the fresh captures byte for byte.
The capture executable SHA-256 is `b35e50968a16bc9d29167c7b880e8f5bb150c57afc787016621281fb561bec7f`.

- Desktop Records in dark appearance, 2240 × 1496 pixels. [Desktop image](../desktop-records-dark.png)
- [Mini-panel Events in light appearance](mini-events-light.png), 780 × 1200 pixels.
  SHA-256 `a3dc05eecc831c95985761e27905e376d880141ab1f71a9859cc0f2e2149a2fc`.

The capture build passed all five Records scenarios and all four checklist reorder scenarios.
The Records route sampled displacement before mouse-up and checked saved data on commit,
reversal and invalid release. The checklist route checked release over a row clipped by scrolling.

Manual acceptance used the Release executable
`8fe5810970cd6a1381020c685b3ae2f6e2e9095d8c02bd78f3fcfda755384f17`
and an isolated profile. It covered both desktop layouts, the mini-panel, grouped checklists,
restart, and recovery from a failed write. The capture build included additional smoke-driver
measurements for the same interaction.

The focused XCUITest retry passed both the cross-surface record drag and the real Finder PDF
drop onto an unselected record.

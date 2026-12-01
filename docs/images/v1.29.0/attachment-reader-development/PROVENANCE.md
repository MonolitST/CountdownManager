# Desktop attachment reader capture

Captured on 1 December 2026 (Moscow time) from the working source of
`codex/desktop-attachment-reader`, based on `e08ee4845f7c7936c9a9bb7a759b0e440649dc87`.
The unreleased bundle reports 1.29.0 / build 57 and uses compiler SDK 27.2 and linked
compatibility 13.0. Executable SHA-256 is
`7a171a41f682fd6f305471da77d62255db45b8a0487e6b2247276366b724430f`.

[The README image](desktop-attachment-reader-text-dark.png) shows a synthetic record's
TXT attachment in the native desktop reader, with Dark Aqua, standard contrast, and text
increased to 18 pt. The 1920 × 1336 image is the original `NSView.cacheDisplay` output.
Its SHA-256 is `e0beb6197bcb39ee99f56446117175e903ff65c6b92199ec7035f1832dafc9eb`.

The native scenario behind `./verify.sh attachment-reader-capture <marked-output-directory>`
passed 7/7 on the optimized `build.sh` bundle, using a separate profile and a window that
stayed inactive and unordered. The run verified stable
document-wide fit on mixed widths during and after precise wheel motion, fitted and manual
scrolling through a panorama, a fit below 10%, a viewport-width change caused by scrollbar
style, and a 20,000-page PDF routed to Quick Look. A checkbox
and populated text field on a later PDF page stayed visible and rejected native accessibility
edits before and after reopening. The run also checked adjustable TXT type, a Russian-layout
Command-F event, native movement on both image axes at 100%, and reversal of the first zoom
step of a panorama.
Returning to the card preserved the record JSON and every owned copy.
The TXT captures were inspected in both appearances and contrast settings.

The same executable passed the nine-scenario window test for attachments. Its native reader
preserved the scrolled sidebar during direct selection and showed the unavailable-file state
after an already open copy was moved in the test profile. Restoring the copy made it readable
again on selection. The run also covered the mini-panel and ownership cleanup on isolated data.

The cached window image omits PDFKit's tiled page content. A separate native print of the
live PDF viewport contained readable text and was inspected for that content. These artifacts
exercise the native document and reader views in-process. Physical input, VoiceOver and the
foreground display path need separate acceptance. See the [verification map](../../../VERIFICATION.md#attachment-shelf-desktop-reader-and-mini-quick-look).

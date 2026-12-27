# Countdown Manager — Verification Surfaces

This file is the project-specific map of available verification commands, what they can prove, and where they stop. Product acceptance methodology lives in `.agents/skills/product-qa/SKILL.md`.

Product behaviour is defined by `docs/PRODUCT.md`. Tests are evidence for that contract, not a replacement for it.

## Selection and command overlap

Before selecting additional checks, review the affected assertions and fixtures against the current
contract using the test-relevance guidance in `.agents/skills/product-qa/SKILL.md`. A passing suite
does not establish coverage of a failure it cannot observe. Required SwiftLint/fast gates remain
required; this guidance selects additional evidence rather than bypassing the baseline.

The current wrappers overlap:

- `ui` includes general mini-panel smoke, collapse, editor workflows and three continuity runs;
  a separate `editor` run adds no new coverage when that same editor run is already valid.
- `full` runs `fast` and `ui`; it does not include the focused desktop, attachments or weather
  routes and is not evidence that every application surface passed.
- `capture` runs the same `ui` checks before its separate panel-capture scenarios; do not also
  run `ui` for the same unchanged candidate just to accumulate passes.

Read the current wrapper when changing these routes. Separate a test's continued usefulness from
its relevance to this task, and select reruns only for changed subjects, failed/interrupted runs
or an actual evidence gap. A source-contract assertion and a rendered visual check protect
different boundaries; apparent duplication is not enough reason to delete either.

## Commands

| Surface | Command | Cost and scope |
| --- | --- | --- |
| SwiftLint | `swiftlint lint --config .swiftlint.yml --strict --no-cache` | Fast static checks over `Sources`, `Tests`, and `XCUITests` |
| CoreChecks + UIChecks | `./verify.sh fast` | Fast deterministic regression gate including localization key coverage and formatting |
| Real UI Smoke | `./verify.sh ui` | Release build plus isolated in-process SwiftUI/AppKit runtime scenarios |
| Desktop window Real UI Smoke | `./verify.sh desktop` | Focused isolated native desktop/panel shared-state, editor ownership, window retention and split-layout scenarios |
| Desktop window captures | `./verify.sh desktop-capture <marked-output-directory>` | The same focused desktop scenarios, retained tested app, native PNGs and executable provenance manifest |
| Attachment shelves and viewing | `./verify.sh attachments` | Isolated desktop reader, mini-panel Quick Look, shelves, file ownership and saved-source return |
| Attachment captures | `./verify.sh attachments-capture <marked-output-directory>` | The same focused attachment workflows with retained tested app, native PNGs and provenance manifest |
| Desktop attachment reader captures | `./verify.sh attachment-reader-capture <marked-output-directory>` | Native read-focused smoke and PNGs from an isolated background window, without foreground input |
| Editor workflows | `./verify.sh editor` | Focused native row deletion/subsequent input, field focus, Save/Cancel/reopen and weekday date changes; also included in `ui`/`full` |
| Desktop editor appearance stability | `./verify.sh editor-stability` | Focused isolated ordinary-editor open/Cancel cycles against a dense generic desktop fixture; card drawing, native geometry, modal exclusion and saved-byte preservation |
| Desktop editor stability captures | `./verify.sh editor-stability-capture <marked-output-directory>` | The same focused stability scenario with native PNGs, transition diagnostics, provenance manifest and retained tested app; failure evidence is kept separately |
| Automatic-title captures | `./verify.sh automatic-title-capture <marked-output-directory>` | Editor workflows plus six native automatic/custom title screenshots in Light/Dark/Increase Contrast, manifest and retained tested app |
| Menu identity captures | `./verify.sh menu-identity-capture <marked-output-directory>` | Focused native status-item image/title transitions, 24 isolated PNGs, packaged PDF/AppIcon checks, and retained tested bundle |
| Real panel captures | `./verify.sh capture <marked-output-directory>` | Opt-in isolated PNG evidence copied only after the capture runtime passes |
| Weather Real UI Smoke | `./verify.sh weather` | Focused isolated weather controls, shared city selection rendered natively, badges and editor persistence; actual popup input is separate XCUITest |
| Weather panel captures | `./verify.sh weather-capture <marked-output-directory>` | The focused weather/header scenarios plus eleven synthetic PNGs; no general UI rerun |
| Empty-state Real UI Smoke | `./verify.sh empty-state` | Focused day creation dates/weekday defaults, Save/Cancel, retained drafts, deletion/expiry and midnight |
| Empty-state panel captures | `./verify.sh empty-state-capture <marked-output-directory>` | Same focused scenarios plus eight isolated empty/editor captures; no weather HTTP, update or general UI suite |
| Week-day creation | `./verify.sh week` | Focused isolated production mini-panel/desktop week preview, empty/nonempty entry, Save/Cancel, missing days and shared editing ownership |
| Week-day captures | `./verify.sh week-capture <marked-output-directory>` | The focused week scenarios plus native PNGs and current-source bundle/executable provenance; no general UI rerun |
| Single-subtask transfer | `./verify.sh subtask-transfer` | Focused isolated production mini/desktop arrow and inline form, Cancel, editor exclusion, recipient limit, atomic move and failed-write retry |
| Single-subtask transfer captures | `./verify.sh subtask-transfer-capture <marked-output-directory>` | The same focused scenario plus native Light/Dark/Increase Contrast images, manifest and retained tested app |
| Event copying | `./verify.sh event-copy` | Focused isolated mini/desktop copy actions, native date focus, Save/Cancel, editor ownership and independent files |
| Event-copy captures | `./verify.sh event-copy-capture <marked-output-directory>` | The focused copy scenario plus native Light/Dark/Increase Contrast images, manifest and retained tested app |
| Event PDF controls | `./verify.sh event-pdf-capture <marked-output-directory>` | Offscreen production desktop and mini-panel layouts in both appearances with isolated events and executable provenance |
| Undated records | `./verify.sh records` | Focused native record creation, scoped search, checklist, editing, and dated-event navigation using an isolated profile |
| Record captures | `./verify.sh records-capture <marked-output-directory>` | The same focused scenario with native window and mini-panel captures, executable manifest and retained app |
| Money journal | `./verify.sh money` | Isolated native balance setup and adjustment, read-only daily history, operation editor, handoff, annual drill-down and report sheet |
| Money captures | `./verify.sh money-capture <marked-output-directory>` | The same scenario with current native Light/Dark and contrast captures, and executable provenance |
| Inline deletion | `./verify.sh deletion` | Isolated desktop and shared-editor confirmations, named targets, settled layout, Escape, draft preservation and durable explicit record deletion |
| Inline deletion captures | `./verify.sh deletion-capture <marked-output-directory>` | The same focused scenario with native Light/Dark captures and executable provenance |
| First steps and contextual help | `./verify.sh onboarding` | Focused native background, first mini/desktop entries and existing-profile onboarding, help and return-to-window checks |
| First steps and help captures | `./verify.sh onboarding-capture <marked-output-directory>` | Same focused scenarios and native Light/Dark captures from the isolated first-open profiles, with the tested app and manifest |
| Help acceptance pilot | `./verify.sh onboarding-help-capture <marked-output-directory>` | One isolated run for both windows, real in-process mouse and focus checks, and separate visual acceptance status. Add `--offscreen` for layout and inactive native PNGs. |
| Record stress sequence | `./verify.sh records-monkey` | Reproducible adversarial sequence across both native surfaces with durable state assertions |
| Record stress captures | `./verify.sh records-monkey-capture <marked-output-directory>` | The same sequence with captures, executable manifest and retained app |
| Localization captures | `./verify.sh localization-capture <marked-output-directory>` | Native desktop, mini-panel and Settings captures for both languages with isolated events and the tested app |
| Compact cards/notes | `./verify.sh compact-capture <marked-output-directory>` | Focused native note editing, 51pt cards, featured date/weather and 28 isolated PNGs |
| Completed-subtask indicator | `./verify.sh completed-subtasks-capture <marked-output-directory>` | Focused native complete/partial/zero/empty headers, disclosure transitions, Light/Dark/contrast; 16 PNGs and retained tested app |
| Combined | `./verify.sh full` | `fast`, then Real UI Smoke |
| XCUITest | `./run-xcui-tests.sh` | External keyboard and normal button interaction through Xcode |
| Native field outline guard | `python3 -B Tests/test_native_field_chrome.py` | Exercises actual SwiftLint rejection of a second outline on native rounded-border fields, plus allowed native fields and selection controls |
| Core import guard | `python3 -B Tests/test_core_import_boundary.py` | Exercises real SwiftLint on isolated fixtures through full and changed-file linting, including imports allowed in the UI target |
| Hook regression checks | `python3 -B Tests/test_swift_harness.py` | Deterministic Python hook checks; no application data or Swift builds |
| Eval runner checks | `python3 -B Tests/test_agent_evals.py` | Deterministic checks of fixtures, grading and execution; no model calls |
| Native transport checks | `python3 -B Tests/test_native_hooks.py` | Local protocol/cleanup regression checks; no Codex process or model calls |
| Update packaging checks | `python3 -B Tests/test_update_tools.py` | Feed/key/output/isolation boundaries; no production keys, application data or publication |
| Release consistency | `python3 -B .agents/skills/countdown-release/scripts/check_release.py --root .` | Version/help ID, homepage images and local references. `--public` also checks release bytes on the organization's URLs and the actual default-branch README. |
| Release checker regression | `python3 -B .agents/skills/countdown-release/scripts/test_check_release.py` | Isolated fixtures for homepage images, release ID, local links, organization release downloads, and default-branch README drift. |
| Agent behaviour evals | `python3 -B evals/run.py run --model <supported-cli-model> --output evals/artifacts/<new-run>` | Opt-in isolated Codex runs plus independent checks and rubric review |
| Native Codex hooks | `python3 -B evals/native_hooks.py --model <supported-cli-model> --output evals/artifacts/<new-native-run>` | Opt-in real app-server delivery, trusted hooks, lint/fast failures and automatic repair; CLI 0.157.1 |

SwiftLint must be available on `PATH`; on macOS install it with `brew install swiftlint`.

The `countdown_core_ui_import` rule enforces the Core/UI boundary for ordinary and scoped
imports of `AppKit`, `Cocoa` and `SwiftUI` under `Sources/CountdownCore/`. It runs during
changed-file and full SwiftLint and points to `CountdownManagerUI` for UI-dependent code.
`Cocoa` is included because its umbrella header imports AppKit. This source rule checks
explicit import declarations. Package target dependencies remain defined in `Package.swift`.

SwiftLint also rejects direct extra `overlay`, `border` or the retired `auroraInputChrome` modifier
on a native `.roundedBorder` text-field modifier chain. The existing edit/Stop hooks enforce
this rule. Its fixtures cover rejected second outlines and allowed native fields, custom selection
controls and container borders. This source guard covers the known composition error; the
focused/unfocused visual matrix below remains necessary for native drawing and other compositions.

Codex hooks run SwiftLint only on changed Swift files after an edit. Before Swift or shipped
`Resources/config.yaml` changes complete, they run full SwiftLint and `./verify.sh fast`.
Real UI Smoke and XCUITest remain evidence selected for the actual runtime risk.
The hook resolves the checkout root and its Git-managed state directory in one Git call.

SessionStart establishes the verification baseline for each session in its current checkout. If
PostToolUse or Stop first encounters missing state, it saves the current Swift snapshot and marks
the full completion gate as required because earlier edits may already be on disk. PostToolUse
then tracks subsequent Swift edits normally. An unreadable or malformed state is preserved and
reported. A failed Stop gate requests one repair pass. If it still fails, Stop surfaces the failure
without another continuation. A failed check never records a successful gate.

A successful gate is cached against Swift contents
(including `Package.swift`) and the explicit verification dependencies: the hook implementation,
`.swiftlint.yml`, `verify.sh`, `Package.resolved`, the native-design and localization Python tests,
the Xcode project checked for source target membership, both languages' `Localizable.strings` and `InfoPlist.strings`,
`scripts/native_design_contract.py`, `Resources/NativeDesignContract.json`, `Resources/config.yaml`, and the native component
inventory JSON. Changing, adding or removing one invalidates the cached result. An unreadable
dependency blocks the gate. The list in `gate_fingerprint` must grow
when the fast route gains another non-Swift dependency.
Unchanged inputs reuse the successful gate. Ordinary prose changes, including README, DESIGN
and PRODUCT, do not invalidate it. Sessions with no Swift or shipped configuration edits still skip application checks;
harness-only work uses its focused Python tests. In a session that has already changed Swift,
a verifier change requires a fresh successful completion gate even if Swift bytes are unchanged.
This cache does not track every toolchain or environment change; rerun affected checks when those
change materially. Hook regression checks cover missing state recovery, failed repair, cache invalidation,
read-only calls and concurrent lifecycle calls. The cache regressions cover each named dependency,
failed-verifier rejection/retry, ordinary documentation and non-Swift sessions. They do not prove
native hook registration or trust.

The separate native hook check exercises actual `hook/started` and `hook/completed` notifications
through Codex app-server in an isolated copy. Hook script/config bytes match the reviewed repository.
Scoped SessionFlags reuse exact hashes already trusted for this project's definitions, after checking
fixture discovery and hash equality; normal runtime trust remains enforced. Global configuration is
checked byte-for-byte before and after. No bypass flags or credential copying are used.
The check observes SessionStart, read-only PostToolUse/Stop, genuine SwiftLint feedback, and a failing
CoreChecks process causing Stop feedback followed by model repair and a successful gate. A successful
gate is evidenced by completed Stop and the cache fingerprint, which is saved only after lint/fast
exit zero; successful fast stdout is not emitted by the production hook. The 2026-10-06 native run
passed and received independent artifact review. This does not test UI trust onboarding, every desktop
client configuration, or product window interaction. See `evals/README.md` for setup and limits.

Python harness/eval changes require their focused deterministic checks. Live agent evals are opt-in
when changing instructions, skills, tools or verification policy. They are not part of `verify.sh`
or the Swift completion hook. See [`evals/README.md`](../evals/README.md) for cases, artifacts, rubric
review, isolation and limitations. A successful machine check alone is `REVIEW_REQUIRED`, not PASS.

Swift behaviour evals prepare locked dependencies in a case-local SwiftPM cache before starting
the network-restricted subject. `COUNTDOWN_SWIFTPM_CACHE_PATH` makes `verify.sh fast` use that cache
with the native SwiftPM build route, locked versions and no repository updates; without it, the
normal fast command is unchanged. The native route avoids Swift Build service/dSYM sandbox failures.
Dependency preparation errors remain `INFRA_ERROR`, with separate logs, rather than a model failure.
The eval judge recognizes every listed `verify.sh` UI mode as a build/UI operation. Quiet SwiftLint
requires an unambiguous exit (standalone or in the final AND-only chain); complex shell scripts
should run it separately so skipped or masked checks cannot be credited.
Verbose lint may instead provide its real final zero-violation `Done linting!` summary.

## Countdown Archive

`./verify.sh fast` exercises archive roundtrip on real isolated repositories, binary
attachment and balance preservation, invalid input rejection, profile locking, recovery
and rollback after a late edit or failed readback. Include both zero-length and nonempty
data forks with nonempty resource forks in the original archive and the safety archive.
The fast gate also runs `python3 -B Tests/test_countdown_archive.py`. For interoperation,
use [the offline reader](COUNTDOWN-ARCHIVE.md) against the exact Mac export and safety
copy on Linux. Compare the returned manifest, the two sets of bytes for each attachment,
the journal and the balance checkpoint against the original fixture. Check that truncation,
corruption and the configured input size limit each produce a nonzero exit.
UIChecks covers portable settings,
idempotent next-launch application, active-work guards and configuration changes.
Run `testCountdownArchiveSettingsAndRestore` in the isolated Xcode bundle for actual
panels, registration, keyboard cancellation, replacement and reopening.
Run `testArchivePanelKeepsEscapeAfterClickingSettings` to click the underlying Settings
sheet while Save is open, cancel with Escape and check both actions become usable.
On a packaged preview repeat the click with Save and Open and check the native panel
stays in front of Settings. For cold launch,
use the Xcode test app from build-for-testing with its dedicated
`local.countdownmanager.ui-test` identifier. Run
`swift run --disable-sandbox UIChecks --check-archive-cold-open "/absolute/path/to/Countdown Manager.app"`
from the checkout in a logged-in session with Accessibility access and no other instance of
that test bundle. This separate check supplies a fresh, marked home via LaunchServices,
waits for startup expiry, sends Return to the focused confirmation and verifies that the
profile remains unchanged. The sandboxed XCUITest runner cannot forward startup arguments
for this cold route. CoreChecks also interrupts a child process immediately before and
after the directory exchange to verify that a complete profile survives in both cases.

On a marked packaged preview inspect both Settings
surfaces, export, open from Finder, cancel, replace a different profile and relaunch.
Check Finder discovery from an unpacked application outside the system temporary
directory. Record the preferred application URL and the exact bundle path before
opening a document. Never override the user's preferred handler. To double-click
an isolated document, first launch the dedicated UI-test bundle with a marked preview
home, verify that Finder selects this exact bundle, then confirm that the same PID
displays the expected preview. Remove only the test registration and temporary package.
Check the earlier profile through the safety archive. Verify that both Restore and Undo
show the current and incoming counts, a destructive warning and an unchecked checkbox.
Unchecking it must disable the action again. Escape and Return must leave the profile
and the undo target unchanged. After confirmed replacement and relaunch, use Undo Last
Restore from the other Settings surface without picking a file. Compare the original
data and attachments, confirm one managed snapshot and check the reverse comparison.
CoreChecks also exercises invalid, replaced and missing snapshots, stale confirmation,
unrelated manual exports, rollback and interruption on either side of the exchange.
An external write into the newly live profile immediately after exchange must survive
in the retained directory on rollback. The previous undo target must still be usable.
Do not use a user's working
profile or open an isolated test bundle without its test-home markers and launch flags.

### Archive monkey tests

Run these two external macOS tests sequentially on a free desktop. Close any other
instance using the UI-test identifier first. The runner creates a fresh isolated home
per seed and uses the keyboard, mouse and foreground application while running.

```sh
./run-xcui-tests.sh \
  -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testArchiveMonkeySeed713 \
  -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testArchiveMonkeySeed924
```

Each seed starts with a native export and a real unsaved edit. An incoming open request
must leave the draft intact. The test shuffles invalid input, cancellation and changes
to the selected file after review. It sends double clicks, clicks at varied positions
inside the dialog, Tab and Shift-Tab sequences, a switch to Finder and back, and a
second file-open request during confirmation. Only the isolated application receives
the document events. The file change after review is injected by the test.

After each attempted replacement, compare the events, records, money, YAML, attachment
copies, source files and exported archive with the expected bytes. Cancel must keep the
previous safety copy and its receipt. A valid restore from the mini-panel followed by
undo in desktop Settings must recover the saved edit after restart. Use the printed
seed, phase and input order in the Xcode log for reproduction. This covers randomized
orders of bounded interactions. It does not prove every possible input sequence.

## Local configuration

`Resources/config.yaml` is a runtime dependency. `fast` reads the actual template, exercises first
launch, existing profiles and malformed settings, and checks content and appearance resolution.
The hook includes YAML-only edits in its completion gate. The native package verifier compares
the packaged configuration to the reviewed source template. Check package resource membership
in both SwiftPM's application build wrapper and the Xcode application target.

Use only marked isolated profiles for native configuration scenarios. Prepare a local YAML next
to the isolated `countdowns.json`. Record the effective config, build, and relevant starting
window state. Verify these distinct paths when they are affected:

- First run copies the full template even when the support directory is missing. Reopen and
  update with a pre-existing file and confirm that custom settings still apply, missing keys use
  the bundled defaults, and both the existing bytes and modification date are unchanged.
- A broken document preserves its original bytes and uses defaults. A broken section keeps
  valid sibling settings. A second launch after correction applies the new values and clears
  the Settings warning.
- Check 19/20/21 for configured default counts, plus a markedly lower limit with existing
  events, records and operations. Check opening, unrelated editing, removal, copy, transfer,
  mixed intake, relaunch and persistence. Use the shared mini and desktop entry points.
- Inspect the full window with its normal initial selection and neighbors, then inspect it again
  after changing a mini-only or desktop-only color, opening and dismissing an editor, and
  changing appearance. Standard and Increase Contrast, in both Light and Dark, follow the native
  review matrix. The chart, timer, Settings and attachment reader have their own color bindings.
- Check a changed timer row with a different initial selection, keyboard movement, and Play;
  remove the active preset from YAML across relaunch and confirm that the deadline survives.

Record physical interaction and focused native captures separately from source or simulated
assertions. Existing broad native scenarios are useful for established neighboring behavior.

## Code acceptance

For changes to code, review the actual candidate diff, including relevant new files, and follow
changed paths from their normal entry points to their owners and callers. Use the repository's
architecture and the relevant implementation skill, including `swift-code-quality` for Swift.
Scale the review to the change and its directly affected boundaries.

- Check ownership and architecture. Identify the authoritative state, existing logic that should
  be reused and the dependencies or side effects introduced by the change.
- Check correctness and maintainability. Follow failures, cancellation, retry, repeated input,
  concurrency and existing data where applicable. Inspect whether the implementation makes those
  behaviours easy to understand and preserves existing contracts.
- Read the affected tests and identify which realistic defect their fixtures and assertions would
  reject. Use a focused probe when needed to resolve a material uncertainty.

Record the reviewed candidate, scope, actionable findings and a code verdict of changes required,
accepted within reviewed scope, or inconclusive. For changes to product behaviour, record the
product verdict and its evidence as well. Overall acceptance requires both applicable verdicts.
Successful builds, lint, tests and screenshots are evidence for specific checks. The source
review must still examine the design and implementation.

## Independent review

The user command `нужно независимое ревью` or an explicit `$independent-review` invocation routes
through [the independent-review skill](../.agents/skills/independent-review/SKILL.md). A reviewer
starts with fresh context and returns its own verdict, actionable findings and evidence gaps.
Assign the code review explicitly when the candidate changes code, and request its verdict
separately from any product or visual verdict.
Reviewers select targeted checks from this document for the actual task and use isolated data.
The standard verification hooks and explicit extended or monkey QA keep their own routes.

## Native design-system gates

`./verify.sh fast` first runs `Tests/test_native_design_system.py` and
`Tests/test_native_design_contract.py`. These protect shared control families, the fixed native
identity and absence of the removed addition-Undo/status row; mutation checks demonstrate rejection
of component/palette drift. The app build uses `Resources/NativeDesignContract.json` through
`scripts/native_design_contract.py`. `build.sh` embeds actual compiler SDK/toolchain information
separately from deployment/linked compatibility and rejects mismatched metadata or authorities.
This also applies to the UI app built by verify.sh; there is no separate unverified pre-build route.

The actual headers SDK and linked compatibility are different facts. The contract retains the
accepted linked compatibility 13.0 but never relabels newer headers as SDK13. Version/build numbers
do not authorize a new identity. The script's `renderedAppearanceVerified=false` is deliberate:
only separate native captures/acceptance can establish actual appearance. Review Light/Dark and
standard/Increase Contrast against existing native siblings; a green source gate is not pixel proof.

The accepted Graphite dark theme uses `native-calendar-graphite-v2`; the frozen source recipe was
updated for the Product Owner's 2026-10-29 selection, not merely for a version bump. The desktop
runtime checks app/window appearance propagation through Dark → Light → System while preserving
the system status-item appearance, and a nested diagnostic Save dialog under a forced app Dark
selection. Capture overrides are cleared for that preference-driven check. The general native
runtime checks that a retained completion alert follows its source window through both themes,
then exercises its existing palette/contrast, dismissal and focus invariants. `capture` supplies
the mini/editor/settings/completion appearance set; material and attachment native fixtures cover
the shared dialog/preview families. A native file-dialog capture establishes its drawing only
when the system supplies visible pixels; an effective-appearance assertion alone is not a pixel test.

## Subtask reordering

CoreChecks covers movement within active and completed groups, preserved task identities and
event fields, a retained past event, no-op drops and rejection of a changed or unavailable source.
UIChecks covers uneven row geometry, outside-group rejection and write failure followed by a
durable retry. The retry check verifies the original bytes after failure and one accepted write.

Launch a current-source Release bundle with `--ui-smoke-desktop --ui-smoke-subtask-reorder`
and a fresh marked `COUNTDOWN_MANAGER_TEST_HOME` to exercise the focused native scenario.
It posts AppKit mouse events to the isolated window and samples both moving row and neighbor
positions before mouse-up. Both checklists keep the lifted row in its column and inside its
group when the pointer travels outside the checklist. The outside release restores the original
positions and preserves saved bytes. The run also compares saved bytes during the drag, verifies the desktop
first-line and 28-point transfer-target geometry, and reorders twice in the mini-panel before
checking shared saved order. Both native editors then show the reordered groups. The mini-panel
focuses a new row at the end of the incomplete group and Cancel preserves saved bytes. Editing
a completed row in the desktop sheet preserves all task identities, order and completion states.
The long checklist fixture scrolls the first row out of the desktop inspector and releases
over its clipped position. It checks that the pointer misses the visible checklist and stored
bytes remain unchanged.
The scenario captures both checklist surfaces in Light and Graphite Dark.
The [development evidence](images/v1.24.0/subtask-reorder-unreleased/PROVENANCE.md) records
the actual executable and complementary ordinary mouse and accessibility-action checks.

The isolated `--ui-smoke-desktop --ui-smoke-subtask-monkey` route uses a fresh marked
test home with a `Captures` directory for the manifest. It exercises the combined reorder,
transfer, copy, reorder-in-copy, row deletion and event deletion path. It checks
cancellation and fresh repository loads, including preservation of the source and a same-date
neighbor after the copy is deleted. The route uses AppKit events and the production action
callbacks available to the native test driver.

The separate `--ui-smoke-desktop --ui-smoke-subtask-completion` scenario uses the mini-panel
completion action to capture the early and saved frames of a three-row regroup. It checks
saved UUID order, neighbor states and the position of the checklist heading. It also completes
and reopens a row in place on each surface, checking label and following-row geometry. The
mini-panel check also observes the disappearing and returning transfer control. The desktop
fixture uses wrapped text. The native
registry action provides render evidence. Ordinary pointer checks for the sole completed
and remaining incomplete rows live in `testWholeSubtaskRowHitAreasAndDisclosureIsolation`
and the manual QA report. The drag scenario exercises animated neighbor movement.

## Undated records

The fast route exercises record ordering, validation, storage and attachment isolation. A native
focused route opens the production desktop window and mini-panel using a marked isolated profile.
It activates the production section and editor controls, enters text through the AppKit field
editor, checks that a record has no date field, and exercises section-scoped search and a shared
checklist update. In each window it also checks the empty description and subtask counters,
rejects 501 and 151 characters with the draft text intact, and reloads a saved 500-character
description and 150-character subtask from the isolated repository. The mini-panel check switches
between populated sections and compares the shared
date and selector frames, count alignment, and create button position and size. It exercises the
undated creation action and captures the populated Events header.
The native grid check compares the rendered bounds of neighboring record cards
with different amounts of content. It narrows and widens the browser across the one/two-column
threshold in Records and Events, checks the fixed card width, and confirms that feed rows fill
the same browser without moving the divider. The dated event remains in Events. The rendered captures use synthetic content
and record the application executable hash and build provenance. In-process control activation
does not exercise VoiceOver, external clicks or compositor transitions.

Saved-material parity uses the production drop callbacks of the mounted desktop card, desktop
detail and mini card for each owner type. Each accepts synthetic file, web link and plain-text
providers. Provider checks distinguish a Finder document with a matching native file-URL item
from a plain-text drop containing the same address. Plain text starting with a URL remains
editable as a whole if it contains more lines.
File-reference coverage uses real Foundation file IDs delivered as strings, including a PDF,
a ZIP archive and an unknown format. Each is copied byte for byte into an event and a record,
and invalid file authorities, queries and fragments are rejected before copying.
After each delivery, the scenario reloads the owner's metadata and checks owned file
bytes, sibling metadata, the source file and the other collection. The native reorder scenarios
also reload the whole collection after each completed drag and compare the other collection's bytes.
Cross-application drag delivery requires a separate native interaction with the system drop target.

The record stress sequence covers empty lists, checklists of zero, one and ten items, rapid
desktop checkbox actions, repeated section/search/layout changes, the retained hidden mini
draft and the other surface's editor exclusion, invalid Save, Cancel, failed-write recovery
and deletion confirmation. It verifies that an accepted material resolution holds the
desktop section, that both checklists write once per rapid toggle even when the final completion
state cancels out, and that the mini checkbox and desktop editor show errors and recover on retry.
It compares stored UUIDs, ordering, task states, event JSON and
attachment bytes before and after the applicable actions. The fast route also contains a
seeded Store sequence independent of native controls. The external XCUITest cases
`testMiniRecordsDraftCancelSaveAndCrossSurfaceEdit` and
`testDesktopRecordsSectionQueriesAndDeleteConfirmation` cover ordinary clicks, text entry,
Cancel/Save, section-scoped search and deletion through the isolated Xcode test application.
The cross-surface editor test checks that Escape dismisses delete confirmation while preserving
the draft in both windows.
`testFinderFileDropTargetsUnselectedRecordAndPersists` checks the actual macOS drag from
Finder into an unselected desktop record, including owned bytes and isolation from its neighbors.
The Finder fixtures use a PDF for the record case and a ZIP archive for the desktop event case.

`testDragRecordCardsSharesPersistedOrderBetweenSurfaces` uses pointer drags in the mini-panel
and desktop, checks the order saved by each gesture, and compares record content and calendar
bytes. The fast Store check covers moving across multiple rows, unchanged order on self-drop
and a missing target, and reloading the saved order.
The native Records route also samples the lifted card and a displaced neighbor before mouse-up
in desktop grid, desktop feed and mini-panel. It compares storage while the preview is active,
then checks the committed order or restoration of the original positions. It covers the grid
gutter, a tall card's expanded gap, and approach, reversal and release of a short card over a tall
neighbor.

## Single-subtask transfer native evidence

`subtask-transfer` mounts the production mini-panel root in an isolated key-capable 390×600
NSPanel and the production desktop root with a synthetic 16 November 2026 Store clock. It checks
separate incomplete-task arrows, inline opening without a full editor/sheet, explicit recipient
selection for a multi-event date, Cancel byte preservation, retained mini hide/show, full-recipient
confirmation blocking, a single preserved-identity move and new-day creation after failed-write
retry. The injected write failure preserves the JSON bytes before another production confirm action.

The registry invokes production arrow/Cancel/confirm closures. Date and destination selection
use the shared `EventEditorSession` API and are not evidence for physical input in native date
fields or menus. Captures use `NSView.cacheDisplay` with Light/Dark and Increase Contrast
appearance overrides. The manifest records build provenance, injected clock and these limits.
The route does not exercise physical status-item clicks, switching applications or Spaces,
VoiceOver, or WindowServer compositor timing.

## CoreChecks

`CoreChecks` covers behaviour without application UI:

- input validation and limits;
- date calculations and expiry;
- event and subtask ordering;
- JSON backward compatibility;
- optional weather-flag legacy decoding and true/false encoding;
- repository behaviour and persistence revision handling.

It does not prove SwiftUI rendering, AppKit lifecycle, focus, accessibility interaction, or window behaviour.

## UIChecks

`UIChecks` covers deterministic presentation and application-state behaviour:

- menu-bar and human-readable date formatting, including Russian `N событие/события/событий` endings;
- editor validity, drafts, grouping, and disclosure state;
- ordinary/day/existing weather-draft defaults and explicit Save/Cancel state;
- presentation state transitions;
- persistence coordination visible to the UI layer.

It does not prove real AppKit event routing, external keyboard delivery, system focus, application switching, or Spaces behaviour.

### Regression sequences

The ordinary `fast` gate also runs three focused workflow files:

- `RegressionSequenceChecks.swift` (CoreChecks): rejected multi-field edits preserve the complete
  snapshot/favorite; foreign, missing and deleted subtask identities preserve neighboring events;
  replacing a row in a full checklist preserves stable identities/order/completion through JSON;
  fresh repository instances preserve legacy notes/weather and subsequent expiry; validation and
  filesystem failures do not advance the accepted revision or damage existing bytes; corrupt JSON
  stays untouched after a failed read.
- `RegressionWorkflowChecks.swift` (UIChecks): multi-field edits survive a fresh Store; invalid input
  and failed writes preserve durable data before an explicit retry; removing the last subtask clears
  its collapse preference only after successful persistence; failed midnight cleanup can retry
  without changing a surviving event or its disclosure preference. Repeated row delete/add/type
  sequences preserve identities, order and completion, reject empty/whitespace replacement rows,
  and persist the final draft. Thursday/Friday transitions cover ordinary dates, year rollover and
  leap day; unchanged title commits keep new-day naming automatic, real title edits stop it, and
  ordinary/legacy titles stay explicit.
- `AsyncWorkflowRegressionChecks.swift` (UIChecks): editing a demanded date during a shared request,
  adding demand from a fresh cached batch and switching the per-event flag avoid duplicate requests;
  Moscow → Kazan → Moscow and OFF → ON keep the replacement request authoritative when the old
  generation receives HTTP 429/503. Controlled continuations and synchronous diagnostic barriers
  establish request/settlement order; deadlines fail a missing barrier rather than sequence work by
  sleeping. These one-provider ownership cases complement the existing multi-provider suite.

These checks use temporary files, separate preferences and synthetic weather; they make no native
location, public-network, process-relaunch or physical keyboard claims. The general native smoke
also covers failed Save → hide/show → explicit retry → editor reopen with title/note/subtask/favorite
intact. The three continuity runs start a timer inside an open editor, retain focus/draft and its
deadline through hide/show, Save and Cancel, then delete the timer without changing event JSON.

`editor` starts with an empty isolated store and exercises new/existing × Cancel/Save paths.
It deletes the currently focused row, types into a neighbor, adds and deletes another focused row,
then adds a fresh empty replacement and verifies Save is disabled until text is entered. Native
title/note/subtask focus handoffs and continued input after hide/show must reach the intended field.
Cancel preserves original bytes and restores a clean editor; Save preserves UUIDs, completion,
favorite, text and order through repository reload and native editor reopening. A real NSDatePicker
action verifies new-day Thursday → Friday → Thursday across title focus and hide/show. After Save,
automatic mode survives reopening, repeated custom/reset/date cycles, Cancel, a real filesystem
write failure and an explicit reset followed by successful retry. The date/title/mode and sibling
fields must match the durable snapshot.
This is in-process native input, with external keyboard delivery covered separately by XCUITest.

### Event copying

`EventCopyChecks.swift` protects the Core copy boundary and repository-owned independent files.
It exercises fresh identities, incomplete copied tasks, rejection of reused child identities,
inherited long-note and over-limit file allowances, source/date validation and discarded-attempt
cleanup. `EventCopyWorkflowChecks.swift` adds Store-level Save/reload byte comparisons, editor
Cancel, partial file-copy failure, JSON-write failure with retained draft imports and explicit retry,
duplicate in-flight Save, source expiry, midnight date rejection and shrinking legacy note allowance.
Deletion ownership is checked through the Core/repository cleanup boundary.

`event-copy` and `event-copy-capture` mount the production mini root and desktop root on one isolated
Store with a controlled civil clock. The mini fixture is a key-capable 390 × 600 NSPanel. The scenario
checks ordinary and favorite action-menu targets against the neighboring 28-point pencil, actual native
NSDatePicker first-responder ownership, source-date defaults, retained hide/show, cross-surface
editing exclusion, zero-write/file Cancel, native desktop sheet/date change and Save with independent
PDF bytes and new identities. Far-future and retained-past source dates have separate observations.
The capture route records the actual tested executable and appearance provenance.

Registry activation invokes production actions in process. Native date changes are delivered through
NSDatePicker target/action. These checks establish the controlled native workflow and settled renders.
Physical status-item interaction, Spaces, VoiceOver speech and perceived transition smoothness require
their corresponding external or manual evidence. The copy action uses the existing symbol-action
family on desktop, with the same editor form and single editing reservation from the mini menu.

### Event PDF export

For press feedback, launch the isolated build with `--ui-smoke-desktop --ui-smoke-detail-press`
and a fresh marked smoke home. `verifyDetailPressFeedback` posts native mouse-down near the
inside edge of all five event and both record header actions in the minimum window.
It measures the transformed label dimensions and compares the glyph pixels separately from
the fixed hit target and neighboring frames. With Reduce Motion it checks dimming at the original size.
Dragging off and releasing must restore the glyph, keep editors and confirmations closed and
preserve both data files. The raster measurement allows for antialiasing and font hinting.
It checks visible feedback, not frame-by-frame animation timing.

`EventPDFChecks.swift` reads exported files through PDFKit and verifies the event snapshot,
the localized date, long wrapped Cyrillic text, both checkbox states, displayed checklist order,
pagination, tab and continuation placement, and a write failure followed by a successful retry.
The background capture route renders actual desktop and mini-panel controls without ordering
either fixture window, checks the neighboring action frames and writes a synthetic example PDF.

The native menu, chooser targeting and cancellation are covered by
`./run-xcui-tests.sh -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testEventPDFNativeMenuAndSave`.
Use `testMiniEventActionMenuUsesFullSlot` in the same XCUITest target to check all four corners,
the center and a point just outside the square menu slot on ordinary and favorite cards.
The test derives click coordinates from the neighboring pencil, independently of the menu's AX frame,
and verifies that the pencil still opens the editor. Geometry-only captures cannot verify this hit area.
For native interaction acceptance, open the desktop export from the selected event and the
mini-panel export from an ordinary card and from the favorite card. Confirm that each chooser
belongs to the invoking surface, Cancel returns to the same event without a file, and saving to
an isolated folder produces the named event. Verify that Duplicate from the same mini menu
still opens that card's draft. Offscreen layouts and direct in-process action calls cannot verify
opening the native menu, selecting its items, or restoring key-window focus.

### Retained past events

The ordinary `fast` gate includes `RetentionChecks.swift` and `RetentionWorkflowChecks.swift`.
They exercise strict optional retention metadata, civil-day/year/leap-day boundaries, ordinary
expiry versus retained identity/primary preservation, unchanged past-date edits, rejected backdating
and stale drafts, retained legacy note/attachment allowances, actual copied bytes across restart,
failed midnight/edit/delete persistence and retry, shared ordering/grouping/search, and Russian
relative labels. All files and preferences are isolated.

The existing `desktop`/`desktop-capture` route also runs native retention workflows using an injected
civil clock and a separate isolated Store: collection/feed final past group, past favorite, mini list,
editor Save/Cancel, conditional file-lifetime explanation and uncheck → confirmation → cancel →
confirmed deletion with owned/original bytes. `desktop-capture` includes
`retention-desktop-collection-{dark,light}`, `retention-desktop-feed-{dark,light}`,
`retention-mini-list-{dark,light}` and `retention-editor-{dark,light}`. These are native synthetic
fixtures using the production views; they do not change the system clock or production data.

External XCUITest methods `testRetentionCheckboxCancelSaveAndReopen` and
`testPastRetentionUncheckConfirmsDeletionAndPreservesFilesOnCancel` exercise real checkbox/button
input, three-option order, draft cancellation, fresh launch persistence and confirmed past-event
deletion with six owned copies. They complement the controlled-clock tests; they do not establish
external date-picker editing, VoiceOver speech or physical midnight/wake timing.

### Automatic event titles

Core `AutomaticTitleChecks.swift` checks missing/false/true metadata, malformed present types and
null, omission of false, raw legacy round-trip, all weekday names, year/leap boundaries, canonical
Save, rejected past-date snapshot preservation and fresh repository/revision behavior.
UIChecks `AutomaticTitleWorkflowChecks.swift` covers day/ordinary/legacy entry routes, identical
commits, Unicode, empty/whitespace text, custom text/Undo-like restoration, explicit reset, both
directions of failed-write retry and fresh Store reload, expired/deleted identity protection, and
eight overlapping-write success/failure/completion-order combinations. Four fixed seeds each run
192 actions against an independent weekday/custom-name oracle. Every step checks draft title/mode,
Save validity, memory/disk agreement and unaffected sibling fields; failures report seed and trace.
This is 768 reproducible actions, not a claim to enumerate every possible user input.

Native `editor` exercises actual title focus, repeated custom/reset/date cycles, durable reopening,
Cancel, panel hide/show and a real isolated filesystem fault with retained draft and retry. The
`automatic-title-capture` mode also records auto/custom × Dark/Light/Light Increase Contrast, with
the native title field focused, unchanged note/task siblings, no production data or network, bundle
version/build and executable hash. It retains its tested app and result beside the six PNGs.
External XCUITests separately exercise explicit reset/Cancel/Save/reopen and native text Undo,
then repeated mode cycles with note/task UUID/favorite preservation. In-process date-picker actions
do not establish external date entry, real IME composition or VoiceOver speech.

On the 2026-10-22 host, a single `x` did not appear through targeted `typeText`, application
`typeText` or `typeKey("x", [])`, despite a focused title field. A digit and the phrase ` дописано`
were delivered. The exact same controlled sequence reproduced against an isolated archive of
pre-feature `main` commit `2933a22`, with Core/Presentation/Views verified byte-for-byte, so this is
not an automatic-title regression. The cause and real physical-keyboard behavior remain unknown;
no production menu, focus or event-routing workaround was added. The active input source was
Russian; a read-only keyboard-table query mapped physical Z to `я` (and to `z` under Command).
Permanent external edit/Undo checks use digit `1` and derive the Undo key from current layout data,
without changing the user's input source. Ordinary-title fixtures seed the original title on disk,
so only one user edit enters the native undo group. Both exact Undo/title-mode checks passed with
the current Russian/ABC mapping. Special Command layouts, IMEs and physical Latin-key delivery
remain unverified; this helper is test-driver code only.
The exploratory failures remain separate evidence, not successful runs. Apple's
[typeText contract](https://developer.apple.com/documentation/xcuiautomation/xcuielement/typetext(_:))
requires keyboard focus; an accessibility focus snapshot alone does not prove text delivery.

Acceptance on 2026-10-22: strict SwiftLint, the full Core/UI/native gate, the final fast gate,
32 eval-runner checks, the focused capture/native workflow and six-image visual review passed.
Three unchanged external row-edit/mode-cycle cases passed in the final five-case attempt; its
two literal-key Undo cases failed, were diagnosed as above, and then passed as the focused
layout-aware two-case suite. Those earlier failures are not counted as PASS. Evidence for the
three unchanged cases is retained rather than rerunning them after a test-driver-only change.
That initial feature acceptance is historical: its preview captures retain 1.13.5/27. The 1.14.0 release has fresh exact-package native results and screenshots under docs/images/v1.14.0/.

### Week-day creation

The accepted contract is the [week-creation section of PRODUCT](PRODUCT.md#creating-days-through-the-end-of-the-week).
Select strict SwiftLint and `fast`, then the focused `week` route; use `week-capture` instead when
native images are required, since it includes the same focused week scenarios. These modes run
only the week fixture, including its empty-list entry; they do not automatically run the existing
single-day `empty-state`, general `ui` or general `desktop` scenarios. Existing single-day tests and
assertions remain available unchanged through their own routes. Select additional sibling checks
for an actual changed boundary, failure or evidence gap, and retain applicable earlier evidence
with its source provenance. The required deterministic `fast` gate still protects existing contracts.
Review the current assertions before crediting any individual boundary below. The presence of a
mode or this checklist is not a completed acceptance result.

Core `WeekCreationChecks.swift` covers all seven starting weekdays, including Thursday's three
dates, Saturday's single Sunday and Sunday's following Monday–Sunday range. Calendar cases vary
first-weekday preferences and UTC/New York/Moscow zones across month/year, leap-day and DST
boundaries, and reject an unsupported year rather than returning a partial range. Identity cases
distinguish ordinary events, weekday-looking legacy text, explicit automatic-title legacy metadata
and renamed days. JSON cases exercise absent-origin fallback, explicit true/false, invalid types
and repository restart; batch checks preserve existing content and favorite and make repetition
a no-op. Date-only cases skip ordinary custom-titled events, weekday-titled events, automatic
events and renamed days. The reported Monday regression retains an explicit false origin,
automatic title and three subtasks, then skips its date alongside an ordinary Sunday event.
Encoding and repeat confirmation preserve content, favorite and origin. Records on the same
day number in another month or year do not occupy a target date.

UIChecks `WeekCreationWorkflowChecks.swift` checks day-origin preservation through draft rename,
date edits, automatic-title reset and reload. An ordinary automatic-titled draft keeps its origin
while occupying its date. A Store regression saves and reloads that metadata combination with
three subtasks alongside an ordinary Sunday event, creates Tuesday through Saturday and verifies
one durable write and unchanged bytes on repetition.
Controlled Store writes cover the complete candidate in one persistence attempt, failure rollback,
explicit retry, fresh Store/repository reload and unchanged bytes on repetition. A held continuation
checks the pending-write guard and complete-snapshot publication; a controlled Sunday-to-Monday
clock rejects the old preview without writing and admits only a newly reviewed range.

The focused native route uses isolated demonstration data and the actual production SwiftUI
controls for the mini-panel and desktop preview. Relevant acceptance includes empty/nonempty entry,
preview without automatic Save, Create/Cancel, skipped dates, shared-editor ownership, stale-date
refresh requiring another Create, and scrollable one/three/seven-date layouts with fixed actions.
Inspect the new action against the existing inline day choices, desktop creation menu and empty-state
secondary buttons, in Light/Dark and Increase Contrast. In-process actions and screenshots do not
establish external keyboard delivery, VoiceOver speech, a physical midnight/wake transition, actual
status-item input or Spaces behaviour. Native captures must identify the source revision, bundle
version/build, executable and synthetic fixture dates. Unreleased feature captures based on 1.20.5/41
remain separate from the historical published-release images.

On 2026-11-04 the dedicated native fixture passed 4/4 on an unreleased 1.20.5/41 source build,
with 22 manifest-listed captures, including the Sunday contrast pair and a seventh-row desktop
scroll state. Its [development evidence and limits](images/v1.20.5/week-days/PROVENANCE.md)
retain the exercised executable hash and separate earlier failures from that focused result.
This does not establish a general application regression campaign.

External `testDesktopWeekCreationNativeMenuCancelSaveAndRepeat` opens the real `Создать день`
menu and clicks its native week item, checks the 430 × 560 sheet, displayed civil dates and
explicit Cancel/Create, preserves ordinary same-date events and favorite, and rejects repeat
creation after durable Save. Its expected range follows the host's current civil day and it fails
if that day changes during the scenario. It does not supply all-weekday, controlled-midnight,
failure/retry, mini-panel, VoiceOver or seven-row scrolling evidence; those boundaries need their
separately selected checks. The selected test passed on 2026-11-04 for the actual Wednesday host
date, creating four Thursday–Sunday days; its [accepted log and driver-diagnostic history](images/v1.20.5/week-days/PROVENANCE.md#earlier-attempts-and-remaining-checks)
remain separate from the controlled-clock capture bundle and from a general regression campaign.
The final strict-lint/fast gates also passed after the last driver changes; their accepted logs
are archived with the same development evidence. Earlier failed attempts retain their own status.

### Desktop editor appearance stability

For a change to the card's native button style or ordinary editor presentation, run required
strict SwiftLint and `fast`, then select `editor-stability`; use `editor-stability-capture` instead
when images and transition diagnostics are needed. Both routes run the same focused scenario in
one isolated build, rather than automatically repeating general desktop, mini-panel or attachment
campaigns. A route's existence and assertions describe coverage, not a completed passing result.

The fixture uses a separate Store, preferences and owned files: twelve generic nonfavorite events,
an ordinary selected event with a multiline note and four generated PNG/PDF materials, and an
injected 5 November 2026 clock. It does not use a user recording, working-event export or private
backup as a fixture. The native desktop content is 1400 × 640 points, with the divider at two thirds
and browser offset 80 points. The same retained native window opens and cancels the ordinary editor
twice in each of Light and Dark, with native animation enabled.

Actual root `NSView.cacheDisplay` pixels sample the opaque interior of an unaffected visible card
and a fixed baseline title-ink mask. The mask admits baseline ink within 15 RGB bytes of the semantic
token because solid baseline ink was observed about 12.3 bytes from that token; the cause of the
offset is not established. This is only glyph selection. The separate
before/during/after mean RGB-delta limit remains **one byte** for both the whole sampled interior
and the retained title-ink pixels. The fixture requires enough opaque pixels and title samples
before it can compare transitions. Failure to obtain that baseline is an instrumentation failure,
not reproduction of the reported appearance defect.

Open/Cancel sampling requests 0, 33, 100 and 240 ms offsets and records actual elapsed times,
plus the attached-modal peak and fully dismissed state. Native window/root, split panes, browser
clip, card and title geometry must differ from baseline by less than 0.5 point. Cancel must
preserve the complete twelve-event JSON bytes and all four owned synthetic-file hashes. The
background control registry must reject activation while the editor owns the session. Native
`NSAccessibilityProtocol` inspection checks baseline card presence and absence beneath the modal
editor when that platform tree is available; an unsupported baseline is explicitly reported as an
AX evidence gap in the manifest rather than credited as a pass.

These measurements establish local SwiftUI/AppKit card drawing and the inspected modal/data
boundaries. `cacheDisplay` excludes WindowServer-wide modal dimming and does not measure compositor
presentation timing or perceived smoothness. An in-process registered action is not a physical
pointer or keyboard event. Native Button pointer admission, real keyboard focus/Space activation
and VoiceOver delivery require separately recorded evidence. A host on which Tab/Option-Tab
cannot focus any of the compared styles provides no keyboard-focus result for this change.
Keep the background `disabled`, hit-testing, accessibility and shared-session restrictions intact
when comparing `.plain` with `.borderless`; do not remove those guards to make an appearance test pass.

The 2026-11-05 focused native run passed 1/1 on the retained SDK-15.4 build. All 40 recorded
card/title mean RGB deltas and geometry deltas were zero across the two Light and two Dark cycles;
the twelve-event JSON and four generated owned files were unchanged after Cancel. The original
manifest explicitly retains a native AX-baseline inspection gap. The
[current development evidence](images/v1.20.5/editor-stability/PROVENANCE.md) separates that native
result, style probes, fresh same-executable week images, accepted lint/fast logs and external AX
status. The separate whole-application XCUITest
`testDesktopEditorHidesBackgroundCardsWithStableStyle` passed 1/1: baseline card present, hidden
under the ordinary editor, restored with the same selected detail after Cancel, and unchanged
isolated JSON bytes. This Debug SDK-27 input/AX result supplements the SDK-15.4 rendering fixture;
the original in-process manifest still records its unsupported AX baseline. Neither result claims
keyboard focus delivery, VoiceOver speech or compositor-level timing.

## Mars menu identity

Run strict SwiftLint and `./verify.sh fast`, then
`./verify.sh menu-identity-capture <marked-output-directory>` after creating
`.countdown-ui-capture-output` inside that destination. The focused mode restores an expired
isolated timer at launch, exercises the actual `NSStatusBarButton`, and checks bundled vector
PDF representations rather than accepting fallback symbols. It covers Mars with empty/nonempty
unfavorited lists, K1 Today/Tomorrow, custom emoji, timer finished/running/delete restoration,
clearing/deleting favorite and durable selection reload through a fresh Store (not process relaunch). Mars uses non-template Light/Dark PDFs; K1 remains template. The focused mode also checks live appearance-only refresh and visible stripe/body colors. Panel styling is independently
asserted against the explicit favorite: no favorite leaves all rows compact. Calendar month-strip
geometry must meet the leaf's top edge at full width in both themes, for compact and featured leaves.
Core/UI checks cover invalid/expired favorites, civil boundaries, Russian labels and
persistence invariants.

The 24 PNGs comprise 16 actual native status-button cache renders, six panel captures and two
AppKit renders of the bundled Light ICNS fallback. The real opening scenario checks the status
layer's quarter/half-turn presentation transforms over one 12-second cycle, panel/desktop
triggers, timer interruption without resume, automatic completion and another opening.
It asserts that the app's Dock content view stays unchanged throughout; production code no
longer installs or redraws any custom Dock content. If the host has Reduce Motion enabled,
the scenario instead verifies suppression without changing that global preference.
Deterministic UIChecks separately cover Reduce Motion, restart/stop, unrelated animation
preservation, full-circle matrices, linear phases and center stability across layer anchors.
Light/Dark is explicitly overridden only in the isolated application; user/global appearance
settings and production data are not changed. Static PNGs render a control's model state,
not a screen recording of wallpaper compositing or live animation. Numerical presentation-layer
samples establish movement but do not prove perceived smoothness or external physical clicks.
The unchanged timer animation has its existing regression checks. The copied manifest
records version/build and executable SHA-256; the successful result and tested `.app` are retained
with the images. External status clicks, Spaces and real menu wallpaper contrast retain the manual
shell boundary below; these captures do not claim to re-prove it.

`python3 scripts/generate_icons.py` regenerates editable SVGs, native vector PDFs and the complete
ICNS size set using system Swift/CoreGraphics and `iconutil`, without Python package dependencies.
`python3 scripts/generate_icons.py --menu-only` updates only the colored Mars menu SVG/PDF pair,
without regenerating AppIcon or invoking Swift/iconutil. The generator does not read installed
application data. Native PDF drawing supplies the antialiasing; there is no PNG threshold mask
in the shipped menu images.

## Branded application icon

`python3 scripts/generate_icons.py --app-only` regenerates the two branded SVGs, ten-size
Light ICNS fallback and Icon Composer glyph layers without changing any menu resources.
`python3 scripts/compile_app_icon.py --preview` requires full Xcode 26 or newer; it compiles
`Resources/AppIcon.icon` into committed `Resources/Assets.car`, checks Aqua/Dark icon stacks
and legacy MultiSized renditions, and exports Default/Dark source previews. Normal builds
copy the catalog and ICNS fallback. The Dock icon is always static and its system presentation
is never replaced by the opening effect. Verify metadata and resource hashes in the exact
tested bundle.

Keep source previews distinct from system resolution. Icon Composer PNGs render the source
document, not the compiled CAR. A standalone AppKit probe may load the actual app through
`NSWorkspace.icon(forFile:)` and `Bundle.image(forResource:)`, render under local appearances,
and inspect brand colors/geometry; a generic nonnil image is not acceptance. These APIs may
keep the current system icon style even when drawing with DarkAqua. Do not claim a forced
Dark Finder test from two identical Default renders. Check the CAR inventory and explicit
source appearances separately. Global settings and production data must not be changed for fixtures.

## Compact cards and notes

Run full lint and `./verify.sh fast`, then `./verify.sh compact-capture <marked-output-directory>`.
This focused isolated runtime seeds genuine 301/380 legacy JSON before load; it does not use
production notes. Core/UI checks cover 300/301, Unicode graphemes/newlines, other-field/subtask/primary
saves, unchanged legacy notes, successive shorter Saves, and expired/deleted identities. Native
checks exercise NSTextView insert/selection replacement, a local pasteboard, undo, provisional and over-limit
IME commit, focus into title/subtask and back, and actual native scroll geometry for empty/7+ lines.
They validate 51-point short/long headers and 28-point actions with synthetic weather, plus full-note
read/write, emoji-catalog and checklist siblings. PNGs include Light/Dark, Increase Contrast,
editor and scrolling text. Featured cases cover today weather/no-weather and long titles with −18°
in both themes, an adjacent full-date baseline and no empty separator or duplicate countdown forecast.
The same capture mode also checks Today/Tomorrow/Through 2 days in featured, short and long
cards across Light/Dark and weather ON/OFF, with twelve `relative-day-*` PNGs. Secondary relative
labels must follow the exact date on the metadata baseline. UI checks cover Russian day forms,
a saved event crossing civil midnights/year boundaries and leap-day Tomorrow. The menu-bar formatter independently uses Today/Tomorrow, then numeric day forms; the underlying Core countdown formatter is unchanged. These text/layout checks do not require repeating external note entry.
The focused XCUITests `testNewNoteOverflowAndNativeFocus` and its Cyrillic variant target actual
keyboard 299→300→301 retained input, Save disabling/re-enabling, title/note handoff and Undo in a NEW note. The 1.20.5 contract supersedes the prior input-rejection expectations. In the 2026-10-23
campaign the Cyrillic route passed under the current Russian input source, but the Latin route
sent a close-command path during XCTest text synthesis and was not accepted in that run. See the
[campaign report](qa/desktop-regression-2026-10-23.md). The focused 2026-10-24 preflight on
1.15.0/30 subsequently passed the Latin limit/focus/Undo route with the user's ABC input source;
[the protocol](images/v1.15.0/preflight-input-diagnostics.json) records that source and the absence
of a clipboard fallback. This closes that route for the exercised configuration, not every input
layout. Internal native calls do not prove physical IME keyboard delivery,
VoiceOver announcements, or external keyboard routing; record those separately when exercised.
The 2026-10-20 host returned `hasMarkedText=false` and a zero-length markedRange at UTF16-end
after accepted IME commit, both in NoteTextView and in an unmodified NSTextView baseline. This
differs from Apple's documented NSNotFound sentinel. Acceptance requires exact native/draft/expected
text equality, 300 graphemes, the correct caret, no active marked text, and the same empty range as
the native baseline; it does not rewrite product composition state to satisfy a sentinel assumption.
Role-specific geometry markers avoid stale shared-calendar frames after featured/secondary changes.

## Completed-subtask indicator

After full lint and `fast`, run `completed-subtasks-capture` in a marked output directory.
The focused runtime starts with an empty isolated store and uses synthetic events only. It checks
complete/partial/zero counts through existing checkbox actions, both disclosure states, removal
of the whole header when empty, and an unfinished addition clearing the indicator before and after manual collapse.
The event's identity/date/title and primary selection persist unchanged. Disclosure geometry and
hidden checkbox input guards reuse existing checks. Presentation regression covers 0/1/6/10 totals.
Sixteen native PNGs cover Light/Dark × complete/partial/zero × expanded/collapsed, empty in each
theme, plus both contrast overrides. The mode retains its tested app, manifest and native result
beside the PNGs for independent QA. This does not establish external keyboard or VoiceOver speech;
no new input route or accessibility control is introduced by the decorative symbol.

## Desktop window

### What's new release help

`UIChecks` runs `WhatsNewChecks.swift` against two fresh UUID defaults suites: unseen reads and
an unpresented owner do not consume the release; an explicit/idempotent mark survives owner and
defaults reopening; another release and another profile retain independent history. These tests
do not by themselves prove UI admission.

The focused native route `--ui-smoke-desktop --ui-smoke-whats-new` uses a fresh marked smoke
home and the real AppDelegate/controller: no background auto-opening, pending import/editor
deferral, first safe mini opening, hidden mini while help is front, retained timer deadline,
ordinary close, no automatic repeat, manual reopen, unchanged retained editor text/Cancel and
event bytes. It requires actual 430×560 content bounds to reject native hosting shrink/clipping,
checks re-admission on close and both Settings entries (including native desktop sheet dismissal
and retained mini Settings). Four captures cover Light/Dark × standard/Increase Contrast with Reduce Motion.
The source design gate pins `whatsnew.dismiss` to `auroraPrimaryAction`; a source pass alone is
not visual acceptance. External Escape/Return/menu interaction and cross-Space behavior need
separate external input; internal registry activation is not that evidence.

### Whole-window acceptance

Before implementing a native UI change, identify the normal entry point and how its shared views,
modifiers, input or window lifecycle can affect surrounding controls. Write the expected visible
state before the first interaction and after the relevant transition in the task notes. Include
selection, focus, enabled state, layout and hit targets only where the change can affect them.
For shared behavior, include each affected surface or identify the source that excludes it.
For a changed hit target, record the intended shape and the size for that kind of control and
surface. Use real pointer input at the center, at representative edges inside the intended shape,
and just outside it when that boundary matters. Derive the test points from the intended layout,
independently of the control's hit region or accessibility frame.

Exercise the relevant entry and transition on the current isolated build. Inspect the full window
before the first action and after the transition, including the surrounding controls identified
above. Use the smallest useful set of native screenshots or direct observations. Record the exact
build, starting state, observed outcome and any pending evidence. A render of an unordered or
inactive window cannot establish what its key window will focus. Use in-process checks without
global input where they reproduce the state. Coordinate desktop activation when the user is working.

When a defect escaped acceptance, identify whether the run missed the state, the assertion, or the
inspection. Retain a focused check that rejects the old behavior when practical, and review the
matching current-build evidence. Use the existing capture and QA routes. SwiftLint and `fast`
remain separate mechanical gates.

This follows OpenAI's approach of making the running UI and evidence directly inspectable and
turning observed failures into repeatable checks. See [Harness engineering](https://openai.com/index/harness-engineering/)
and [Testing Agent Skills Systematically with Evals](https://developers.openai.com/blog/eval-skills).

### Money journal

CoreChecks covers exact cents, civil-date buckets, conflicting writers and safe replacement.
The balance checks cover unset and zero, legacy journal bytes, cross-file conflicts, corrupt
checkpoints and signed limits. UIChecks exercises stale edits and deletions, recalculation across
the checkpoint date, adjustment, reopen and retry after a failed balance write. It also covers
chart scales and month selection and pagination in the PDF renderer.
`MoneyOperationSearchChecks` covers case-insensitive descriptions, exact minor units, unlabelled
and historical operations, localized number input, signed amounts and type filtering.

`./verify.sh money-capture` uses a fresh native profile and captures both surfaces. It checks the
unset mini-panel, edge clicks on the balance action in both windows, native amount focus,
invalid input, Escape, Save, shared accrual and an adjustment to zero. Space must reopen the
balance editor after cancellation in the desktop and in the mini-panel before and after setup.
The configured-balance scenarios also introduce a valid conflicting checkpoint, retry the
journal load, and check that Cancel preserves both the prior balance and keyboard access.
The adjustment pencil has a 44 × 44 pt hit target on both surfaces. At an extreme balance
the scenario checks the single-line amount and clicks the moved pencil at its edge. It also checks a click on
mini-panel trash, operation draft recovery, both handoff directions, report chooser cancel and
neighboring section selection. It checks the 960 × 640 content floor before capturing the minimum
desktop.
For the income accent, inspect `mini-money` and `desktop-money-today` in Light and Dark,
each with standard and increased contrast. The received totals and incoming row amount use
green ink, and the outgoing rows retain neutral amounts and their signs. The expense-only
mini capture shows the neutral zero received total.
The date-focus check starts with the AppKit date field focused, clicks a chart point and
verifies that the displayed date changes and the field releases focus. It refocuses the
field and checks keyboard editing before leaving it through the period selector.
The Today scenario checks the empty chart, expense-only and income-only lanes, and mixed
operations with exact signed amounts and a common scale. It exercises linked operation
highlights, verifies that chart browsing does not write the journal and inspects the chart
at the desktop minimum size. The dense Today scenario crosses the 12-operation boundary in both
directions, clears the prior chart selection, and exercises a 100-operation day with two exact
totals, counts and a compact card. The day inspector retains the editable list through its last
operation. Capture the compact chart at standard and minimum window sizes.
The longer income and expenses periods check both upper chart rows and their exact selected
amounts across daily and monthly views. The six-month map scenario checks the calendar
boundaries, a month-to-operation drill-down, and return to the selected period.
The desktop transaction map in the Money smoke exercises simultaneous expenses and income,
exact signed amounts, first-click handoff from the date field, month and day drill-down,
read-only daily name groups, return navigation, the minimum window, an empty scope and untouched
journal bytes. UIChecks covers normalization, group identities, exact sums and shares, and
regrouping after changes. The native name-map fixture checks each period, opposite types,
Today chart amounts, group rows and dates, press cancellation, search and return navigation,
a narrow unnamed group, a rename and cancellation and confirmation of the last deletion.
The full Money route also checks that prepending to a group replaces its former control ID.
The focused XCUITests `testMoneyNameMapSelectsOnlyMatchingRows`,
`testMoneyNameMapFullTitleAndKeyboardSelection` and
`testMoneyNameSelectionDoesNotReturnAfterJournalConflict` exercise pointer edges, order by
date, real editing, a mini-panel handoff, a long label with an actionable disclosure row,
keyboard selection and a conflicting journal followed by Retry and a same-name insertion.
The long-title test samples the row tint and tile outline on entry and exit and checks stable
frames before and after opening the group editor, pressing Escape and returning to the day list. Check both directions of
the row and tile highlight on the packaged preview after closing the sheet.
In the isolated preview check the segmented control, tile and disclosure row hit areas,
keyboard selection, and return to the day list on the full window. Check the full window before scrolling and after opening a day. The deterministic
geometry checks cover complete rectangular coverage, chronological columns and within-column
order, independent area proportions, heavily skewed and dense amounts.
Run only these scenarios on an existing native package through LaunchServices with
`--ui-smoke-desktop --ui-smoke-money-map` and a fresh, empty, marked smoke home.
Use `--ui-smoke-desktop --ui-smoke-money-periods` with another fresh, marked smoke home to
check the three-month boundary, fit of a month column in the horizontal All chart, the oldest
saved month-to-day drill-down on the map, and the History twelve-month cutoff at the minimum window size.
This run compares journal and balance bytes before and after browsing. Inspect the period
controls in both languages and appearances. Drag the horizontal scrollbar in the isolated
preview and open a month before returning to the overview.
During manual review, switch periods with the overview first at rest and then slightly scrolled
with the controls still visible. Record the viewport through slow and rapid changes. Distinguish
settling at the end of a shorter chart from an unexpected jump or rebound.
The period scenario also checks both cash-flow rows and the date axis at the desktop size floor.
It checks full, separated labels at the narrowest split on 30 days and in a monthly drill-down.
It clicks the edges of the first and last date labels, including with the native date editor focused.
It checks that release on a different date cancels the press and that pressing an arrow after a
label click continues from the displayed date.
It verifies native cash-flow and History scroll offsets through repeated switches and the fixed chart-mode
selector, stable multi-year History tick frames and single-line currency amounts in the narrow
inspector. Run it in both application languages. Inspect motion through normal clicks separately.
With the Money overview already scrolled down and the chart still visible, alternate actual
chart clicks between a populated and an empty day. The map must show each day without moving
the chart or resetting the overview's scroll position. Check both directions during relayout,
including a dense day with «Мелкие суммы» collapsed and expanded.
At the end of a long expanded list, switch days via the inspector arrows. For an empty day,
the stationary left viewport shows the empty message and an explicit collapse action.
Returning to the populated day restores the list at that offset. Collapsing explicitly removes
the reserved space and leaves the empty map in view.
Inspect the mosaic on a scrolled map and in day details. Verify that the two colors share a
filled rectangle and both types for a day or month occupy one region. Read the columns from
left to right and dates within each column from top to bottom. Check proportions within each
color and a period with only one type. In a mixed period, verify one title, both signed
amounts where they fit, one keyboard stop and one activation target for each date. Click each
colored part of the same region and check that both open the same date.
Drag a pressed date tile outside its hit area and release. Compare the resting, held and canceled
captures for the 99% press state, preserved date and absence of pointer-induced focus decoration.
Inspect signed labels, the legend and focus using the standard and
increased-contrast Light and Dark captures. For a palette override, use an isolated config
and check the desktop binding in both appearances.
In the isolated desktop preview, use Tab and Space to open a month and a day and use Return on
the back control. Focus moves to the map's return action after drill-down and back to a visible
date region on return. Verify actual pointer clicks on the smaller amounts title, chevron, the gap between
them and the trailing edge. Check the collapse label at the end of a long list. Open the disclosure
to inspect exact signed values by type and choose a date from a narrow region's row. In each
map scope, hover a small tile or date region and then its matching row, including the space
between the title and value. Check several adjacent pairs,
including an unlabeled tile without a click target. Confirm that the highlighted pair tracks the
pointer and clears on exit. Sweep across the map and list in both directions while watching for
flashes, jumping rows, or scroll movement. Repeat across both transaction types and after
resizing, drilling down, and switching sections. The narrow date-tile smoke check exercises
focus-driven highlighting. The mixed-date fixture delivers AppKit mouse movement over both
colors, through the disclosed row and out of the map for a regular date and a narrow shared
row. It checks matching highlights, selected date, settled frames, viewport and Money file bytes.
The focused Money XCUITest checks accessible values for a regular expense-only date and a
narrow expense-only date in the disclosure. Both include zero income alongside the exact
expense. The narrow date has one actionable disclosure row.
The History scenario selects months from both lines, verifies exact monthly and daily totals,
and checks 3-month, 6-month and all-history ranges. It checks empty and current months, returns
from Help, and verifies the day anchor when switching charts. It uses plot clicks and both arrow
keys to change months. Inspect selected markers, their guide and the daily summary in Light and
Dark. The minimum desktop scenario uses large amounts to verify row insets and separation
between date, spending and income cells. Use the full-window captures to check the fixed balance
header, chart, inspector, timer where present, and footer together. Inspect standard and increased
contrast independently. See Apple's [Layout](https://developer.apple.com/design/human-interface-guidelines/layout),
[Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) and
[Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) guidance.
The external desktop divider test hovers at both edges of the shared grip, checks the
system cursor outside it and drags across the three sections. The desktop native smoke
also checks split geometry and click routing around sheets.

The Money search scenario checks whole-journal results outside the selected chart period, date
order, scopes, empty results, clear and Help restoration, chart context and unchanged journal bytes.
Inspect the before and after full-window captures at 960 × 640 and the search results in Light,
Dark and Increase Contrast. The minimum right-pane scenario checks that long descriptions get the
available width with maximum English-formatted amounts. The external search test types and filters in the actual desktop,
cancels and saves an edit on a historical match, and checks focus and exact persisted identity.
The external historical handoff test checks that a dated request clears prior search and opens the
requested day, and that the mini-panel continues to show its usual daily list.

The Money XCUITests exercise ordinary keyboard and pointer input, persistent edits and the
system Save panel. The transaction-map scenario scrolls the overview, opens a month and day,
checks independent totals on a mixed date and restores the current day after clearing search. The chart
scenario edits the native date segment before the first plot click
and again after returning from the selected point. The first-click regression repeats day editing
and confirms a single click changes the day and subsequent arrow input leaves that day intact.
The History scenario switches both chart modes and ranges during search, then checks that clearing
reveals the current read-only month or editable day, including when moving between Today, 7 days,
30 days and the annual drill-down. The balance scenario checks setup, adjustment
and relaunch across both surfaces. A dated mini-panel handoff opens the matching editable daily
inspector, while History exposes static totals.
The report scenario verifies the destination is inside its isolated home
before choosing Save and checks the resulting PDF's text. The in-process scenario can
observe the chooser and cancel it. It leaves the remote system Save action to XCUITest.
The external Quit scenario holds the isolated journal directory lock during a confirmed
inline deletion. It checks that the app stays running until the deletion has been written,
then exits and preserves the other operation.

The external Money monkey scenarios use seeds 417 and 826. Each runs a fixed set of actions
in a seeded order across the mini-panel and desktop. They include accepted writes, invalid
input, canceled drafts and deletions, an exact deletion among equivalent rows, chart selection,
and reopening after process restart. At each checkpoint the test compares the full journal
against its independent model and events and records against their original bytes.

```sh
./run-xcui-tests.sh \
  -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testMoneyMonkeySeed417 \
  -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testMoneyMonkeySeed826
```

### First steps and contextual help

`UIChecks` exercises profile classification, current-release suppression, saving and reopening
onboarding preferences, manual replay, and hints scoped to the relevant surface and item. These
checks do not attempt to show a native window.

`./verify.sh onboarding` builds and launches the current bundle through LaunchServices in three
separate marked homes using background launch. Each fixture checks that startup itself shows no
panel, desktop, launch guide or release notes. A first mini-panel starts through the native panel
opening action. A first desktop starts through the real reopen delegate method. The guide is
exercised if the status item has a viable WindowServer anchor; otherwise the test verifies the native
desktop fallback. Before any controls are used, both first-open captures require neutral footer
Help buttons. The first mini-panel also asserts a 30-minute selection and no focused timer preset.
Cancel returns focus once to its choice and restores the previous section without saving. The
scenario switches away and back to check that a delivered request is cleared. Saving a real
countdown or an undated record with a task retires the shared welcome. The favorite and first
checklist actions retire their own hints. The established fixture loads event data from disk, admits
the once-per-release news, finds topics by text in native help, restores the topic after Cancel,
and posts native mouse events into the trailing space of a Help topic. It verifies the native
action button's hit target outside its title and activates it through AppKit. Both checks run in
the mini-panel and main window. The timer route checks focus on the selected preset during the
lesson, clears it when Help or Settings opens, the hint is dismissed or First Steps is replayed,
and preserves the running deadline and desktop query and selection across a switch. After a guided timer is deleted, reopening the mini-panel
retains the duration without reviving its focus request. It covers matching and nonmatching guided saves in
both collections and a rejected panel presentation that retains the source window and Help
context. Opening and closing Settings after that refusal must leave the timer action without an
editor-return focus request.
Capture mode retains the tested bundle, results, per-profile manifests, and Light/Dark renders for
all three profiles. This includes the two welcomes, favorite and checklist hints, and the timer
lesson from the established profile. It also captures the guide when that scenario presents it.
Both fresh profiles verify that cancelling the Money choice restores the choice and its focus.
The Help acceptance run also replays this lesson in Money and saves through the ordinary editor.
Inspect the full mini-panel welcome in both
appearances, including the timer strip above it. The capture and preset focus assertion provide
separate visual and state evidence.

Keep the distinction between a simulated explicit reopen and the system actually delivering one.
Manual native evidence is needed for a physical click on a visible Mars item, the guide on the
first confirmed Finder/LaunchServices reopen, an unavailable menu item anchor, Space switching,
and system keyboard or VoiceOver interaction. Observe actual first-time users to assess
discoverability. Test data, timer, and defaults remain within their marked profiles.

#### Help acceptance pilot

The tracked expectations include a click in the empty trailing area opening a topic with a
neutral header, expanded answers and action buttons sharing a leading edge, and a tinted surface
on a topic focused through keyboard input.
`./verify.sh onboarding-help-capture <marked-output-directory>` uses one empty profile and runs
the same help actions in the mini-panel and in a narrow desktop window. The click is computed
from the column's independent trailing edge and must fall beyond the title. The fast suite
checks that this geometry rejects both a title-sized target and a row that stops short of the
column edge. In the live windows the pilot posts pointer events on Help topic headers, checks
expanded state, and compares actual answer and button frames. For a native answer button it
validates a point outside its title in both the hosting hierarchy and the native button using AppKit
hit testing, then calls the native control's action through AppKit. The manifest records these two routes separately. Confirm a physical click on
the action button in each surface when changing that interaction. The pilot verifies
AppKit first-responder identity after canceling an editor launched from a Help answer. On macOS 14
and later it uses in-process keyboard events to check that a focused topic opens once on plain
Space and ignores Shift-Space, Option-Return and a repeated Space. It also posts Escape and
Space in each window to verify visible footer focus on keyboard
return and activation of the focused button. The evidence includes Light/Dark renders with
neutral topics after a pointer click, a tinted topic after keyboard activation, several open
answers and search focus, the action focused after Cancel, and the footer after Escape. The
next pointer click on the keyboard-highlighted topic must clear the tint.
The Money cases check contextual topic order, expense and PDF searches, Cancel back to
the original section and native action button, and a chart click with Help open at 960 × 640.
The restored day details must show the new selection while the period and chart width remain
consistent with the split.

The command records the executable SHA-256 and reports its automation result separately from
visual acceptance. Review the PNGs for the recorded executable for clipping, one leading edge,
and visible focus tint without an accent border on the reported target in each window. The manifest reports
`pending review` until that visual check is performed, and a successful command is not a visual sign-off.

With `--offscreen`, the pilot checks answer alignment in the production Help view at 390-pt
mini-panel and 321-pt narrow-inspector widths, verifies all three answers fit in the capture, and
retains Light/Dark renders. The windows are
never ordered or activated. This option leaves live mouse input, keyboard focus and visual sign-off
explicitly pending. The output directory requires the existing `.countdown-ui-capture-output` marker.

### Drag and paste material intake

`UIChecks` includes `MaterialIntakeChecks.swift`: native NSItemProvider decoding priority,
exact receiving identity, local copy/original byte comparison, durable additions across ordinary
edits, full UTF-8 text round-trip (1000 lines, emoji, blank lines, trailing newline), text draft
Cancel/late-write rejection, file/link capacity rejection, failed mixed imports, failed persistence
cleanup and civil-day expiry. A deliberately delayed provider checks admission locking, duplicate
rejection, cancellation, the response deadline and late results not clearing a newer reservation.
The same Store API checks
that scheduling reserves its operation synchronously before creating its task.

`ImageMaterialIntakeChecks.swift` additionally exercises PNG data/file representations, exact
encoded bytes, temporary-file lifetime and cleanup, original-file preservation, file-URL priority,
unsupported-format errors, durable copies after staging removal, draft Cancel, whole-batch rejection
at 14 + 2 attachments, and a cancelled delayed image provider. These use actual NSItemProvider APIs;
they do not prove SwiftUI's negotiation with an external source or the system screenshot thumbnail.
The delayed late-success/late-error cases also protect exactly-once continuation completion:
provider Progress cancellation can be followed by another source completion.

External acceptance for image intake must drag a fresh floating screenshot thumbnail onto desktop
details, an unselected desktop card, a mini-panel event after status-icon hover, and the editor of an
isolated app. Check one attachment per drop, usable preview, Save/Cancel, and no mutation of another
event. Also drag an existing named PNG from Finder and check its filename and original encoded bytes:
provider-level file-URL priority alone cannot establish which representation SwiftUI exposes.

On 2026-10-30 the Product Owner confirmed real floating-thumbnail intake in the isolated native
desktop tester. Inspection found eight owned PNG files across two test events, with matching
metadata sizes, nonzero dimensions and valid CRCs for every PNG chunk. This is manual source
acceptance paired with filesystem evidence; it does not assert every desktop/mini/editor drop
target was individually observed. The attempted exact-thumbnail XCUITest stopped before dragging:
the system exposed screencaptureui as a disabled application without accessible thumbnail windows.
That exploratory probe was excluded from the regression suite rather than retained as a flaky driver.

The focused native route `--ui-smoke-desktop --ui-smoke-material-intake` uses a fresh marked
smoke home. It checks persisted file/link content and both surfaces' absence of `materials.undo`
and `materials.status`, unchanged footer position, 390×600 mini dimensions and existing collapsed
sections. Its composer captures are isolated native component fixtures, not external-input proof.

Native desktop regression still covers the single sheet, inactive parent, editor ownership and
mini/desktop sibling behaviour. A native host registered for drop/context menu may return the inert
NSHostingView from hitTest while a sheet is attached; the oracle accepts only nil or that root,
rejects any divider/control hit and additionally requires background actions to be disabled.
This does not substitute a view hitTest query for a real outside click.

Focused external cases are `testFinderFileDropTargetsUnselectedEventAndPersists`,
`testFinderImageDropPreservesFilenameAndBytes` and `testSafariLinkDropCreatesOnlyWebLink`.
They use their own marked test home, synthetic source file and local HTML link; they do not use
production events. The original file/link cases built on 2026-10-28, but that runtime attempt
stopped before execution because system automation mode timed out. On 2026-10-30 the focused
Finder PNG case passed 1/1: actual external drag to an unselected event, original filename and
byte comparison, and persistence across app restart. That run used a temporary Xcode project copy
registering the pre-existing DesktopSheetTerminationPolicy.swift missing from the checked-in
project; application sources were unchanged by the workaround. It does not establish screenshot
thumbnail negotiation or the other source applications. Compilation alone is never interaction proof.

Actual cross-app drags, status hover/cancel, source-app representations and ordinary Paste routing
require external input or explicit manual acceptance on an isolated tester. Never infer them from
provider unit tests. [Current evidence and limitations](images/v1.18.1/material-intake-unreleased/PROVENANCE.md).

### Event link evidence

`EventLinkChecks.swift` covers accepted HTTP/HTTPS including Unicode, rejected other schemes,
missing hosts/embedded whitespace/credentials, trim, domain fallback, 0/10/11 limits, duplicate
identities, legacy omission and malformed present JSON. Repository checks assert unchanged disk
bytes after invalid saves and stale revision rejection. `EventLinkWorkflowChecks.swift` covers
editor draft/Cancel/Save/reload, stale owner/value rejection, browser failure through an injected
opener and failed persistence retaining durable data plus the draft. These checks do not launch
an actual external browser.

`./verify.sh desktop-capture <marked-directory>` includes link layout coverage in the existing
desktop runtime: domain fallback, shared desktop/mini rendering, invalid-address inline error,
Save gating and unchanged JSON after Cancel. Mini-panel checks cover the collapsed default,
heading/count horizontal alignment, repeated disclosure, hidden-row removal from the registered
interactive hierarchy, unchanged event bytes and retained state on ordinary hide/show. Desktop checks cover zero/positive link indicators in favorite/grid/feed,
coexistence with checklist/files and containment in the existing summary host. Detail checks
assert trailing counts and value/symbol alignment for tasks, attachments and links. Twelve
`desktop-links-*`, `desktop-material-headings-*`, `editor-links-error-*`, `mini-links-*` and
`mini-links-collapsed-*` captures use
isolated Light/Dark windows. For an already built bundle, launch it
through LaunchServices with `--ui-smoke-desktop --ui-smoke-event-links` and a fresh marked smoke
home to run this scope alone; preserve executable SHA256, manifest, logs and source provenance.
Native field insertion is in-process evidence, not physical keyboard input. Do not infer reliable
reopen/Save delivery from this registry: diagnostic attempts observed retained/stale editor controls
and completion callbacks despite successful disk writes. Ordinary interactions below are the
acceptance authority for those transitions; no production lifecycle assertion was relaxed.

External case `testEventLinksEditorSaveCancelValidationAndRelaunch` uses ordinary Add/trash and
native text entry in the mini-panel: Save gating, durable address, Cancel, actual relaunch and
removing the last link. `testDesktopEventLinkCancelReopenAndSave` separately exercises desktop
name editing, Cancel/reopen with original text and Save with durable changed text.
`testMiniLinksDisclosureAtZeroOneAndTenPreservesData` checks 0/1/10 saved links, collapsed row
absence, ordinary header and trailing-count clicks, expand/collapse reversal and unchanged JSON.
`testMiniEventDeletesNewLinkImmediatelyAfterAdding` and
`testDesktopRecordDeletesNewLinkImmediatelyAfterAdding` click Add and then trash on the new
draft row without editing or deliberately moving focus out of the address field. They verify process
survival, row removal, Save availability and unchanged bytes before Save. The mini-panel fixture
saves with no links. The desktop record checks that the saved neighbor survives, then edits its
address and verifies the stored link identity, name and new address. Select these cases for changes
to link-row removal or text-field focus in the shared editor.
Record these
runs independently, not as a combined all-green suite. Actual browser-page content, macOS 13 and
VoiceOver require their own evidence. The 2026-10-27 manual handoff launched Safari but browser
inspection was stopped by the computer-use URL policy; page content was not certified.

Build provenance matters for visual review: Xcode's current SDK-27 Debug bundle adopts different
system control styling than the SwiftPM build. `vtool -show-build` observed SDK 27.0 versus 13.0
for the reviewed Debug and ordinary Release executables. Use the ordinary `build.sh` path with
the project's SDKROOT for current-product screenshots; do not treat Debug styling as a requested
redesign. Apple documents automatic native-control changes on a new-Xcode rebuild in
[Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass).

The final 2026-10-27 closure passed the complete native desktop campaign **28/28** and a single
fresh external links campaign **3/3** (113.760 seconds). Before the final ABC run, a separate
Russian-layout attempt delivered punctuation instead of Latin address letters and failed 1/3;
that attempt is retained separately. CoreChecks/UIChecks additionally reject removed and expired
link clicks before the cached rendering day refreshes. The native summary sequence now asserts
value-before-symbol ordering and a shared trailing icon column for tasks/files/links.

The prior 15-scenario stop was a test-registration defect: a dynamically replaced desktop event
control used the appearance/change callback registration path and was missing/unusable in the
registry despite a saved visible favorite. Desktop event controls now use the existing native
representable registration path, which refreshes identity, action and enabled state coherently.
No product persistence/lifecycle assertions were skipped. See
[completion evidence](images/v1.18.1/event-links-unreleased/completion/PROVENANCE.md).

### Attachment evidence

#### Attachment shelf, desktop reader and mini Quick Look

After strict SwiftLint and `fast`, run `./verify.sh attachments` or
`./verify.sh attachments-capture <marked-output-directory>`. This uses the existing isolated
desktop runtime with an additional attachment selector, not another application-state owner.
The desktop regression route remains required for the compact detail composition and shared
window/editor behavior. When reusing an already built test bundle, preserve its executable hash,
separate marked test homes, full launch arguments, result files and stall diagnostics.

`AttachmentPreviewChecks.swift` exercises the actual transient session through controlled URL
continuations, same-ID close/reopen, stale completion, missing/non-file URL, external-action
deduplication/cancellation, independent surfaces and four reproducible seeds of 180 commands.
It checks that a confirmed missing copy releases the current renderer URL, a late result cannot
clear another selection, and a system launch failure preserves the readable copy.
It checks identity/origin against an independent expected-ID oracle after each command and
compares file bytes plus canonical file inventory. `AttachmentThumbnailChecks.swift` also
requires a genuinely larger shelf raster and enforces the bounded pixel budget.

The focused native route covers saved shelves at 0/1/3/4/6/15, two/three columns, fixed canvas
and caption geometry, the mini threshold above three, and saved order. It scrolls the viewport
before asserting lazy cells and uses one window coordinate system for containment. Desktop
assertions use the retained window rather than an attachment-sheet frame. Check both tile and
Show All entry, sidebar filename filtering and clearing, selecting a search result, full saved-order
navigation, hiding/showing the list, and return to the same selected card. Cover a real
multi-page PDF, large or detailed still image, and long plain text with a known repeated phrase.
Require native document content, zoom and PDF page position, image 100%, and text
size/search/selection behavior where the route can observe them. Fit-width coverage measures the
widest page in a mixed-width document and a page fitting below 10%. A small, high-page-count
PDF exercises the Quick Look admission route. An image that fits below 10% checks that one zoom-in
step can be reversed. A short panorama between two tall pages exercises both directions of actual
native scrolling at fitted and manual zoom, plus active-page preservation during zoom and resize.
A wide viewport reproduces the recorded mixed-width document geometry. The background run sends
precise wheel events in both directions and checks scale, viewport movement and page indicators
during input and after it stops. It verifies direct and momentum phase encoding separately. AppKit
enters a tracking loop for phased delivery in an unordered window, so the background run sends
unphased events to the scroll view. A physical trackpad drag and its inertia remain separate
acceptance cases. The image check drives the native scroll view along both axes at 100% scale.
An editable AcroForm fixture exercises PDFKit's native accessibility action on a checkbox and an
attempt to set a text field on a later page. The reader shows the fields and rejects edits.
Reopening preserves both original values and the file bytes.

The mini-panel continues to exercise the bounded list, retained query and scroll, and embedded
Quick Look. Check explicit unavailable state, navigation boundaries, selected-file removal,
owner deletion, hidden Quick Look renderer release/recreation, file-tree bytes and originals.
The desktop route also removes an already open copy, requests external opening, checks the
unavailable state, and restores the file to verify recovery when selected again.
A separate hosted desktop root with an injected clock exercises expiry while the reader is open
and durable cleanup with a surviving event. The system clock stays unchanged.

The desktop and mini attachment XCUITest cases deliver ordinary clicks and Escape to the real UI.
The desktop cases cover direct selection while the reader remains open, return to the underlying
card, focus-sensitive navigation, and the TXT search keyboard route. The mini case covers Back and
unmodified Left/Right.
Use the actual external run to assess key delivery; internal smoke invokes registered actions.

The background capture command launches the same release build with a marked profile and an
unshown native window. It can render the document in-process and check reader controls and layout
without activating the app. It does not cover physical input, native window activation, or the
provider-backed Quick Look viewport. The PDFKit page tiles are absent from the cached window
image. A native print from the mounted PDF view records its fitted text separately. Keep the
result and manifest with current captures and distinguish the PDF print from a window screenshot.
The background route also delivers an AppKit Command-F event carrying the Russian layout's normal
character and its Command-translated character, without switching the system input source.
Desktop forecast geometry requires date and forecast to share a row without a middle dot,
including available, missing and disabled forecast states.

Quick Look's public host API has no content-ready/error callback: `native-preview-requested`
means a validated local URL is bound to a live renderer, not that every provider has rendered
its content. Inspect real screen captures of photo/PDF/movie content if cacheDisplay omits
service-backed pixels. `autostarts == false` and release of the old renderer's preview item
prove the resource/configuration boundary; actual manually started playback, third-party preview
extensions, VoiceOver and real app/Space switching need separately identified evidence.

CoreChecks exercises isolated file-copy ownership, backward-compatible metadata, Save/Cancel,
failed/superseded writes, active import pins, restart cleanup, expiry/deletion and symlink/path
boundaries. UIChecks adds Store draft lifetimes, partial import failures, failed Save retry,
durable expiry cleanup and refusal to bypass attachment persistence with a fake writer.
All source files, copies and preferences in these checks are temporary fixtures.

#### Native sheets, shared editor previews and favorite metadata — contract and historical 1.16.0 acceptance

Desktop Settings and create/edit attach through the same native SwiftUI sheet mechanism. Verify
native attachment, usable Settings/editor bounds, close/reopen and native dismissal completion.
Settings keeps its cross and Escape paths. A physical click outside Settings must dismiss once
while consuming the click; interior clicks keep it open. Editor outside clicks, Escape and parent
close preserve its draft until Save/Cancel. Route/editor guards last until native `onDismiss`.
The 1.16.0 evidence below also covers the former attachment sheet.

Diagnostic Save must be a nested native panel under Settings. During export, cross, Escape and
parent clicks must leave both Settings and its nested Save panel intact. Cancel/reopen must
release the export guard without changing event JSON or saved files. Native lifecycle checks
and settled screenshots do not establish physical parent clicks or compositor animation quality;
record those using an external or human interaction with its exact origin and executable.

The shared editor must show fixed 36-point preview areas after import before Save and after
reopening saved files on both surfaces. Cover photos, first-page PDF, static movie frames and at
least one provider-supported nonmedia format; a provider failure or missing preview must keep the
type fallback and usable edit actions. Every format must reach the best-effort native request,
without an image/movie whitelist. Focused Core/Store checks must protect exact draft identity,
metadata and lifetime, rejecting cancelled drafts, foreign draft files and forged metadata.
Cancel must preserve event bytes and release imported files through existing cleanup ownership.

The featured favorite's date and eligible forecast share a full-width row below title/calendar
identity. Check narrow/wide panes with pending/loaded/missing/off forecasts and unchanged selection,
divider and data. Ordinary collection-grid metadata retains its composition; current compact
details use the inline date/forecast contract in the attachment-shelf section above.
The exact `5f88a554429be8ff9aae44036ef377cd9623c7a0cd4c439eee3ab1745f716254` candidate passed
native desktop **27/27** in **52.034 seconds**, exit 0, unchanged executable and no main-thread
stall or launcher timeout. Final strict lint is **0/71**; final CoreChecks/UIChecks passed exit 0.
[Historical 1.16.0 provenance](images/v1.16.0/native-sheets/PROVENANCE.md) records 42 selected images from
110 native PNGs, exact source-manifest hash, retained failed attempts and evidence limits.
PNG/PDF/movie/TXT previews reached ready and corrupt input retained fallback in 36-point editor
areas; both mini editor themes show the files in their actual viewport. This desktop route
includes focused shared mini/editor scenarios, not a separate full mini/editor suite.
[Physical platform-probe evidence](images/v1.16.0/native-sheets/platform-probe.json) records
three consumed parent clicks and two protected-editor clicks on its separately identified
probe executable. It establishes routing on the observed runtime, not full external production
acceptance or perceived compositor fluency.

#### Desktop polish and mini disclosure — historical acceptance

The exact `69c29794d6607bc6b2a6dcae316fadfe49ceca34192061b2ce91c62e09493d2a` candidate
passed native desktop **27/27** in **55.659 seconds**, exit 0, unchanged executable hashes,
without main-thread stall or launcher timeout. Strict SwiftLint reports **0/70** and final
CoreChecks/UIChecks passed with exit 0. [Combined acceptance](images/v1.16.0/desktop-polish/acceptance.json)
keeps exact-bundle checks and reused evidence separate. [Historical provenance](images/v1.16.0/desktop-polish/PROVENANCE.md)
records 54 selected/124 full native PNGs, actual observation times, retained failed attempts
and corrected live-frame/settled-scroll driver criteria. This desktop route includes changed
shared mini attachment scenarios, not a new full mini/editor suite.

The accepted change removes saved-section editor links from populated and empty desktop
details: `Изменить список…`, `Добавить подзадачи…`, `Добавить заметку` and attachment
add/change. The header pencil must still open the shared editor with the full current event.
Focused native checks must cover populated and empty note/subtask states, no secondary entry
buttons, retained direct checkbox/file/All actions and unchanged saved event/file bytes after
Cancel. Capture populated/empty details in Light/Dark with isolated data. The shared compact
attachment component must remain free of add/change controls. Prior exact-bundle evidence below
remains explicitly historical rather than a result for the current executable.

For the historical custom Settings/files motion, the former acceptance covered opening and closing, repeated dismissal,
background input protection during closing, owner removal and Reduce Motion. That custom
overlay has been replaced by the shared native sheet. Its 200 ms timing was never evidence of
the system sheet's exact timing; settled captures alone do not prove compositor motion.
In the accepted run, requested opening offsets 0/70/260 ms were observed around 263/500/891 ms
for Settings and 331/625/1028 ms for files because cache rendering is synchronous. These samples
prove modal guards/endpoints/partial renders, not compositor fluency during the first 200 ms.
The strict long-feed viewport check waits for its final 683-point row width and three stable
document-extent observations before scrolling; it does not change application auto-scroll.

For ordinary feed layout, verify top-aligned calendar/title, upper-right remaining-time, exact
date plus forecast on the same line, and horizontal checklist/attachment summaries. Exercise
short/long titles, no/one/both summaries, narrow/wide panes and pending/loaded/missing/off
forecasts, with unchanged event ordering, selection, divider and data. Grid/favorite/detail
geometry was outside that historical redesign. The current favorite metadata follow-up is covered above.

#### Attachment overlay and mini navigation — historical acceptance

The exact `5836d97009081e079e3414f66359d602d4bad58624fd76413d7496e4448ed001`
candidate passed strict SwiftLint (0 violations in 70 files), CoreChecks/UIChecks,
native desktop 27/27 and mini 23/23 on 2026-10-25. The desktop route includes both library
surfaces, header/footer semantics, close/reopen, backdrop/pane input boundaries, retained
selection/divider, owner-removal cleanup and search states. Both native routes exited 0
with unchanged executable hashes and no main-thread stall. The
[overlay capture provenance](images/v1.16.0/attachment-overlay/PROVENANCE.md) identifies 17 new
isolated native PNGs and the exact signed-artifact audit. The separate
[external CUA receipt](images/v1.16.0/attachment-overlay/external-acceptance.json) establishes
inside-click retention, outside pointer dismissal over a different card without changing selection,
Escape from focused search, cross dismissal and mini Back/search/clear on an isolated probe
with byte-identical unsigned executable. Numeric search was entered under the English layout;
Russian filename matching is native-regression evidence. This is not full VoiceOver, first-install
or default-app-opening acceptance. The [combined receipt](images/v1.16.0/attachment-overlay/acceptance.json)
keeps these scopes separate.

#### Priority, 15-file limit and searchable libraries — historical 1.16.0 acceptance

The accepted follow-up passed fresh exact-bundle checks on 2026-10-24/25: strict SwiftLint
(0 violations in 70 files), CoreChecks/UIChecks, native desktop 27/27, mini 23/23 and editor 5/5.
[Priority/limit capture provenance](images/v1.16.0/priority-limit/PROVENANCE.md) identifies that
executable, 39 selected native PNGs and retained earlier failures. These results predate the
subsequent desktop attachment overlay change; they do not certify its dismissal behavior.
Previous RC2 results below and under `images/v1.16.0/` also remain historical evidence.

Core/Store checks must cover the 15-file limit at Save and native-picker admission: Add at
15 is unavailable, draft removal to 14 admits one new identity before Save, and a selected
batch larger than remaining capacity is rejected before any copy. Assert unchanged prior
draft/metadata/file tree for that count rejection. Keep separate I/O-failure checks that
retain earlier successful imports. Legacy collections above 15 must load without truncation
or a read error, preserve existing identities on unrelated edits and Cancel, allow removal,
and block new identities until the current draft is below 15.

The historical follow-up used the focused native `verifyAttachmentThumbnails`,
`verifyAttachmentLibrary` and `verifyRemovedDesktopLibraryOwner` scenarios for the matrix below.
Its first-four row summaries describe that accepted 1.16.0 layout. Current two/three-column
shelves, three-file mini threshold and quick-preview acceptance are documented in the
attachment-shelf section above; the 15-file storage/editor invariants remain unchanged.

The historical matrix covered:

- relative note → `Подзадачи` → `Вложения` placement in desktop details, mini cards and editor;
  consistent heading height/primary appearance and absence of the old desktop checklist label;
- stable horizontal mini attachment heading/count geometry across expanded and collapsed states,
  including a rotating disclosure chevron without a symbol-width jump;
- no saved attachment block at zero, with editor Add still available; 0/3/4/15-file cases,
  first-four summaries, 44-point desktop and 36-point mini static previews/fallbacks;
- a separate bounded read-only desktop native sheet and internal mini screen with Back, filename
  search with one match/no results/clear, and returning to the same event without changing tasks
  or event bytes; deletion/expiry of the owner closes its library on both surfaces, while hidden
  parent content cannot receive input or remain exposed to accessibility;
- desktop header `Вложение` at left and a cross at right, without Back/count; close/reopen by
  cross, Escape and backdrop, with unchanged selected event/divider and no underlying activation;
  clicks on the pane's empty interior leave it open; the native sheet is attached to the retained desktop window;
- no duplicate header count in either surface; `Файлов: N` for an empty or whitespace-only query,
  `Найдено: X из N` for a nonempty query, including zero matches; mini keeps `Вложения` and a
  plain left-chevron `Назад` control matching Settings, with its accessible Back label;
- 36-point shared editor previews before Save and after reopening, including native-preview
  success and fallback without changing import/edit/Cancel behavior;
- the editor's counter for the active limit, visible reason for disabled Add, re-enable after
  removal below the limit, and
  Cancel preserving the saved collection; expiry explanations only in editor/delete confirmation.

Inspect Light/Dark library/all/search/empty, editor limit/order and mixed-type alignment renders.
Native dimensions and actions do not certify physical file selection, external default-app
opening or large-copy cancellation. Reuse earlier evidence only for unchanged routes, with its
source hash and remaining limitations explicitly distinguished from fresh follow-up acceptance.

The desktop runtime imports synthetic files through the real Store/repository boundary, then
checks shared desktop/mini-panel rows, editor removal with Cancel and Save, deletion of the
correct owned copies and preservation of originals. It captures both surfaces in Light/Dark.
These in-process actions do not certify physical file selection or another application's file
opening. `testAttachmentsNativePickerSaveCancelAndSharedSurfaces` separately targets the real
native open sheet, Cancel/reopen, ordinary typed file selection and shared saved-file UI; record
its actual result and input-source limits before claiming external acceptance. The external
opener, large-video performance and interruptions during filesystem copying need their own
relevant evidence; generic byte-copy checks do not prove playback or every document editor.

On 2026-10-24 the focused external scenario passed **1/1** on the user's English input source:
native picker Cancel/reopen, exact typed file path, imported copy plus editor Cancel, repeat
import plus Save, shared desktop/mini-panel file rows, removal Cancel then Save, and unchanged
original bytes. The [working-source evidence](images/v1.15.0/attachments-header-unreleased/PROVENANCE.md)
also records native desktop **24/24**, mini-panel **23/23**, editor **5/5**, collapse **2/2** and
three continuity runs **8/8** each. Earlier Russian-layout and driver/identifier failures remain
recorded as failed runs; the successful route is not certification of every input layout.

The subsequent [attachment-indicator follow-up](images/v1.15.0/attachment-indicators-unreleased/PROVENANCE.md)
passed focused native desktop **25/25**, strict lint and CoreChecks/UIChecks. Its minimum-pane
fixtures cover ordinary and favorite cards with/without files in collection/feed, attachment-only
cards, coexistence with ten subtasks, the rendered count changing 2 → 1 after Save, no compact
edit-action and the retained desktop action. Counts use native smoke registration; favorite
fixtures are set through Store and their actual card compositions are inspected in Light/Dark
renders. The previous external picker and broad mini/editor evidence is reused for unchanged
file/editor paths, not represented as a new external run for this visual-only refinement.

### Existing desktop checks

Run full SwiftLint and `./verify.sh fast` before the focused `./verify.sh desktop` runtime.
UIChecks adds deterministic desktop collection/feed presentation coverage: shared event ordering
and invalidation after edits, favorite changes and midnight, active-day filtering,
stable equal-date ordering, trimmed case-insensitive title/note/subtask/material search, favorite pinning without a favorite-only filter,
no substitute favorite for nil/invalid/expired IDs, visible selection reconciliation and
one-third/320-point pane constraints. Editor-session checks exercise exclusive panel/desktop
admission, repeated requests, wrong-owner cleanup, compatibility setters and updater postponement,
once-only resumption and termination rechecking with either editor owner.

Subtask-search checks cover active/completed and retained/expired events, multiple matches without
duplicate events, equal-date ordering, empty/cleared queries, Unicode and canonical equivalence,
match-centered fragments and first-match checklist order. Attributed-text checks require unchanged
characters with only foreground color and no font/kern/tracking attributes.
The focused `--ui-smoke-desktop --ui-smoke-subtask-search` route mounts an isolated synthetic search
fixture using the same marked test home and current-source build as the desktop route below.
It addresses that window's native field editor directly, compares detail identity/note/checklist/checkbox frames before and
after highlighting, exercises grid/feed, completed retained matches, ten-task context and
completion without losing a matching event, then checks clear/empty results and saved-byte
preservation. Captures include collection/feed/completed/empty, favorite and long-text context
in Light and Graphite Dark, plus both Increase Contrast appearances for the feed.
The fixture uses an injected 17 November 2026 civil date and in-process input/rendering.
It does not require foreground-app activation and does not certify physical keyboard delivery.
The same route checks material-only results through the native search field: a copied filename in
collection, link name and address in feed, a single snippet with the matching event's details,
and restoration after clearing. UIChecks also covers unnamed links, retained and expired events,
multiple material hits in one event, and an existing subtask match taking priority in the snippet.
It checks that LF, CRLF and Unicode line separators in saved filenames are flattened for the
one-line fragment, that flattening cannot create extra highlighted matches, and that a long address
provides the exact matching text for a narrow card.

The focused `--ui-smoke-desktop --ui-smoke-desktop-title-alignment` route uses two
ordinary grid cards with unequal wrapped lines on an isolated profile. It inspects
the rendered start of each line before and during color-only search highlighting.

`./verify.sh desktop` uses `--ui-smoke-desktop` with the ordinary isolated home, event file,
defaults and diagnostics boundaries. It seeds synthetic events, checklists and forecasts only.
Unlike general smoke/XCUITest modes, focused desktop smoke enables production shell lifecycle
callbacks. After native readiness, status-panel and compact-panel visibility must remain stable
through 500 ms of event processing, catching delayed activation/deactivation rather than accepting
a transient visible frame. Five consecutive compact-mode round trips check the active window,
retained desktop hierarchy, search, selection and timer deadline. The scenario also checks the
restored divider and verifies that a changed mini-panel draft survives opening the desktop.
The focused native scenarios exercise the retained desktop SwiftUI hierarchy in collection/feed,
shared checklist/favorite propagation between desktop and panel, no-favorite presentation,
pane geometry at minimum and larger window sizes, desktop editor Save/Cancel and durable JSON,
parent-window close veto with a draft, reverse panel-editor exclusion, settings/weather OFF,
retained desktop close/reopen, the shared timer and removed selection. This route does not
rerun the general panel regression suite; use existing focused panel checks when their shared
implementation changes.

The focused `--ui-smoke-desktop --ui-smoke-desktop-note` route uses an empty marked test home
with a multiline note and six subtasks. AppKit mouse events select part of the displayed note
and click the pencil before input in the native note field. Ten Save/Cancel cycles cover search,
focus handoff, width and mode changes and a subtask reorder. After each close the test samples
rendered text pixels below the heading and compares the stored text and task order.
It reproduces the blank note body while preserving saved bytes on the pre-fix build.
These in-process captures exclude physical input and compositor presentation.
See [fix verification](images/v1.25.0/desktop-note-visibility-unreleased/PROVENANCE.md).

Desktop-only refinement checks cover emoji/date metadata in browser/details, the absence of
the redundant favorite-only control and desktop timer controls, shared running/finished timer
continuity and the unchanged mini-panel timer spacer. A separate native desktop fixture holds a persistence write with a
continuation: it observes enabled controls and stable frames during that write, captures before/held
renders, accepts rapid checklist actions, then opens an editor from the latest saved snapshot.
The fixture also exercises queued-editor close/compact vetoes, external editor pause/resume and
failed-save rollback with explicit cancellation of queued follow-ups. These are bounded native
observations of the reported transient, not proof about every frame or all external interactions.

A separate synthetic monthly-browsing fixture checks ordered month/year headings, a favorite-only
month without an empty section, search empty/restored state and rapid alternating modes.
Forty additional events exercise native scrolling, visible final-event selection
and divider retention in both modes. A content-owner regression checks that calendar, title,
metadata, completion and remaining-label hosts survive mode changes; it catches structural
replacement. Native cache-display series record actual sample uptimes around mode changes.
Use a compositor recording of real pointer mode switching on an isolated preview to check for
intermediate card geometry, text overlap and flashing. The full desktop runtime has a 120-second hard
deadline and a 125-second launch wrapper. Other routes use the limits in `verify.sh`.

Desktop checklist completion/reopening also captures bounded normal and Reduce Motion render
series with actual sample times and retained row hosts. Normal motion is explicitly enabled only
inside the isolated fixture; system accessibility preferences are not changed. Registry target
frames and cache-display images do not prove compositor movement. The focused external
`testDesktopChecklistMiddleRowReordersAndReturnsWithoutChangingIdentities` uses eight synthetic
tasks, including a long middle label, and checks completion/reopening, grouping and durable field
identities. Inspect its retained actual screen recording before accepting perceived row movement.

A separate gated-provider desktop fixture compares overview, ordinary/favorite card, identity,
note and checklist geometry before/after pending-to-loaded forecasts, global weather OFF/ON and
per-event weather OFF/ON. It includes an event without a forecast and both collection/feed layouts
at narrow/wide split positions. The fixture enables Reduce Motion to compare settled layouts and
checks that empty completion rows stay invisible. Header checks require the full current date and forecast slot
to share one row, with stable date/slot frames through pending, loaded and OFF states. Ordinary
feed rows also place date and forecast on one line; grid/favorite cards and details retain their
separate weather rows. Fixture controls use a distinct measurement namespace;
the overview header, date and weather are measured live through native view coordinates, avoiding
stale cached SwiftUI frames after divider resizing. It makes no public HTTP or location request; only explicit
per-event fixture writes change isolated JSON. This is a desktop layout check, not a change to or
re-acceptance of mini-panel weather composition.

`testDesktopGridListTransitionRetainsSelectionAndSplit` adds a focused external synthetic case
with nine events, a long title and two month headings. It checks native mode controls, selection,
divider position, ordering, final-month scrolling and unchanged event bytes. XCUI actions wait for
idle, so repeated clicks here are not sub-200-ms retargeting evidence. For animation acceptance,
retain an `.xcresult` and actual screen recordings: set `SystemAttachmentLifetime = keepAlways`
only in the generated temporary `.xctestrun` before `test-without-building`, and export attachments
with `xcrun xcresulttool export attachments`. Do not alter global Xcode/macOS settings. Review
source video frames in both directions, not just settled attachments or functional PASS. Record
the tested Debug/Release executable hash; crop to the synthetic application before publishing any
recording because raw macOS test videos can include other personal desktop content.

Direct-delete coverage checks request/Cancel without file changes, confirmation tied to the
selected UUID, duplicate delivery, favorite cleanup, deletion after a held earlier write,
failed-delete rollback and durable empty state after the last deletion. The detail header's
edit/delete action bounds are checked in narrow and larger windows. The suite sets the actual
native `NSSplitView` divider to nondefault legal positions and checks retention across selection,
mutation, mode/search, editor/settings, deletion and empty-state transitions. Collection cards
with different titles/forecast eligibility are checked for bottom-aligned relative labels.

The focused `deletion-capture` route exercises both saved-item details and both editor modes
with synthetic data. It checks rejection of early pointer input and stale actions, Escape key
sequences with autorepeat and explicit deletion. AppKit render samples show the local reveal;
their observation times do not measure compositor animation timing. The focused XCUITest cases
check native accessibility in the closed and settled open states and keyboard cancellation.
`testDesktopSearchTabSkipsDetailTrash` starts with an isolated event and record and sends
Tab and Shift-Tab from the search field with all-controls navigation off.
`testDesktopDeletionConfirmKeyboardFocusAndEscape` checks safe focus, Space and Escape on
both detail headers. Return to the trash button applies when macOS includes buttons in its
keyboard loop. Run these cases under the user's current settings.
`testDesktopRecordEditorTabFromTitleToDescription` checks the native transition between fields.
`testMoneySearchBackTabSkipsOperationTrash` checks backward navigation from Money search, then
opens and cancels operation deletion on each surface while preserving the original journal.

Favorite-action palette checks inspect rendered icon regions for selected/unselected events in
Dark and Light captures. The filled star must contain accent pixels, while the outline star,
pencil and trash must contain primary-ink pixels. Channel tolerance accounts for native display
profile conversion; the neutral/accent palettes remain separated. This verifies rendered state
roles, not exact cross-display screenshot color equivalence.

Appearance preference checks cover default/fallback values, persistence and isolated capture
override priority. Native desktop smoke switches the shared owner through Dark/Light/System,
observes the desktop, mini-panel and centered settings pane appearances and both settings hosts.
It checks usable 430 × 560 settings content, native attachment and close/reopen, unchanged
selection/divider and a mounted but disabled background. It also checks that diagnostic Save/Cancel
retains its settings host while the native Save panel is nested under that sheet. Current settings/editor Light/Dark captures
must show the consistent desktop palette; the mini-panel retains its original styling.
`testDesktopSettingsBackdropCloseAndEscapePreserveEventsAndEditor`
separately exercises actual backdrop clicks, empty-area clicks inside the pane, the close button, Escape,
unchanged event data and the editor's retained outside-click protection. Current acceptance
must establish the shared attached native Settings sheet, with no independent settings window.
Use native close-button actions for in-process lifecycle checks; physical outside clicks and
Escape require the external/human interaction result rather than synthetic backdrop controls.
This is owner-to-rendered-UI evidence, not external popup-menu selection. Ordinary full panel
smoke remains the side-effect check for the shared settings change.

Divider-grip checks route real root-view hit testing through center/±5-point positions at several
heights and reject grip capture at ±8 points. They repeat after native divider/layout changes.
This establishes the transparent overlay's hit band and content pass-through, not real pointer
tracking. External acceptance must also drag from both sides of the line, far past both legal
width limits, then confirm ordinary content clicks and retained position.

The desktop route also exercises the explicit compact-mode footer and the real status-button
action: only the footer hides the desktop; toggling the status button leaves it visible.
Return through the panel footer preserves the hosting hierarchy, selected event, view and timer.
The compact-mode control is rejected while an editor owns the desktop or any desktop sheet is open or closing.
UIChecks covers a newly key panel still reporting its previous Space, visible acknowledgement before
the Space matches, and a late report after dismissal. To exercise the actual WindowServer timing,
show the panel on one Space, return to the desktop and move the desktop to another Space while the
panel is hidden. Click `В мини-панель` there. Confirm that the desktop hides once the panel appears
on the current Space, then return and verify the retained selection and timer. The isolated shell
log records the pending handoff and its confirmation when a late Space report occurs.
Status-button `performClick` is an in-process action, not proof of physical menu-bar input.
It additionally asserts unfinished-before-completed row geometry in both modes and after reopening
a task, without changing stored UUID order. Search-filtered creation checks Cancel,
query retention, durable Save, automatic search reset and shared panel visibility. Both modes
reject the obsolete favorite-only filter while retaining explicit favorite selection and its card.
Regression also requires accessory startup before desktop creation and regular activation after
desktop show, close, compact-mode dismissal and reopen. It rejects forced current/all-Space
desktop flags. These policy/flag assertions do not prove real Space switching or visual Dock
presence; exercise those externally under the user's existing Mission Control settings.

`./verify.sh desktop-capture <marked-output-directory>` runs those same scenarios and retains
the tested application, PNGs and manifest only after PASS. The destination must already contain
`.countdown-ui-capture-output`. Captures show native collection/feed and no-favorite states in
Dark/Light, a linked mini-panel after its rendered checklist reaches 2/2, plus shared weather OFF. The manifest records the exercised bundle version/build,
executable SHA-256, bitmap dimensions and synthetic-data scope. These captures identify the
exercised source build; they do not by themselves establish publication or a match to a released
package. The [1.15.0/30 release evidence](images/v1.15.0/PROVENANCE.md) separately identifies
the exact published candidate and its native captures.
The monthly browser scenario compares native coordinates of week headings and event cards
in both modes. Run it on an existing native package through LaunchServices with
`--ui-smoke-desktop --ui-smoke-desktop-monthly-browsing` and a fresh, empty, marked smoke home.
In the isolated desktop preview, switch between grid and feed near a week
boundary, both once and rapidly. Resize across a column threshold and check the selected event,
inspector and scroll position. Confirm that the complete layout changes together in one frame,
including the week headings, and that no frame shows hybrid card widths or overlapping text.
Repeat with a filtered list that omits an entire week.
The monthly browsing scenario also scrolls Events before opening empty Records, checks both
directions of the Records mode switch for whole, nonoverlapping card frames, and returns through
Money to confirm each original native viewport. Use external window frames for compositor motion.
Inspect the actual images before using them in README and preserve historical release captures.

For human acceptance, launch the retained test bundle with both `--visual-preview --desktop-preview`
and its marked `COUNTDOWN_MANAGER_TEST_HOME`. This preserves isolated events, preferences and
synthetic forecasts, while enabling normal production focus/lifecycle callbacks. `--desktop-preview`
without `--visual-preview` is rejected before Store startup. Never launch a test bundle without
its isolation environment and flags. Current release captures and acceptance protocols are recorded
in [the 1.15.0 provenance](images/v1.15.0/PROVENANCE.md). The earlier
[desktop development evidence](images/v1.14.1/desktop-unreleased/PROVENANCE.md), including external
keyboard observations and recordings, remains historical evidence with its original build limits.

Registered in-process controls, native field-editor calls and window APIs prove only the
corresponding state/layout boundaries, not physical command-bar clicks, external Command-N/Command-comma/
Command-W delivery, VoiceOver speech, perceived animation smoothness or status-item/Spaces behaviour.
Initial pane geometry at two sizes does not prove divider dragging at its extrema. Manually
exercise the divider in both directions, minimum window sizing, long titles/notes and independently
scrolling preparation. Verify real Dock activation/reopen, window close without quitting, application
switching with the desktop window left open and the panel still transient, and draft-preserving
close commands on a provenance-identified isolated bundle. Weather fixtures are not a live forecast,
provider-availability or native-location permission check. Record actual outcomes separately; the
presence of this route is not a completed acceptance result.

## Real UI Smoke

For empty-state changes, run full lint and `fast`, then `empty-state-capture` (which includes the
focused native scenarios). Deterministic Store checks distinguish loading/read failure/recovery
from a genuine empty list, and cover first Save, last-event expiry and midnight rejection. Native
checks exercise all three buttons with weekday titles and day/weather defaults, title updates after
date selection and preservation after a manual title edit, immediate Save without typing, no auto-save, Cancel, hidden repeated
actions, title focus, the actual NSDatePicker action, retained drafts through hide/show, return of
the nonempty header, ordinary plus/day defaults, and inline confirmed deletion. A synthetic clock
checks stale-today Save disablement, the current leaf after midnight and last-event expiry. Geometry
checks require no empty header/day row, centered content, 260 × 34 primary/32-point secondary actions,
and the unchanged timer/footer. Captures include Dark/Light, Light Increase Contrast, Dark Reduce
Motion, a running timer, today's native editor in both themes and synthetic midnight. The manifest
records bundle/executable provenance, appearance overrides and `emptyStateSyntheticDays`. These
in-process actions establish native state/layout, not external keyboard delivery or system Spaces.

`./verify.sh ui` builds a release application bundle from the current source tree in a temporary isolated environment. It exercises the real SwiftUI/AppKit hierarchy in process.

The harness launches that temporary bundle through macOS LaunchServices (`open -n -W`), with an
isolated test home passed only to that instance. It must run from a normal logged-in Aqua session:
the harness fails clearly when that session is unavailable rather than executing
`Contents/MacOS/CountdownManager` directly. Direct execution is not a valid AppKit launch path and
can abort during `NSApplication` registration before app code runs. Scenario success is read from
the isolated result file; the launcher itself is not the test result.

Current capabilities include:

- view construction and hosted root identity;
- panel/editor/list continuity across supported in-process hide/show paths;
- draft and scroll continuity;
- rendered control state;
- focus/responder paths reproducible in process;
- in-process AppKit mouse delivery and hit testing for the timer completion alert;
- main-thread stall detection.

`./verify.sh capture <marked-output-directory>` adds a separate isolated capture run. The output
directory must already contain `.countdown-ui-capture-output`; after a PASS it receives a timestamped
set of backing-scale PNGs and `manifest.json`. The captures cover an idle varied-height list, a
below-fold event promoted to primary, running and finished timer/list boundaries, the editor, the
empty state, Light appearance, Increase Contrast, and a running-timer render with Reduce Motion.
Two additional static endpoint captures record the timer preset pill at `120` and at `5` under
Reduce Motion. These stills prove final layout states, not movement over time; focused UIChecks and
Real UI Smoke cover the 180-millisecond motion policy, immediate reduced-motion policy, endpoint
selection, rapid last-tap-wins behaviour and the final value consumed by Play.
Running and finished timer captures also compare the alarm emoji's red pixel coverage with an
unbounded SwiftUI reference rendered at the same backing scale on the same macOS runtime.
At least 95% of the reference ink must remain visible. This catches the clipped 20-point glyph;
it is a focused clipping guard, not a general pixel-equivalence or animation check.
An isolated today-dated primary and short secondary event add a full-panel capture of the date and
`Сегодня` badge. The fixture is removed before the other capture scenarios run.
Three day-creation captures show the inline `Сегодня` / `Завтра` / `Выбрать дату` choices, the
default tomorrow `Новый день` editor and today's editor with the end-of-day expiry notice.
Real UI Smoke separately exercises the native date field for today and future dates, weekday title
updates and manual override, expiry notice visibility, Save/Cancel data boundaries and retained day
drafts through hide/show. Deterministic Store checks cover saving against a changed calendar day,
including rejection of stale drafts and prevention of expired-event recreation.
A fifteenth capture records a collapsed checklist under Reduce Motion. The capture scenario also
checks that hidden checklist controls reject input and that reopening restores the completion groups
without changing event JSON. The collapse regression exercises interrupted repeated requests, final
card height, independent disclosure preferences, hide/show continuity and reopening a completed task.
These checks establish final states and data boundaries; a still capture or motion-policy assertion
does not prove intermediate animation smoothness or exact wall-clock duration.
Appearance and accessibility values are injected only into the isolated retained hierarchy and are
recorded per image in the manifest; system settings are never changed. A still image under the
Reduce Motion environment proves that the state renders cleanly, while the deterministic animation
checks prove the selected animation type—it cannot visually prove motion over time.
They are evidence for the retained real panel hierarchy, not golden-image tests or proof of external
macOS interactions.

Limitations:

- it cannot prove that macOS delivered an external app switch, Space change, or status-item activation as a user would;
- its direct alert-window mouse events do not prove the first physical click while another app is active;
- test-mode lifecycle suppression or direct internal actions are not evidence of production system behaviour;
- configuration and property assertions support evidence but do not prove the corresponding user-visible interaction.

## Manual visual preview

`--visual-preview` opens the panel automatically for a manual visual QA session. It requires
`COUNTDOWN_MANAGER_TEST_HOME` and the `.countdown-visual-preview-environment` marker in that
separate directory. The mode isolates event data, timer preferences and diagnostics in that test
home, including the production-path overlap rejection used by the other runtime harnesses.

Unlike UI Smoke and XCUITest, visual preview preserves normal application deactivation, occlusion
and Space callbacks so that panel visibility behaves as it does in production. It is a manual
inspection surface, not automated verification evidence.

## Sparkle update verification

UIChecks covers configuration validation, native-continuation deferral and single consumption,
timer/editor/write blockers appearing after an update check, and final termination safety.
Controlled repository tests prove `Store.hasPendingPersistence` stays true until overlapping
success/failure and recovery operations finish. Real UI Smoke additionally opens an actual editor,
retains draft text through hide/show, blocks the update continuation with that editor and a running
timer, and resumes only once after Cancel and timer deletion. These checks use a disabled updater;
they prove application guards, not archive download/replacement or native Sparkle UI.
The public modal/session delegate callbacks additionally exercise retained-panel hiding, ordinary
level on explicit reopen, unchanged editor hierarchy/draft and timer deadline, delayed level
restoration, and no implicit reopen. Calling these callbacks in process proves the shell response;
actual Sparkle delivery and window accessibility require the signed-feed acceptance below.

`python3 -B scripts/prepare_update_test.py --output /private/tmp/<fresh-directory>` builds two
separate ad-hoc bundles with increasing build numbers, a disposable file-based Ed25519 key,
a signed ZIP/appcast, and local feed/launch scripts. Preparation alone is not an update PASS.
Both bundle plists embed a marked isolated home and the dedicated update-test bundle identifier;
the relaunched process requires the same isolation even when LaunchServices drops env/argv.
Missing/invalid test isolation exits before production Store, timer or diagnostics can start.
Production configuration refuses HTTP; explicit test bundles allow only `127.0.0.1` HTTP.

For actual acceptance, launch the older fixture and use ordinary Sparkle UI to find/download/install
the newer archive. Open an editor and start a timer after the check begins; confirm installation
waits and draft text remains. Cancel/Save and end the running timer, explicitly install, then verify
the running process path, new CFBundleVersion, preserved fixture JSON, timer/disclosure preferences,
and logs in the isolated home. Also test rejection of a damaged archive/signature and offline
manual checks. Verify nested code signatures, symlinks and executable modes after ZIP extraction.
Record exact bundle/feed provenance and distinguish completed update from a prepared fixture.

For updater window ordering, begin with the host panel open and invoke the settings or application-menu
check. Observe accessible checking and found-update controls with the panel hidden. Explicitly reopen
the panel during downloading, then verify Ready to Install remains accessible. Exercise manual
refocus, scheduled-found presentation, no-update and offline-error alerts. With a retained editor or
running timer, press Install, use `Вернуться к работе`, confirm draft/deadline continuity, then retry
from the ready-update settings action after Save/Cancel and timer completion/deletion. No dismissal or return
to work may loop into installation. Keep external clicks and production callbacks enabled in these
isolated update-test bundles; internal delegate calls alone cannot close this acceptance gap.

The test does not certify a public HTTPS deployment, Gatekeeper first-install behavior, Intel,
or every supported macOS release. These require their own evidence when released or changed.

## Settings and keep-awake verification

Run full SwiftLint and `./verify.sh fast` before product QA. Focused deterministic checks must
exercise the keep-awake owner through a fake create/release boundary: initially disabled state,
successful enable/disable, repeated requests without duplicate assertions, create and release
failures with unchanged accepted state, retry, termination cleanup, fresh-owner restoration of saved
ON, and persisted explicit OFF. A restore failure retains intent while reporting inactive/error.
These checks must not hold real IOPM assertions or change global power settings. Include settings
navigation and confirm that settings alone never becomes an updater editor blocker.

After those checks are green, use isolated Real UI Smoke and current-source panel captures for
the changed SwiftUI surface. Check the following observable contracts:

- one retained 390 × 600 panel with the timer above both list and settings;
- one-row storage/gear/Quit footer, a 14-point gear before Quit, and unchanged calendar/`+` header controls;
- four compact settings groups including `Приложение`, `Погода`, `Обслуживание`, `Резервное копирование`, with native checkbox/menu
  controls, the existing manual-update action and `Сохранить диагностику…`, without navigation arrows;
- Back returns to the same list scroll position; hide/show retains settings navigation;
- settings entry cannot replace an open editor or lose a draft, and hidden screens reject input
  and are absent from interactive accessibility content;
- immediate checkbox changes without Save/Cancel, visible errors, disabled unconfigured-update
  controls, and the login `requiresApproval` affordance without mutating production login registration;
- ready/deferred installation replaces manual check and retains explicit retry and current
  timer/editor/persistence restart guards;
- keep-awake checkbox/accent and the gear state dot agree with the accepted owner state; Back,
  hide/show and timer actions leave that state unchanged.

Capture settings off/on, the compact list footer, and relevant Light/Dark and Increase Contrast
states. Record actual bundle provenance and capture overrides. A capture demonstrates layout;
fake-adapter tests and UI state do not establish macOS power assertion delivery or actual idle
sleep behaviour.

For a bounded native acceptance check, enable keep-awake only in an isolated current-source app
and inspect the assertion attributed to that process with `pmset -g assertions`. Confirm one
`PreventUserIdleDisplaySleep` assertion, repeated enable without duplicates, retention through
panel hide/show and timer changes, removal on disable and termination, restored ON after a new
launch with saved ON, and persisted OFF after explicit disable. Always turn the mode off or
terminate that isolated process in cleanup; do not
leave sleep-prevention assertions running after QA. Use no system-wide power-setting changes.

Seeing the process assertion proves native registration, not a complete real-idle experiment.
If actual idle display/system sleep is not observed over the configured idle interval, report
that remaining limit explicitly. Screen saver, security lock, lid close, manual sleep and
low-battery sleep are outside this feature's prevention contract. Normal app-switch and Space
continuity still require the existing manual macOS acceptance where the driver cannot reproduce
them faithfully.

## Compact interface and diagnostic export verification

After full SwiftLint and `./verify.sh fast` are green, exercise the redesigned hierarchy through
isolated Real UI Smoke and capture the actual 390 × 600 panel in Light/Dark and Increase Contrast.
Compare against the approved list/editor/settings composition, including the later independent
icon-field correction. Use one initial batched visual inspection and at most one correction batch;
keep all fixture forecasts and event dates identified as synthetic.

Check the compact featured and secondary title/calendar bounds, separate star/edit hit areas,
Russian event count, full-width checklist disclosure with left chevron/right progress, empty-state
create action, native fields and the unchanged retained list/scroll hierarchy. Verify that an empty
note is immediately editable through `editor.note`, with the ordinary placeholder and live
`editor.note.count` starting at `0/300`. Empty and filled notes survive panel hide/show; Cancel
does not restore the discarded text in a new draft, and clearing with Save persists an empty note
that remains visible on reopening. Keep the outlined
icon field distinct from the checkbox group with its 13-point separation, and exercise the existing
eight presets, five 6 × 8 catalog pages, selection/clear, focus and Reduce Motion behavior. Confirm
Delete/Cancel/Save remain in the fixed footer and deletion still requires inline confirmation.
Today's ochre warning must preserve the exact expiry text and current-day validation semantics.
Native rounded-border title, note and subtask fields must show one native frame when unfocused
and only the native focus treatment when focused, in both Light and Dark appearances. Captures
17/21 retain subtask focus, 18/22 title focus and 19/23 note focus; the other native fields remain
unfocused in each image. Inspect all six current images manually for duplicate borders/focus
outlines, while preserving the independent outlined emoji selector. The native first-responder
checks establish focus identity; fast PASS and geometry checks do not replace this visual acceptance.
Capture04 deliberately shows an existing editor with text focus cleared; its log records
`text_focus=none`. It covers the existing-event form and Delete footer. The six focused-field
captures remain mandatory. A cache-rendered initial focus halo is not evidence of a settled
focus appearance or proof of how the transition draws on screen.
Geometry/state assertions demonstrate settled layout and controls, not perceived animation quality
or physical external clicks.

`DiagnosticExportChecks.swift` covers the archive boundary using isolated logs, destinations and
injected failures. Verify known-only redaction with hostile legacy text/URLs/paths/user content,
current/previous rotation generations, bounded reads and ZIP contents, technical summary fields,
missing/empty logs, cancellation and write/archive failures. A failed or cancelled export must clean
its temporary files and preserve an existing destination. Confirm MainActor progress while a slow
writer/export runs, bounded message admission (512 pending records, 4 KiB input budget), and pressure
drops without blocking the caller. These checks must never read production logs or event files.

The archive check also sends completed, timed-out and cancelled panel handoff records through the
journal and checks the unpacked ZIP for the reason, duration, window state and Space milestones.
It rejects fields outside the handoff schema, including event identifiers, paths and unrelated
counters. The fixtures exercise export, while an isolated desktop run exercises recording from
the actual footer action. These checks do not claim to reproduce delayed WindowServer reports.

Native save-dialog acceptance is separate: from an isolated current-source app, press
`Сохранить диагностику…`, inspect the `NSSavePanel` filename/type and normal save/cancel routes,
choose a temporary destination, then inspect the completed ZIP and visible failure recovery.
Confirm the panel/editor/timer session survives this dialog and no upload occurs. A direct exporter
call does not certify `NSSavePanel`, Finder delivery, user-selected file access or production shell
ordering. Record this native path as unverified until it has actually been exercised.

The general Real UI Smoke scenario currently verifies native open → Cancel → reopen → Cancel,
sheet detachment, released exporting state, unchanged event JSON and absence of output archives.
It deliberately does not call `NSSavePanel.ok(nil)`. An isolated AppKit probe completed Cancel and
immediate reopening but hung on that programmatic Save call; this is a driver limitation, not proof
that the physical Save control fails. Fast checks exercise the ZIP worker, redaction and archive
failure/cancellation paths independently. The earlier XCUITest attempt timed out entering
automation mode and supplied no successful Save interaction evidence. The focused 2026-10-24
1.15.0/30 preflight subsequently passed native Cancel → reopen → typed destination → actual Save
with the user's ABC input source. Its [protocol](images/v1.15.0/preflight-input-diagnostics.json)
records independent ZIP inspection, unchanged event bytes and no clipboard fallback. This is
external evidence for that identified build and input source; general in-process smoke still
proves only its Cancel routes, and other input layouts remain outside that acceptance.
The 1.18.0 release additionally passed the actual diagnostic Cancel/Save/ZIP-inspection route
under ABC after correcting native Go to Folder text clearing in its test driver. Its
[external receipt](images/v1.18.0/external-xcui.json) records the full 27/28 run and affected-only
1/1 repeat separately; this does not expand the in-process Save driver's capabilities.

## Weather verification

For diagnostic-only weather changes, run full SwiftLint and `./verify.sh fast`, with focused
deterministic transport/controller checks using synthetic responses, isolated preferences and an
injected diagnostic sink. Check paired request UUIDs, fixed service/result categories, success and
empty/invalid payloads, HTTP status, numeric URL errors, cancellation, elapsed duration and decoded
versus full-day/temperature/condition/usable counts. A response that starts with HTTP 200 and
partial bytes but ends in a URLSession timeout must remain a failure with unknown complete
response status/size. Exercise availability/suppression changes and repeated unchanged refreshes
to verify bounded transition records. Use private sentinel URLs, coordinates, city names, event content and response bodies in
fixtures and assert they do not reach diagnostics; localized/arbitrary error text must not be
recorded. Exercise one failing source alongside a successful one and a partial-day result that
does not create a badge. Confirm that adding diagnostics preserves the existing
request/retry/cache/cancellation behaviour. The injected sink checks emitted records, without
claiming a physical journal write or rotation test. These checks do not establish live service
availability, native location delivery or
the reported failure on another Mac. No application UI or screenshot run is needed when UI,
network behaviour and data contracts are unchanged. Preparing a release still requires fresh
README screenshots under that version and provenance verification according to `AGENTS.md`;
that release requirement is separate from diagnostic-only regression evidence.

Snapshot checks must cover launch with restored weather preferences/demand, automatic settling
of ordinary work, and an explicit `.diagnostics` snapshot of unchanged state. Confirm bounded
automatic repeats, the fixed launch/diagnostics/settled reasons and private-field exclusions.
Compare provider/location/scheduler call counts before and after explicit snapshots: observing
state must not trigger a refresh, retry, permission prompt or native request. The Settings action
must enqueue its weather snapshot before the explicit native export dialog; after a confirmed
destination, the asynchronous journal snapshot must be ordered after already-admitted records.
No production UI path may synchronously drain the writer. Deterministic snapshot/export tests do
not by themselves establish native save-dialog delivery, a real post-update relaunch or journal
durability on a different Mac.

Run full SwiftLint and `./verify.sh fast` before product QA. Existing flag/draft tests retain legacy
JSON false, Save/Cancel and no title migration. New deterministic normalization checks cover all
three services, median 1/2/3, categorical majority/wet ties, distinct source votes, invalid units and
missing values, exact intervals and DST. MET tests cover non-overlapping 1/6/12-hour periods, interval
maxima, dense Celsius hourly fallback versus sparse/incomplete/invalid grids, and frozen-thunder
symbol aliases. Wttr tests require exactly eight unique accumulated 3-hour amounts, never *3, and
suppress mixed/frozen/unknown liquid totals. Open-Meteo checks explicit timezone/date bounds and
actual fixed 24-hour periods; no clipping of sums or maxima.

Controller fake-clock/scheduler/source tests cover one parallel request per source/range, progressive
1/2/3 results, duplicate event demand, independent failures/Expires/429 Retry-After/304 Last-Modified,
fresh sources during another request, autonomous expiry, bounded contexts and OFF/location/shutdown
late callback rejection. Only full-day consensus reaches the compact badge; partial records do not
pretend to be daily maxima. All tests use isolated preferences and no real forecast/location requests.

Resilience coverage uses separate wall/monotonic clocks, fixed jitter, source-continuation barriers,
and snapshot/log barriers with failure deadlines (not sleeps/yield counts as sequencing). It checks
the exact 10/45/300/900/1800-second cold-timeout sequence at zero jitter and upper jitter bounds;
permanent invalid-response has no retry at +301 and exactly one at +1801; a 20-second TTL disappears
at +20 but cannot refetch before +60; the seventh city request waits for the 600-second budget slot.
Typed HTTP fixtures cover max-age/Date/Age/duration, invalid/conflicting/missing headers, signed
diagnostic intervals, no-cache/no-store/must-revalidate, all receiver HTTP-date forms and malformed
or far-future Retry-After. Actual injected URLProtocol transport tests inspect conditional headers
and ensure 304 carries metadata instead of decoding an empty body. Controller cases validate weak
ETag/partial304 merges, no heuristic TTL reset, orphan/mismatched304 and bounded unconditional GET.

Network fakes cover unknown/offline, debounced recovery, a satisfied path followed by timeout,
expensive/constrained/Low Power, and stale monitor callbacks. Provider-wide 429/503 gates survive
OFF/ON/city changes and wall-clock rollback; an observed late429 still constrains later starts.
Clock barriers cover doubtful freshness withdrawal, a queued pre-jump response, coalesced wake
refresh and a new midnight range without old validators. Wall-only rollback preserves ordinary
404 and slow temporary500 deadlines for cold failures and retained full/partial bodies; no GET
starts before the original monotonic deadline. Previously fresh success keeps its bounded recheck.
A synthetic MET alreadyExpired200 plus
two timeout sequence checks independent recovery and early useful publication. It models allowed
code paths; it does not establish the original incident's unknown headers. Held source/compute
continuations allow a MainActor progress marker before release. The prior diagnostic settlement
race waits for actual request/computation completion; it does not equate badge publication to group
completion. Existing cancellation/demand/location/DST tests remain in the same fast gate.

No disk relaunch/persistence claim is made. Real NWPathMonitor delivery, sleep/wake, VPN/TCC/AUTO,
Low Power transitions and public-service availability require separately recorded real evidence.
After final lint/fast, run focused weather native smoke and the empty-state integration smoke. If a
native city-menu driver is unsupported on the host, record its exact failing boundary separately;
do not weaken its assertion, claim that synthetic setup proves selection, or repeat it indefinitely.
The 2026-10-19 host hit this limitation after two scenarios: pre-tracking SwiftUI city-menu
inspection returned an empty item array with an AppKitPopUpAdaptor coordinator. That run is
recorded as a driver failure, not a weather publication PASS. Snapshot reads also check clock
consistency before refresh, so diagnostic availability cannot contradict the guarded getter.
Deletion cases cover two distinct days and two events sharing one date: deleting one retains useful
requests, deleting the last cancels all three children and leaves no scheduler; late replies cannot
repopulate the cache. Paused, deliberately noncooperating computations test subset-deletion and newer
provider outcomes against the separate computation revision. Decoder/consensus cancellation wins
before malformed-data handling. JSON decoding itself is not preemptible inside Foundation's call.
Keep-awake tests use fake adapters and isolated suites, including fresh defaults objects across
simulated bundle replacement, restoration/retry failures, failed release and termination. Weather
enablement/city also survive a new controller/defaults object; no standard preferences are fixtures.
Version formatting reads distinct temporary Bundle Info dictionaries instead of hardcoded releases.
The focused native fixture injects a failing keep-awake adapter: Settings shows inactive state,
checkbox retry preserves saved ON after failure, and `Не включать при запуске` clears intent/error
and removes itself. No native assertion is created in that recovery scenario.

Header formatter checks exercise Russian event-count endings (`1 событие`, `2 события`,
`6 событий`, including teen and compound-number cases), weekday/month/year boundaries and no-year
date formatting. A controlled Store clock tests midnight publication.
The focused native runtime observes `header.today` and the count with one event, then an updated
shared date and `event.empty.date` after midnight expiry. The count row is hidden once the list is
empty. An isolated Store clock drives the rollover.

`./verify.sh weather` builds an isolated current-source app and runs only focused weather/header
scenarios. Native NSPopUpButton enabled OFF/ON and its Auto/ten-city menu are inspected; the public
NSMenu item action selects Moscow and updates its binding. Real view frames verify the featured badge beside its countdown, ordinary badge in the date/remaining
metadata row, and a left-aligned shared date beside the selector, above the event count and actions at width 390.
Editor defaults, hide/show, durable Save/Cancel, OFF, false per-event flag and missing forecasts are
checked. Weather has no links/tooltips/privacy/licence/info/loading/error text in app UI. These
in-process actions do not claim physical popup clicks, external keyboard or real CoreLocation.

`./verify.sh weather-capture <marked-output-directory>` uses the same focused scenarios without
rerunning the general smoke/continuity suite. The destination must contain `.countdown-ui-capture-output`.
After PASS it copies eleven PNGs plus a version-5 manifest. These include the weather list in Dark,
Light and Light Increase Contrast, OFF Dark, settings and editor in Dark and Light, and the three
header captures. `weather-header-english-september` shows the day number at 390 points for the
synthetic English date September 30. The ordinary capture set remains 31 images. The manifest records
exercised bundle version/build, executable SHA256, injected header dates and synthetic forecast source,
alongside appearance/geometry/color-profile fields. Every isolated app mode uses synthetic +14°C
forecasts with day +2 deliberately absent, and disables native location and forecast HTTP.

Live acceptance is a separate authorized command using the actual three WeatherTransport clients,
a public named city and isolated synthetic event demand. Record each service HTTP/decoder result and
available numeric/category dates; a stored fixture or browser-side probe is not a live client PASS.
Do not claim the reported second Mac's failure is reproduced if that Mac was not accessed. Manual
city/global ON/per-event ON/date/cache gates are inspected independently of native geolocation.

Capture weather present and absent in the related Light/Dark and Increase Contrast states,
including settings and the editor choice. Record actual source/bundle provenance and label
injected forecasts as fixtures. These images prove native layout with demonstration data, not
current weather, real location permission or provider coverage.

For a real-service acceptance, use an explicitly authorized isolated bundle with native location
requests enabled. Observe the normal macOS permission flow for Automatic and separately denied
permission/manual fallback; confirm that restored enabled state does not prompt for undetermined
permission. Then check one ordinary asynchronous forecast request, missing days,
offline handling and global disable during an outstanding request. Do not enable real permission
requests in development or routine smoke/capture modes. If this acceptance has not run, report
the exact unverified native-location/network path; fake callbacks and sample JSON are not proof
of native permission delivery or live service availability. Device coordinates must not appear
in logs, saved preferences or event fixtures.

Validate the request/decode contract against [official Open-Meteo API documentation](https://open-meteo.com/en/docs)
and keep data attribution aligned with its [licence](https://open-meteo.com/en/licence) and
[service/privacy terms](https://open-meteo.com/en/terms). A successful public-coordinate HTTP probe
supports endpoint/schema compatibility only; it does not prove native permissions, application
integration or all city/date coverage.

## XCUITest

For a flow that starts inside a visible mini-panel, the test can establish that starting state
through the desktop handoff. When XCTest's scroll-to-hit fails on the floating panel, use the
current accessibility frame, check that the target is inside the window or scroll viewport,
then send the native mouse click or wheel event. Assert the action's observable result.

### Input-source ownership during external checks

When system file-picker path entry or Cyrillic/Latin typing needs a particular enabled input
source, the agent selects it through normal macOS input-source controls rather than asking the
user to switch it. Record the original active source, verify the selected source with a read-only
TIS query, run the ordinary keyboard interaction, and restore/verify the original source when
finished (also after a failed check). Do not add/remove configured input sources or change their
preferences. If the required source is unavailable, report that concrete limitation.

The native file-dialog XCUITests select an already enabled ABC or U.S. layout through macOS
Text Input Source Services when needed. They type the path through the real dialog, assert the
entire field value and restore the previous source after navigation or during teardown.

The 1.18.0 preflight selected existing ABC through system keyboard shortcuts and restored Russian.
System Go to Folder uses actual current-layout Command-A, Delete, an empty-field assertion,
ordinary typed input and exact path equality before Return. Unicode text entry retains its
separate exact-value assertions. A transient system InputSource HUD is observed with a bounded
read-only wait; no blind Escape, clipboard substitution, repeated typing or skipped validation
can turn an input failure into a pass. Successful ABC delivery does not certify every IME/layout.
[Release evidence](images/v1.18.0/PROVENANCE.md) separates the initial failures, full 27/28 repeat
and affected-only 1/1 diagnostic repeat.

### Historical external evidence

The 2026-10-23 [regression campaign](qa/desktop-regression-2026-10-23.md) records 20 successful
unique external scenarios out of 22 across separately identified runs, not one all-green suite.
The Latin-input and complete native diagnostics-Save routes were unaccepted in that historical run;
the source tests were retained rather than skipped. On 2026-10-24 both passed in a focused 1.15.0/30
preflight with the user's ABC source confirmed: original Latin note limit/focus/Undo, native
Cancel/reopen, ordinary typed destination path, actual Save and ZIP privacy/data checks. Native
Save/Go to Folder controls use their observed identifiers; command characters follow the current
input layout. No clipboard fallback, skipped validation or global input-source change is used.
Earlier failures reproduced Latin loss in Apple's system PathTextField under Russian input, so
the successful ABC run is not proof that XCTest supports every layout. This closes those two
specific gaps, not every manual-only scenario in the broad campaign. Popup city interaction is covered by
`testWeatherCityMenuSupportsNativeSelection`: actual menu opening, all eleven choices, Moscow
selection and OFF/ON retention. In-process weather smoke separately changes the shared owner
and checks native rendering; it does not introspect an unopened dynamic SwiftUI menu.

`./run-xcui-tests.sh` builds with temporary DerivedData and isolated test data.
The Xcode target includes `StatusBarImages.swift` and its three menu PDF resources, matching
the runtime loader used by the Swift package build.

The focused editor cases `testNewEventTypingAfterFocusedSubtaskDeletionCancelAndSave` and
`testExistingEventTypingAfterFocusedRowDeletionSurvivesSaveAndReopen` use normal delete buttons
and subsequent `app.typeText` input in explicitly selected neighbor/title/note fields. They inspect
durable JSON and the reopened editor, including preserved completion/favorite and a clean new
draft after Cancel. Their external delivery result must be recorded separately from native smoke.
On 2026-10-22 both focused cases passed on the logged-in Apple Silicon host: two tests, zero
failures. The same source passed strict SwiftLint, `verify.sh full` including all four native
new/existing × Save/Cancel editor paths and Thursday/Friday date actions, and 32 deterministic
eval-runner checks. This does not establish external date-picker interaction, IME input or Spaces.

Current reliable capabilities include keyboard entry, normal application buttons, and Command-W after the application is active.

Focused subtask-row XCUITests click the known checkbox element at its checkbox, label and trailing
empty regions, then check durable completion/reopening and unchanged sibling state. Disclosure
collapse/reopen must leave event JSON unchanged. The existing subtask editor case protects normal
text entry/Save/Cancel. The optional note field is directly visible and editable for both empty and
filled drafts. Keyboard activation retains the native checkbox control. A Space request
immediately after a mouse toggle/reorder does not establish keyboard focus: that diagnostic failed
on both the baseline and changed implementation and is not an acceptance test. Verify Space only
after the checkbox has actually received keyboard focus through normal keyboard navigation.
These within-control coordinates do not establish status-item, app-switch or Spaces interaction.

Do not treat Finder anchoring, coordinate clicks, repeated timing loops, or custom driver machinery as reliable proof of status-item activation, application switching, or Spaces lifecycle. Those approaches can change the lifecycle under test and remain diagnostic only.

## English and Russian localization

The fast route compares all runtime keys and positional format arguments across both catalogs and
checks the permission resources. The established Russian assertions run with an explicit language.
A separate default-English process exercises date, count and file-size formatting, automatic titles
in the editor and desktop search, custom titles, and compatible save, transfer and week snapshots.
Read and write failures exercise localized banners in both languages with isolated storage.

The native capture route checks a separate bundle identifier before launch. The same shell-built
bundle opens twice with distinct isolated homes and the opposite macOS language selection. The
scenario opens the mini-panel with a short status item and selects a favorite after it is visible.
It checks the desktop, mini-panel, Settings, AppKit menu and native editor date field.
The capture scenario also changes the shared language while a native editor is open. It checks the
date field's locale, the automatic title and note placeholder, and retains the note's native focus,
unsaved content, date, timer deadline and exact event bytes.

`./run-xcui-tests.sh -only-testing:CountdownManagerXCUITests/CountdownManagerXCUITests/testLanguageMenuAppliesSelectionImmediately`
builds the XCUITest target under a distinct application ID and checks the actual `Info.plist`
before running the suite. The test opens the existing desktop preview in its isolated profile.
It checks immediate language changes and accessibility labels in both Settings surfaces, the
selected event's automatic title, the running timer, and exact event bytes. A final relaunch checks
that the selected language persists. It requests Russian macOS strings at launch and uses a profile
without a favorite to keep favorite status-item placement outside the language scenario.
macOS-owned location prompts and Sparkle's own UI have separate localization owners.

## Manual-only macOS acceptance

The current automation cannot faithfully reproduce these system interactions. Verify only the scenarios relevant to the changed contract:

1. A fresh-launch status-item click opens an arrowless panel directly below the status item.
2. Hiding and reopening preserves the same in-memory session when required by the product contract.
3. Rapid repeated presses produce one visibility toggle per distinct click, including during the native transition. Start with another regular macOS app in front, repeat with Countdown already open, and confirm a closing click never immediately reopens it. Check that the panel transitions in and out and that the menu-bar highlight remains until dismissal. With Reduce Motion enabled, the same toggles are immediate.
4. Switching to another application hides the panel.
5. Switching Spaces hides the old panel without losing the editor or draft; returning does not reopen it, including after a rapid return.
6. Clicking the status item from another Space keeps that Space active and opens below its status item.
7. The panel has no arrow, title bar, or traffic-light controls and cannot be dragged as a standalone window.

If a future driver can reproduce one of these interactions without altering it, replace that manual limitation with reliable automation.

## Isolation and provenance

Never mutate production Countdown Manager data during tests.

Real UI Smoke and XCUITest require explicit isolated data, defaults, and log locations. If safe isolation cannot be established, do not run the mutating verification path.

Runtime evidence applies only to the bundle that was built and exercised. `./verify.sh ui` builds from the current source tree; `./run-xcui-tests.sh` builds through the current Xcode project. An old `.app` is not evidence for current source unless its provenance is known.

Optional-icon/favorite coverage includes a sixteenth capture, `16-nearest-today-without-icon`: the historical filename is retained, but the Today event has no additional emoji or explicit favorite and uses an ordinary compact card, no featured heading and an unfilled star. Real UI Smoke exercises empty-icon Save, draft-only clear/Cancel, menu fallback, explicit favorite select/clear in the list and editor, and a fresh repository read preserving absent selection. External XCUITest adds ordinary button and keyboard cases for these flows; it retains the existing lifecycle limitations.

Editor/emoji coverage retains captures 17–24: empty and selected emoji fields, compact presets and the
full catalog in both Dark and Light appearances. Real UI
Smoke exercises the selector's closed/presets/catalog states, all eight columns across the five
catalog pages, selection and clear actions, repeated disclosure requests, isolated live Reduce
Motion, draft preservation and retained hide/show behavior. External XCUITest covers normal selector,
preset, catalog and clear-button interaction. Captures prove settled layouts; they do not prove
perceived animation smoothness or precise wall-clock duration.

Captures 25–28 record the actual timer completion alert window in Dark and Light appearances,
including both Increase Contrast variants. With the today editor and Settings captures, the full set requires 31 images. The manifest records
the source window and appearance for each capture. Appearance is overridden only on isolated test
windows; global macOS display settings are unchanged. Real UI Smoke checks shared palette colors,
appearance changes on the reused alert, title/background click dismissal, unchanged finished timer
state and app focus, and the five-second automatic dismissal. In-process mouse delivery remains
distinct from a physical first click while another application is active.

Captures 30–31 record the internal Settings screen in Dark and Light appearances through the
ordinary `settings.open` and `settings.back` controls. Both require Keep awake to remain OFF;
capture mode does not acquire a sleep-prevention assertion. Returning preserves the list hierarchy
and scroll position. These images show native settled layout, not actual prevention of idle sleep.
Settings captures retain the full-panel opacity checks and the existing top/middle content checks.
The bottom bitmap band may be blank by design; visible content is additionally checked in the actual
registered Back, Keep awake and update-action frames. Other capture layouts retain every existing
band check. Rejected raw bitmaps are saved separately under the isolated home's `FailedCaptures`;
they are diagnostic evidence only, and the ordinary verification wrapper still cleans its temporary home.

Completion-icon motion checks exercise the native image layer's animation key, fresh cycle timing,
live Reduce Motion, hidden/dismissing-state suppression, interrupted dismissal/re-presentation,
identity resets and unchanged label/card geometry. UIChecks cover bounded transform keyframes,
coordinate direction and the burst/pause policy. Popup stills 25–28 explicitly use isolated Reduce
Motion and record that override; they show resting layout, not perceived animation smoothness.

Editor Add/Delete motion coverage exercises 0/1/10 limits, animated removal and disabled outgoing
controls, stable neighboring UUIDs/text/completion, focus and scrolling, live Reduce Motion and
Save/Cancel boundaries. A focused external XCUITest types into newly added rows, deletes a middle
row and verifies the retained neighbors after Save. Settled geometry and motion-policy checks do
not establish perceived intermediate smoothness.


### Panel pending-show acknowledgement regression

`PanelPresentationChecks.swift` covers pending show, visible acknowledgement, rapid toggles, late
occlusion observations, and deactivation delivered before the same status press. Switching to
another app with the pointer parked and the left button released cannot consume the next click.
A different press or an accessibility action can still reopen the panel. These are pure request-state checks. Real UI
Smoke checks the native button's highlight after hiding and reopening the retained panel. The
existing full desktop status-hide→compact flow retains
its strict visible-panel assertion without adding a settlement wait. A real failure at scenario 10
was traced to an occlusion callback hiding a newly requested panel before its visible acknowledgement;
that run must not be labelled a false positive or combined with a subsequent passing campaign.

On macOS 27, `testNativeStatusItemClosesAndReopensRetainedPanel` targets the test application's `statusItems` in an isolated
visual preview with production lifecycle callbacks. If the system hides the test icon under menu-bar
overflow, reveal it before running the test. Recheck visibility when diagnosing a skipped test:
opening the overflow can itself
deactivate and dismiss the panel. Use screen recordings or cropped display captures for the actual
menu-bar highlight. Check journal timestamps before drawing conclusions about rapid input from
XCTest's synthesized double-click, which can deliver actions several seconds apart on this host.

`testStatusItemStillTogglesAfterReturningFromDesktop` covers opening from the status item,
opening the desktop, returning through its mini-panel button, then closing, reopening and
closing again through the status item. Check the ordinary and static-glyph paths plus the
open and closed status pixels against the signed candidate when changing this handoff.


### Desktop sheet update restart

The desktop native route now includes31 scenarios. It checks actual read-only Settings/library/preview
sheet termination policy, and retains protection on event editors before and after Settings.
Standalone real SwiftUI-sheet Apple-event controls reproduce default native blocking before the
application delegate. The2026-10-29 correction also passed a genuine isolated Sparkle update with
desktop Settings attached: fixed-source build20120→20121 automatically relaunched without manual
sheet closure or app reopening, preserving JSON, copied bytes and selected preferences.
[Protocol and failed/successful evidence](qa/desktop-update-restart-2026-10-29.md).
The initial native focus loss on a Space change is recorded separately from final31/31.

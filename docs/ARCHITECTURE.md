# Countdown Manager — Architecture

## Purpose

This document maps the current Countdown Manager implementation, including the anchored status-item panel, retained desktop window and single countdown timer.

It describes where responsibilities live and how the major runtime pieces connect.

It does not define product behaviour, engineering philosophy, or task workflow.

User-visible behaviour belongs in `docs/PRODUCT.md`.

Non-obvious durable technical rationale belongs in `docs/decisions/`.

## Package structure

Countdown Manager is implemented as a Swift package with three production targets:

```text
CountdownCore
    ↓
CountdownManagerUI
    ↓
CountdownManager
```

The package also contains executable verification targets for core and UI/state checks.

### `CountdownCore`

Source: `Sources/CountdownCore/`

Owns domain and persistence primitives that do not depend on the application UI.

Key responsibilities:

- civil calendar dates;
- countdown and subtask models;
- domain validation and mutations;
- expiry and optional primary-selection normalization;
- persistence data representation;
- serialized filesystem repository.

Key files:

- `Countdown.swift`
- `CountdownRepository.swift`
- `EventAttachment.swift`
- `AttachmentFiles.swift`

### Localized application text

`CountdownCore` provides `AppText` to both the domain errors and the application's views.
Both catalogs use stable keys and positional arguments. English is the default and fallback.
The launcher reads `AppLanguage` from the active defaults domain before AppKit starts. The shared
`ApplicationPreferences` model persists the menu selection and updates `AppText` before notifying
SwiftUI and AppKit. The interface roots supply the locale to their descendants while retaining
their identity. The app delegate refreshes the application menu, status item and any visible timer
completion alert. The editor applies the selected locale to its native date field and recomputes
automatic draft titles when the language changes. User-entered content and diagnostic identifiers
keep their existing representations.

SwiftPM executables read the module resource bundle. The packaged app reads the English and Russian
`.lproj` directories from `Contents/Resources`. `build.sh` copies them before signing, and Xcode
includes them as variant groups. Both build paths derive the base location purposes from English
`InfoPlist.strings` with the same script. macOS chooses the localized permission descriptions.

### `CountdownManagerUI`

Source: `Sources/CountdownManager/`

Owns the running macOS application behaviour.

Key responsibilities:

- AppKit application and menu-bar integration;
- application state and persistence coordination;
- the single timer, its local preference state, ticking and completion presentation;
- persisted keep-awake intent and process-owned prevention of idle system/display sleep;
- optional forecast requests, native location and independent weather settings/cache state;
- deterministic presentation logic;
- SwiftUI views and transient view state;
- UI preference state;
- diagnostics;
- runtime support for Real UI Smoke.

Key files:

- `Application.swift`
- `CountdownTimer.swift`
- `KeepAwake.swift`
- `Weather.swift`
- `WeatherLocation.swift`
- `WeatherForecasts.swift`
- `WeatherOpenMeteo.swift`
- `WeatherMETNorway.swift`
- `WeatherWttr.swift`
- `WeatherTransport.swift`
- `WeatherDiagnostics.swift`
- `ApplicationUpdates.swift`
- `TimerCompletionAlert.swift`
- `Store.swift`
- `Presentation.swift`
- `StatusBarImages.swift`
- `Views.swift`
- `MaterialIntake.swift`
- `TextAttachmentView.swift`
- `StatusItemMaterialDragView.swift`
- `AttachmentViews.swift`
- `AttachmentPreview.swift`
- `Diagnostics.swift`
- `DiagnosticPrivacy.swift`
- `DiagnosticArchive.swift`
- `UISmokeControls.swift`
- `UISmokeRuntime.swift`
- `Desktop/DesktopWindowController.swift`
- `Desktop/DesktopDividerGrip.swift`
- `Desktop/DesktopViews.swift`
- `Desktop/DesktopEventViews.swift`
- `Desktop/DesktopPresentation.swift`
- `Desktop/DesktopEventDetail.swift`
- `DesktopSmokeRuntime.swift`

`CountdownRowPresentation` derives card-relative labels from the existing civil-day distance:
Today/Tomorrow/Through N days and Yesterday/N days ago with Russian pluralization. Views use this same label in featured
and secondary cards; the independent menu formatter uses Today/Tomorrow then the numeric Core day
formatter for future dates, and Yesterday/N days ago for retained past dates. The labels remain derived from civil-day distance; `Countdown.keepsAfterDate` owns retention independently of primary selection.

### `CountdownManager`

Source: `Sources/CountdownManagerApp/`

Owns the executable entry point.

`App.swift` delegates application startup to `CountdownManagerApplication.run()`.

## Shell implementation status

The panel implementation uses one borderless `NSPanel` anchored to the status item and one long-lived `NSHostingController`, both owned for the application session. See [the accepted shell decision](decisions/status-item-panel-shell.md). An independently retained native desktop window is created lazily on explicit opening; it reuses the same application-state owners rather than constructing another runtime.

### Ownership

```text
NSApplication / AppDelegate
├── NSStatusItem
├── Store → CountdownData / CountdownRepository → countdowns.json
├── CountdownTimer → UserDefaults
├── KeepAwakeController → one process-owned IOPM assertion
├── WeatherController → location/provider requests and bounded memory cache
├── EventEditorSession → optional panel/desktop editor owner
├── ApplicationPreferences → shared persisted appearance and language choices
├── OnboardingSession → shared UserDefaults progress, active surface and one contextual hint
├── WhatsNewWindowController → read-only release help / WhatsNewHistory → isolated-or-standard UserDefaults
├── DesktopWindowController (lazy, retained)
│   └── NSWindow / NSHostingController<DesktopRootView>
│       ├── window-local section and layout, with independent event and record search/selection
│       ├── retained split browser + item details, with an in-window attachment reader
│       └── one native sheet for editors, week creation and Settings
└── NSPanel (one strong reference, session lifetime, transient visibility)
    └── NSHostingController (one instance, stable root)
        └── CountdownManagerRootView
            ├── single timer strip
            └── ManagerView
                ├── retained list hierarchy
                ├── internal settings navigation
                └── one internal editing session and its draft
```

Create the panel and hosting hierarchy once. On every explicit show, calculate the panel origin from the current status-item button's screen rectangle, then activate and order that same panel front. Hide it with `orderOut` and route the close command through the same path. Do not assign a new hosting controller/root on hide, close, reopen or ordinary store/timer updates.

SwiftUI view-value recomputation is normal and is not root reconstruction. Keep the list structurally alive while the editor or settings is active; retaining only the hosting controller does not preserve a list removed by a conditional branch. A draft belongs to an explicit editing session, not to window visibility. Save success or Cancel ends that session; hiding does not.

Panel positioning and visibility are shell responsibilities. The retained, borderless panel has no arrow, title bar or traffic-light controls and moves to the active Space during an explicit show. With the macOS 27 SDK and runtime, AppKit tracks the status item's session and highlight while the app is an accessory. The first desktop opening ends the session and gives the app its persistent Dock role. In that role, the button handles clicks through target-action and mirrors panel visibility with a stable background. Mars rotates on a separate, noninteractive image view. The synchronous visibility request handles toggles before a visible-occlusion acknowledgement. The app associates a deactivation with the closing press so it cannot reopen a just-dismissed panel. With Reduce Motion off, the status gesture fades in using AppKit window opacity and closes with the utility-window ordering animation. A new opening resets any previous opacity transition before ordering the panel. Earlier systems keep the published target-action, visibility checks and instant ordering. Direct opening from the desktop and drag hover retain their existing entry points.

When an acknowledged panel becomes fully occluded during a Space transition, its native occlusion callback clears the request and orders the panel out. Application deactivation and `NSWorkspace.activeSpaceDidChangeNotification` also clear the request. A deactivation samples the left button state before associating it with a closing click. Switching apps with the pointer parked over the status item keeps the next click available to reopen the panel. Returning to an old Space cannot restore the panel. These signals are independent of list, editor, timer and first-responder state.

## Runtime responsibilities

`AppDelegate` owns the status item, panel, hosting controller, `Store`, `CountdownTimer` and
`KeepAwakeController` for the application session. `CountdownManagerRootView` keeps the timer strip
above the retained `ManagerView`; `ManagerView` keeps the list mounted and presents settings or one
internal event editor. Hidden screen content is disabled, excluded from hit testing and hidden
from accessibility. Settings navigation is separate from `EventEditorSession` and cannot become
an updater editor blocker.

### Local configuration

`CountdownManagerApplication.run` selects the normal or marked isolated profile before opening
AppKit. `ApplicationConfiguration` reads the bundled `Resources/config.yaml`, atomically seeds
a missing local file without replacing an existing file, and resolves one typed snapshot using
Yams. The local override is read only at process launch. The loader preserves the input file and
reports affected keys to the shared Settings view. It keeps valid sibling sections when one is
invalid. The local profile has its own YAML alongside its isolated event JSON in every test mode.

`ContentLimits` belongs to the Core and governs mutations through Store and its domain owners.
Repository decoding checks stored integrity independently of user quotas. Timer configuration
governs the presenter and start requests; the stored absolute deadline has its own restore bound.
`ApplicationPalette` resolves color and component roles by appearance, contrast and owning surface.
The two window hierarchies pass the result through their native and SwiftUI presentations. The
local YAML and typed configuration do not become part of the event, record or Money JSON.

### First steps

`AppDelegate` takes the initial profile snapshot before initializing the Store, log or update
runtime. The application-owned `OnboardingSession` stores completion, the initial release and
learned hints in the same local or isolated defaults selected for the runtime. The owner tracks the
currently opened surface and the specific favorite, checkbox or timer that can receive a hint.
The two retained view hierarchies own their own help search and disclosure state. Existing editor,
timer and store routes decide when a task actually succeeded. A cancelled editor never consumes
the introduction. A timer lesson loses its focus request when the user leaves it. Focus restoration
after starting or removing a guided timer belongs to the current mini-panel presentation.

The short Mars guide uses `OnboardingLaunchPresenter`, a transient `NSPopover` tied to the real
visible status-item button on explicit reopen. Cold accessory launches can deliver the same
LaunchServices Apple event for foreground and background opening, so that event is insufficient
to activate the guide. On macOS 27, showing the guide can trigger the same status-item callback as an ordinary panel
opening. The guide owns that callback from its initial presentation request through dismissal.
The normal panel session and desktop activation owners handle subsequent entry and switching.
First Steps, inline hints and help render inside those hierarchies. The Money choice uses the
ordinary editor and completes First Steps after the journal accepts the save. A help action uses a
native button with a one-shot first-responder request to return focus after the editor or sheet closes.

### Desktop surface

`AppDelegate` also retains one ordinary `WhatsNewWindowController` for release help. It has its
own native close delegate, an `NSHostingController<WhatsNewView>` and no Store/timer. Safe explicit
panel/desktop opening offers the unseen release; drag-hover and background startup do not.
The delegate checks editor, native sheet, updater and shared persistence/import/export blockers
before presentation. `WhatsNewHistory` records the release ID after `window.isVisible`, using
the same isolated defaults selection as the rest of the runtime. `WhatsNewView.releaseID` matches
the package version and the release section describes the current change.
Manual menu entry bypasses only
the seen check, never the blockers. Appearance subscription and accessibility settings are shared;
the controller never promotes activation policy. Other automated routes suppress the automatic
offer; the focused `--ui-smoke-desktop --ui-smoke-whats-new` route exercises ordinary admission.
Settings provides a service-action entry on both surfaces because accessory-only applications
do not have an ordinary application menu. Mini Settings stays mounted while help is visible.
Desktop Settings retains a one-shot intent through native sheet dismissal. The observed
SwiftUI `onDismiss` callback arrives while AppKit's parent still reports `attachedSheet`;
one main-queue dispatch unwinds that native callback before invoking the same guarded help
action. This is not a timer, polling or an unconditional retry over an active sheet.

`DesktopWindowController` owns one titled, resizable `NSWindow` and its hosting hierarchy.
The first explicit show promotes accessory startup to regular application activation policy;
subsequent shows retain that policy and use normal key/front presentation. Closing does not
demote the app, terminate the application or release
the retained controller/root. Application deactivation and the panel's Space-hide hooks do not
close this ordinary window. `AppDelegate` routes the panel entry, application menu and Dock reopen
to the same controller, and passes the existing Store, timer, updater, weather, keep-awake,
accessibility and visual-environment owners into its root.

The desktop footer's compact-mode callback is distinct from status-item panel toggling.
Explicit switching opens the shared panel with sheet and editor guards. The retained desktop hides
after the panel is visible and key on the active Space. When AppKit makes a newly ordered panel key
before WindowServer reports the new Space, `AppDelegate` holds the desktop and completes the handoff
on the panel's visible occlusion notification. A one-second deadline rechecks admission and restores
desktop focus if the panel never arrives. Dismissal invalidates the pending handoff. Money and the
timer lesson are applied after the successful switch, so a failed handoff keeps Help available.
Ordinary status-item activation leaves the desktop visible.
Regular policy persists after the first desktop opening until Quit, including compact-mode
handoff and panel dismissal. There is no pending downgrade flag or policy-changing hide path.
Desktop collection behavior remains the default, unlike the explicitly current-Space mini-panel;
no Mission Control preferences are changed. See [the activation and Spaces decision](decisions/desktop-activation-and-spaces.md).

`DesktopRootView` owns only transient window browsing and one optional native-sheet route. Its in-window command bar
uses native SwiftUI controls directly, without an independent toolbar owner or copied state.
`DesktopEventCollection` derives the active filtered stable-date ordering, favorite partition,
and month and week sections from Store data. It groups saved civil dates by Gregorian weeks
starting Monday and formats the ranges in the application language. A week keeps its Monday
identity within its parent month, which includes the year.
One derived collection per root render drives the browser and selected details. `desktopSelection`
reconciles the ordered visible IDs.
`DesktopEventSearch` derives locale-aware matches for titles, notes, subtasks, attachment filenames
and link names/addresses from the window query. The card and its accessibility label share one
derived subtask or material match. `desktopSearchAttributedText` adds only foreground-color
attributes to those ranges; the existing SwiftUI text roles own every font metric. The root
passes the same derived query to collection cards and details without another saved state owner.
`PlannerCardFlowLayout` places month and week headings and ordinary event buttons in one coordinate
system, as adaptive equal-height grid rows or single-column feed rows. `DesktopOrdinaryCardLayout`
retains five visual children (calendar, title, metadata, completion container and remaining label)
across the direct Events mode switch. Title and remaining-label fonts stay constant. The common
flow layout places only the selected arrangement for Events and Records. Each browser keeps its own
native scroll view in the retained leading pane. Native divider resizing continues to track the pointer directly. Event contents are
measured eagerly, with work linear in the number of filtered ordinary events.
`desktopMinimumPaneWidth` supplies the one-third/320-point constraint to the native `HSplitView`.
Its direct pane containers retain structural identity; per-event identity is scoped inside the
right container, so changing or clearing selection resets detail-local state without replacing
the native pane or its user-adjusted divider position.
`DesktopDividerGrip` adds a transparent AppKit pointer overlay with a 12-point hit band around
the live divider. A marker in the leading pane identifies the corresponding native split even
when the other desktop split stays mounted. The grip owns cursor tracking and transient drag
offset. The desktop window applies the resize cursor after native event dispatch when the grip
owns the pointer location and the window is key without a sheet. Pane widths belong to the
native split.
Outside the band its hit test returns nil; dragging calls the existing `NSSplitView.setPosition`
so the native delegate still constrains the panes. The overlay never replaces SwiftUI's split
delegate or changes divider drawing. A weak native-view reference and scoped resize observation
are cleared when the bridge leaves the window; failure to find the split leaves native input intact.
`Store.active` provides one ordered event snapshot shared by the mini-panel and desktop. It is
recomputed lazily on the main actor after event data or the civil day changes. Desktop search
filters that order, and `DesktopEventCollection` partitions ordinary matches into ascending future month
and week sections and descending `pastItems`, rendered as one final `Прошедшие` group. The explicit favorite is
excluded from both partitions, including when retained after its date. Stable equal-date order
uses the stored input position. Mini ordering uses the same future/past rule without sections.
The browser contains selection buttons and summaries; detail actions route favorite, checklist
and confirmed event deletion through the same Store, with pending-persistence and active-editor guards.
`DesktopCalendarLeaf` composes the existing native calendar tile without a desktop emoji overlay.
The desktop footer contains storage information, compact-mode navigation and settings, not a timer.
`DesktopRootView` no longer observes timer ticks; its diagnostic callback still reads the shared
timer owner. The mini-panel timer strip, menu-bar countdown, completion alert and restart guards
are unchanged. There is no second timer or forecast scheduler.
`DesktopEventDateLabel` owns the shared desktop emoji/date composition
for collection, feed, favorite and details; the common calendar leaf has no desktop emoji overlay.
Featured favorites place date and weather inline on a full-width row below the title/calendar
identity, retaining room in narrow panes. Ordinary grid metadata keeps its existing composition.

`DesktopEventCard` derives its optional paperclip/count indicator from `item.attachments`.
The existing fourth ordinary-card layout child holds checklist and attachment summaries; no
extra custom-layout child or stored count is introduced. The ordinary feed composes checklist
and attachment summaries horizontally; grid summaries retain their stacked presentation.
Featured cards use the same indicator in their status row. The accepted priority/limit follow-up places note, `Подзадачи` and attachments
in that order in desktop details, panel cards and the shared editor, with consistent readable
primary-ink section headings. Empty saved attachment sections are omitted; editor controls remain.
`SavedAttachmentSection` exposes saved-file presentation, optional compact disclosure, file opening
and the full-library action. It receives no editor callback or editing-availability state.
`DesktopEventDetail` keeps saved-event editing in its header pencil and new-copy creation in its adjacent `doc.on.doc` action; saved note and checklist
sections contain no duplicate editor actions, including empty states. Expiry explanations belong
only to the editor and deletion confirmation, not ordinary saved sections or file libraries.

Attachment previews derive from repository-owned copies, without persisted preview metadata or
another file owner. Saved summaries use bounded shelves: first four in two desktop columns and
first three in three mini columns, with fixed 88/68-point canvas heights. Library rows retain
44/36-point squares and editor rows retain 36 points. Editor preview resolution accepts either the exact active
saved attachment or the exact metadata registered to its live draft. Repository draft resolution
requires that draft identity, and Store checks draft lifetime before and after awaiting resolution.
The cancellable loader requests Quick Look thumbnails for every non-PDF format, without an
image/movie whitelist. PDFs use a serial actor to render the first page into a bounded bitmap.
Unavailable or failed native previews retain the type fallback. Imported editor files can preview
before Save; reopening resolves their saved copies. Preview preparation remains responsive and
rejects cancelled or stale results.
Preview failure leaves the filename and explicit viewing action available.
Saved summaries derive `Показать все N` from the corresponding four/three-file threshold.
The desktop shelf and full-list action open `DesktopAttachmentReader` in the retained window.
`DesktopRootView` keeps the ordinary browser and inspector mounted and makes them inactive
for input and accessibility while the reader is open. The reader's sidebar visibility and
filename filter are transient. Its selected file belongs to the window's
`AttachmentPreviewSession`, whose owner is resolved from the session's event or record ID and
collection. The sidebar and document read the Store's current attachment metadata. They never
own another saved collection or change its order.

Both surfaces retain independent `AttachmentPreviewSession` instances. The session owns the
selection, origin and cancellable URL/external-open work. A generation token rejects late
results after navigation, close or reopen. Explicit external opening validates the file through
Store again. Removal and expiry reconcile against the current owner; a missing copy retains the
active filename and navigation and offers the unavailable state.

`DesktopAttachmentDocument` renders supported text, PDFs and still images with format-specific
controls. Its state is scoped to the current session generation. AppKit owns document scrolling
and selection. The loader checks PDF size and the Core Graphics page count off the main actor
before opening a dedicated PDFKit view. Files over 128 MiB or 2,000 PDF pages use the same
non-autoplaying Quick Look host as the mini preview. The page count is checked again against
the PDFKit document before it is mounted. The reader marks form widgets read-only on the loaded
document, then disallows form entry at document level before handing it to the PDFKit view. It checks
for cancellation between batches of pages and never writes the prepared document to storage. PDFKit
keeps one continuous vertical document with a shared scale. The fit scale comes from the widest
displayed page. Opening, the Fit control and viewport width changes can recalculate it. Native
clip movement updates the page indicator from viewport geometry and never writes scale, insets
or scroll position. The reader extends the scroll range at the document ends when the displayed
edge pages are short. Zoom and resizing restore a position on the active page.
The reader creates no persisted preview cache or extra imported copy.

The mini-panel keeps its separate `AttachmentListView` and `AttachmentPreviewView` screens.
The list remains mounted with its query and scrolling while its preview is visible.
Unmodified Left/Right and the mini preview buttons use the same bounded saved-order navigation.
The embedded `QLPreviewView` closes on replacement, actual window hiding/closing or dismantling.
A closed Quick Look renderer is never reused. URL resolution confirms the copy; successful
native rendering needs its own evidence. See [the preview decision](decisions/attachment-quick-preview.md).

`DesktopRootView` uses one SwiftUI `.sheet` for the editor, week preview, text-attachment
composer and Settings. A close request clears the presentation binding and retains the route
until native `onDismiss`, so guards and editor ownership survive the system closing animation.
macOS owns presentation timing and Reduce Motion. `DesktopSheetBackdropDismissal` uses a
scoped local left-mouse-down monitor for Settings; it consumes only clicks in the direct parent
content while that sheet is attached. Diagnostics disables Settings dismissal. Editor content
keeps its protected Save/Cancel policy.

`DesktopEventBrowser.eventButton` retains a native SwiftUI `Button` and uses the standard
`.borderless` style for its already-painted `DesktopEventCard` label. The targeted style probe
observed an additional enabled/disabled fade with `.plain`; the borderless selection avoids that
extra card-drawing phase while keeping the card's opaque surface and semantic colors. It changes
no card layout or split ownership and adds no gesture implementation, style-specific environment
override or custom modal animation. `DesktopRootView` still disables the background, rejects hit
testing and hides it from accessibility for the entire native sheet presentation/dismissal lifetime;
the existing session and mutation guards remain authoritative. Style choice does not establish
keyboard-focus delivery or VoiceOver acceptance without their separate runtime checks.

The desktop overview beneath `Впереди` composes the current date and optional forecast for today
in one metadata line, retaining its date position, height and following content geometry for
missing, disabled and loaded weather. Missing/off forecasts expose no placeholder or accessibility content.
`DesktopForecastSlot` keeps the reserved 16-point forecast area in collection grid cards.
Favorites and compact desktop details use a full-width date/forecast line below title/calendar;
details omit an empty saved note and keep the same metadata height while weather changes.
Ordinary feed date/forecast metadata uses one horizontal line,
with weather after the exact date, while its calendar/title align at the top and remaining-time
label sits at the upper right. Missing/off forecasts expose no placeholder or accessibility
content; forecast availability does not select a different card layout. These feed positions
are presentation changes, without another event owner or persisted card state.
The details checklist retains one UUID-keyed `ForEach`; a local animation on committed completion
values moves rows between active/completed ordering over 150 ms. Reduce Motion removes the
animation transaction. Both saved checklists host `SubtaskReorderRows`, which measures unshifted
row sizes and offsets stable UUID-keyed rows for in-progress drag feedback. Pointer movement
updates the lifted row along the group's vertical bounds while the preview slot animates
neighboring offsets. Drop validation uses the pointer and the source group's row rectangles.

`DesktopRootView` serializes accepted checklist/favorite/deletion actions and editor intents in a
window-local FIFO, routing mutations through the unchanged Store. Its own writes do not globally
disable sibling controls. An accepted editor intent reserves `EventEditorSession` immediately,
so close/compact and cross-surface editing are blocked before the sheet opens. Earlier writes
drain first, then the editor reads the latest active identity. External owners or pending writes
pause the queue; ownership changes and deferred Store data publications resume it. Failure clears
remaining intents, reports them and releases an unpresented desktop reservation. There is no
second persistence owner or change to panel mutation rules.

`EventEditorSession` is an enum-backed optional surface owner, not a second draft model.
Panel-compatible `isPresented` reflects only the panel owner; `desktopIsPresented` reflects only
the desktop owner, and `hasActiveEditor` is the updater safety input. Admission cannot replace
another owner and cleanup can release only its own surface. `EditorView` retains the actual
draft in its hosting surface. Desktop Save/Cancel dismiss the sheet and release its owner;
interactive dismissal and parent-window close are prevented while that draft is active.
Panel hide/show retains the existing draft semantics. Both surfaces guard mutations while
the other editor owns the session, preventing a stale form from overwriting concurrent changes.
`DesktopRootView` presents the existing 430 × 560-point SettingsView through its shared native
sheet route. The base hierarchy remains mounted but disabled, excluded from hit testing and
hidden from accessibility through dismissal. The close button, Escape and parent-content outside
click use the same guarded dismissal request; interior clicks do not dismiss it. Selection,
search and divider remain window-local. There is no independent settings window/controller or
new settings store. `Store.saveDiagnostics` attaches its native Save panel to the key Settings
sheet, retaining that host and refusing Settings dismissal until export finishes.
`SettingsView` reuses one navigation button: the mini-panel keeps Back on the left, while the
desktop supplies `showsCloseButton` and places an accessible `xmark` close button to the right of
the heading. Only the desktop supplies the cancel-action keyboard shortcut. DesktopRootView applies
the editor canvas and settings primary ink/accent at its presentation boundaries, keeping both desktop
surfaces visually consistent without changing the shared views' original mini-panel palette.
There is no second settings store or event-editor session.

Views route event mutations through `Store`. `Store` coordinates domain state and asynchronous event persistence; `CountdownData` owns validation/mutations, and `CountdownRepository` owns serialized filesystem access.

Timer mutations route through `CountdownTimer`. It stores one absolute deadline in `UserDefaults`, derives remaining time from the current clock, publishes second-level UI updates only while a deadline exists, and emits a one-shot completion event when a running deadline is crossed. It never writes timer ticks into event persistence and schedules no system notifications.

## Domain model

File: `Sources/CountdownCore/Countdown.swift`

### `Day`

Represents a civil Gregorian date as year, month, and day rather than an absolute timestamp.

### `Countdown`

Persisted event model containing stable identity, title, optional note, date, emoji, subtasks, file-attachment metadata and
the optional `showsWeather` choice. Absent JSON defaults to false; true is encoded, false is omitted.
The weather flag is an event option and does not establish day identity. `Countdown.isDay` preserves
day-origin identity independently of title, weather and retention; days remain ordinary `Countdown`
records rather than a second event model or storage collection. New ordinary events default to false;
single-day and week creation set true. Both true and false are encoded explicitly. Missing legacy
metadata falls back only to the decoded `usesAutomaticTitle` flag, never to the textual title.
Explicit false preserves an ordinary event's origin after restart. Week preparation uses the
saved date of every event for duplicate protection, independently of these metadata flags.
Renaming/moving an existing day preserves its marker; legacy custom-titled origins cannot be inferred.
Loading performs no separate migration or rewrite, and old writers can drop the new metadata.

`Countdown.attachments` defaults to an empty collection for legacy JSON. The metadata carries no
source path or file bytes; copying and cleanup belong to the repository boundary below.
New additions must respect the 15-file event cap. Legacy collections above 15 remain decodable
and saveable when preserving/removing existing identities; load/normalization does not truncate
them or turn them into a read failure. Add admission uses current draft count, allowing a new
identity only below 15, including after draft removal before Save.
Backward reading of JSON without this field does not imply downgrade safety: 1.15.0 drops unknown
attachment metadata on writes. Attachment associations can only be restored from a matched JSON
and `Attachments/` backup; the presence of copied bytes alone does not recover their event ownership.

### `EventLink`

`Sources/CountdownCore/EventLink.swift` owns UUID, optional name, raw address, HTTP/HTTPS URL
validation and name/domain presentation. Drafts may be incomplete; `CountdownData.save` trims
and validates the collection before mutation. Decode and repository writes also enforce count,
unique identities and usable addresses. Empty metadata is omitted; absent metadata defaults empty.

`EventEditorDraft.links` is the only editor snapshot. `EditorLinkSection` owns field focus and
validation visibility, while the existing Save/Cancel/session guard owns persistence and lifetime.
`SavedLinkSection` is shared by desktop details and mini cards. The mini owns only transient
disclosure state, starting collapsed; desktop remains expanded. `DesktopEventCard` uses the same
neutral summary metrics as attachments for its nonzero link count, and the shared desktop event
accessibility label includes the count without adding another action.
`Store.openLink` revalidates owner
and exact saved value before calling its injected browser-opening boundary (NSWorkspace in the app).
Desktop browser summaries and detail metadata share `DesktopSummaryLabelStyle`: tabular
value/progress first, then a fixed 18-point native symbol column. `SavedMaterialHeading` is shared
by desktop attachments/links and requires their count and symbol; checklist progress reuses the
same metadata style. Mini-panel headers keep their disclosure role.
No browser or network work occurs during rendering, draft editing or save. URLs/names are never
added to diagnostic log fields. The Xcode and Swift package targets include the same sources.

### `Subtask`

Contains stable identity, text, and completion state. Domain limits such as maximum count and text length live with the model.

### `CountdownData`

Mutable aggregate of persisted countdown state.

It owns operations including:

- normalization and expiry;
- optional primary-selection normalization;
- event save and validation;
- atomic construction of missing days for a reviewed week range;
- event deletion;
- subtask CRUD, completion toggling and atomic transfer between event owners.

It stores the optional explicit favorite in `primaryID`. Normalization expires only events whose date ended and whose `keepsAfterDate` is false, and clears an expired or invalid selection; it does not populate an absent selection. An empty `emoji` string represents no additional icon, preserving the existing JSON field shape.

`Countdown.usesAutomaticTitle` is persisted with the plain `title`. Missing metadata defaults to
false and false is omitted on encode; no weekday-text inference is performed. `automaticEventTitle`
in Core derives the localized Gregorian weekday. `Countdown.displayTitle` uses it only for automatic
titles. Cards, dialogs, editor drafts, and search use the display title. Ordinary Save, week creation,
and a transfer that creates its destination all use the same canonical Russian title in JSON for readers
that predate bilingual presentation. The stored values are fixed in Core, independently of the
interface catalogs and their fallback behavior. Reading an event in another language preserves its bytes.

`DayCreationWeek` in `Sources/CountdownCore/DayCreationWeek.swift` is a transient value containing
`referenceDay`, `days` and `isNextWeek`. Its failable initializer constructs the full tomorrow–Sunday
range, or next Monday–Sunday on Sunday, through civil-calendar additions; it never returns a partial
range. `CountdownData.containsEvent(on:)` compares exact `Day` equality across all saved events.
Both the shared SwiftUI preview and the mutation boundary use it, so every occupied date is shown
as existing and skipped during confirmation regardless of title or origin.
`CountdownData.createMissingDays(in:today:)` rejects a stale reference day, derives missing
dates through that shared rule, and builds one complete candidate through the existing
validation rules before replacing its aggregate. Existing available events and `primaryID` are
preserved; the ordinary expiry/normalization rules still apply.
There is no persisted week identity, recurrence or duplicate consolidation.

The timer deliberately does not belong to `CountdownData`: events use civil-day semantics, while the timer uses an absolute deadline.

Forecast values and location coordinates also remain outside `CountdownData`. Weather reads
active eligible event dates; event validation, CRUD, normalization and repository saves do not
perform network or location work.

## Portable archives

`ArchiveCoordinator` owns the Settings and Finder workflows on the main actor. The editor
reservation, Store and MoneyStore bar competing writes, normalization and relaunch until
the task finishes. `ArchiveProfileLease` protects each profile across directory exchange.
`CountdownArchive` runs I/O on an actor. `ArchiveSnapshot` validates the original stored
JSON and maps attachments by owner collection and UUID. `ArchiveContainer` streams ZIP
members using ZIPFoundation 0.9.21 and computes SHA-256 using CryptoKit.

Format 1 has manifest.json, checksums.json, data/{events,records,money,money-balance}.json
(balance optional), settings/{preferences.json,config.yaml} and raw files keyed by
attachments/{events,records}/UUID. An optional resources/{events,records}/UUID holds
the corresponding nonempty macOS resource fork. It has a separate checksum, contributes
to the byte total and shares the attachment's identity. Names live in the original metadata. The ZIP comment
contains the hex SHA-256 of all bytes preceding it. Only stored file entries are accepted.
Metadata is bounded to 64 MiB per document, 256 KiB for YAML, 16 MiB for the checksum
index and 100,000 members overall. The importer derives output paths from validated
metadata, recreates ownership markers and rejects unexpected members.

A verified temporary export is renamed beside its destination. Restore rechecks the
confirmed content, prepares a sibling directory, writes a verified safety archive, and
exchanges the directories with RENAME_SWAP. Both profiles are checked again before the
old tree can be discarded. Failed verification exchanges them back. If rollback itself
fails the displaced directory and safety archive are retained. After a successful rollback,
the newly published directory may contain concurrent writes. It is retained separately
and the error dialog offers to show it in Finder. A typed settings receipt in the new directory
is consumed idempotently before normal configuration and store loading on the next launch.
Login registration, running timers, update preferences and diagnostics are never unpacked.

Undo Last Restore follows the Memento pattern. The verified archive is the snapshot.
The local `.countdown-undo.json` receipt moves with the profile in the same exchange.
It identifies one automatic file under the sibling backups directory by UUID, inode and
digest. Neither local receipt is exported. Settings checks availability off the main
actor. The coordinator rechecks the candidate on selection and the archive service checks
ownership and integrity again during the exchange. Undo uses the normal replacement
transaction, making the displaced state the next snapshot. Only a previously tracked,
unchanged file is eligible for cleanup. Failed rollback or abrupt process termination
can leave an untracked file on disk. Discovery never guesses from a timestamp or filename.

## Persistence boundary

File: `Sources/CountdownCore/CountdownRepository.swift`

`CountdownRepository` is an actor that serializes production filesystem reads and writes outside the main UI actor.

It decodes and atomically writes `CountdownData` and rejects an older revision when a newer revision has already been accepted by the repository.
`UndatedRecord` has its own snapshot in the sibling `records.json`. Record mutations finish
through the same actor and atomically replace only the record snapshot. The Store publishes
the resulting collection in persisted order after a successful write. New records are prepended.
`Store.moveRecord(_:toPositionOf:)` resolves both identities against the live collection and
changes only the array order. Each Records browser owns its transient drag. The grid and lists
use the same flow layout to preview the permutation, measure the reserved slot and track the
visible cards as the content scrolls. The accepted hit area stays valid as the layout changes.
Material drops use their existing handler.
A failed record read keeps its snapshot and attachments intact and leaves the independent
event store available.
If record metadata is missing while potential owned copies remain, the backend also treats
the collection as unavailable. Before the first actual attachment copy in a confirmed
new collection, it writes an intentional empty snapshot so an abandoned first draft can
be cleaned up on a subsequent restart.

`EventAttachment` contains only an identity, original filename and import-time byte count.
`AttachmentFiles`, used exclusively by the same repository actor, stores separate regular-file
copies in `Attachments/<attachment UUID>/<original filename>` beside the event JSON. Validated
filenames and per-folder ownership metadata constrain cleanup to application-owned copies;
original source URLs are never persisted or removed.
Record attachments use the same ownership checks with an independent `RecordAttachments`
directory, so event writes and event attachment cleanup cannot remove record files.

Editor-generated draft UUIDs pin imported copies until successful Save or Cancel releases them.
Repository cleanup protects both the last durable attachment references and all active draft
pins. New references must resolve before atomic JSON replacement; cleanup runs only after that
commit, or after a successful load/discard. Failed and superseded writes cannot authorize deletion
of durable copies. Cleanup errors are reported independently through `attachmentCleanupFailed`
and the explicit retry operation; they never turn a committed JSON write into a failed Save.
This is ordered file/metadata persistence, not a claim that the file tree and JSON form one
atomic filesystem transaction. A later successful load collects abandoned imports after a crash.

Persistence rationale and revision guarantees are documented in:

`docs/decisions/persistence-and-user-data.md`

Timer state is intentionally outside this repository. `CountdownTimer` stores only its deadline in local application preferences and never rewrites `countdowns.json`.

## Application state

File: `Sources/CountdownManager/Store.swift`

`Store` is a `@MainActor` `ObservableObject` and coordinates event and record state between the
UI, domain model, platform services and repository. Event and record load admission is tracked
independently. The retained editor session reserves either surface for a single draft regardless of
which collection it belongs to.

It owns or exposes:

- current `CountdownData`;
- current calendar day;
- loading and error state;
- launch-at-login status;
- active event ordering;
- current primary event;
- normal event menu-bar title;
- subtask disclosure state.

`Store` also coordinates application-state revisions and durable snapshots around asynchronous repository writes.

`Store.createWeekDays(_:)` refreshes the current civil day, revalidates the reviewed
`DayCreationWeek.referenceDay` and applies `CountdownData.createMissingDays` to one candidate.
It commits that candidate once through the existing revision/repository boundary, rather than
performing one asynchronous Save per date. The returned created events distinguish successful
creation or an empty no-op from failure; errors preserve the durable snapshot and preview for
explicit retry. Pending persistence and unavailable creation admission remain authoritative.

Its attachment operations coordinate the native multi-file picker, draft tokens, imports and
explicit default-application opening. Attachment work participates in the existing pending-work
guard. Saved-file opening rechecks active event membership after resolving the repository URL;
views do not copy or delete files. The shared editor owns the metadata draft, while the repository
owns imported bytes and cleanup. File names, paths and contents are excluded from diagnostics.
The native picker validates the entire selected batch against remaining draft capacity before
requesting any copy. Oversized count selections are rejected without partial import; this does
not replace the existing behavior for later I/O failures, which retains successfully imported
files for retry/Cancel. UI disabled state alone is not the persistence/count-validation boundary.

Date-sensitive event state is refreshed from timers and relevant macOS lifecycle, clock, time-zone, calendar-day, and wake notifications.

Launch at login is integrated through `SMAppService.mainApp`. Settings binds to the existing
`Store.loginStatus` and actions, including the `requiresApproval` System Settings route; it does
not maintain another login preference.

### Subtask order

`SubtaskReorder` uses the saved checklist snapshot, dragged UUID and destination index within
the task's completion group. Replacing only the group's existing slots preserves the other
group and all task values. `CountdownData.reorderSubtask` revalidates source availability and
the complete checklist before applying the move. `Store.reorderSubtask` accepts it while the
shared writer is idle and uses the existing revision and error-recovery path. The checklist
preview is transient and is discarded on cancellation or a changed source. Both surfaces
read the saved array, so no new data fields or ordering preference are needed.

### Subtask transfer

`CountdownData.transferSubtask(from:subtaskID:to:on:today:)` validates a single incomplete
subtask and constructs one candidate containing its removal from the source and append to the
recipient. It preserves the subtask UUID and text, remaining row order and unrelated event
metadata. An explicit recipient must be available on the requested today/future date and differ
from the source. A nil recipient creates an ordinary automatically titled day only when that date
contains no available event. The ten-subtask limit includes completed rows.

`Store.transferSubtask(eventID:subtaskID:to:on:)` is the application mutation boundary. It refreshes
the current civil day, applies domain validation and commits the complete candidate through the
existing serialized repository/revision path. Transfer calls `commit` with `publishImmediately`
false, retaining the accepted source checklist while the write is pending. Ordinary callers keep
the default immediate-publication path. The local `isTransferringSubtask` barrier participates in
pending persistence, serializes overlapping mutations and defers normalization until the transfer
settles. The resulting event identifies the successful recipient. Rejection or persistence failure
leaves the accepted source/recipient data intact.
`Store.save(_:primary:requireExisting:)` snapshots the same-ID event and whether a transfer is
pending before awaiting that barrier. If it waited for a transfer and the same-ID event changed,
it rejects the stale whole-event save with a conflict explanation before another write. This
protects both a source edit that could restore a moved row and a recipient edit that could erase
it. An unrelated event, including one on the same date, remains saveable. A failed transfer leaves
its original event unchanged and permits its queued save. Saves that did not wait for a transfer
retain their existing overlap behaviour.

The transfer changes subtask ownership in the existing schema, with no new subtask date field,
file copying or independent task persistence.

`EventEditorSession.subtaskTransfer` owns a separate published inline draft containing source
identity, task identity, surface, destination date and recipient. `hasActiveEditor` includes this
reservation for mutation/updater admission, while the existing panel/desktop full-editor
presentation predicates continue to refer only to the full editor. Inline transfer therefore
keeps the underlying checklist visible. Only one full editor or transfer can reserve this owner.
Both saved-checklist surfaces route confirmation through the same Store operation. Completion
controls are disabled during the reservation, with the checkbox and arrow kept as distinct targets.

`beginSubtaskTransferSave` and `finishSubtaskTransferSave` own the draft's saving reservation
through `subtaskTransferIsSaving`. While saving, the session rejects destination edits, cancellation
and replacement. The desktop also blocks selection, close and explicit switching to the mini-panel
until that reservation settles. Failed persistence releases the saving flag while retaining the
draft for retry. Success releases the complete transfer reservation.

The mini-panel retains the draft through hide/show. Idle Cancel releases it. Reconciliation releases
an unavailable or completed source task outside a save. Desktop selection changes, desktop close
and explicit switching to the mini-panel cancel an idle transfer owned by that surface so it cannot
retain an invisible editing lock. The opposite surface reuses its existing editor-busy notice.
A sole eligible recipient is selected by the inline form, while a multi-recipient date requires an
explicit selection.

### Event copying

`ManagerView` and the desktop FIFO carry a source snapshot separately from ordinary editing.
Copy admission reserves the existing `EventEditorSession`. The desktop queue resolves the latest
available source after earlier accepted writes. Both routes mount the same `EditorView` with a
copy source and no edited event identity. The editor derives the initial date from the later of
source date and current day, focuses the date field and keeps the source available for attachment
preview and inherited-note validation.

`EventEditorDraft(copying:date:)` reuses the existing field representation, replaces subtask and
link identities, resets completion, and updates an automatic title. Inherited attachments remain
transient source references until Save. `CountdownData.saveCopy` validates source availability,
new identity and the explicit inherited note/file allowances through the ordinary save validation.
Normal creation and existing-event edits keep their original validation path.

`Store.saveCopy` owns asynchronous copy admission and repeated validation. It uses the editor's
attachment draft plus a separate draft for the current Save attempt. The repository actor copies
inherited durable references into fresh owned files, validates newly imported editor references,
and pins the attempt until the existing commit boundary completes. Store rechecks the active
editor token, exact inherited metadata, source availability and current civil day before committing
against the latest event state. It returns the normalized saved event to the editor.

An unsuccessful attempt releases its new file copies while keeping editor imports available for
retry. Success makes the independent copies durable before releasing attempt pins. Editor Cancel
uses its ordinary draft cleanup. JSON and file bytes retain their existing ordered persistence and
crash-cleanup guarantees. Persisted records keep the existing event schema.

### Event PDF export

The desktop details action and mini-panel event menu call `Store.saveEventPDF` with the saved
event's identity. Store captures the localized document values once and attaches a native
`NSSavePanel` to the source window. A single reservation spans the chooser and write.
`EventPDF` uses Core Text for wrapped, selectable text and pagination. The file writer renders
and writes the chosen destination atomically outside the main actor. The event repository
does not participate in export.

## Money journal

`CountdownCore/MoneyLedger.swift` owns operation validation, integer minor units, civil-date
periods and aggregation. `MoneyStore` coordinates the journal and current balance through
the isolated `MoneyRepository`. The journal remains an array of operations in `money.json`.
An optional sibling `money-balance.json` stores the last actual amount, civil date and identities
of the operations already covered at that point. The displayed amount is derived in exact decimal
minor units from that reference and the eligible saved operations, even when the sum exceeds the
range of a single stored amount. It is independent of the desktop's chart selection.
The repository checks both files under the same directory lock before replacing either one
atomically. Operation writes replace only the journal. Setting or adjusting the balance replaces
only its reference file. The loaded repository snapshot keeps validated operation identities
with their durable bytes. Setting the balance reuses those identities, and a failed write
cannot change the snapshot. MoneyStore reserves each accepted write synchronously and publishes the
saved result after persistence. Store supplies the journal path beside existing event data,
including under an isolated test home. Both Money surfaces observe the same MoneyStore.
The existing EventEditorSession retains exclusive ownership across balance and operation
editors. AppDelegate performs surface handoff through the existing native window actions.

The desktop resolves the civil boundary once for each cash-flow overview. All starts in the
month of the earliest eligible operation. It uses a chart-local horizontal viewport and
lazy month buttons when the monthly columns need more room. The chart retains the existing
month and day navigation. `MoneyTodayBreakdown` provides Today's
shared scale, exact totals and counts. It builds individual segments only for days with up to 12
operations. On those days, `MoneyTodayChart` connects chart selection and amount controls by
operation identity. The chart owns its transient highlight and does not mutate the journal.
`MoneyMonthlyHistory`
uses the ledger's civil-month buckets for the selected history range. The desktop owns the
chart mode, shared selected day, range and line visibility. Each chart mode keeps a native overview
scroll view beneath the pinned selector so entering History does not clamp the cash-flow viewport.
History axis spacing depends on the visible range, locale and available width. The AppKit plot receives pointer
and keyboard input. The desktop window routes the first pointer sequence to the chart's native input
when the date editor hands off focus. In Income and expenses, that input participates only in the
date-editor handoff. The SwiftUI day and month buttons handle ordinary pointer and keyboard input.
For other controls, the window ends native date editing before dispatching the outside click.
MoneyReport snapshots one
calendar month and generates the PDF for the explicit save destination.
History derives read-only daily spending and income totals from the selected civil month and
saved operations. The ledger accumulates by civil day before filling the chart's date range.
The selected day remains available to the toolbar and the day inspector.
The desktop transaction map reuses the cash-flow chart's period buckets and the inspector's day.
`MoneySpendingTreemap` normalizes each active type by its own total and packs consecutive
date buckets into chronological columns. Each date region contains the colored portions
for its two types. `MoneySpendingTiles` renders the date as one control and passes its
period to the existing desktop selection. The date region and its disclosure row share a
bucket identity. A date row provides both totals, including zero, while a supplemental
amount row provides the value that does not fit on the map. `MoneyDesktopView` owns the map mode and optional selected
group ID. `MoneyNameGroup` projects the filtered operations into groups keyed by type and
case-folded, whitespace-normalized label. Day maps use the selected day's rows. Period maps
and their inspector share a projection over the selected range. The original members feed
the dated `MoneyOperationList` and existing editor and deletion flows. Transient highlights
pair regions and tiles with disclosure rows by bucket or group identity. The map reuses
placement and formatted amounts until their inputs change. `MoneyHoverArea` tracks the
visible canvas and disclosure rows in AppKit, including after a native editor sheet closes.
It leaves click handling to SwiftUI. The canvas keeps a window-relative pointer position
to recompute the hovered tile when scrolling or resizing.
A mini-panel handoff with a saved date opens the Income and expenses inspector on that day.
Help and First Steps cover the inspector inside its existing split. The chart stays mounted and
interactive, and the window retains the period and selection.
Each Money surface owns its pending balance focus return so a journal reload can temporarily
replace the balance heading without losing the request.

`MoneyOperationSearch` matches descriptions and exact amounts against `MoneyStore.operations`.
The desktop owns the transient query and type filter. The Money inspector derives its result rows
from the saved journal and keeps the chart selection when a matching operation is edited.

## Keep-awake state

File: `Sources/CountdownManager/KeepAwake.swift`

`KeepAwakeController` is the single `@MainActor` owner of sleep-prevention state
and the process's IOPM assertion identifier. `AppDelegate` creates it once after resolving production
or isolated defaults, and supplies it to the retained UI.
Settings reads its accepted state and requests enable/disable; view rendering and panel visibility
do not acquire or release assertions. `keepAwake.enabled` in the injected defaults stores intent,
independently of the live assertion. Init restores saved ON without rewriting the preference.
Without a preference it starts disabled. The bundle ID/defaults domain remains
`local.countdownmanager.app` across app updates; event persistence is unaffected.

The native boundary uses `IOPMAssertionCreateWithName` with
`kIOPMAssertionTypePreventUserIdleDisplaySleep` at `kIOPMAssertionLevelOn`. This assertion prevents
display idle sleep and also prevents system idle sleep while it keeps the display awake; a second
system-sleep assertion is unnecessary. Its scope follows Apple's
[IOPM assertion contract](https://developer.apple.com/documentation/iokit/kiopmassertiontypepreventuseridledisplaysleep),
not screen-saver suppression, security-lock prevention, lid-close or manual-sleep control.

Create/release return codes are checked. State changes only after a successful native operation;
a failed create does not expose an active state, and a failed release retains the identifier and
active state for retry with a visible error. Repeated requests for the accepted state are no-ops
and cannot create duplicate assertions. Explicit disable and actual application termination
release the assertion; explicit disable saves OFF, whereas termination preserves saved intent.
A failed startup restore keeps saved ON and reports inactive/error; explicit ON retries and OFF
clears the failed intent. `canDisableRestoration` derives the error/inactive/saved-ON condition from
the owner; Settings then exposes `Не включать при запуске`, without storing another preference.
Cancelling an update termination retains the running session and its
assertion. The OS assertion belongs to the process and cannot survive its exit. Timer mutations,
Back, panel hide/show, application deactivation and Space changes are independent of this owner.

A narrow injectable create/release boundary allows deterministic failure, duplicate-request and
lifetime checks without preventing real sleep. Runtime verification may exercise the real native
boundary only for a bounded interval and must release any assertion it creates.

## Timer state

Files:

- `Sources/CountdownManager/CountdownTimer.swift`
- `Sources/CountdownManager/TimerCompletionAlert.swift`

`CountdownTimer` is a separate `@MainActor` `ObservableObject` because its duration/deadline semantics do not belong to the civil-day event model. `TimerCompletionAlertPresenter` owns the short-lived, non-activating AppKit completion alert and plays the bundled `Resources/TimerFinished.mp3` sound, with the system `Glass` sound as a fallback.

The alert retains a layer-backed `TimerCompletionAlertView` that derives its AppKit background,
text, border and alarm-symbol tint from the shared `AuroraInstrument` palette. The existing
`AuroraAccessibilitySettings` owned by `AppDelegate` supplies contrast to both the primary UI and
the alert. The alert observes that shared value; effective appearance, window attachment and each
presentation also refresh the same view's colors. Its non-activating panel and first-click
forwarding remain owned by the existing presenter and content view; appearance changes do not
modify timer state or create another window.

The same view owns a single Core Animation transform loop on the alarm image's layer. A short
burst of bounded tilts/lifts is followed by a resting pause. Its request flag distinguishes active
presentation from the still-visible fade-out phase. Presentation resets and starts the cycle;
every dismissal clears the request and removes the animation before hiding. Live Reduce Motion
uses the shared settings owner and keeps the icon static. The card, labels and status-item motion
retain their existing owners and geometry.

It owns:

- the optional persisted deadline;
- derived idle/running/finished state;
- one-second presentation refresh while a deadline exists;
- timer menu-bar title/tool-tip values;
- a one-shot completion event when a running deadline is crossed.

A persisted deadline in the past represents the finished state until the user deletes the timer. It does not replay the completion alert on launch. A stored future deadline beyond the longest two-hour preset is treated as invalid and cleared rather than converted into overflowing display seconds. Deleting removes the local deadline and dismisses a visible completion alert.

## Application updates

`ApplicationUpdates.swift` owns one `SPUStandardUpdaterController` from pinned Sparkle 2.10.0.
It starts only when the bundle has a valid HTTPS feed, a 32-byte public key and signed-feed/archive
verification enabled. Sparkle owns scheduling, preferences, download, installer and update UI.
The application uses `automaticallyChecksForUpdates` directly rather than maintaining another
update preference. System profiling and silent automatic installation are disabled.

The same owner implements `SPUStandardUserDriverDelegate`. `standardUserDriverWillHandleShowingUpdate`
and `standardUserDriverWillShowModalAlert` synchronously ask `AppDelegate` to hide the retained panel
and temporarily set its level to `.normal`. Manual check/refocus and deferred-install entry points
do this before invoking Sparkle because their progress windows have no before-show delegate hook.
Explicit panel reopening keeps the retained hierarchy and ordinary level during that session.
`standardUserDriverWillFinishUpdateSession` restores `.popUpMenu` on the next main-queue turn after
Sparkle's window-closing callback unwinds, without showing the panel. No Sparkle window is inspected,
reordered or assigned another level. The application-owned deferred-install modal uses the same
hide boundary. Its explicit return button calls `AppDelegate.returnToActiveEditor()`: an active
desktop editor takes priority, followed by an active panel editor, an already visible desktop
window, then the panel. The modal never retries itself.

`AppDelegate` owns `EventEditorSession`, the single observable owner of the active editor surface shared with
`ManagerView` and `DesktopRootView`. Draft fields remain owned by the `EditorView` on the admitted
surface; the week preview reserves the same session while its reviewed range remains local to
`WeekDayCreationView`. The updater reads that session, the timer phase and `Store.hasPendingPersistence` through
an explicit main-actor safety closure.
It stores Sparkle's native postponement continuation while blocked. Explicit Install rechecks
safety before consuming the continuation once. `willInstallUpdate` marks update termination;
`applicationShouldTerminate` cancels it if activity appears in the remaining installation window.
Explicit application Quit clears that update-specific flag before its normal termination request.

`DesktopSheetTerminationPolicy` configures only the attached desktop sheet window. The read-only
Settings sheet sets `preventsApplicationTerminationWhenModal` to false, so Sparkle's quit event
reaches `applicationShouldTerminate`. Editable event/text sheets retain true. The bridge
applies on window attachment and context updates, without scanning windows or introducing an
update-specific dismissal coordinator. Existing editor/persistence/timer/export safety remains authoritative.

SwiftPM and the Xcode project link Sparkle; application bundles embed the complete framework.
`build.sh` stages, configures and signs nested components inside-out before replacing its build
output. `scripts/update_tools.py` validates release configuration and key matching, creates a
symlink-preserving ZIP, and uses Sparkle's tools to sign/verify the archive and appcast.
No production private key is present in source or application bundles.

An explicit update-test bundle uses `local.countdownmanager.update-test`, a separate Sparkle defaults
domain, and a marked isolated home baked into both bundle plists. `UISmokeConfiguration` validates
that home before Store, timer or diagnostics start; test defaults and logs use it after relaunch too.
It keeps normal shell lifecycle callbacks. Only this validated test configuration accepts loopback
HTTP; production channels require HTTPS. Fixtures exercise the standard Sparkle controller.

## UI preference state

Files:

- `Sources/CountdownManager/Presentation.swift`
- `Sources/CountdownManager/Store.swift`

Subtask disclosure state is separate from `CountdownData`.

`SubtaskDisclosurePersistence` stores per-event values in `UserDefaults` and `SubtaskDisclosureCache` supplies observable per-event state to the SwiftUI layer.

The timer also uses `UserDefaults`, but its deadline is durable timer state rather than an event or checklist preference.

`ApplicationPreferences` in `SettingsView.swift` owns `appearance.selection` and the shared language
choice. AppDelegate creates one instance from the same standard or isolated defaults used for other
local preferences and injects it into both interface roots.
Both roots resolve SwiftUI color scheme through this owner; AppDelegate applies the matching
native appearance to the panel and retained desktop window. System removes the explicit override.
The isolated visual override takes priority without changing the stored choice. `NSApp.appearance`
and system menu-bar styling remain untouched; no parallel appearance owner is introduced.

Global weather enablement and the selected automatic/manual location are local preferences owned
by `WeatherController`. They are independent of each event's persisted `showsWeather` flag.
Fresh defaults disable weather and select Automatic. Device coordinates and forecasts are memory-only.

## Weather state and requests

`AppDelegate` owns one main-actor `WeatherController`; Store retains event/persistence ownership.
Views only read weather snapshots. Event demand and explicit successful editor Save are separate
boundaries, preserving no-prompt restoration and foreground first-use permission behavior.

- `Weather.swift`: global preferences, native location boundary, parallel source lifetimes, progressive
  publication, per-source cache freshness and cancellation/generations. The injected legacy forecast
  closure remains the synthetic-provider boundary for isolated runtimes; production uses three sources.
- `WeatherForecasts.swift`: query/calendar intervals, optional metrics, categories and pure normalization.
- `WeatherOpenMeteo.swift`: explicit timezone/date range, Celsius daily max, WMO and liquid `rain_sum`.
- `WeatherMETNorway.swift`: identified complete Locationforecast; non-overlapping periods, unit checks,
  interval maxima and complete hourly-forecast max fallback, liquid-only precipitation and symbols.
- `WeatherWttr.swift`: keyless j1 response; supplied civil dates/maxtempC and exactly eight 3-hour
  accumulated precipitation slots summed once. Frozen/mixed/unknown phase leaves rain missing.
- `WeatherTransport.swift`: ephemeral HTTPS session, optional conditional Last-Modified request,
  Expires/Retry-After parsing and 304 revalidation. Cookies, credentials and disk cache are disabled.
- `WeatherLocation.swift`: coarse native location and ten fixed cities with IANA zones. No IP lookup.
- `WeatherDiagnostics.swift`: fixed technical log formats, safe error classification and full-day
  usable counts. Its injected sink defaults to no-op; production `AppDelegate` selects `.journal`.

A stable Gregorian query captures the selected zone and sixteen local dates. Manual zones come from
cities; Automatic currently uses the device zone, with the corresponding limitation documented in
PRODUCT. Normalization records actual coverage. MET one/six/twelve-hour periods cannot double-count;
full-day hourly fallback requires every valid hourly slot, with no sparse interpolation or intra-hour
peak claim. Source fixed 24-hour days are not relabeled as complete DST 23/25-hour days.

The pure aggregator prefers full-day records, otherwise compares only identical partial periods.
Numeric medians ignore missing values; category majority has a deterministic wet tie preference.
The controller's plain badge only publishes full-day consensus. Three sources are separately hosted
APIs, not guaranteed independent models. Rain is optional liquid mm, not probability or snow depth.

Cache identity includes rounded coordinates, stable zone and requested start day. Four contexts hold
at most one bounded batch per source. Each source has its own freshness and next-request deadline;
304 reuses only an existing matching-context batch. Source failure retains still-fresh previous data.
One parent task with a structured task group coalesces a location/range request and publishes each
completion without waiting for other services. One cancellable scheduler wakes at the next freshness
or retry boundary; generation and schedule identity reject late callbacks after OFF/location/stop.
Deleting the last eligible event also cancels provider children, location and the scheduler.
Deleting one of several events/days retains the useful shared request. Current demand gates every
badge and publication; late responses from a cancelled generation cannot repopulate the cache.

Transport and synchronous decoding inside its nonisolated async function execute on the generic
executor in the project's Swift 5 mode, following
[SE-0338](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0338-clarify-execution-non-actor-async.md).
The MainActor controller snapshots Sendable fresh batches, query and demanded day keys for
`WeatherNormalizer.aggregateDemanded`. That nonisolated async helper computes only demanded dates,
checking cancellation between dates; cache and UI publication remain on MainActor.
A separate computation revision/input snapshot rejects paused work after subset deletion or a newer
provider outcome, even when the shared request generation remains unchanged. Superseded tasks cancel.
Expired/deleted values are withdrawn synchronously before awaiting a replacement computation.
Adapters check cancellation before/after JSON decoding and between substantial normalization loops;
MET coverage recursion also checks. JSONDecoder/JSONSerialization cannot be preempted within a call;
payload limits and checkpoints bound the remaining work. No detached tasks or new actors are added.
`WeatherHTTPMetadata` holds parsed Date/Age/Cache-Control/Expires, bounded in-memory validators and
receipt clocks. Raw headers/validators never enter logs. max-age overrides Expires; age includes
request duration and resident ContinuousClock time. Field presence survives 304 merges; conflicting
validators/orphan bodies force a bounded unconditional GET. Missing 304 freshness does not restart
the local heuristic. no-store discards the body, no-cache has zero reusable lifetime, and stale is
never published. Legacy provider fields remain only as compatibility for synthetic fixtures.

`WeatherRequestPolicy` is pure value scheduling logic. Its three SourceState records live in the
controller, outside the four-context LRU: rolling six-start/600-second budgets, consumed rapid slots,
ordinary/expired backoff stages, serverNotBefore and providerCooldown. OFF/city/context eviction do
not clear those gates. A quiescent source may reset counters after 1800 seconds without starts;
ongoing upper-stage failures do not accidentally restart rapid series every 1800 seconds. Admission
is rechecked immediately before dispatch; blocked/cancelled old-generation tasks cannot clear a
new fetch owner. A late observed HTTP server gate can extend source-wide timing, but cannot alter
cache/publication. One parent group still serializes batches and reevaluates overdue work on drain.

Freshness, policy nextRequest, serverNotBefore/providerCooldown and budget deadlines are distinct
monotonic quantities. One scheduler selects the earliest necessary expiry/admitted attempt, sleeping
in at most daily slices. NWPathMonitor is a lifecycle-bound signal adapter on one utility queue,
not another cache/service owner or proof of HTTPS reachability. Its revision rejects stale callbacks.
Offline preserves expiry scheduling; debounced recovery cannot erase gates or rapid usage. Energy
and path cost are checked both when selecting rapid backoff and before admission. Wake/clock/day/zone
notifications enter the existing store/refresh boundary; suspicious clock spans/queued pre-jump
responses cannot publish fresh data. No new provider, detached task, actor, disk file or UI status.

Diagnostics retain the existing bounded nonblocking writer. Only enum/boolean/bounded numeric
fields describe header parse/freshness, signed relative times, retry category, admitted attempt index
and consumed rapid allowances. URLs, city/coordinates, event content, raw errors, ETag/Last-Modified
and body contents are excluded; no synchronous flush or UI disk I/O is added.

The app's weather UI consists of the switch, location menu, editor checkbox and plain symbol/temp.
Source, licence and privacy documentation stays here and in README rather than app controls. The
personal-use scope does not imply provider terms have disappeared: see
[Open-Meteo terms](https://open-meteo.com/en/terms), [MET terms](https://api.met.no/doc/TermsOfService),
[MET JSON format](https://api.met.no/doc/ForecastJSON), and
[wttr/WWO schema](https://www.worldweatheronline.com/weather-api/api/docs/local-city-town-weather-api.aspx).
Any later distribution requires checking the applicable source attribution/licensing requirements.

`currentDayHeaderLabel` formats the existing published `Store.today`; the view removes the app name
and shows a system-15-semibold date above the secondary-11 `eventCountLabel` count, separated by
3 pt. The helper applies the current language's count rules without storing another count or date.
Existing Store refresh boundaries drive midnight/wake/reopen. `applicationVersionLabel` reads the
running bundle's short version for the small secondary Settings footer; it has no version literal.
The isolated header scenario substitutes a fresh synthetic Store into the actual retained panel's
hosting surface, observes its caption/count across midnight and restores the original host; production
clock/state and public Store access control are unchanged.

## Presentation layer

File: `Sources/CountdownManager/Presentation.swift`

Contains deterministic UI-facing transformations and state that do not require SwiftUI view construction, including:

- user-facing strings and localized event-count endings;
- compact emoji presets;
- row presentation values;
- human-readable dates;
- calendar-leaf month/day labels and list-only suppression of the default calendar emoji;
- active-event ordering for presentation;
- normal event menu-bar title generation;
- editor validity checks;
- editor draft representation;
- day-creation defaults and localized calendar weekday titles;
- disclosure preference persistence.

Timer-specific remaining-time formatting stays with `CountdownTimer.swift` because it is independent of event presentation semantics.

## SwiftUI views

Files:

- `Sources/CountdownManager/CountdownTimer.swift`
- `Sources/CountdownManager/Views.swift`
- `Sources/CountdownManager/AuroraInstrument.swift`
- `Sources/CountdownManager/DeletionConfirmation.swift`

`CountdownManagerRootView` is the stable SwiftUI root inside the retained hosting controller. Its
timer header observes countdown ticks and owns the timer strip and its contextual hint. The sibling
`ManagerView` keeps its list and editor independent of timer updates. The idle timer selector uses a
quiet accent surface and outline while Play retains a filled accent; the existing selection,
matched-geometry motion, keyboard focus and deadline owner are unchanged.

`AuroraInstrument` supplies the shared warm light/dark palette, contrast variants and control backgrounds. Event rows compose a larger right-hand calendar leaf only for the explicit favorite and a smaller left-hand leaf for all other events. `CountdownRowPresentation.isFeatured` derives directly from `isPrimary`; no separate first-row or nearest-event identity controls prominence. Without a favorite, every row is compact, including today. `Store.primary` retains its existing favorite-or-nearest lookup for other callers; it does not decide row styling. The menu bar has an independent derived `StatusBarPresentation` in `Presentation.swift`: only the active explicit primaryID supplies an event, while empty/legacy calendar emoji selects K1 and absent favorite selects Mars. No saved selection state is introduced. Calendar labels and optional list emoji remain derived from `Presentation.swift`.

`DeletionConfirmation` supplies the localized event/record prompt, native actions and shared
appearance. `DeletionConfirmationDisclosure` derives geometry, hit testing and accessibility
visibility from one animated fraction. `DesktopSavedDetail` and `EditorView` each own their
confirmation state. The desktop header uses activation-only focus for its trash buttons on
macOS 14 and later. Cancellation restores focus to the opener when the system includes buttons
in keyboard navigation. The editor restores its own initiating control. Each disclosure
has its own identity. Reveal completion and button actions must match the current identity,
including after a cancelled disclosure or failed write. The editor filters Escape autorepeat
before dispatching the cancel action. Persistence remains owned by `Store`, including the desktop
write queue and the editor's separate past-retention confirmation path.

Event rows use a 23-point Georgia featured title and a 54 × 65 right-hand calendar leaf; secondary
rows use 14-point titles and 42 × 51 left-hand leaves. Additional emoji is composed with the title;
favorite/edit actions remain separate 28 × 28 controls. Secondary headers use a 51-point GeometryReader
with the actual available title width. Native 14-point semibold string measurement (including emoji)
selects one-line title/date/weather or two-line title/inline metadata composition; no character-count
heuristic is used. Title/meta line slots are 17/14 points with 3-point spacing. The 51-point calendar
and text/action block align in both layouts. Actual forecast SF Symbols remain bound to the existing
weather getter, without new requests. Featured weather and its conditional middle dot are in the
full-date HStack under the title, including today; the separate countdown contains no weather.
The featured Georgia 23 title, 54 × 65 right leaf and 28-point actions keep their existing metrics.
Notes use an
unlimited-height12-point block below the entire header at full content width; checklists follow.

`Store.showsEmptyEventList` derives genuine empty content from active events and
`eventCreationIsAvailable` (successful load/read, no persistence recovery). Recovery-state changes
publish so the UI can leave the guarded state when recovery completes; no second empty-state owner
or persisted preference is introduced. Empty content replaces the whole header/list area with the
existing small calendar leaf, copy, three single-day actions and the week action, centered above the
unchanged footer. The timer remains outside ManagerView. The empty-state buttons reuse `createDay`
and `dayPreset`, including weekday titles that follow the date until manual editing and weather ON.
The ordinary plus route retains its blank title and weather OFF. The fourth empty-state action
opens the shared week preview with the same title/range as the nonempty creation family.
Single-day routes use the retained internal editor and its normal draft/save boundary. The choose-date route
reuses the native date field with a prompt; text fields keep only their system bezel/focus.

An event surface groups the row and its checklist as one block. The full-width disclosure button
places a chevron left of `Подзадачи` and the completed/total count at the right; it does not wrap
the favorite/edit actions. `CountdownRowPresentation.allSubtasksCompleted` derives nonempty/all-done
from its existing active/completed groups. Only the trailing counter group receives the semantic
green from `AuroraInstrument.todayColor`, with a decorative SF Symbol checkmark. The existing
disclosure accessibility label conveys completion; no second action or stored state is introduced.
Native checkbox row colors and event lifecycle remain unchanged.
The cached `SubtaskDisclosureState` remains its sole owner. Standard
SwiftUI layout and opacity transitions animate presentation without another expanded state or
animation timer.

Each checklist row uses one native checkbox `Toggle` with the actual subtask text as its label.
The label expands to the available row width and defines a rectangular content shape, including
its trailing empty area and vertical row spacing. The binding routes one activation to
`Store.toggleSubtask`; no outer tap gesture duplicates the checkbox action. Completed grouping,
stable identifiers, persistence and editor text bindings retain their existing owners.

`ManagerView` owns internal settings navigation and keeps the list alive beneath settings and
the editor. `EventEditorSession` remains the sole owner of editor visibility; `EditorView` owns
its draft, date, primary selection and inline deletion confirmation. Save success or Cancel ends
editing; hiding the panel does not. An unavailable event retains its draft and cannot be saved as
that event. Settings entry is guarded to the list, and Back preserves the list's existing scroll
view without storing or reconstructing a second browsing state.

The list's one-row footer contains the storage label, a 14-point gear before Quit and Quit.
Settings groups existing owners into `Приложение` (login, Sparkle automatic checks, keep awake),
`Погода` (enablement/location), `Обслуживание` (manual update and diagnostic export) and
`Резервное копирование` (Countdown Archive creation, verified restore and one-step undo).
The diagnostic export action obtains an on-demand context closure passed from `CountdownManagerRootView`
through `ManagerView`, rather than adding timer observation to the list or taking snapshots during
rendering. A deferred update replaces the manual-check
action with the existing explicit install entry point. Login approval and operation errors remain
visible. There is no settings draft or Save/Cancel; accepted owner state is shown immediately.
The timer strip stays outside this screen navigation at the top of the same 390 × 600 panel.

The header calendar control reveals inline `Сегодня`, `Завтра` and `Выбрать дату` day creation choices,
followed by `До конца недели…` (`На следующую неделю…` on Sunday);
the existing `+` still opens ordinary event creation directly. Day creation supplies today's date
for `Сегодня`, tomorrow for the other routes, no additional emoji, an automatic localized weekday
title and empty note/subtasks. Ordinary creation initially selects tomorrow and a custom empty title.
The same native date field accepts today/future dates; an existing retained past event may keep
its saved date. The core mutation boundary rejects new or changed past dates. Today's expiry notice
appears only with retention off. The third event checkbox edits `keepsAfterDate` in the draft; a
past retained draft with retention turned off uses the existing inline deletion confirmation and
Store deletion rather than an ordinary Save. Cancel and write failures retain the editing context.
`EventEditorDraft` restores the persisted title mode and independent `isDay` origin. Its day
initializer sets `isDay`; its ordinary initializer defaults false, and its existing-item initializer
preserves the saved value through later title/date edits and `countdown(id:date:)` construction.
Its user-input setter disables automatic naming
only when text actually changes; date updates and the explicit `Название по дате` action mutate the
draft directly. The action shares the title's label row, adding no second native field outline or
additional owner. Automatic mode is displayed there as `По дате`.
Date changes regenerate automatic names for both new and existing events; manual names remain
untouched. The explicit reset changes no sibling event fields. Creation actions preserve an open
editor, and the underlying list stays mounted. Successful Save persists the mode with other fields;
Cancel or failed persistence preserves the prior durable snapshot. The Store continues checking
the current civil day and existing identity at its mutation boundary. There is no separate event type,
persisted week state, title-guessing migration or template library.

`WeekDayCreationView` in `Sources/CountdownManager/WeekDayCreationView.swift` owns only the transient
reviewed `DayCreationWeek`, saving state and a date-change notice. Both surfaces reserve
`EventEditorSession` before presenting it: mini uses its retained internal editing area, desktop
uses the existing native sheet and editor intent ordering. The underlying list stays mounted and
inactive. The preview derives existing/new rows from current Store data, calls `createWeekDays`
only after explicit Create, and ends the reservation only after successful creation or Cancel.
The desktop route is `DesktopSheet.week` at 430 × 560 points; its `PendingAction.week` reserves
the session before earlier accepted local writes drain. Mini keeps `weekCreation` beside its
existing editor presentation state and renders the common view inside the 390 × 540 manager area.
If mutation-time validation detects a changed reference day, it refreshes the range and displays
the notice without saving; another Create is required. This is not an independent persistence owner
or a second event-editor session.

The editor uses a 21-point Georgia heading in a 49-point header. Its scrolling form keeps the
existing retained draft; Delete, Cancel and Save share the 58-point fixed footer, with deletion
confirmation presented inline above it. The native note field remains visible for empty and filled
notes, with `Заметка · необязательно`, `Пара слов о событии` and a live `0/300` character count below the field.
There is no note disclosure state; its text stays in the existing retained draft. `NoteEditor.swift`
is a narrow NSViewRepresentable boundary around an NSTextView and native bezel NSScrollView. It
reserves 3 native lines, grows to 6 and then scrolls. AppKit owns selection/undo and marked text;
committed input stays whole in the draft, including above the save allowance. The bridge only requests focus
on a distinct explicit note-focus request after releasing the SwiftUI field focus, and does not rewrite matching or marked native storage.
`CountdownNote` in CountdownCore supplies the shared raw-grapheme allowance: 300 for a new note,
or max(300, current saved active event note count) for an existing identity. `CountdownData.save`
looks up that current record; `editorCanSave` and the counter color use the same rule. No schema
field, migration, legacy cap copy or second note owner is added. Unchanged saved notes are preserved
exactly; changed/new notes keep existing outer trimming. No edits persist before Save.
The same field uses `UndatedRecord`'s 500-character limit for record descriptions. The
record editor, normalization and stored-value validation share that rule.

Emoji selection is an independent outlined full-width `Значок` field, with a disclosure chevron
and a separate clear button inside the same boundary. A 13-point gap separates it from the weather
and favorite native-checkbox group; subtasks occupy their own following section. Empty selection
hides the clear button. Compact row spacing prioritizes editable subtask text; character-limit
feedback remains available while editing or when invalid.

Editor subtask rows use identity-scoped layout/opacity animation for Add/Delete. Their text bindings
resolve stable UUIDs against the same parent draft and retain an immutable outgoing value while a
removed row finishes its transition; setters ignore absent UUIDs. Removed rows lose input and
accessibility eligibility immediately. Deferred Add focus checks membership before scrolling or
focusing. Typing does not change the identity array and therefore does not animate the block.

`EditorView` owns one transient picker state: closed, compact presets or a catalog page. The selector starts closed; `Все значки` advances from compact presets to the inline catalog. The catalog retains five named six-row/eight-column sets (`Общие`, `Дети`, `Работа`, `Транспорт`, `Праздники`), conventional previous/next controls, page dots and horizontal drag navigation. Grid dimensions fit the scrolling editor's inner width. Choosing or clearing an emoji replaces only the draft value and closes the picker, resetting navigation. Native layout/opacity transitions animate disclosure for 200 milliseconds while page changes slide horizontally; both respect live Reduce Motion. The stable picker boundary excludes closed content from hit testing and accessibility, including during removal transitions. Emoji selection does not use an editable text field, first-responder handoff or an application-owned popover. Subtask text changes use the same editor; primary selection and completion remain in the list. Errors are presented inline. The mini-panel presents its editor internally without a sheet; the desktop presents the same `EditorView` in a sheet. Neither surface uses application-owned action/emoji popovers.

## AppKit application shell

File: `Sources/CountdownManager/Application.swift`

`CountdownManagerApplication.run()` configures `NSApplication` as an accessory application.
`AppDelegate` creates one status item, one borderless key-capable `NSPanel`, one `Store`, one
`CountdownTimer`, one `KeepAwakeController` and one hosting controller at startup. It retains them
through the session, starts diagnostics and supplies isolated test defaults/data when requested.

The shared appearance subscription applies the selected System/Light/Dark mode to `NSApp` as well
as the retained application windows, so native menus, standalone dialogs and Sparkle UI inherit
the app choice. The status item retains its system-owned effective appearance. `AuroraInstrument`
supplies the neutral Graphite dark palette (`native-calendar-graphite-v2`) to every custom surface;
Light and semantic accent/state colors retain their existing recipes. File dialogs use their
current host as `appearanceSource`, falling back to the retained panel, and the completion-alert
presenter weakly uses that panel as its source. This preserves live appearance inheritance without
recreating windows or changing data ownership.

`AppDelegate` merges Store and timer change notifications to update the status item. Idle updates apply the derived menu title, optional appearance-matched Mars image or K1 template image and tooltip together, clearing the previous image/title when switching to emoji or an image-only state. `StatusBarImages` owns cached 18-point vector PDF images: `MarsMenuLight.pdf` and `MarsMenuDark.pdf` retain the approved neutral-body/red-stripe colors, while `CalendarMenu.pdf` remains a monochrome template. Mars selection uses the status button's effective appearance; appearance changes refresh the status image independently of Store or timer mutations. A zero-frame, non-interactive `StatusItemAppearanceView` child relays the documented `viewDidChangeEffectiveAppearance()` callback from the actual button hierarchy; it is excluded from accessibility and hit testing. `Resources/MarsMenuLight.svg`, `MarsMenuDark.svg`, `Mars.svg`, `Calendar.svg` and `AppIcon.svg` document the editable identity; `scripts/generate_icons.py` is the shared geometry authoring/generation source; `build.sh` packages the menu PDFs, legacy `AppIcon.icns` and precompiled `Assets.car`. `CFBundleIconName=AppIcon` selects the system icon catalog; `CFBundleIconFile=AppIcon` retains fallback lookup. `Resources/AppIcon.icon` contains theme-specialized vector layers, while `scripts/compile_app_icon.py` uses Xcode actool to regenerate the catalog and verify Default/Dark stacks plus legacy sizes. Normal source builds copy the committed catalog and do not require actool. A running or finished timer temporarily overrides the normal event status title and shows the `alarm.fill` SF Symbol next to the remaining time; the finished state shows the symbol alone. While the timer runs, the status item breathes with a gentle repeating opacity pulse. The finished alarm receives a repeating Core Animation rock — each tilt pivots on its own bottom corner with a tiny lift, so it hops from foot to foot — until deletion, or an opacity pulse when Reduce Motion is enabled. It subscribes to the timer's one-shot completion event so the five-second application-owned alert and sound are presented while the accessory app is active.

The Dock application icon shares the menu Mars body/stripe colors: Light uses tile `#f5f1e8`,
body `#303038` and stripe `#b44e38`; Dark uses tile `#211c19`, body `#f0eee9` and stripe `#ef9b81`.
The stripe is colored, while the crater holes expose the tile. The generator maintains the SVG,
ICNS fallback and Icon Composer source layers; the compiled catalog remains a packaged resource.

`AppDelegate` owns `MarsOpeningAnimation` in `Sources/CountdownManager/MarsOpeningAnimation.swift`
and starts it after successfully showing the panel or desktop window. The owner installs one finite
Core Animation transform on the status button layer, outside Store and persisted preferences.
Each accepted opening starts or restarts one linear 12-second full revolution; ordinary status
updates do not start new cycles. The effect is admitted only for the actual idle Mars representation.
Favorite or timer rendering cancels it immediately without resuming it later in the same cycle.
Reduce Motion suppresses the effect, stops an active cycle and does not auto-restart when disabled.
Completion, Reduce Motion and application termination remove the status animation.
The Dock remains the ordinary static system-rendered application icon with the new palette. There
is no animated Dock content view, temporary icon replacement or per-frame Dock redraw. Panel/window
ownership, application activation policy and persisted state remain unchanged.

Status-item actions toggle the requested visibility state immediately. Show orders out any stale visible instance, positions the panel under the current status item, activates the accessory app and makes the panel key/front. Hide, full occlusion while requested visible, application deactivation, active-Space change and Command-W clear requested visibility and call `orderOut`. Ordinary startup does not open it. Isolated harnesses suppress these automatic lifecycle callbacks while verifying retained panel/hosting/root/list/editor state; observable anchoring, app-switch, Space and real status-item interaction remain release manual acceptance.

A standard AppKit application menu supplies text-editing commands, Quit and the native close command. The panel's native occlusion callback closes a visually departed panel even when a rapid Space transition is reversed before the workspace posts its completed-change notification. The mini-panel has no centering, user movement, frame persistence, mouse monitor, workspace polling, key/responder-driven visibility hook, sheet-end observer, forced first-responder assignment or root reconstruction. The retained desktop window is centered once when created and uses ordinary native window movement and resizing; its separate lifecycle is described above.

Product semantics live in `PRODUCT.md`; accepted rationale lives in `decisions/status-item-panel-shell.md`. The superseded standalone-window, popover and historical popup decisions retain prior evidence only.

## Diagnostics

File: `Sources/CountdownManager/Diagnostics.swift`

`DiagnosticLog` owns a dedicated utility queue for Unified Logging, filesystem access and rotation.
Callers submit best-effort bounded messages: nonblocking admission accepts at most 512 pending
records and truncates each message to a 4 KiB UTF-8 input budget; contention or pressure may drop
records. A later admitted write can report an aggregate `diagnostics.dropped` count. Formatting,
OSLog and file writes remain off the UI actor. Production paths use asynchronous queue operations;
`flush()` is retained only as an isolated verification helper, never a normal UI or quit barrier.
The journal retains current and previous generations with a 512 KiB per-generation bound.

`DiagnosticPrivacy` classifies errors and filters exported historical lines through fixed event,
field and value allowlists. Unknown/free-form legacy text becomes a redacted marker rather than
being copied into an archive. `DiagnosticArchiveExporter` owns one explicit export's temporary
files on a separate utility queue. It writes redacted current and, when present, previous logs and
`summary.txt`, creates a ZIP with bounded process lifetime and archive size, then commits through
a sibling staging file and atomic rename. Cancellation and pre-commit failures clean temporary
files and preserve an existing destination. No event file or defaults dump enters the payload.

`AppDelegate` submits one `desktop.panel-handoff` summary when an admitted switch from the desktop
to the panel completes, fails or is cancelled. It times the attempt with system uptime, records a
fixed reason and whether it waited for the active Space, and samples window state before a rejected
panel is ordered out. Taking the pending attempt clears it and cancels its deadline, so late
callbacks cannot submit a second outcome. The export admits only the event's technical fields and
preserves the existing shell milestones for waiting and confirmation. Logging remains best effort.

`Store.saveDiagnostics(context:)` owns `NSSavePanel` presentation and the exporting UI state.
Settings requests a weather snapshot first; after a confirmed destination, the on-demand context
captures only technical timer/updater/weather state and Store aggregate/persistence state.
The exporter adds safe app version/build, macOS version, architecture, UTC time and offset.
Journal snapshot reads are serialized after admitted writes without `queue.sync` on production UI
paths. Cancel writes no archive, concurrent export requests are suppressed, and failure is exposed
through the existing visible error owner. The explicit save dialog is the only new native dialog;
settings navigation, event editing and the retained shell keep their existing lifetimes.
The general in-process runtime check exercises native open/Cancel/reopen/Cancel only. It does not
invoke the save panel's `ok(nil)`: that programmatic driver hung in an isolated AppKit reproduction
and is not reliable evidence for the physical Save route. The ZIP worker is checked independently
below the dialog boundary. Separate external 1.18.0 acceptance exercised actual Save and ZIP
inspection under the identified ABC input source; see `docs/VERIFICATION.md` for its provenance
and the affected-only driver correction. This does not broaden the in-process driver's scope.

`WeatherDiagnostics` uses this existing journal through an injected Sendable sink. It records:

- `weather.state`: init/configuration/demand/shutdown reason, enablement, automatic/manual mode and
  demand/source counts; `weather.location`: fixed request/permission/result categories;
- paired `weather.request.start` / `weather.request.end`: fixed service identifier and random
  request UUID, elapsed milliseconds, HTTP status or `none`, received byte count or `unknown`,
  decode outcome, decoded-day count, full-day count, full days with temperature/condition and
  their usable intersection;
- `weather.source`: fixed success/failure/not-modified result, cache state and seconds until
  freshness/retry boundaries; `weather.schedule`: scheduled delay or cancellation;
- `weather.publication`: demanded/usable counts; `weather.computation`: classified aggregate error.

`AppDelegate` requests a `.launch` weather snapshot after supplying initial event demand, including
after Sparkle relaunch. The controller also records bounded snapshots around normal state changes
and settled work. The Settings `Сохранить диагностику…` action requests a `.diagnostics` snapshot
before `Store.saveDiagnostics(context:)`. The asynchronous export snapshot is ordered after prior
admitted records; it does not block the UI while draining the journal.
`WeatherDiagnosticSnapshotReason` restricts snapshot reasons to launch, diagnostics and
settled. `weather.snapshot` contains a fixed result (`disabled`, `no_eligible_dates`,
`location_pending`, `location_unavailable`, `loading`, `available`, `no_usable_data` or `stopped`),
enablement/mode, eligible demand and usable counts, request/location/computation pending flags,
and fresh/failed source counts. Usable counts require unexpired published data and current eligible
demand. Snapshot collection is observational: it reads this state without refreshing providers,
requesting location or changing permissions, preferences or cache entries.

The controller requests `.settled` snapshots after ordinary refreshes, location completion,
provider task-group completion, consensus success/error and shutdown. Identical consecutive
automatic snapshot fields are suppressed, while `.launch` and `.diagnostics` explicitly record
even unchanged state. Only the last diagnostic fields are retained for this suppression.

Errors use a fixed allowlist; URL failures include only numeric `NSURLErrorDomain` code and a
timeout/offline/connection/cancelled/other category. Request URLs, coordinates, selected city names,
event content or day keys, response bodies, headers, NSError userInfo, localized messages and
arbitrary error descriptions are excluded. Usable source-day counts require an exact full query
interval with both temperature and condition, matching the badge's completeness requirement.

Records follow actual work and state boundaries, never view rendering, timer ticks or forecast
getters. Location result and publication count records suppress identical consecutive values;
configuration/demand records require a change, and scheduling records require a changed deadline
or an existing schedule to cancel. Diagnostic observation does not own requests, retries, cache
freshness, location permissions or UI state.

`MainThreadWatchdog` records diagnostic breadcrumbs when the AppKit main thread remains unresponsive beyond its threshold and when responsiveness returns.

## Runtime verification support

Files:

- `Sources/CountdownManager/UISmokeControls.swift`
- `Sources/CountdownManager/UISmokeRuntime.swift`

These files provide in-process control and observation surfaces for Real UI Smoke when the dedicated test mode is active.

Event favorite/edit controls register and refresh through an invisible `NSViewRepresentable` lifecycle,
with coordinator-owned cleanup when their identity changes or their view is dismantled.
This avoids missing visible event buttons after SwiftUI reuses a compact row without another `onAppear`.
Other semantic controls retain SwiftUI registration, including offscreen checklist rows.
Geometry remains observed separately; scenarios wait for the required rendered layout rather
than assuming that a bound-value update and frame publication occur in the same pass.

Their capabilities, isolation model, and evidentiary limits are defined in `docs/VERIFICATION.md`.

## Verification targets

Swift Package verification targets include:

```text
CoreChecks
    → CountdownCore

UIChecks
    → CountdownCore + CountdownManagerUI
```

Real UI Smoke runs the production application runtime with isolated test state.

External XCUITest is maintained through the Xcode test project and runner.

Verification selection and command details belong in `docs/VERIFICATION.md`.


## Material intake

`MaterialDropZone` resolves NSItemProvider representations in file/image/web/text priority and cancels
late delivery when its target disappears. `EventMaterialTarget` binds the receiving event identity
and checks the shared editor gate before applying an asynchronous result. It shares the existing
Store/repository; there is no second persistence or clipboard-monitoring owner.

`MaterialImageImport` receives an advertised encoded image using `loadFileRepresentation` and
copies its short-lived file synchronously inside the provider callback. `StagedMaterialFile` owns
only its newly created temporary folder. `EventMaterials` carries that owner alongside the file URL;
Store and EditorAttachmentSession retain it through asynchronous import. Releasing the last owner
cleans staging on success, rejected delivery, cancellation or failure. The repository still owns all
durable attachment copies and their existing draft/commit cleanup. Provider Progress cancellation
is coordinated across cancellation before or after request installation. This is an image intake
boundary, not a general AppKit file-promise receiver.

The desktop browser presents both types in one collection/feed layout and card shell. The
desktop inspector and mini cards reuse their respective shared chrome, checklist and materials
components. The content slots define the owner-specific presentation.

The two saved owner types share `SavedMaterialContent` and the `SavedMaterialTarget` modifier.
`SavedMaterialOwnerID` includes the collection alongside the UUID. Store owns admission and
the attachment draft, imports in the owner's collection and revalidates the latest owner and
capacities after awaits. It merges new materials through the same path and commits the resulting
value through its collection's existing persistence boundary. There is no addition receipt,
result-message state or Undo API/view. Existing errors retain their established owner and presentation.
`TextAttachment` defines plain-text filename/content
validation; `AttachmentFiles` writes UTF-8 text using the same owned-folder/marker boundary as copies.

DesktopRootView reserves EventEditorSession and reuses DesktopSheet for a text composer. ManagerView
uses its existing internal navigation and the same editor-session reservation. EditorView retains its
own draft and EditorAttachmentSession under its nested composer, using that session's normal cleanup.
StatusItemMaterialDragView forwards ordinary mouse tracking to the original NSStatusBarButton and
reveals the existing panel during drag hover; it is not a file-import destination. Hover reveal orders
the panel without application activation, preserving the source application's drag.


The desktop Paste action follows AppKit's responder chain through its existing window controller.
The hosted root registers the current selected-owner action while mounted. Native text responders
handle Paste first; the window controller only offers attachment composition for its key window
without a sheet. This avoids introducing a root-level SwiftUI paste hit target over a blocked
background. See Apple's [event architecture](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/EventArchitecture/EventArchitecture.html).


The panel's presentation request is owned by one `PanelPresentationState` in AppDelegate. A new
show remains pending until a visible occlusion observation is received; an earlier orderOut's
completion cannot cancel an unacknowledged show. After that acknowledgement, full occlusion keeps
its existing hide meaning. Explicit close/deactivation/Space/desktop-focus paths still hide
immediately. This does not attribute notifications to generations or use key/responder state,
window polling, timers, or hosting reconstruction. The native rapid hide→compact scenario remains
strict; its previous real disappearance is preserved separately from test-oracle failures.

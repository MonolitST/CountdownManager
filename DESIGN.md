---
name: Countdown Manager
description: Warm calendar leaves and quiet native controls for dated events.
colors:
  terracotta: "rgb(71.8% 27.8% 17.3%)"
  terracotta-dark: "rgb(96% 61% 50%)"
  terracotta-contrast: "rgb(63% 17% 10%)"
  terracotta-dark-contrast: "rgb(100% 75% 63%)"
  ivory-canvas: "rgb(98% 96% 93%)"
  graphite-canvas: "#1C1D1F"
  paper-surface: "rgb(100% 98% 95%)"
  graphite-surface: "#242527"
  graphite-elevated: "#2D2E31"
  contrast-paper: "#ffffff"
  ink: "rgb(19% 15% 13%)"
  ink-dark: "#ECECEE"
  secondary-ink: "rgb(45% 36% 29%)"
  secondary-ink-dark: "#B1B2B7"
  timer-surface: "rgb(95% 92% 87%)"
  timer-surface-dark: "#292A2D"
  rule: "rgb(68% 55% 36% / 30%)"
  rule-dark: "rgb(139 141 149 / 38%)"
  rule-contrast: "rgb(36% 28% 22%)"
  rule-dark-contrast: "#B1B2B7"
  accent-ink: "rgb(70% 20% 12%)"
  accent-ink-contrast: "rgb(57% 20% 12%)"
  today: "rgb(0% 39% 23%)"
  today-dark: "rgb(40% 85% 65%)"
  today-contrast: "rgb(0% 32% 23%)"
  today-dark-contrast: "rgb(55% 94% 75%)"
  income-ink: "#326349"
  income-ink-dark: "#9ED0AA"
  income-ink-contrast: "#234A35"
  income-ink-dark-contrast: "#B5E7BF"
  finished: "rgb(64% 32% 0%)"
  finished-dark: "rgb(100% 70% 36%)"
  finished-contrast: "rgb(51% 24% 0%)"
  finished-dark-contrast: "rgb(100% 82% 54%)"
  warning: "rgb(50.6% 33.3% 11%)"
  warning-dark: "rgb(88.2% 71.4% 47.8%)"
  warning-contrast: "rgb(40% 23% 5%)"
  warning-dark-contrast: "rgb(100% 84% 63%)"
  completed: "rgb(48% 44% 40%)"
  completed-dark: "#7E8087"
  completed-contrast: "rgb(38% 35% 32%)"
  completed-dark-contrast: "#989AA1"
typography:
  display:
    fontFamily: "Georgia"
    fontSize: "32pt"
    fontWeight: 400
    letterSpacing: "-0.5pt"
  headline:
    fontFamily: "Georgia"
    fontSize: "23pt"
    fontWeight: 400
    letterSpacing: "-0.6pt"
  title:
    fontFamily: "Georgia"
    fontSize: "21pt"
    fontWeight: 400
  countdown:
    fontFamily: "Georgia"
    fontSize: "21pt"
    fontWeight: 400
  body:
    fontFamily: "system-ui"
    fontSize: "13pt"
    fontWeight: 400
  event-title:
    fontFamily: "system-ui"
    fontSize: "14pt"
    fontWeight: 600
  label:
    fontFamily: "system-ui"
    fontSize: "11pt"
    fontWeight: 400
  timer:
    fontFamily: "system-ui"
    fontSize: "23pt"
    fontWeight: 600
    fontFeature: "tabular-nums"
rounded:
  input: "4pt"
  leaf: "5pt"
  timer-button: "6pt"
  card: "8pt"
spacing:
  tight: "4pt"
  label-gap: "6pt"
  control-gap: "8pt"
  list-gap: "10pt"
  card-inset: "12pt"
  panel-inset: "16pt"
components:
  event-card:
    backgroundColor: "{colors.paper-surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
    padding: "{spacing.card-inset}"
  event-card-dark:
    backgroundColor: "{colors.graphite-surface}"
    textColor: "{colors.ink-dark}"
    rounded: "{rounded.card}"
    padding: "{spacing.card-inset}"
  creation-button:
    backgroundColor: "{colors.terracotta}"
    textColor: "{colors.contrast-paper}"
    rounded: "{rounded.card}"
    size: "31pt"
  timer-start:
    backgroundColor: "{colors.terracotta}"
    textColor: "{colors.contrast-paper}"
    rounded: "{rounded.timer-button}"
    size: "32pt"
  icon-selection-field:
    backgroundColor: "{colors.ivory-canvas}"
    textColor: "{colors.ink}"
    rounded: "{rounded.input}"
    height: "38pt"
  featured-calendar-leaf:
    backgroundColor: "{colors.paper-surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.leaf}"
    width: "54pt"
    height: "65pt"
  secondary-calendar-leaf:
    backgroundColor: "{colors.paper-surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.input}"
    width: "42pt"
    height: "51pt"
---

# Design System: Countdown Manager

## Overview

Release 1.46.0 uses the existing release-help sections with the native `square.and.arrow.up`,
`arrow.uturn.backward` and `note.text` symbols for backups, undo and longer event notes.
The existing 13-point body, 12-point semibold section labels, Graphite palette and native control families apply.

The read-only `Что нового` window introduced in 1.19.0 reuses the Settings header (Georgia 21, 49-point
height, 16-point insets), system 13-point explanatory text, standard SF Symbols for each release’s explanatory sections, `AuroraPanelCanvas`, and the shared primary `Понятно` action in a fixed
58-point footer. Its 430×560 content scrolls between header and footer. Native title-bar close,
Escape and Return retain normal window semantics. Release-specific text uses the same component
without introducing another visual/action family.

**Creative North Star: "Warm Calendar Leaves"**

Countdown Manager uses warm paper and terracotta calendar leaves to make a small dated-event utility feel tangible. Georgia gives event names and dates an editorial character; compact native system text keeps actions, settings, and checklists legible. The dark appearance uses neutral graphite surfaces and neutral light text; terracotta calendar leaves preserve the warm identity.

This is a record of the completed native macOS implementation, adapted from the user-approved imported HTML and corrected icon-field reference. It is not a seed or a web implementation specification. SwiftUI and AppKit remain authoritative for native controls, focus, accessibility, and platform metrics.

**Key Characteristics:**
- Warm ivory in Light, neutral graphite in Dark, and terracotta accents in both.
- Georgia calendar numerals and event headings with native system controls.
- A compact retained panel with a distinct timer strip and fixed service actions.
- Calendar leaves provide the signature; quiet tonal surfaces group events and checklists.

## Accepted dark appearance — 29 October 2026

The Product Owner selected **Graphite** in the Lavish palette review and explicitly extended
it to the mini-panel, dialogs and popups. This replaces the former brown/cream dark neutrals
across all application surfaces. Light colors, layout, typography, calendar accents and semantic
Today/finished/warning/error colors stay unchanged. Native controls retain AppKit drawing;
HTML chrome/control colors were illustrative, not new production tokens. File contents keep their
own colors. The timer completion alert and application-owned file/modal dialogs follow the app's
selected appearance through their native appearance source, including when it differs from macOS.

## Colors

The shipped `Resources/config.yaml` defines default color and component-role bindings. An isolated
or user profile may supply overrides for both windows or for each surface. Retain the existing
native controls, role semantics and appearance/contrast selection when editing a binding. The
values in this document describe the accepted default appearance. `ApplicationPalette` resolves
role references and appearance variants before rendering.

A warm ivory and terracotta palette is paired with neutral graphite dark surfaces; green and ochre carry specific time states rather than a second decorative identity. Frontmatter preserves the sRGB values used in Swift as CSS percentages or exact 8-bit HEX values, including stroke alpha. The light/dark and Increase Contrast branches are paired semantic roles, not a generated tonal scale.

### Primary

- **Terracotta:** creation controls, selected timer presets, calendar month bars, focus outlines, and favorite stars. Dark mode uses its lighter counterpart; Increase Contrast selects the explicit contrast branch.
- **Accent Ink:** the future-day relative label and selected preset text. Light mode has its own darker text color; dark mode reuses the accent.

### Secondary

- **Today Green:** today's state and count, using the corresponding appearance and contrast branch.
- **Income Ink:** sage-green amounts for income received in Money, with corresponding appearance and contrast variants.
- **Finished Ochre:** timer completion status; the completed timer strip overlays this color at 10% opacity.
- **Warning Ochre:** today's editor expiry explanation, separate from destructive or invalid state red.

### Neutral

- **Ivory Canvas / Graphite Canvas:** panel background and fixed service footer.
- **Paper Surface / Graphite Surface:** event cards, calendar leaves, idle timer, and the inline emoji catalog. Increase Contrast makes light surfaces white; elevated dark surfaces use the lighter graphite tone.
- **Timer Surface:** running and finished timer strip, in both appearances.
- **Ink / Secondary Ink:** primary content and supporting date, count, hint, and service text.
- **Rule:** dividers and outlined controls. Increase Contrast uses opaque, stronger rules and adds explicit event-card outlines.
- **Completed Neutral:** completed checkbox marks; completed content stays readable and directly actionable.

Native semantic red is used for validation and errors; do not replace it with an invented fixed RGB token. Accent fills use accent at 10% opacity normally and 22% in Increase Contrast; accent borders use 50% normally and full opacity in Increase Contrast.

## Typography

**Display Font:** Georgia, resolved by macOS.
**Body Font:** the native macOS system font through SwiftUI `.system`.
**Label/Mono Font:** system text; timer numerals and preset values use monospaced digits rather than a separate font.

**Character:** restrained serif emphasis sits within a functional native interface. Font sizes in frontmatter are macOS points, not CSS pixels; SwiftUI owns default line heights and native control metrics.

### Hierarchy

- **Display:** featured calendar day (32 points); secondary leaf day uses 25 points, both with compact negative tracking.
- **Headline:** featured event title (23 points), negative tracking, and up to two lines. Empty-state heading uses 24-point Georgia.
- **Title:** editor and settings headings (21 points).
- **Countdown:** the mini-panel's full featured relative label, `Сегодня`, `Завтра`, or `Через N дней`, in 21-point Georgia. Today uses green; future days use accent ink.
- **Body:** settings use 13-point system text; form content and checklist text mostly use 12 points; secondary event names use 14-point semibold.
- **Label:** metadata and secondary labels mostly use 11 points. The mini-panel date is 13-point semibold and the list counts are 15-point semibold. The functional featured-state label uses 10.5 points; small service text uses 10 points. Calendar month labels use 10-point semibold on featured leaves and 9-point semibold on secondary leaves, with tracking of 0.7 and 0.5 points respectively.
- **Timer:** running countdown uses 23-point semibold tabular numerals; preset values use 11-point medium or semibold when selected.

**The Calendar Leaf Rule.** Use the leaf to carry the actual month and day; the larger featured leaf sits on the right and secondary leaves on the left.

**The Native Control Rule.** Preserve native text entry, checkbox, date, menu, focus, disabled, and keyboard behavior when extending the interface.

## Layout

The native status-item panel is retained at 390 × 600 points: a 60-point timer strip above a 540-point manager area. List, editor, and settings replace the internal manager screen. There are no responsive web breakpoints; content scrolls within the native panel.

The mini-panel puts the current date on the left and the section selector on the right in a shared row. It abbreviates the month when the full date would run into the selector, and the accessible date still names the full month. Each populated list uses a single count on the left and its creation actions on the right below that row. The selected favorite, if any, comes before ordinary events. Without a favorite, all cards remain compact. The header has 16-point horizontal insets and 12-point vertical padding. The scrolling list uses 12-point side insets, 10-point gaps, and 12-point card padding. The service footer is fixed below the list at 33 points high with 18-point side insets.

Editor and settings headings occupy a 49-point header with 16-point side insets. The editor's form scrolls while its 58-point bottom action row stays fixed. Form content reserves a 4-point focus-ring inset and separate scroll-indicator clearance. Settings uses 16-point group spacing, 12-point internal group spacing, and 16-point side insets. The icon field is full-width and 38 points high; weather, favorite and retain-after-date checkboxes form the next distinct group after a 13-point gap. Retention is third, with its short explanation directly beneath it.

The desktop window uses a separate browser/details split. Its icon-only native
segmented control switches collection/grid and feed/list, retaining names and hover help.
One favorite stays above month-and-year sections; empty months and duplicate favorite rows are
omitted. A muted date range and a thin divider introduce each nonempty Monday–Sunday group
within its month in both modes. Retained past ordinary events form one last `Прошедшие` group, recent first. A past favorite
stays featured above all groups without duplication; mini keeps its plain list, with ordinary past
events last. `Вчера`/`N дней назад` uses secondary ink in both surfaces. Section headings use 20-point Georgia, with 24-point section gaps. The event and record grids use
180-point cards with 12-point gaps. Resizing wraps whole columns and keeps card widths stable
when crossing a column threshold. List rows fill the available width and use 10-point gaps.
Events and Records switch directly between grid and feed. Event month and week headings are laid
out together with their cards. Calendar, title and metadata keep their view identities, and wrapped
titles align each line to the leading edge. The desktop footer
contains navigation and settings, not timer controls; the compact panel's timer is unchanged.

Desktop checklist completion/reopening animates only the persistent task rows with a 150 ms
ease-in-out; Reduce Motion disables this movement. It does not animate the entire inspector or
disable sibling controls. Under `Впереди`, the desktop overview places the current date and eligible
forecast for today on the same metadata line. The date position, line height and content below
remain stable when weather is absent, disabled or loaded; absent weather exposes no placeholder.
Ordinary feed rows align the calendar with the top of the title; their remaining-day label
sits at the upper right. Date and eligible weather share one line, with temperature after
the date, and checklist progress/paperclip count share one horizontal summary. Rows use a
compact height without a separate weather slot or vertically stacked counts. The featured
favorite places date and weather inline on a full-width row below its title/calendar identity.
Ordinary grid cards retain separate date/weather rows with a reserved
16-point weather slot, including when the forecast is absent. That empty slot contains no
visible or accessible placeholder. Mini-panel layouts are unchanged.

The desktop detail action group uses neutral primary ink for the outline star, pencil, copy, PDF export and trash.
Only a selected, filled favorite star uses the accent color. Color communicates favorite state,
not a permanent difference between otherwise equal icon actions; mini-panel controls are unchanged.

### Records

A native text segmented control selects Events or Records on each surface. Records reuse the
paper/graphite card surfaces, browser selection treatment, Georgia headings and existing
checklist and material components. In the mini-panel, the populated Records list shares the
Events header layout and create button. Its count is the single heading, with one create action
at the trailing edge. A record starts at its title. Compact records use the
mini-panel's existing material disclosures, while desktop records display the expanded
checklist and material sections in the retained inspector. Desktop grid cards fill the same
width and height within each row, using the shared event grid's row measurements and keeping
record content top-aligned. The record editor uses the
existing native title, note and material fields, shared Save/Cancel actions and delete
confirmation. The description counter starts at `0/500` and turns red when the draft exceeds
500 characters. The empty state uses the existing Georgia heading and primary action family.

A lifted record follows the pointer and stays in its column in the two list views. The layout
opens a gap at the destination and moves the affected neighbors into their preview positions.
Positions animate over 150 ms and update immediately with Reduce Motion. The mini-panel title starts the drag, leaving the edit,
checklist and material controls independently interactive. In the desktop browser the card
starts the drag. The card's accessibility actions move it one position up or down.

### Money

The Money section extends the existing segmented selector on both surfaces. The mini-panel
keeps its 60-point timer strip, date header and fixed service footer. Its paper or graphite
summary puts the current balance in Georgia above today's spending and income. The creation
button stays in the summary and the daily list with pencil and trash controls scrolls below it.
The desktop puts the same current balance across the window above chart and inspector. The
first-entry action uses a labeled button. After setup, the standard pencil symbol sits beside
the amount and shows the adjustment label on hover. At narrow widths with a long balance,
the pencil sits beside the heading and the full amount uses a smaller single line below.
Its 28-point focus outline sits inside a 44 × 44 pt click target. The mini-panel uses the
existing editor surface and the desktop uses its native sheet. Amount input uses the native
field chrome and keyboard focus.
The desktop combines period totals and the spending chart with a day inspector. The cash-flow
and History ranges use the same native segmented control with the shared selected-segment tint.
Both accept the tint at `buttons.selected_segment.tint`. The former History range color keys remain
valid entries in existing configuration files.
The chart uses terracotta for a selected point and keeps it readable by label.
Its pinned native chart selector switches between the two-row cash flow chart and monthly History.
The two chart modes keep independent vertical viewports.
In Today, a terracotta horizontal expense bar and sage-green income bar share a zero-based ruble
scale. For up to 12 operations, directly labelled signed amounts identify the segments independently
of color. Interaction highlights the segment and its amount together, with a tinted keyboard focus
fill on the amount control. For a day with 13 or more operations, use two solid bars with totals
and subdued counts beside the lane headings. A nonzero aggregate smaller than a pixel uses a thin
mark. The complete list and its count stay in the scrollable day inspector.
For the longer periods the cash flow chart aligns
terracotta expense bars above sage-green
income bars on a common date axis. Each row names its own ruble scale and reports its exact
selected amount. A shared date target spans both rows for click, focus and selection.
At the desktop height floor the chart uses a compact arrangement that keeps both rows and their
common date axis visible initially. When the plot fits horizontally, date labels use their measured
width and align with the date columns even when each bar is narrower than its label.
The transaction map uses the existing Money chart card below the chart in the left scroll
area. Terracotta expenses and green income share one rectangular mosaic. Each day or month
occupies a contiguous region. Chronological columns read from left to right and their dates
read from top to bottom. Compact columns may stack consecutive periods. Each region uses one
configured semantic fill for expenses and one for income. A single title and the signed
amounts identify the date and both types where space permits. The legend explains that areas
are comparable within each color. Hover and accessibility expose the full date and both
amounts. Operations use the existing configured tones and expose the description and signed amount.
Date buttons animate to 99% while pressed and ease back on release. With Reduce Motion they
dim briefly. Releasing outside the original hit area cancels activation. Each date region
uses one focus indicator and one hit target across both colors. A native segmented control
above multi-day maps switches between dates and names. Day tiles group matching labels and
are read-only. Period name tiles add the share within their color and open a dated list
in the inspector. A stroke marks the selected group. Use the date button press treatment
for group buttons. Show repeated counts with the amount and offer full labels and details
in Smaller amounts when space runs out. Group rows in that list also open the inspector.
The full smaller amounts row is a click target,
including its chevron, title, and padding. The disclosure shows every value that does not fit on
its tile. Hover over either member of a visible pair to outline its tile and tint its row.
Both effects fit inside the existing frames. A date region that supports activation appears
in the disclosure with supplemental read-only amounts. A narrow date region can be opened
from its disclosure row. Colors use the resolved `money.spending_tiles` bindings.
History draws terracotta expenses and sage-green income on one zero-based scale. Round
markers show the exact position of each month, including the current month. The selected
month uses a vertical guide and larger markers. The set and positions of date labels remain stable
when choosing a month. A labelled toggle shows or hides each
line, and the scale stays stable while toggling. Exact visible-series amounts appear beside
the selected month. Keep keyboard focus on the plot for arrow navigation and use the
selected markers and date to show selection, with no blue outline around the plot.
The History inspector shows a month heading and a scrollable daily summary. Date, spending and
income are aligned in columns, with padding inside the rows and thin dividers between them.
Each amount keeps its currency on the same line. The table stacks labeled totals when its widest
amounts need more room than the available columns.
The rows are read-only. The day inspector in Income and expenses provides the existing individual
operation rows and actions.
Both surfaces use sage-green ink for incoming amounts and nonzero received totals.
Operation signs and type labels distinguish income and expenses independently of color.
The chart and day inspector have a thin resizable divider with the same pointer target and
cursor as Events and Records. Help and First Steps use the day inspector's space and resize
with it. The chart and its controls reflow within the left pane as its width changes.
Both lists and the shared editor use the native named inline deletion confirmation.
The editor and monthly report use the desktop's existing native sheet family.

The desktop Money command bar uses the same rounded search field as Events and Records, with
a trailing clear action. The right pane shows the entire-journal scope and a native segmented
transaction-type filter above the results. A native menu fits the smallest pane if the segments
cannot show all their labels. Reuse the desktop operation row and pencil, with a full date beneath
the label and the same signed amount treatment. On narrow rows with wide amounts, put the amount
and edit action on their own line so the description can use the available width. The balance and
chart remain visible during search. The results pane fits the same minimum width as the day inspector.

## Elevation & Depth

Depth is primarily tonal. Event cards are quiet paper surfaces without general drop shadows; Increase Contrast adds a one-point outline. Thin rules separate timer, headings, settings groups, and fixed action regions. Calendar leaves retain a restrained rotation (3 degrees featured, 2 degrees secondary), without a drop shadow. Their one-point outline is inset within the clipped silhouette to keep the edge clean.

**The Paper Depth Rule.** Use tonal surfaces for event grouping and reserve the slight rotation for calendar leaves; do not add blurred shadows to their edges.

## Shapes

Cards use softly squared corners (8 points), fields use tighter corners (4 points), featured calendar leaves and preset selection backgrounds use 5 points, and timer-start buttons use 6 points. Secondary leaves use 4 points. Preserve these roles rather than turning every control into a pill. Calendar leaves clip their terracotta month strip and paper numeral area to one silhouette.

## Components

### Buttons

Choose the size and shape of each hit target using the guidance for its platform, control and
surface. The complete intended target, including transparent padding within its shape, accepts
input. Use the existing control family to keep adjacent targets consistent and distinct.
[Apple accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility#Mobility).

Creation is a compact terracotta square (31 × 31 points, 8-point corners); timer start is 32 × 32 with 6-point corners. Both use light content in light appearance and dark content against the lighter dark-mode accent. Event header actions use SF Symbols within their compact slots. Save and Cancel keep native bordered-prominent and bordered button styles, large control size, default/cancel shortcuts, and platform focus and disabled states. Plain service actions remain visually quiet. Custom plain buttons do not add an invented universal hover animation; native keyboard focus remains available.

Desktop event details order favorite, pencil, copy (`doc.on.doc`), PDF export (`arrow.down.doc`)
and trash in the existing `AuroraSymbolAction` family. Copy and export use neutral ink, equal
28-point targets, hover help and accessible names. Featured and ordinary mini-panel cards keep
three targets in the order favorite, pencil and a neutral ellipsis action menu. The native menu
offers `Сохранить в PDF…`, followed by `Создать копию…`, with the same symbols as desktop.
The ellipsis menu accepts clicks throughout the same square target as the neighboring pencil.
The ordinary mini header keeps its 51-point height and existing title width.

In desktop event and record headers, pressing an enabled action scales its symbol to 0.96
while keeping the complete hit target. With Reduce Motion, the held symbol dims in place.

The copy opens the existing editor as `Копия события`, with date focus, the same scrolling form
and fixed Save/Cancel footer. A past source adds a quiet explanatory caption by the date field.
Copying reserves the same editor ownership across surfaces. The native icon field, checkbox group,
subtask rows and material sections retain their established component families.

Week creation extends this existing family. In the desktop `Создать день` menu, `До конца недели…`
follows a separator; on Sunday the label becomes `На следующую неделю…`. The mini-panel adds a
full-width secondary action beneath the existing inline single-day choices. Its empty state adds
the same action as a fourth 260-point-wide, 32-point-high secondary button; it does not restore an
otherwise absent header or introduce another toolbar control.

The week preview follows the editor's internal mini-panel/native desktop-sheet family: 21-point
Georgia heading, 49-point header, 16-point insets, scrolling content and a fixed 58-point action
row. Rows use the existing calendar leaf, weekday and exact-date roles, with `Уже есть` or
`Будет создан` as plain status text. The list fits one through seven days by scrolling rather than
moving its actions offscreen. `Создать N дней` reuses the native prominent Save/Create action;
`Отмена` keeps the native cancel treatment. No additional decorative icon, group-level Undo row
or success toast is introduced. Light, Graphite Dark and Increase Contrast use the shared palette.
The inactive underlying list remains mounted but is excluded from interaction and accessibility.
Changing the civil day refreshes the range with a visible explanation and requires another Create;
the old confirmation never silently commits the newly displayed range.

### Subtask order

The current checklist row is the drag source on both surfaces. A lifted row keeps its text,
checkbox and existing actions on a softly tinted surface with optically equal margins
around the checkbox and transfer symbol. The right edge accounts for the inset of the
symbol within its hit target. The row keeps its checklist column and tracks the vertical
grab offset between the top and bottom of its group. Adjacent rows animate into their
prospective positions with the existing 150 ms ease-in-out. Reduce Motion makes position
changes immediate. Mini-panel disclosure reserves enough horizontal space for the highlight
outset while clipping the list vertically. The checklist adds no visible reorder buttons.
The original active/completed ordering groups and compact disclosure remain.
The shared editor uses the same order, with new editable rows at the end of the incomplete group.
In the mini-panel, a completion click changes the group placement immediately so two
checkbox labels cannot slide through the same row. Drag continues to animate neighboring
positions.

### Subtask transfer

The single-subtask design accepted on 16 November 2026 extends the existing checklist row with
a neutral trailing `arrowshape.turn.up.right` SF Symbol. It is a separate action beside the native
checkbox/text completion control, with `Перенести на другой день` help and a subtask-specific
accessible label and a value stating whether its date selection is open or closed. Completed
rows leave its 28-point area blank so that line wraps and row height stay stable when
completion changes. In desktop details, the target is centered on the first line of
the checkbox label, including when a long subtask wraps. The checklist heading and count keep their existing
geometry, with no group-level transfer button or explanatory block above the list.

Activating the arrow reveals compact native date and event-selection fields immediately below
that subtask. `Отмена` and `Перенести` use the existing native secondary/primary action family.
The mini-panel keeps its disclosure behaviour and the desktop checklist remains expanded. The
inline fields belong inside the existing event card or detail area, without an extra card,
application-owned popover or sheet. Light, Graphite Dark, Increase Contrast and Reduce Motion
follow the shared checklist and field roles. The arrow and completion control have independent
hit targets and keyboard/accessibility actions.

### Desktop search matches

The existing 180-point command-bar field uses `Поиск по событиям` in collection and feed. A matching
subtask, filename or link adds one 12-point secondary-ink line, 6 points below the existing card
title. The displayed active/completed checklist order takes priority, followed by filenames and
links in saved order. Long text starts near the match. The snippet displays hard line breaks as
spaces and shows the matching text by itself when the available width cannot fit the context.
Completed subtasks retain strikethrough.
The card's existing padding, calendar leaf, metadata, count and selected outline supply its structure.
The featured favorite uses the same text line beneath its Georgia title.

Matching ranges in titles, snippets and detail notes/checklists receive only the shared accent
foreground color, including its Light/Dark/Increase Contrast branches. Font family, size, weight,
tracking and line height inherit the existing text role. This color-only treatment was accepted
on 17 November 2026 after the prototype's heavier matching text changed letter widths.
The expanded detail checklist keeps every task and its existing checkbox/transfer controls.
An empty query removes snippets and highlighting. The existing empty-search composition uses
`Попробуйте другое слово или покажите все события.` with its existing return action.

### Timer Presets

One to nine configured durations share a 32-point high row with 2-point gaps and at least
30-point targets. The selected 5-point-corner surface carries accent tint, a one-point rule,
and semibold text. A tinted surface indicates keyboard focus. Left/right commands move
selection. The selection background slides with ease-in-out over 180 ms; labels update
immediately. Reduce Motion makes selection immediate.

On ordinary first opening the idle timer shows the configured initial selection without a preset focus
outline. Choosing the timer lesson explicitly moves focus to the selected preset.

### Cards / Containers

In the mini-panel, each dated event and its checklist share one card. Only the selected favorite is featured: Georgia title, larger right-aligned calendar leaf, and a separate relative-label line. Eligible weather follows the full date beneath the title, separated by a middle dot; the relative-label line contains no duplicate forecast. When no forecast is eligible or event weather is disabled, the forecast and its separator are absent. Ordinary cards put a smaller leaf on the left and use compact date/count/weather metadata. Notes and checklists remain inside the same event block; individual subtask rows have no horizontal separators. Desktop ordinary grid cards retain separate date and reserved weather rows; feed rows, the featured favorite and compact details use inline date/weather as described above.

### Inputs / Fields

Title, note and subtask text fields use the native rounded-border bezel and native focus ring only. Do not overlay a second border or accent focus outline on these controls. The separate emoji selection control owns its custom outline. Date selection stays a native field-style DatePicker; weather/favorite and settings toggles stay native checkboxes. Native focus, selection, accessibility, validation, and disabled presentation remain authoritative.

The optional note field is always visible, including when empty. Its label is `Заметка · необязательно` and its placeholder is `Пара слов о событии`. The label and count relative to the configured limit use native caption and caption2 roles. The multiline native text field inherits the editor’s 13-point body text, reserves three lines, grows to six, then scrolls vertically. Longer input stays whole in the draft. The counter turns red and Save is disabled if the draft exceeds its allowance. Existing longer notes remain fully visible and may be preserved or shortened under the [saved-note allowance in PRODUCT.md](docs/PRODUCT.md#primary-interface). There is no note disclosure action.

The `Значок` field is an outlined selection control with label, selected emoji or `Без значка`, disclosure chevron, and a separate clear target when selected. Clearing does not disclose the picker. Its inline picker uses eight compact presets followed by the larger catalog. Disclosure uses height and opacity over 200 ms; selected-value opacity takes 120 ms. Reduce Motion makes both immediate. The inline catalog uses the same paper surface and border language rather than a separate window.

### First steps and contextual help

First Steps occupies the available list area of the mini-panel or the details pane in the main
window. It uses a Georgia heading and the established Aurora action family to open the real
editor or timer. The adjacent calendar, timer, browser and service actions keep their normal
layout. How to Use in the footer opens a native searchable list of short task answers with a
First Steps action and keyboard return from the editor. On macOS 14 and later, this flow uses
a tinted surface for the focused button, topic, search field or lesson action. The native Help
action uses the same tint when it is the first responder. The footer Help button opens in its
neutral appearance and shows the tint when keyboard navigation brings focus to it.
Help topics use one full-width disclosure target, with the chevron on the left and consistent
leading alignment for all answers and their actions. Topics for the current section appear
first, and the search includes topics from the entire app.
A pointer click changes the chevron and
answer visibility while the topic row stays neutral. Keyboard interaction can tint the focused
topic. The search field uses a thin neutral border
and a compact trailing clear button.

A lesson uses one softly tinted in-flow message with a small pointer to the visible action. The
star, first checklist checkbox and timer controls retain their native actions and accessible names.
Each target exposes the same hint through accessibility, and the message has an explicit close
button. The opening guide uses the native transient popover anchored to Mars; its two buttons open
the established mini-panel and desktop window. Use the existing Light, Graphite and Increase
Contrast colors and disable popover motion when Reduce Motion is enabled.

### Deletion confirmation

Desktop details and the shared editor use the same inline card for events and records. The
native trash symbol and a thin semantic red outline mark the card. A semibold title names the
saved item, followed by secondary-ink text about permanent deletion and original files. The
neutral Keep It button and the red-accented Delete Event or Delete Record button use distinct
native button treatments. Increase Contrast strengthens the outline. The card transitions locally
for 180 ms. Its actions become available at the fully visible endpoint, and focus moves to Keep It.
The event and record detail trash buttons follow the system's keyboard navigation setting.
Cancel restores the opening action's focus in editors and in desktop details when macOS
includes buttons in keyboard navigation. On macOS 14 and later,
pointer-triggered focus moves keep the standard button appearance, and keyboard interaction
shows the native focus indicator. Reduce Motion makes the transition immediate.

### Attachments

Desktop details, mini-panel cards and the shared editor order their note, `Подзадачи` and
`Вложения` content in that sequence. Subtask and attachment headings share readable semibold
weight and primary ink; the desktop checklist label is `Подзадачи`, not `Подготовиться`.
Desktop details use 24-point content insets and 20-point section spacing. A wrapping 27-point
Georgia title sits beside the smaller calendar leaf; a full-width 12-point date/eligible-weather
line follows, then the 22–23-point relative label. Forecast arrival does not introduce another row.
The saved empty note section is hidden; editor note entry and the empty checklist message remain.
Saved attachment sections disappear when empty; the editor still offers Add at zero.
Desktop saved summaries use a left-aligned two-column shelf, up to four files, with 10-point gaps
and a maximum width of 490 points. Preview canvases are 88 points high; filenames reserve two
12-point lines above secondary import-time size. Mini summaries use the first three files in
three equal columns, 8-point gaps and 68-point-high canvases, with two-line compact filenames.
A single file uses only the first column. Whole tiles are native buttons; canvas geometry remains
fixed through loading/failure. The bounded raster request must fit the shelf rather than enlarge
a compact row thumbnail. Mini all-files rows and the shared editor retain 36-point previews.
Photos use a thumbnail, PDFs show the whole first page, and movies show one static frame with a
small video indication. Other formats request a best-effort native preview. Loading and failure
keep the reserved area and the file-type fallback. The whole tile or row is one preview action.

Above four desktop files or above three mini files, `Показать все N` exposes the full saved
collection. Desktop opens the reader with the first file selected. The reader uses the retained
desktop window. Its top bar holds `К карточке`, the sidebar visibility control, the filename
and the native external-open action. A filename filter and file rows occupy the sidebar.
Rows use the existing file symbols and filename/size treatment, with a clear selected state.
The reader body uses the available width. Hide the sidebar to make more room for the file.
The mini-panel keeps its internal screen with `Вложения`, the Settings-style plain left
chevron and the derived footer count. Search, clear, no results and scrolling stay inside
the mini screen. Both file collections use saved order and remain read-only.
The shared editor keeps its full editable list and 36-point previews before Save and after
reopening. Preview loading/failure does not change the row area or disable editing.
Editor symbols occupy a fixed 18-point-wide column; filenames and size labels align across
PDF, image, movie and other file types instead of following each SF Symbol's intrinsic width.
Saved web links follow the same mini-panel disclosure family as attachments: a fixed-width
chevron, 12-point semibold primary-ink heading, trailing neutral count and one full-width click
target. Start collapsed; retain the mounted session's state on hide/show. Collapsed link rows are
removed from interaction and accessibility. Desktop links remain an expanded detail section;
no mini-panel disclosure is copied into the desktop. Its expanded heading has the same trailing
neutral count and native link symbol as desktop attachments' count/paperclip. Checklist progress,
attachment count and link count in details all use value then symbol in one trailing column. An empty saved links section is absent.
The editor uses the existing SF Symbol `trash`, native rounded fields, and separated Add spacing.

The mini-panel uses a collapsible attachments section inside the same event card. Its disclosure
rotates one fixed chevron, as subtasks do; expanding or collapsing must not move the heading
or count horizontally. Both surfaces
use the event's pencil to edit that saved event. The copy symbol opens a new-event draft. Saved desktop sections contain no
`Изменить список…`, `Добавить подзадачи…`, `Добавить заметку` or attachment add/change button,
including empty sections. Direct subtask checkboxes, file opening and `Показать все N` remain.
Attachment rows can be added or removed in the shared editor before Save, with
Cancel preserving saved files. Long names truncate with their full name available as help.
Saved desktop files open directly in the reader. PDF keeps its own page colors and uses
a document toolbar with zoom, document-wide fit width and page position. All pages share the
same scale in the continuous vertical reader. Plain text follows
the app appearance with selectable, wrapped text, a size control and an in-file search with match
navigation. Command-F focuses the search field, and Return or Shift-Return changes the match.
Still images preserve their content colors and offer fit, 100% and zoom. Native file browsing
and document scrolling retain separate controls. `К карточке` and Escape return to the
retained browsing surface. The mini preview uses its internal 390 × 540 screen, Georgia
`Вложение` heading, plain Back chevron, filename and `i из N` position. Its navigation uses
the same saved-order boundaries and returns to the originating card or library.
A separate `Открыть в приложении` action launches the default app. Missing copies keep
their filename/navigation and unavailable state. Other formats use the native fallback.
Videos do not autoplay.
Only the editor and deletion confirmation explain that copied attachments are deleted with
the event on expiry when retention is off, or on explicit deletion, while originals remain untouched.
The third event option `Сохранять после даты события` explains that the event and its files remain
until explicit deletion. Turning it off on a past event invokes the existing inline deletion
confirmation at Save. Saved summaries and file libraries
do not include that warning. Import progress and errors use native, readable controls.
The editor counter shows the active limit: Add is disabled at or above it with a visible explanation,
and removing a file enables Add when the count is below the limit. Oversized picker batches report remaining
capacity and add nothing. Collections above the active limit are displayed in full, preserve their
files and allow removal/unrelated edits; their counter must not imply corruption or force truncation.

Desktop browser cards also show a neutral 11-point paperclip/count summary only when attachments
exist, separately from the user's emoji. Ordinary grid cards stack it below checklist progress
inside the existing status host, so narrow cards can fit both. Feed cards and the featured favorite
use one compact status row. Zero attachments add neither a visible symbol nor an accessible zero state.
The saved-link indicator follows this same status family: system `link`, neutral 11-point medium
count, no zero placeholder. Grid cards stack it below file count; feed and favorite include it in
the same horizontal status row. It is a summary rather than another interactive control.
All three desktop browser summaries use number/progress before the SF Symbol, tabular digits,
a 6-point internal gap and an 18-point symbol column. In grid cards the symbol columns align at
the right; favorite/feed retain the value-symbol order in their common status row. Detail section
headers reuse the same value-symbol metadata style. Mini-panel disclosures keep their own treatment.



The featured desktop favorite places date and forecast inline on their own full-width row
below title/calendar identity. This preserves room for both in a narrow browser pane; ordinary
collection-grid metadata keeps its existing layout.

### Material intake

Saved event drop targets use the existing 8-point event silhouette, accent tint and a stationary
2-point accent outline only while targeted. They add no resting upload container or add button to
saved material sections. Number/symbol summaries and mini disclosure state remain unchanged.
The context menu adds `Вставить текст как вложение…` to the saved card.

Text composition follows the shared editor: 21-point Georgia title in a 49-point header, 16-point
insets, native rounded filename field, a scrolling 13-point system text editor and a fixed 58-point
Save/Cancel-family action row. Its content has no note-length limit. Desktop reuses its native sheet;
mini uses the retained 390 × 540 manager surface beneath the timer. The existing event editor stays
mounted and inactive while its nested text composer is visible. Native text editing and Paste remain
available. Saved-event additions add no status row, Undo button or replacement toast. The primary
Create action and existing editor Save share `auroraPrimaryAction()` so native button style, size,
Aurora tint, Increase Contrast branch, foreground and typography cannot drift between them.

### Navigation

On macOS 27 and later, the mini-panel fades in through AppKit when opened from the status item
and uses the system utility-window transition when closing. It stays anchored below the icon.
Reduce Motion makes both actions immediate. Each press updates visibility during a transition.
The status item stays highlighted until the panel closes. AppKit tracks the highlight in accessory
mode. After the first desktop opening, the button displays the retained panel's visibility on its
own stable background, and only the Mars glyph rotates. Earlier macOS versions keep the existing
instant ordering and button appearance.

The mini-panel's fixed list footer carries local-storage reassurance, an `Открыть основное окно` button, a small settings gear, and Quit. The window button opens or brings forward the retained desktop window. The gear symbol is 14 points in a 22-point activation area. Mini-panel settings has an explicit back control and a Georgia heading. The desktop settings pane instead has its Georgia heading on the left and an `xmark` close control on the right; Escape and backdrop clicks also dismiss it. Settings groups are functional labels with native controls; update and diagnostic rows are actions without navigation arrows. Inactive list content is removed from interaction and accessibility while the editor or settings is active.

Desktop Settings, create/edit and the week preview share one native SwiftUI sheet mechanism,
including system appearance and opening/closing animation. macOS owns timing and Reduce Motion.
The underlying event interface remains inactive until native dismissal finishes. Settings closes
through its cross, Escape or an outside click on parent content. Editor dismissal uses explicit
Save or Cancel. The week preview uses Create or Cancel and shares the cross-surface editing
reservation. Diagnostic Save is nested under Settings and blocks dismissal while export is active.

The language setting uses the same native pop-up style as appearance, with options named `English`
and `Русский`. Selecting a language updates the labels within the current Settings surface immediately.

Archive actions in both Settings screens use the service row family with upload, download
and conditional undo symbols, a full-width hit area and a short unencrypted-file reminder.
Native file panels carry file selection. Undo opens the comparison directly. The native
alert displays a warning in the destructive color above aligned current and incoming counts.
A separate native checkbox enables the destructive action only for this presentation.
Cancel remains the safe default.

### Mars identity and opening motion

The Dock icon uses the status-bar Mars geometry and body/stripe colors. Light has tile
`#f5f1e8`, planet `#303038` and stripe `#b44e38`; Dark has tile `#211c19`, planet `#f0eee9`
and stripe `#ef9b81`. The stripe is colored and the three craters reveal the tile. Status-bar
Mars has no tile and retains transparent craters; its colors follow its effective appearance.
System icon styling remains separate from the application's window theme.

Opening the mini-panel or desktop starts one full, linear revolution of the status-bar Mars
symbol over 12 seconds, then stops at the original orientation. The Dock icon always stays static
in its new palette; the opening gesture does not replace or animate its artwork. The status symbol
rotates only while it displays idle Mars; favorite and timer presentations interrupt it without
resuming that turn. Each later opening can start a fresh turn, with no loop or restart from ordinary
updates. Reduce Motion keeps Mars static and stops an active turn; disabling it does not start motion.
Completion and cancellation restore ordinary status presentation; no new setting or saved event state
belongs to this effect.

### Calendar Leaves

A real month label sits in a terracotta strip above the Georgia day numeral, without a leading zero. The strip fills the top edge and rounded upper corners without an uncolored inset. Featured leaves measure 54 × 65 points; secondary leaves measure 42 × 51. The slight rotation and clean outline make this the signature material gesture, without a shadow. In the mini-panel, optional event emoji belongs immediately before the event title. In the desktop collection, feed, favorite cards and details, it belongs in the secondary date line, with no reserved icon space when absent. Empty and legacy calendar emoji are omitted from these event presentations because the leaf already carries the date; stored values remain available in the editor.

## Do's and Don'ts

### Do:

- **Do** use the paired light and dark semantic colors from AuroraInstrument, including Increase Contrast adaptations.
- **Do** preserve Georgia for featured event titles, calendar numerals, and internal screen headings.
- **Do** keep focus rings visible within scrolling forms and preserve native checkbox and date controls.
- **Do** respect Reduce Motion and keep the timer and fixed action rows available while forms scroll.
- **Do** distinguish the icon selection field from text entry and keep its clear action separate from disclosure.

### Don't:

- **Don't** replace semantic icons with text glyph approximations in production controls.
- **Don't** introduce panel motion or forced focus transitions into ordinary navigation.
- **Don't** make every event equally prominent; retain featured and secondary calendar-leaf sizes.
- **Don't** promote illustrative HTML previews in the sidecar into native control specifications.

Documentation boundary: extracted from `AuroraInstrument.swift`, `Views.swift`, `SettingsView.swift`, `CountdownTimer.swift`, and the supporting presentation constants; `docs/PRODUCT.md` supplies the accepted native behavior. The approved imported HTML establishes visual authority, while current Swift source establishes token values. Native captures were reviewed by the implementation and independent review passes; this document pass does not claim a separate capture run. The sidecar's HTML/CSS are illustrative light-appearance translations for a design panel, not runtime evidence or pixel-equivalent AppKit rendering. No pre-existing defect is canonized here.


## Executable native design contract

The accepted app identity is `native-calendar-graphite-v2`, independent of the application's release
number. `Resources/NativeDesignContract.json` records deployment and linked compatibility plus the
required native appearance matrix. `Resources/config.yaml` owns the shipped palette and bindings.
`ApplicationPalette.swift` resolves overrides. `AuroraInstrument.swift` retains the fallback recipe and shared
primary, secondary and symbol-action components. Use `auroraPrimaryAction()` for editor Save and
text-attachment Create, `auroraSecondaryAction()` for their Cancel actions, and `AuroraSymbolAction`
for direct event actions. Toolbar Event and Create-day use
`auroraToolbarAction()` and `AuroraToolbarLabel`; the date menu explicitly uses native
`menuStyle(.button)`, hides the framework indicator and places the standard neutral `chevron.down`
in that shared label. It retains its existing today/tomorrow/date choices without a second action. Surface-specific native styles, targets and state
semantics remain explicit; sharing a component is not authority to change a control's behavior.
Existing material headings, summary labels, mini disclosures and native fields keep their current
named owners. The inventory in `docs/qa/native-component-families-2026-10-28.json` maps these families.

Builds explicitly retain the accepted linked-on-or-after compatibility metadata 13.0 instead of
inheriting a different visual branch from `SDKROOT` or the toolchain. The actual compiler headers
SDK may be newer and is recorded separately; this is not described as compiling with SDK13 headers.
`build.sh` verifies contract/authority hashes, native load commands and signatures and embeds
`NativeBuildProvenance.json`. A release version change does not change this design contract.

Source/build gates catch component and provenance drift; they cannot approve a new product mechanic
or certify rendered pixels. Changed native UI is reviewed against accepted siblings in Light/Dark
and standard/Increase Contrast. A/B captures must name the actual build and rendering method.

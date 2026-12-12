---
name: swift-code-quality
description: Implement and review Countdown Manager native macOS desktop and menu-bar features in Swift, SwiftUI, and AppKit, with explicit ownership, simple architecture, and testable boundaries.
---

# Swift Code Quality

## Purpose

Use this skill for implementation and non-trivial code review in Countdown Manager.

Use the product contract, affected implementation and verification map linked in the repository's `AGENTS.md`.
For native design or mockups, use `.agents/skills/macos-desktop-design/SKILL.md`. A design proposal alone does not authorize implementation.

## 1 — Start from the contract

Before changing code, identify:

- the behaviour being added, preserved, or corrected;
- the current owner of that behaviour;
- the smallest implementation boundary that should change;
- the failure mode that must remain verifiable.

Use the [acceptance plan](../../../docs/ACCEPTANCE.md#before-implementation) to select a
test for each behaviour and each distinct entry point. Specify which wrong result the
assertion will reject. Add the test with the implementation and wire it into a runnable target.

Do not redesign adjacent code merely because it can be improved.

Do not invent product semantics to make an implementation convenient.

Treat a prototype default, an unsubmitted review form and a separate roadmap idea as proposals.
A general request to implement the described feature does not itself accept an unresolved extra
mutation, undo, deletion or persistence policy. Keep the approved feature moving by excluding the
extra mechanism, or resolve only that material product choice. Record the user instruction or
submitted decision that changes the contract; agent-authored docs and passing implementation
tests cannot substitute for that source. Routine technical and visual choices inside the accepted
contract remain the agent's responsibility.

For a UI addition, read the affected surface's `DESIGN.md` guidance and its closest implemented
sibling before coding. Preserve existing symbols, native control treatment, disclosure/default
state and empty/count behavior; one shared data model does not mean identical panel/desktop
interaction. Carry the chosen sibling comparison into focused acceptance checks. Do not invent
another visual/action family merely because the feature is new.

### Verify the approach before writing dependent code

Reuse applicable repository evidence for local changes. For a new capability or unfamiliar platform API,
check the relevant Apple or Swift documentation for availability, isolation and lifecycle in the supported macOS
versions and Swift language mode. When an unresolved platform question can change the decision, use
`.agents/skills/macos-platform-research/SKILL.md` for focused research or an isolated experiment.
Consult supplementary sources when they can resolve a concrete trade-off. Explain consequential choices with
the evidence and remaining uncertainty.

## 2 — Prefer native, direct solutions

Use current Swift language features and standard Apple APIs when they express the required behaviour clearly.

Prefer:

- value semantics where identity is unnecessary;
- structured concurrency over callback or queue machinery when appropriate;
- SwiftUI state and composition mechanisms where they fit naturally;
- AppKit only where AppKit ownership or behaviour is genuinely required;
- Foundation types and platform services over custom replacements.

Avoid custom lifecycle, observation, state-restoration, scheduling, event-routing, or dependency machinery when the platform already provides a suitable mechanism.

A platform API is not automatically correct merely because it exists. Verify semantics when correctness depends on lifecycle, focus, activation, persistence, concurrency, accessibility, or window behaviour.

## 3 — Make ownership obvious

Every important piece of mutable state should have one coherent owner.

The owner is the component responsible for the state's lifetime and authoritative mutation.

Do not keep independent mutable copies of the same conceptual state in a view, model, controller, coordinator, or service unless synchronization or replication is explicitly required by the design.

Derived state should usually be derived rather than stored separately.

Pass data downward and actions or bindings toward the owner instead of creating hidden secondary ownership.

When ownership is unclear, fix ownership before adding synchronization code.

## 4 — Keep side effects at explicit boundaries

Treat these as side effects unless the surrounding abstraction already owns them:

- persistence;
- filesystem access;
- process launching or shell interaction;
- timers;
- notifications and observers;
- status-item, window, popover, or panel control;
- clipboard and system services;
- network or external-service access;
- logging that affects diagnostics or persisted evidence.

A side effect should have a clear owner and lifecycle.

Do not trigger significant effects from arbitrary view rendering, computed properties, convenience getters, or unrelated model mutations.

Keep pure transformation and decision logic separate from effect execution when doing so makes behaviour clearer or easier to verify.

Do not introduce an effect abstraction solely to make code look layered.

## 5 — Use Swift concurrency deliberately

Concurrency is part of correctness, not an implementation afterthought.

Make isolation explicit when it is part of the contract:

- use `@MainActor` for UI-owned state and APIs that require main-actor isolation;
- use actors when mutable state truly requires isolated concurrent access;
- preserve structured task lifetimes where possible;
- propagate cancellation when the operation should stop with its caller or owner;
- avoid detached tasks unless detachment is intentionally required;
- do not use `Task { @MainActor in ... }` as a generic patch for unclear ownership or isolation;
- do not rely on incidental callers always arriving on the main thread.

Avoid unnecessary concurrency. Synchronous code is preferable when work is cheap, ordered, and does not benefit from asynchronous execution.

Do not add locks, queues, actors, or tasks without a concrete concurrency requirement.

Treat an `await` that can suspend as a point where actor-owned state may change. Before applying a result, revalidate the relevant selection, owner existence or revision. Cancellation is cooperative: when replacing an in-flight request, cancel the old work and prevent its late result from overwriting the new request. Use an existing identity/revision guard or a generation token where this race exists; old completion or cleanup must not clear a newer task's handle or loading state. Exercise replacement, cancellation and late completion in focused regression coverage.

Do not assume that `async` means work runs off the main actor. Check the project's language mode and isolation settings before choosing an offload mechanism. Do not block asynchronous work with a semaphore, or silence isolation/Sendable diagnostics without a concrete safety argument.

## 6 — Keep SwiftUI state local and intentional

Use SwiftUI as a declarative UI system rather than recreating imperative view-controller state management inside it.

Choose state storage according to ownership and lifetime, not convenience.

For the existing `ObservableObject` model, use `@StateObject` when the view owns the object's lifetime and `@ObservedObject` when it observes an externally owned object; environment injection must still have an identifiable owner. Do not create an observed object repeatedly in `body`. Select newer Observation APIs only after checking supported macOS versions and the existing model; do not migrate observation as incidental cleanup.

Keep list identities unique and stable across updates; do not generate IDs in computed properties or use collection offsets as identity for reorderable/deletable entities. Changing `.id(...)` intentionally resets the affected subtree's state and can discard focus or drafts; use it only when that reset is part of the required behaviour, never as a generic redraw fix. See Apple's [StateObject documentation](https://developer.apple.com/documentation/swiftui/stateobject) for initialization and identity semantics.

A view should not own long-lived application state merely because `@State` makes mutation easy.

Prefer bindings when a child edits state owned by its parent or another clear owner.

Keep transient presentation state close to the presentation that owns it.

Extract a SwiftUI view when it has a meaningful visual, state, lifecycle, or interaction responsibility. Do not extract views solely to reduce line count.

Avoid hidden work in `body`. Rendering should primarily describe UI from state.

Do not create view models mechanically for every view. Introduce a separate model or controller when it owns meaningful state, effects, lifecycle, or domain behaviour that should not belong to the view.

## 7 — Keep AppKit boundaries narrow

Use AppKit where Countdown Manager needs AppKit-specific lifecycle, windowing, responder, status-item, accessibility, or interoperability behaviour.

Keep platform-specific ownership close to the object that actually controls that platform resource.

Do not leak `NSWindow`, `NSPopover`, responder-chain mechanics, or application lifecycle concerns through unrelated domain and persistence code.

When bridging SwiftUI and AppKit, make it clear which side owns:

- the hosted hierarchy;
- presentation lifetime;
- visibility;
- focus or first responder;
- callbacks and cleanup.

In representable bridges, keep long-lived delegates, subscriptions and platform resources in an explicit reference owner, such as a coordinator or existing session, rather than in the transient representable value. Updates must tolerate repeated calls without duplicate registrations or state-feedback loops. Pair registration with the appropriate removal, cancel owned work and release resources at their actual lifecycle boundary; do not tear down a deliberately retained session just because a surface becomes hidden.

Do not compensate for uncertain platform behaviour with complex custom machinery before verifying the platform semantics.

When an approved change adds another application surface, reuse the existing domain, persistence, timer, and service owners. Keep per-surface selection and browsing state separate where appropriate, and define an explicit editor-session policy for overlapping edits. Review close versus Quit, reopen, activation, and focus against the requested contract; do not inherit temporary-panel dismissal rules blindly in a persistent window.

## 8 — Add abstractions only for real boundaries

Do not introduce protocols, factories, dependency containers, service locators, wrappers, coordinators, repositories, managers, or generic helpers because they might become useful later.

An abstraction is justified when at least one current need exists, such as:

- multiple real implementations;
- substitution at a meaningful test or runtime boundary;
- a stable contract independent of a concrete implementation;
- separation of platform-specific behaviour from domain behaviour;
- ownership or lifecycle that deserves an independent component;
- repeated behaviour whose shared semantics are real and stable.

A protocol with one implementation is not automatically wrong, but its boundary must have a current purpose.

Do not add dependency injection frameworks for a small dependency graph. Prefer explicit initializer or parameter injection when substitution is actually useful.

Do not create wrappers that merely rename an Apple or Swift API without adding a meaningful contract.

Before adding a component, view, controller, helper, or modifier that is almost the same as an existing one, inspect whether the existing implementation can be reused or composed. Near-duplicate components create competing ownership and make fixes drift.

Extract shared behaviour when the common semantics and variation points are real today. Do not force small or coincidental duplication into a generic abstraction whose contract is still unclear. Reuse and DRY are decision criteria, not a reason for premature abstraction.

Make shared contracts explicit about errors, mutation, ordering and isolation. Use concrete types or closures
when they expose the capabilities callers need. Keep domain policy independent of platform effects at real
boundaries. Prefer composition and explicit dependencies. Model mutually exclusive lifecycle states with an
enum when it prevents invalid combinations. Record architectural rationale in `docs/decisions/` when it
needs to outlive the local code.

## 9 — Keep types cohesive

A type should have one coherent reason to change.

A large controller or view is a signal to review responsibilities, not an automatic line-count violation. Identify whether it owns multiple independent state, lifecycle, platform, effect, or presentation concerns. Split only along one of those real responsibility boundaries.

Split a type when it accumulates unrelated responsibilities such as:

- domain rules plus window management;
- persistence plus presentation formatting;
- view rendering plus platform lifecycle control;
- state ownership plus unrelated diagnostics;
- multiple independent effects with different lifetimes.

Do not split types solely because a file is long.

Do not merge responsibilities merely because they share data.

Prefer small private helpers for local readability before inventing new architectural layers.

## 10 — Design APIs for clarity

Prefer names that communicate domain meaning and effect.

Follow the current `.swiftlint.yml`, build settings and neighboring code for formatting, access levels and file organization. Examples from another project do not impose its builders, DI containers, naming suffixes, file headers, copyright, extension layout or commit conventions here. Do not reformat untouched code to adopt a personal-style example.

Make mutation visible in API shape and naming.

Prefer narrow access control. Keep implementation details `private` or internal unless another component genuinely needs them.

Avoid boolean parameters when the call site becomes ambiguous; use a small enum or clearer operation when distinct semantics exist.

Avoid broad utility types containing unrelated static helpers.

Avoid clever generic code when concrete code is clearer and duplication is small.

Do not expose mutable collections or implementation objects when callers only need a narrower operation or read-only value.

## 11 — Handle errors at the right boundary

Do not silently swallow errors that affect correctness, user data, or user-visible behaviour.

Do not propagate low-level errors through every layer when the caller cannot act on that detail.

Translate errors at the boundary where their meaning changes.

Use `Result`, throwing APIs, optional values, or explicit state according to semantics rather than stylistic preference.

Do not use `try?` merely to make an error disappear.

Do not use `fatalError`, forced casts, or forced unwraps for recoverable runtime conditions.

Forced unwraps are acceptable only when the invariant is local, obvious, and genuinely impossible to violate in supported execution; prefer expressing the invariant structurally when practical.

## 12 — Preserve data and compatibility deliberately

Treat persisted Countdown Manager data as a compatibility contract.

The shipped defaults and editable schema live in `Resources/config.yaml`.
`ApplicationConfiguration` resolves it and the local profile override once, before constructing
domain and UI owners. Apply content quotas at mutations, preserve saved values across config
changes, and never rewrite an existing user YAML during startup or update. Follow the source
contract and configuration checks in `docs/VERIFICATION.md`.

Do not change encoding, decoding, defaults, migration behaviour, identifiers, ordering semantics, or revision handling accidentally during refactoring.

When changing a persisted representation, understand backward and forward compatibility implications before implementation.

Never use production user data as a destructive or mutating test fixture.

## 13 — Optimize only with evidence

Prefer clear code before speculative optimization.

Do not cache, memoize, batch, debounce, parallelize, or introduce custom data structures without a concrete need.

When performance matters, identify the actual expensive path and preserve correctness first.

For UI work, avoid unnecessary work in render paths, repeated expensive computation, avoidable object reconstruction, or uncontrolled task creation.

## 14 — Comments explain why

Prefer code that explains what it does through naming and structure.

Use comments for:

- non-obvious invariants;
- platform constraints;
- compatibility requirements;
- intentional trade-offs;
- reasons a simpler-looking approach is incorrect.

Do not narrate obvious code.

Remove stale comments when the implementation changes.

Durable non-obvious architectural rationale belongs in `docs/decisions/` when it is important beyond the local code.

## 15 — Keep code testable without coding for tests

Structure code so important behaviour can be exercised at the cheapest reliable verification surface.

Prefer testing observable contracts and meaningful state transitions over private implementation shape.

Before reusing or extending affected tests, check that their assertions and fixtures match the
current contract and would detect the changed failure mode. Follow the test-relevance guidance
in `.agents/skills/product-qa/SKILL.md`; that review does not require running product UI checks.
Update obsolete expectations only for an accepted contract change, and retain useful old-bug
regressions. Required completion gates remain in force.

Do not expose internals, add production switches, introduce unnecessary protocols, or alter lifecycle behaviour merely to satisfy a test harness.

When a bug can be represented reliably below a system-interaction boundary, add or update focused regression coverage at that level.

Regression coverage is required for product changes:

- For each new or changed behaviour, add or strengthen a test of its result and a relevant boundary or failure path.
- For a fix, reproduce the defect and demonstrate the same check passing after repair. If the original environment is unavailable, demonstrate detection of the equivalent fault in isolation.
- Automate the testable part even when the remaining boundary requires manual input. Record the observed manual result and limitation. Missing coverage blocks the code verdict.

When automation cannot faithfully reproduce the real interaction, follow `docs/VERIFICATION.md` rather than distorting production code for automation.

## 16 — Review the diff, not just the result

Before completing implementation, inspect the change as a whole.

Check for:

- duplicated ownership;
- accidental new state;
- hidden side effects;
- unnecessary abstractions;
- incorrect actor or main-thread assumptions;
- platform APIs used against documented semantics;
- retain cycles or observer/task lifetime leaks;
- accidental persistence-format changes;
- unrelated cleanup outside scope;
- tests coupled to implementation details;
- comments or documentation made stale by the change.

Prefer deleting accidental complexity over documenting it.

Follow [code acceptance](../../../docs/VERIFICATION.md#code-acceptance) and select verification for the
changed behaviour and failure mode.

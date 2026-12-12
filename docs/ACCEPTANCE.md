# Countdown Manager acceptance

## Before implementation

For each new feature, changed behaviour and fix, record the accepted requirement, initial state,
entry point, action, observable outcome and test that can disprove it. Include each affected
caller of shared code and the relevant negative or reverse path. Keep this in task notes during
development. Start from the user's request, [PRODUCT](PRODUCT.md) and [DESIGN](../DESIGN.md).
Select drivers using [VERIFICATION](VERIFICATION.md).

Add or strengthen a runnable automated test for every product change. Confirm it actually ran
and inspect the assertions. For a fix, reproduce the original failure and run the same check
after repair. An isolated equivalent fault can stand in for an unavailable original environment
when the evidence explains the equivalence. If a boundary requires a person, cover the testable
part automatically and record the manual observation separately. A proposed manual procedure
stays pending until exercised.

| Affected behaviour | Evidence to collect where applicable |
| --- | --- |
| User input | Real input through the normal entry point. Derive hit targets from the intended shape, platform and control family. Exercise padding, edges, gaps, just outside and adjacent actions. For keyboard input check both directions, safe cancellation, and the next key's recipient under the relevant system setting. |
| UI and lifecycle | Initial view and actual transition, neighboring controls, narrow and representative windows, other affected surfaces, reopening, long and empty content, relevant locales, appearance and accessibility states. |
| Data and concurrency | Read persisted results back, compare unaffected data, cover older data, cancel, failure and retry. Challenge duplicate input, stale selection and late completion where they can occur. Use isolated data. |
| Integration | Inspect the receiving side, including actual saved files and their contents. For updater changes exercise installation and relaunch in the isolated update route. |

## Release decision

Before freezing the source, reconcile the plan with the entire diff since the previous public
tag, including configuration, dependencies and shared components. Record the reason for each
exclusion. Reviewers derive the required cases independently before comparing with the submitted
list. Include every material discovery. A failed, skipped or untested case stays required.
Update the frozen plan and its approval if scope changes.

**Ready** requires all planned cases, current evidence for every case, accepted code, product
and coverage verdicts, successful baseline checks, and the verified final package. Otherwise
report **blocked**, the candidate, passed/required, and the exact missing or failed items.
Unexplained instability blocks acceptance. Retain the original failure and diagnosis alongside
the corrected result. A rerun alone cannot resolve it. A release approval still belongs to the owner.

Reuse results when the relevant implementation, assertions, dependencies, environment and
build characteristics still match. Record the original inputs and why they apply. Invalidate
affected results when those inputs change. Exercise packaging-sensitive paths on the extracted
signed archive. Keep public verification and handoff separate, as specified in [UPDATES](UPDATES.md).

### Evidence files

Use the version's `docs/images/v<version>/` directory. Keep evidence concise and redact personal
data, identifiers and local paths. Never commit secrets, production data or entire test bundles.

1. Commit `acceptance-plan.json` with the build source. Set `previousTag` to the verified
   preceding public tag and `cases` to a nonempty array. Each case has a unique `id`, `kind`,
   `requirement`, `action` (including preconditions and entry point) and `expected`.
   Kinds `feature`, `change` and `fix` require a new or strengthened test. Use `regression`
   for existing adjacent behaviour. Each automated case gives `test` as
   `path/to/test.swift::functionName` in Tests, XCUITests or a native smoke source.
   A `manual` case records `limitation` and `automatedCase` pointing to the related product
   case. Only releases with zero product changes may use `noBehaviourChangeReason` and
   an all-regression plan. The coverage reviewer checks that classification against the diff.
2. Build from the clean source. Save the [package audit](UPDATES.md#prepare-one-candidate)
   as `artifact-audit.json`. Include the full `buildSourceCommit`, `version`, `build`, verified
   archive and feed hashes, and the package verification outcomes.
3. Record `acceptance.json` with `buildSourceCommit`, `planSHA256`, `auditSHA256`, a `results`
   array matching the plan by exact ID and a `checks` object. Its required keys are `swiftlint`,
   `fast`, `diff`, `code`, `product`, `coverage` and `package`. Include any requested independent
   review in the verdict evidence. Check the original requirements against the actual test
   bodies, including what was added and whether the driver exercised each changed path.
4. Every check and result records `status`, `observed`, `evidence` (a relative file in that
   release directory) and its `sha256`. Require `passed`. Each result includes its case `id`.
   Automated results repeat the planned `test`, with integer counts `executed` above zero and
   both `failed` and `skipped` zero. Retain a text or JSON report naming the test, identifying
   the run and build, and showing its outcome. Fixes also include a `reproduction` object
   with the same test, status `reproduced` and separate evidence of the original defect.
   Manual observations name the `observer`, build, action and actual outcome.
5. Commit the evidence on main under the release authorizations. Before tagging or uploading,
   run the following command against the exact directory containing the ZIP and appcast.

```sh
python3 -B .agents/skills/countdown-release/scripts/check_release.py --root . --candidate "$release_work/assets"
```

Require exit zero and `decision: passed`. The basic documentation check and `--public` have
different purposes. The candidate check compares the frozen inventory, declared results,
test references, evidence digests, Git state and audited asset bytes. The reviewer must
establish completeness, quality of assertions and truth of the reports. The command runs
locally and has no control over GitHub permissions or the Publish button.

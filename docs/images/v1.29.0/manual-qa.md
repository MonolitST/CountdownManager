# Manual acceptance for interactive record reordering

A separate QA session exercised the accepted feature build on a marked profile with
30 synthetic records of varied heights and a dated control event. A uniquely identified
QA bundle used the same executable bytes after signature removal on comparison copies.

| Scenario | Observed result |
| --- | --- |
| Desktop grid | Diagonal moves across rows, successive reversals and reordering after narrowing from three columns to one preserved the expected order. Source-slot, gutter and inspector drops canceled. |
| Desktop feed | Short and tall cards moved in both directions. After manual scrolling, cards near the end moved into the intended positions. A release below the last card canceled. |
| Search and section changes | A nonempty search held the saved order. Clearing it restored reordering. Switching to Events and back retained the Records order. |
| Mini-panel | Title drags reordered cards with open and closed checklists. A drag from a description and a header drop preserved the order. Checking and reopening a subtask preserved card order. |
| Restart and disk | Both surfaces showed the expected sequence after relaunch. All 30 identities and contents matched the expected data. The dated control event remained byte-identical. |

There were 22 pointer drags, including 15 saved moves and seven expected cancellations or
suppressed gestures. A separate manual acceptance run also induced a write failure,
observed the list restore its previous order and verified that a retry saved successfully.

Native test sampling separately verified neighbor movement while the mouse was held.
This manual driver exercised complete gestures. It provides no held-Escape or
edge-autoscroll observation. [Native release checks](native-results.json).

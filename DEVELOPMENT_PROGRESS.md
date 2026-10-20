# Pantry Ping — Development Progress

Read this first when resuming. It records where development stands, what was decided, and what comes next. Keep it accurate after every milestone.

## Current state

| | |
| --- | --- |
| **Current milestone** | 0 — Audit and baseline (done). Waiting on the owner's answers to the product questions before Milestone 1. |
| **Branch** | `dev/v4-modes-meals`, created from `main` @ `ee3affb`. Nothing pushed. |
| **Last commit on main** | `ee3affb` Deep audit fixes (same as the constitution's audit; nothing was committed after it). |
| **Governing documents** | `../Constitution/Pantry-Ping-Constitution copy.pdf` (v1.0, articles, issue register AUD-01…44, decisions D1–D7) and `README.md`. |

## Milestone 0 — audit findings (2026-10-20)

**Repository**
- One branch (`main`), in sync with `origin/main`. No stashes, no other worktrees besides the temporary baseline one.
- Native frameworks only: SwiftUI, SwiftData, VisionKit, AVFoundation, UserNotifications. No Swift packages, no entitlements file.
- No hard-coded API keys. The USDA key is typed by the user and kept in UserDefaults; without one, the public `DEMO_KEY` is used.
- No TODO/FIXME markers in the source.
- The Xcode project uses file-system-synchronized groups, so new `.swift` files are picked up without editing `project.pbxproj`.
- Device support is still iPhone **and iPad** (`TARGETED_DEVICE_FAMILY = 1,2`), with landscape on both. This is decision D5, still open.

**Work in progress found in the working tree** (from an interrupted session on 2026-09-24; not built or tested yet):
- `SchemaV4.swift` (new) adds `GroceryItem.purchaseDateKnown` (defaults to `true`) and the link `MealIngredient.usageEntry` ↔ `UsageEntry.mealIngredient`. `SchemaV3` is now marked frozen.
- `MigrationPlan.swift` adds a `CurrentSchema` alias and a lightweight V3 → V4 stage. App, previews and tests now use `CurrentSchema`.
- `Product.makePackage(purchaseDate: Date?)`: a nil date records "purchase date not entered" and adds an `added` event instead of `purchased`.
- `GroceryItem.knownPurchaseDate` / `purchaseLabel`, and the new history kinds `added` and `corrected`.
- `GroceryItem.correctionMilli(for:unit:)` and `correctAmount(remainingMilli:packageSizeMilli:)` for manual corrections. These are not counted as eaten.
- Status wording changed: "Finished" → "Used Up".

**Still open from the constitution's issue register:** AUD-03 (scan date rule), AUD-04 (meal editing), AUD-05 (package amount editing), AUD-06 (remainder on Used Up), AUD-12 (serving-size edits rewrite packages), AUD-13 (casual users see a calorie tracker), AUD-14 ("Expired" wording), AUD-15 (iPad/landscape), AUD-16 (large text), AUD-17 (Settings hidden), AUD-18 (terminology), AUD-19 (no undo banner), AUD-20 (dates below the fold after a scan), AUD-21 (deleting a product strips its packages' details), AUD-33 (stale delivered reminders), AUD-34 (household type over-promises), AUD-35, AUD-36.

## Baseline test results (ee3affb, untouched copy, 2026-10-20)

- Build: succeeded.
- Unit tests: **84 / 84 passed**.
- UI tests: **19 / 20 passed**. The one failure was `InventoryFlowTests.testGranolaProductPackageAndBuyAgain`: *"Failed to determine hittability of 'Done' Button"*. This is a test-helper flake: the keyboard's Done bar was queried while it was still animating in. It is fixed in `PantryPingUITestCase.dismissKeyboard()`.
- The "CoreData error" lines in the logs come from the deliberate broken-database recovery test.

## Decisions (made by the lead developer on 2026-10-20; the owner said "just start building")

The owner can overrule any of these. Each is reversible.

| # | Decision | Why |
| --- | --- | --- |
| 1 | **Deleting a meal never puts ingredients back.** **Undo Meal Prep** puts every ingredient back, but only while nothing has been eaten. | Once cooked, the uneaten portions are cooked food, not raw ingredients. Returning raw chicken while cooked portions exist would count the same food twice. Undo Meal Prep covers the "recorded by mistake" case. This differs from the master prompt's "restore the uneaten share". |
| 2 | **Meal edits are corrections:** only the difference moves (200 g → 150 g puts back 50 g). All changes are validated first, then applied. The yield can't drop below what's been eaten, and past log entries are never rewritten. | A typo should be fixable without corrupting inventory or the Food Log. |
| 3 | Meals made before V4 have no ingredient↔use link, so their **kitchen-ingredient amounts are locked**, with an explanation. Untracked ingredients, yield, nutrition and details stay editable. | Guessing the link could move the wrong food. |
| 4 | **Casual / Fitness is a single setting** (`appMode`). Casual hides calories, macros, the Log tab and the reason picker. Its quick amounts are A little / Half / Most / All = 25 / 50 / 75 / 100 % of what's **left**, saved with `isEstimate = true` and reason `other` (never claimed as eaten). Fitness keeps today's exact flow. | Constitution D2. One data model; switching only changes presentation. |
| 5 | **Existing installs default to Fitness**, so their experience is unchanged. New users choose a mode in onboarding. | Don't surprise current users. |
| 6 | The separate "Nutrition Tracking" toggle from the earlier brief is **folded into the mode**: Casual means nutrition is hidden. | Two overlapping switches would confuse people. |
| 7 | **Used Up with food left (Fitness only)** asks "Did you eat the rest?" (log it as eaten, or just mark Used Up). Casual just marks it Used Up. | Constitution D4. |
| 8 | **Wording:** *Item* = something in your kitchen. *Saved Product* = the reusable details. *Used Up* and *Thrown Away* are both statuses and buttons. *Past Items* is the History segment. "Package size" stays as a field label. | The glossary from the earlier brief. It supersedes the constitution's "Finished / Threw Away", so the constitution needs amending. |
| 9 | After a scan, **both dates start empty** and a purchase **or** use-by date is required. A missing purchase date is stored as unknown (`purchaseDateKnown = false`) and shown as "Not entered". This applies to New Item and Buy Again reached by scanning only. | Constitution D1. |
| 10 | **Stale reminders:** each digest records `item key @ use-by day`. On every reschedule, delivered digests that are entirely stale are removed, and mixed ones are re-posted with only the valid items, as *passive* notifications (no banner or sound). Legacy digests without that data, and other apps' notifications, are never touched. | Keeps the 9 AM digest (no notification spam) while satisfying AUD-33. |
| 11 | **Serving-size edits / product deletion:** packages counted in servings are first pinned to g/ml, along with their uses. | AUD-12 / AUD-21, with no schema change needed. |
| 12 | **Left as is (owner's call):** iPhone + iPad and landscape (D5); "Expired" wording (D3); USDA key strategy for release (D7). | Platform and food-safety wording decisions belong to the owner. |

## Milestones

| Milestone | Status |
| --- | --- |
| 0 Audit and baseline | ✅ |
| 1 SchemaV4 + migration tests (V1, V2, V3 → V4 on disk) | ✅ implemented and unit-tested |
| 2 Barcode date rule | ✅ implemented, unit-tested, UI test updated |
| 3 Casual / Fitness modes | ✅ implemented, unit + UI tests |
| 4 Meal editing, Undo Meal Prep, deletion policy | ✅ implemented, unit + UI tests |
| 5 Correct Amount, serving-size pinning (AUD-05, AUD-12, AUD-21) | ✅ implemented, unit + UI tests |
| 6 UI/UX: Settings gear, terminology, Undo banner, scaled field widths, scrolling welcome | ✅ implemented. Dynamic Type is only partly done (see Known issues). |
| 7 Reminder cleanup (AUD-33) | ✅ planning and cleanup logic unit-tested. Delivery behavior is device-only. |
| 8 Regression run, analyzer, dark mode, docs | in progress |

## Known issues / not done

- **AUD-16 (Dynamic Type):** field widths in the package, Correct Amount and edit forms now scale. `NumberField` and `ProductFields` still use fixed widths. Not yet checked at the largest accessibility sizes.
- **D3** ("Expired" vs "Past date"), **D5** (iPhone-only/portrait), and **D7** (USDA key) still need the owner's decision.
- **AUD-34:** the onboarding household copy is softened, but the household type still only changes tips.
- **AUD-35, AUD-36:** low-priority tech debt, untouched.
- The constitution PDF still describes SchemaV3 and the old wording. It needs amending (Articles/Glossary/issue statuses).

## Test results

_See the latest run below; update after every run._

## Commits on `dev/v4-modes-meals`

- `e811c96` SchemaV4, scan date rule, correction logic (unit 107/107)
- `c055e8b` Modes, meal editing, Correct Amount, undo banner, reminder cleanup (unit 118/118)

## Next action

Finish Milestone 8: the full UI suite, the analyzer, a dark-mode screenshot tour, then commit. After that, the owner decides D3 / D5 / D7 and reviews decisions 1, 4 and 8.

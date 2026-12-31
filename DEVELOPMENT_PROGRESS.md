# Pantry Ping — Development Progress

Read this first when resuming. It records where development stands, what was decided, and what comes next. Keep it accurate after every milestone.

## Current state

| | |
| --- | --- |
| **Branch** | `chore/p2-quality`, on top of `fix/p1-high-priority` (pushed), `fix/p0-launch-blockers` (pushed) and `dev/v4-modes-meals`. `main` is still `ee3affb`. |
| **Database** | SchemaV4 (lightweight from V3). On-disk upgrade tests cover V1, V2 and V3 → V4. |
| **Milestones 0–7** | Done (see the table below). |
| **Milestone 8** | Done on the simulator: full suite green in one clean run, 0 warnings, 0 analyzer issues, dark mode and largest text checked (before the P0 and P1 fixes). Waiting on the owner's iPhone checks before merging. |
| **Governing documents** | `../Constitution/Pantry-Ping-Constitution copy.pdf` (v1.0; needs amending, see Known issues) and `README.md`. |

## Owner decisions (confirmed 2026-10-20)

| Topic | Decision |
| --- | --- |
| Meal deletion | **Delete never puts ingredients back.** **Undo Meal Prep** puts every ingredient back, only while nothing has been eaten. Uneaten portions are cooked food, so returning raw ingredients would double-count. |
| Devices (D5) | **iPhone only, portrait only** for v1 (`TARGETED_DEVICE_FAMILY = 1`). |
| Date wording (D3) | **No "Expired".** A passed date reads "Past date · 4 days ago", and the Kitchen section is "Past Date". Freezer items read "Best quality …". The stricter "throw it out" advice for leftovers, thawed food and suggested dates is unchanged. |
| Barcode lookup (D7) | **Open Food Facts by default.** USDA is checked first only with the user's own key (Settings → Barcode Lookup). There is no shared key in the app. |
| Casual / Fitness | One `appMode` setting. **Casual** hides nutrition, the Log tab and the reason picker; its quick amounts A little / Half / Most / All = 25 / 50 / 75 / 100 % of what's **left**, saved with `isEstimate` and reason `other`. **Fitness** is exact entry with nutrition and the Food Log. Existing installs default to Fitness. Switching never changes data. |
| Wording | **Item** = something in your kitchen. **Saved Product** = the reusable details. **Used Up** / **Thrown Away** are the statuses and buttons. **Past Items** is the History segment. |

## Lead-developer decisions (the owner can overrule these)

| Decision | Why |
| --- | --- |
| Meal edits are corrections: only the difference moves (200 g → 150 g puts back 50 g). Everything is validated, then applied. The yield can't drop below what's been eaten, and past log entries are never rewritten. | Fix typos without corrupting inventory or the log. |
| Meals made before V4 have no ingredient↔use link, so their kitchen-ingredient amounts are locked, with an explanation. | Guessing the link could move the wrong food. |
| Used Up with food left (Fitness only) asks "Did you eat the rest?". | Constitution D4. |
| After a scan, both dates start empty and a purchase **or** use-by date is required. An unknown purchase date is stored as unknown (`purchaseDateKnown = false`) and shown as "Not entered". | Constitution D1. |
| Stale reminders: each digest records `item key @ use-by day`. Fully stale delivered digests are removed; mixed ones are re-posted as *passive* notifications with only the valid items. Legacy digests and other apps' notifications are never touched. | Keeps the 9 AM digest and fixes AUD-33. |
| Serving-size edits and product deletion first pin serving-counted packages (and their uses) to g/ml. | AUD-12 / AUD-21, with no schema change. |
| Undo banner after Used Up / Thrown Away. | AUD-19. |

## Milestones

| Milestone | Status |
| --- | --- |
| 0 Audit and baseline | ✅ |
| 1 SchemaV4 + on-disk migration tests (V1, V2, V3 → V4) | ✅ unit-tested |
| 2 Barcode date rule | ✅ unit + UI tests |
| 3 Casual / Fitness modes | ✅ unit + UI tests |
| 4 Meal editing, Undo Meal Prep, deletion policy | ✅ unit + UI tests |
| 5 Correct Amount, serving-size pinning | ✅ unit + UI tests |
| 6 UI/UX: Settings gear, wording, Undo banner, large-text rows, scrolling welcome | ✅ Screenshot tour reviewed in dark mode (no issues) and at the largest accessibility text size (layouts fixed in `d71d62e`). |
| 7 Reminder cleanup, "Past date" / "Best quality" wording | ✅ planning and cleanup unit-tested; delivery is device-only |
| 8 Regression run, analyzer, docs, release checks | ✅ on the simulator |

## Test results

| Run | Result |
| --- | --- |
| Baseline `ee3affb` | Unit 84/84 · UI 19/20 (helper flake, since fixed) |
| `b9ae59d` clean build + analyzer (`ea65549`) | 0 warnings · 0 analyzer issues |
| `b9ae59d` unit tests | **123/123** |
| `b9ae59d` full UI suite (27 tests, sequential) | 26/27; `PersistenceTests` hit a simulator accessibility error on relaunch and passed 2/2 on re-run. |
| **`d71d62e` clean build + full suite** | **Unit 123/123 · UI 27/27 in one run · 0 compiler warnings · 0 analyzer issues** |

## Owner's iPhone checks

| Check | Status |
| --- | --- |
| Camera scanning after a fresh install | ✅ owner confirmed the permission request on a fresh install, 2026-12-26 |
| 9 AM reminder arrives; marking that item Used Up removes it from Notification Center | owner will check tomorrow |
| Install this build over existing data: items, meals and log intact (V3 → V4 upgrade) | after the changes above |
| Casual Mode feels right in daily use | after the changes above |

## Owner requests (2026-10-27)

| Request | What was built |
| --- | --- |
| Bigger, centered Add button | `AddItemButton`: 60 pt (scales with text up to 76 pt), accent fill, light ring and shadow for dark mode, VoiceOver label + large-content viewer. It's a bottom safe-area inset on the Kitchen, so the list scrolls clear of it and the Undo banner sits above it. The toolbar "+" and the empty-state "Add Item" button are gone (one way to add). |
| Flashlight while scanning | `Torch` (AVCaptureDevice torch) with a top-right toggle on the camera view. Shown only when a torch is available, disabled while looking up or when the next screen is open, and off when the scanner pauses or closes. Failures return "off" and never throw. **It must be switched on the scanner's own camera** (`ScannerLink`): using another back camera lights up but stops the scanner's picture (seen on an iPhone 17, iOS 27.2.1). |
| Quantity when adding | "How many" stepper (1–20) on New Item / Buy Again, including after a scan. `Product.makePackages(count:)` makes N independent packages through `makePackage`, all validated before any are created. |
| Long-shelf-life dates | `UseByShortcut`: Today, +3 days, +1 week, +2 weeks, 1 month+, 3 months+ (calendar months). These are entered dates, never "suggested". Shared by the add forms and Edit. |

## High-priority fixes (2026-12-26, branch `fix/p1-high-priority`)

| Topic | What changed |
| --- | --- |
| Numbers | Every number field reads and shows numbers the way the phone's region does (`NumberInput`, `NumberEntry`). Text that could mean two numbers is refused, never guessed. Untouched fields save the exact stored value. |
| Stock | The last serving of a big bag can always be used, and two halves of one bag can go into one meal. An amount that can't be stored is refused instead of marking the item Used Up. |
| Meals | Editing one thing never moves other food. Undo Meal Prep runs before the screen closes and says why when it can't. Used Up asks "Did you eat the rest?" for meals too. |
| Undoing a use | The question says how much really goes back. |
| Past-date ingredients | Warned about wherever the meal is stored (see Known issues for one gap). Leftovers, thawed food and raw meat past their date get no suggested use-by date. |
| Samples | "Try Sample Items" opens a separate in-memory kitchen (`SampleKitchen`). Real food and history are never touched. Settings are shared. |
| Camera | "Camera access is off" only appears when access was refused. |

Test totals: **unit 278/278** (default region and German) · **UI 55/55 in one run** · Release build succeeds, 0 compiler warnings. The owner confirmed the camera permission request on a fresh iPhone install (2026-12-26).

## Follow-up to the P0 and P1 review (2026-12-26)

| Topic | What changed |
| --- | --- |
| Rounding | The allowance for past rounding now applies only when the typed unit isn't a whole number of base units (an ounce, a 28.5 g serving). 0.08 of the last 0.10 servings leaves 0.02 instead of taking everything. |
| Reminders | They always come from what's **saved** in the **real** kitchen (`ExpirationReminders.savedItems`), never from unsaved changes or samples, and are redone when a save works after one failed. The setting works the same inside the sample kitchen. |
| Label sizes | Only a clear size fills in the form. ".5 lb" is read; fractions, ranges and sizes in two parts ("1 lb 8 oz") are left blank unless a clear metric size stands beside them. |

Test totals: **unit 333/333** (default region and German) · **UI 55/55 in one run** · Release build succeeds, 0 compiler warnings. Not checked: iOS's own pending list after a real app kill (the tests use a stand-in).

## Quality and speed (2026-12-26, branch `chore/p2-quality`)

| Topic | What changed |
| --- | --- |
| Speed | Measured with 1,000 items on one simulator. Sorting the Kitchen: 279 → 11 ms. Reading a day of the Food Log with 3,000 entries: 52 → under 1 ms (it now reads one day, not the whole log). Kitchen rows no longer look up every package ever bought of a product, and History reads its items once instead of twice. |
| Meals weighed later | A meal saved with portions only can be eaten by the gram once it gets a cooked weight in Edit. If nothing has been eaten yet it's tracked by weight from then on, like a meal weighed from the start. |
| Undo for meals | Used Up and Thrown Away on a meal show the same Undo banner as items do. |
| Save problems | The item, product and meal forms say why they can't save in an alert, not in a row that may be off screen. |
| Saved products | Buy Again and Add to Shopping List reuse a saved product with the same name instead of making a second one. Changing a serving size warns when items already bought would lose their servings. |
| Large text, VoiceOver | Item and meal names, dates, prices and the barcode field wrap or stack. Undo and the Food Log's day buttons are at least 44 points. VoiceOver announces the Undo banner and says which ingredient is selected. |
| Code | `MealsView` and `MealFormView` were split into one file per screen or sheet. |

Test totals: **unit 351/351** (default region and German) · **UI 58/58 in one run** · Release build succeeds, 0 compiler warnings. That was the second full run. In the first, two UI tests and one reminder test (German run, attempt 3 of `aRetryThatWorksWhileLeavingTheApp`) failed. One UI test tapped a row hidden behind the title bar. The other lost a tap. The reminder failure never came back in 35 timed repeats and its cause isn't known, so watch for it. Its test now allows 5 seconds instead of 250 ms.

**The sample kitchen's memory.** Each visit keeps its database and screens, about 2–3 MB, until the app closes. That's on purpose: letting a database go while iOS is still finishing with its screens crashes the app (tried again, same crash). Don't "fix" it without a safe signal that the screens are gone.

## Known issues / not done

- A meal that was partly eaten by the portion *before* it was weighed stays counted in portions. Correcting its weight later changes the grams shown for it, never the portions or calories, and with very heavy portions its grams are rounded.
- Amounts in a unit that rounds can still absorb a tiny leftover after many uses: up to 0.02 of a piece after 40 uses with a 2.5-piece serving. Refusing the last real serving would be worse.
- After 47 one-ounce uses of a 3 lb bag, typing "28.35 g" is refused because 28.327 g is left. "1 oz", "1 serving" and Use All finish the bag.
- If the app is force-closed within about a second of a retried save working, its reminders are corrected at the next launch.
- If the saved database can't be opened, turning reminders off and on again doesn't bring them back until a launch where it opens.
- "cl" isn't read, so "75 cl (750 ml)" is left blank.
- A label with a clear metric size that isn't the package ("16 oz, 28 g protein") still fills in that size.
- A meal's "past their date" warning comes from its ingredients' current dates. If the item is deleted or gets a new date later, the warning is gone when the meal is edited. Keeping it would need a stored field (SchemaV5).
- Package sizes with three decimals on a scanned label, such as "16.907 fl oz", are left blank for the user to type, because the database doesn't say which region wrote them.
- A barcode *typed* in Arabic, Persian or Hindi digits isn't converted to 0-9, so its lookup finds nothing. Scanning is unaffected.
- At the largest accessibility text size, the Kitchen's large title overlaps its toolbar buttons and the Settings "Set up for" picker truncates its value. Both are standard iOS controls; left as is.
- The UI-test launch arguments (`-uiTesting`, `-stubFoodLookup`, …) are ignored in release builds (`TestArguments`), though their code is still compiled in (AUD-36).
- **AUD-34:** the household type still only changes onboarding tips.
- **AUD-35, AUD-36:** low-priority tech debt.
- The **constitution PDF** still describes SchemaV3, the old wording, and open D1–D5/D7. It needs amending by the owner, and so does Article 10: numbers now follow the phone's region instead of one rule everywhere.

## Commits on `dev/v4-modes-meals`

- `e811c96` SchemaV4, scan date rule, correction logic
- `c055e8b` Modes, meal editing, Correct Amount, undo banner, reminder cleanup
- `ea65549` Wording, undo-banner fix, large-text rows, UI tests
- `b9ae59d` iPhone-only portrait, "Past date" wording, Open Food Facts by default
- `b3bba8a` README and progress notes
- `d71d62e` Largest-text-size layouts, row countdown line breaks, extended screenshot tour

## Next action

The owner does the iPhone checks on the `chore/p2-quality` build: reminders, then either upgrading existing data or clearing it, then Casual Mode. Then merge into `main` using the plan below, which was written for `dev/v4-modes-meals`; the P0, P1 and P2 branches sit on top of it. Overnight report: `../Pantry-Ping-Overnight-Report.pdf`.

## Merge plan (recommended)

1. The full UI suite passes in one run on `dev/v4-modes-meals`.
2. **Before** installing on the iPhone, tag the current `main` (`v0.3-schema-v3`) as a known-good rollback point.
3. The owner installs the branch build over their real data and confirms the V3 → V4 upgrade (items, meals, log intact).
4. Merge with `git merge --no-ff dev/v4-modes-meals`, so the whole V4 milestone is one revertible merge commit while each step stays in history.
5. Push `main` and the tag to GitHub (only with the owner's go-ahead).

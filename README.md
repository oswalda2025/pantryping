# Pantry Ping

A simple iOS app that tells you what food you have, where it is, how much is left, and what to use next.

**Add food → Store it → Track freshness → Get pinged → Use it / Cook it / Freeze it / Toss it**

It has two modes over the same data: **Casual** (quick estimates, no calories) and **Fitness** (exact amounts, nutrition, and a Food Log).

Built with Swift, SwiftUI, and SwiftData. Your food list is saved on the iPhone: there are no accounts, no developer-run servers, and no third-party libraries. Barcode lookups go to Open Food Facts (and to USDA if you add your own key).

## Running it

Pantry Ping is **iPhone-only and portrait-only** for version 1.

1. Open `Pantry Ping/Pantry Ping.xcodeproj` in Xcode 26 or later.
2. Pick an iPhone simulator, such as iPhone 17, from the device menu at the top.
3. Press **⌘R**.
4. On the empty screen, tap **Try Sample Items** to explore a separate sample kitchen (groceries, a part-used granola box, a prepared meal, and a shopping list). Food changes there are never saved, and **Exit** returns to your own kitchen. Or tap **+** to add your own.

To run the tests, press **⌘U**. They run as a separate app, **Pantry Ping Test** (the Testing build configuration), so they never touch the real app's data. The UI tests take several minutes. If the simulator struggles, run them from Terminal with `-parallel-testing-enabled NO`.

## The data model

These four ideas are kept separate:

| Concept | Type | What it holds |
| --- | --- | --- |
| **Saved product** | `Product` | Reusable details for a food, e.g. "Quaker Protein Granola": category, photo, serving size and unit, servings per package, and optional calories, carbs, protein, and fat per serving. |
| **Purchased package** | `GroceryItem` | One box you bought: purchase date, price, package size, amount remaining, storage location, food state, and use-by date. **Buying again creates a new package** and never touches older ones. |
| **Usage entry** | `UsageEntry` | An amount taken from a package or meal, with a date and a reason: *Ate*, *Used in meal prep*, or *Other use*. **Only "Ate" counts toward the daily food log.** Quick Casual-Mode amounts are flagged `isEstimate`. |
| **Prepared meal** | `PreparedMeal` + `MealIngredient` | A meal-prep batch with its ingredients, portions and/or cooked weight, storage, dates, and optional nutrition. Each kitchen ingredient links to the exact use that took it (`MealIngredient.usageEntry`), so corrections move only the difference. |

There are also two supporting types:
- `ShoppingItem`: the shopping list.
- `FoodEvent`: a package's dated history, such as bought, opened, frozen, moved, or finished.

## What works

| Area | Features |
| --- | --- |
| **Welcome (first launch)** | Asks your name (optional), who the app is for (**Student**, **Living alone**, or **Family or household**, with a few tips), and **Casual or Fitness** mode. All three can be changed in Settings. There's no account: your food list is saved on the iPhone (see "Not built yet"). |
| **Casual / Fitness Mode** | One setting over the same data. **Casual** hides calories, macros, and the Log tab, and Use Some offers **A little / Half / Most / All of it** (25 / 50 / 75 / 100 % of what's *left*), saved and labeled as estimates. **Fitness** keeps exact amounts, nutrition, and the Food Log. Switching never deletes or changes anything. Existing installs start in Fitness. |
| **Kitchen** | Items grouped by urgency: **Past Date**, **Needs Attention**, **Use Soon**, and **Your Food**. Each row shows how much is left ("279 g · 4.5 servings"). Also has an All / Fridge / Freezer / Pantry filter and search. **Settings** (gear) and **Saved Products** are on the toolbar; the main **+ (Add Item)** button is large and centered at the bottom. |
| **Kitchen swipe actions** | Swipe right for **Use Some** or **Used Up**. Swipe left for **Thrown Away**, and for **Still Have It** on items past their date (**Update Date** when the food is risky to keep). An **Undo** banner appears for a few seconds after Used Up or Thrown Away. In Fitness Mode, Used Up with food left asks **"Did you eat the rest?"**; prepared meals ask too. |
| **Adding items** | **+** opens your saved products for **Buy Again**, or **New Item** for something new. A new item asks for its name, an optional photo, and optional serving and nutrition details, together with the first package's size, price, dates, and storage. **How many** (1–20) adds that many separate items of the same product, each with its own amount left, dates, history, and reminders. **Buy Again** only asks for the package details and reuses the saved product's name, photo, serving size, and nutrition. |
| **Barcode scanning** | **+ → Scan Barcode** uses the iPhone camera (or you can type the number, e.g. in the Simulator). It looks the barcode up in **Open Food Facts** (and first in **USDA FoodData Central** if you've added your own USDA key), and pre-fills a New Item form with the name, serving size, calories, macros, and package size for you to check. **A barcode can't tell when you bought something:** after a scan the dates come first, both start empty, and Save waits until you enter a **purchase date or a use-by date** (or both). A missing purchase date is saved as "Not entered", never as today. The product remembers its barcode, so scanning it again goes straight to **Buy Again** (with the same date rule). Unknown barcodes still open the form, and are recognized next time. A **flashlight** button on the camera view helps in dark cupboards (shown only when the iPhone has a usable torch; it turns off when the scanner pauses). Lookups send the barcode, not your name or food list (USDA also gets your key). |
| **Use-by shortcuts** | Next to every use-by date picker: Today, +3 days, +1 week, +2 weeks, and for long-lasting packaged food **1 month+** and **3 months+**, which keep it in **Your Food** without early reminders. Tapping one is choosing that date yourself, so it's never labeled "suggested". |
| **Photos** | Pick from your library or take one with the camera (on a real phone). The photo is shrunk to at most 100 KB and saved once, with the product. |
| **Use Some** | Enter the amount as servings or as a measured amount (g, kg, oz, lb, ml, cups, tbsp, pieces). You can't take more than what's left. A preview shows what will remain and the nutrition for that amount. **Use All** takes exactly what's left. When a product has several open packages, the one expiring first is suggested, but you can pick any of them. |
| **Used Up / Thrown Away** | The item leaves the kitchen and stops getting reminders (pending and already-delivered ones). Its history is kept, and you can restore it. |
| **Correct Amount** | On an item's screen. Fixes the **amount left** and/or **package size** when Pantry Ping's number is wrong (e.g. after weighing). It's recorded in History as "Amount corrected: 500 g → 347 g" and is **never** counted as eaten. Zero is allowed (nothing left); negative numbers and impossible conversions (weight ↔ volume) are rejected. |
| **Fixing mistakes** | In an item's **History**, swipe left on any use (eaten, meal prep, or other) and choose **Undo** to put the amount back. Undoing an "Ate" entry in the Log does the same. |
| **Food states** | Open, Cook, Freeze, and Thaw. Each is recorded in the package's history, and the original package date is kept. |
| **Suggested timelines** | A few general-guidance suggestions, **labeled "suggested" everywhere**: in rows, in the detail view, and in reminders. See the food-safety notes below. |
| **Meals tab** | Create a meal-prep batch from groceries in your kitchen; this takes the right amounts out of the right packages. The ingredient picker lists the soonest-expiring items first and has a search field. You can also add untracked ingredients or enter a meal by hand without macros. Set portions and/or cooked weight. Nutrition is shown per batch, per portion, and per 100 g when there's enough data. **Eat a Portion** reduces what's left and logs what you ate, in portions or, once the cooked weight is known (it can be added later in Edit), in grams or ounces. **Edit** corrects a saved meal: name, ingredients, amounts, yield, nutrition, and details. Only the difference moves (200 g → 150 g of chicken puts 50 g back), every change is checked before anything is applied, and the yield can't drop below what's been eaten. **Undo Meal Prep** puts every ingredient back, but only before any of the meal is eaten; when it can't, the meal says why. If an ingredient was past its date, the form warns you, and for leftovers, thawed food or raw meat it doesn't suggest a use-by date. This goes by the item's current date, so deleting or re-dating the item later removes the warning. **Deleting a meal never puts ingredients back.** |
| **Log tab** | Your daily food log, with day-by-day navigation. Totals mark missing values ("520+ kcal (1 not entered)") instead of counting them as zero. Swipe to undo an entry, which puts the amount back where it came from. |
| **Shopping tab** | Quick-add items; names are matched to saved products. **Buy** opens the purchase form, and the item leaves the list once it's bought. |
| **History tab** | **Purchases** groups everything by the day you bought it, with package sizes, prices, and daily totals (items with no purchase date entered get their own group). **Past Items** lists items you marked Used Up or Thrown Away, with counts and restore. |
| **Saved Products** | Opens from the Kitchen toolbar. Browse, edit, buy again, or add to the shopping list. Each product shows its items, past and present. |
| **Reminders** | One notification a day at 9 AM for items and meals with 3, 2, 1, or 0 days left. Each reminder records which item and use-by date it's about: when an item is used up, thrown away, deleted, or re-dated, its pending reminders are rebuilt and **delivered reminders that no longer apply are removed** (a reminder that also mentions other items is quietly rewritten with just those). Other apps' notifications are never touched. Settings are behind the Kitchen **gear**. |

## Quantity rules

- **Amounts are stored as whole numbers of thousandths** of a base unit: grams, milliliters, pieces, servings, or portions. For example, 310 g is stored as `310000`, so repeated partial uses never pile up rounding errors. Numbers are rounded only for display.
- **Conversions use only fixed unit definitions** (g↔oz↔lb, ml↔cups↔tbsp) **or the product's own serving size.** Weight and volume are never converted into each other, because that would need the food's density. If there's no known conversion, the app says so and offers the units it can use.
- **Example:** 5 servings × 62 g = **310 g**. Using 31 g leaves **279 g**, which is **4.5 servings**.
- You can't log more than what remains, inventory can't go negative, and fractional servings work (for example, 0.25 servings = 15.5 g).

## Barcode lookup

- **USDA FoodData Central** (Branded Foods) is official US label data from manufacturers. It's used **only if you add your own free API key** in **gear → Settings → Barcode Lookup**; then it's checked first. Pantry Ping ships with no shared key. Yours is kept in the iPhone's Keychain (encrypted, and unusable on any other device) and sent in a header, never in the web address.
- **Open Food Facts** is a worldwide, crowd-sourced database that needs no key, and is what scanning uses by default. Quality varies, so its numbers are always credited and marked "check against your package".
- **Unit conversions:**
  - USDA stores barcodes padded to 14 digits (GTIN-14), so the app pads scanned codes before searching.
  - Short 8-digit US barcodes (UPC-E) match the 12-digit form of the same product. Open Food Facts lists the two separately, so the app asks for the short one first, then the long one.
  - USDA gives nutrients per 100 g plus the label's serving size, so per serving = value × serving ÷ 100.
  - Open Food Facts gives per-serving values directly when available. When a product has no serving size, one "serving" is shown as 100 g.
- **Where the numbers came from is always visible.** Products remember their nutrition source ("USDA FoodData Central", "Open Food Facts", or "Entered by you"), and editing any number marks it as entered by you.
- **Answers are treated as untrusted**, because anyone can edit Open Food Facts: names are shortened and stripped of hidden characters, impossible numbers are dropped, an oversized answer stops downloading at 2 MB, and redirects to another site aren't followed. Lookups use HTTPS and aren't cached.
- **Tests:** the parsers are tested against real responses captured from both services.

## Food-safety notes

- Pantry Ping mostly relies on **dates you enter**. It offers a small set of suggestions, which haven't been reviewed by a food-safety professional. They come from USDA FSIS, use the conservative end of each range, and appear only when you tap **Use Suggestion**:
  - **Cooked leftovers:** 3 days in the fridge (USDA: 3–4 days).
  - **Meal prep stored in the fridge:** 3 days from the prep date.
  - **Thawed meat and seafood:** 1 day (USDA: 1–2 days for ground meat, poultry, and seafood). The app also advises cooking right away if the food was thawed in cold water or the microwave.
- **Looking and smelling fine never counts as safe.** For an ordinary date that has passed, the app says many dates are about quality, that food can look and smell fine and still make you sick, and that infant formula should never be used past its date.
- **Moving food in or out of the freezer in Edit changes its state**, just like the Freeze and Thaw buttons. The old date is switched off before you save (moving back restores it, except a meal's suggested date when an ingredient is risky), unless it had already passed: freezing doesn't reset food. If food in the freezer was never marked Frozen, Edit asks whether it was, in case the location was a mistake.
- **Freezing gets no date.** Food kept frozen the whole time stays safe, but its quality declines.
- **Nothing says "Expired".** Many package dates are about quality rather than safety, so a passed date reads **"Past date · 4 days ago"** (the Kitchen section is **Past Date**). Cooked leftovers, thawed food, and suggested dates still get the stricter "throw it out" advice once past. Items in the **freezer** read **"Best quality by …"**, in rows and reminders, because food kept frozen stays safe while its quality declines.
- **Suggested dates have their own wording.** They read "3 days left · suggested" or "Past suggested date", and always show a caveat: *"General guidance for food kept at 40°F (4°C) or below, not a safety guarantee."* Editing a suggested date makes it your own date.

## Decisions and assumptions

- **SwiftData with versioned schemas.**
  - `SchemaV1`, `SchemaV2` and `SchemaV3` are frozen past shapes, and `SchemaV4` is the current one (`CurrentSchema`). V3 added `barcode` and `nutritionSourceRaw` to products. V4 adds `GroceryItem.purchaseDateKnown` (existing rows: `true`), `UsageEntry.isEstimate` (existing: `false`), and the link `MealIngredient.usageEntry` (existing meals: none, so their kitchen ingredients can't be amount-corrected). Both are automatic lightweight migrations.
  - `PantryPingMigrationPlan` upgrades old data: each old item becomes a package counted in pieces, items with the same name share one saved product, and a "Bought" history line is added.
  - Unit tests open real on-disk V1, V2, and V3 database files with the current app and check every model's records and links afterwards.
- **Every stored property has a default**, relationships are optional, and enums are saved as raw strings that must never be renamed.
- **If saved data ever can't be opened**, the app doesn't crash and doesn't delete anything. It runs on a temporary in-memory database, says that changes won't be saved, and leaves scheduled reminders alone. What it offers depends on why:
  - **The phone is almost full:** free up space and open the app again.
  - **It won't open, or the damage isn't certain** (a bug in a migration, a locked file, a file that can't be read right now): the file is left as it is. Opening the app again, or an update that fixes a bug in the app, opens it normally. An update can't repair a damaged file or disk.
  - **Confirmed damage** (the launch check reports the same damage twice, and the whole file can be read in between): the app also offers **Start Fresh**. Only if the user chooses it is the file renamed to a backup (never deleted). Its `-journal`, `-wal` and `-shm` companions move first and the main file last, and a failed move is undone and reported. There's no restore feature yet.
- **All saving goes through `ChangeSaver`**: about once a second when something changed, right after a purchase, and when the app leaves the screen. A failed save shows an alert and keeps the changes in memory. SwiftData's autosave is off, because it hides failures and its retries store new items twice. **Keep the `fetchCount` before `save()`**: it prevents those duplicates, and a test checks it.
- **Buying from the shopping list** adds the package and removes the entry in one save.
- **An amount within rounding error of what's left counts as "the rest"** (`Quantity.snapped`), so the last of three portions finishes a meal exactly. The same goes for grams of a meal counted in portions, which are stored to a thousandth of a portion. The allowance is at least 0.005 or 0.05%, and grows with the number of uses, because each use is rounded.
- **Emptied packages can't be moved back to the kitchen.**
- **The package keeps its own copy of the product name**, so the food log and history still read correctly if a product is later deleted.
- **Usage entries save the nutrition for the amount at the time it was logged**, so editing a product later doesn't rewrite past logs.
- **"Finished" reuses the V1 status value `used`** to stay compatible with existing data.
- **Numbers are typed the way the phone's region writes them** (`NumberInput`). "1.500" is 1.5 in the US and 1500 in Germany. Where it could mean either, as in France, the form asks instead of guessing. A number nobody edits is saved back exactly as it was.
- **The sample kitchen is a separate in-memory database** (`SampleKitchen`), so trying it can't change real food or history. Settings are shared, so changing them there is real.
- **Money is stored as `Decimal` and always shown in US dollars**, whatever region the phone is set to.
- **Meal nutrition is only shown for values every ingredient has.** Untracked ingredients mark the total as incomplete.
- **Deleting a meal doesn't put its ingredients back:** they were cooked into it, and putting raw ingredients back while cooked portions exist would count the same food twice. A meal recorded by mistake can use **Undo Meal Prep** while nothing has been eaten. Undoing an individual food-log entry does restore the amount.
- **Changing a product's serving size never changes what's in packages already bought.** Packages counted in servings are first converted to g/ml (with their uses), and the same happens before a product is deleted.
- **Quick estimates are shares of what's left**, never of the original package, and are always flagged as estimates. Casual-Mode uses of an item are recorded as "Other use", so they never claim to be eaten. Portions of a prepared meal are always recorded as eaten.

## Not built yet

- **Accounts (Sign in with Apple, with iCloud backup and sync).** These need the paid Apple Developer Program. The planned approach is to keep using SwiftData, turn on CloudKit sync, and add an in-app "Delete account" option, which Apple requires.

These are deferred, following the roadmap:

- Configurable reminder time
- Receipt or nutrition-label scanning
- Recipe suggestions
- Spending insights and roommate cost-splitting
- Cloud sync
- A verified food-storage database

## Tests

| Kind | What they cover |
| --- | --- |
| **Unit tests** (Swift Testing) | Unit conversions; the 310 g → 279 g / 4.5 servings path; exact-to-zero repeated use; fractional servings; invalid, huge, and over-the-limit amounts; separate packages and buying again; missing nutrition; only "Ate" counting in the log; undo; reminders stopping for finished items; suggested labels; guidance rules; meal prep (correct packages, all-or-nothing validation, incomplete nutrition, portions and weight); meal corrections (200 g → 150 g restores 50 g, 150 g → 200 g takes 50 g, repeated edits, over-draws and multi-ingredient failures change nothing, deleting never restores, Undo Meal Prep only before eating); Correct Amount (500 g → 347 g, zero, negatives, impossible units, not logged, survives reopening); the scan date rule (purchase only, use-by only, both, neither); quick estimates; serving-size edits keeping packages; stale delivered reminders (used up, deleted, re-dated, mixed, unrelated, older versions); real on-disk V1, V2, and V3 → V4 migrations; recovery from a corrupted database; failed saves (full disk, retry without duplicates); Start Fresh undoing a partial move; purchase and shopping list in one save; reminders surviving an unreadable database; freezer moves and dates; and untrusted lookup answers, redirects, and the Keychain; numbers in US, German, French and other regions; every serving of large packages; two halves of one bag in a meal; the sample kitchen; camera messages; past-date ingredients; meals weighed after they were saved; the Food Log's day boundaries in several time zones. |
| **UI tests** (XCTest, driving the real app) | The granola path end to end; adding an item; Save disabled with no name; urgency grouping; Used Up → History; Thrown Away → History; Freeze; delete; filter and search; shopping list → purchase; meal prep from inventory → eat → log; invalid amounts and missing macros; empty states on every tab; data surviving an app restart; the scan date rule; Casual Mode estimates; switching modes hides and restores nutrition; mode remembered after restart; Correct Amount not logged; editing a meal ingredient; the Undo banner; a failed save announced over an open sheet; Start Fresh; freezer moves in Edit; the privacy policy; the saved USDA key; editing numbers in German and French regions; the sample kitchen leaving real food alone; Used Up on a meal; undoing a meal-prep use; past-date warnings; eating a meal by the gram; bringing back a finished meal. |

GitHub Actions (`.github/workflows/ci.yml`) builds the release version and runs the unit tests and main screen tests on every pull request and push to `main`. Release and recovery steps: [RELEASE.md](RELEASE.md).

`ScreenshotTour` is a UI test that only saves screenshots of every screen for design review.

## Development notes

- **UI tests launch with `-uiTesting`**, which uses an in-memory database, with `-remindersEnabled NO`, and with `-appMode fitness` (or `-resetMode` for tests that switch modes in Settings). The App Store version ignores the options that reset data or swap the database (`TestArguments`).
- **Any model change** needs a new frozen schema version (`SchemaV5`), a migration stage, and an on-disk upgrade test, because real data now exists on devices. Point `CurrentSchema` at it.
- **Progress and decisions** for ongoing work are in `DEVELOPMENT_PROGRESS.md`.
- **Food-safety wording** lives in `Models/FoodState.swift` and `Logic/StorageGuidance.swift`.

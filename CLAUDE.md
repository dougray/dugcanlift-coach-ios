# Coach — iOS

Native SwiftUI trainer dashboard, the counterpart to the Coach PWA
(`www.dugcanlift.com/coach/`, source in the `LIFT` superproject's `coach/`
submodule). A trainer receives a client's LIFT training/nutrition log as a
compact link and reviews it here — training volume, fuel vs. goal,
bodyweight trend, per-lift progression.

## Build commands

```bash
make doctor     # verify tooling
make project    # regenerate Coach.xcodeproj from project.yml
make build      # build for simulator
make test       # run unit tests
make uitest     # CoachUITests on a simulator (not in CI); SHOTS=<dir> saves screenshots
make run        # build, install, launch
make logs       # tail app logs
```

Never edit `Coach.xcodeproj` — it is generated and gitignored. To change
targets, entitlements, Info.plist keys or capabilities, edit `project.yml`
and run `make project`.

## Architecture

- **`Sources/Shared/`** — SwiftData models, the link decoder, the backup
  codec. Kept separate from `Sources/App/` from day one even though there
  is no widget target yet, matching `lift-ios`'s own split — cheap now,
  and avoids a retroactive split if a widget is ever added later.
- **`Sources/App/`** — SwiftUI views (`RosterView`, `ClientDetailView`,
  `ConnectView`).
- **`Sources/ShareExtension/`** — the `CoachShare` share extension (see
  "Universal Links do not work on this team" below).

## Design spec

`LIFT` superproject repo,
`docs/superpowers/specs/2026-09-10-coach-ios-design.md` — the binding
design authority for v1 (Roster + Client + Connect; Cook/Train deferred
to v2). Read it before writing an implementation plan or making an
architectural judgment call this file doesn't cover.

## Conventions that matter

**No backend, no accounts.** Matches both LIFT's and the Coach PWA's own
design exactly — single trainer per device, `SwiftData` is the only
persistence, nothing here ever talks to a server DUGCANLIFT operates.

**Universal Links do not work on this team.** Doug's signing team (set in
the gitignored `Config/Local.xcconfig`) is a free Apple Personal Team —
Associated Domains fails at build time on a free team (confirmed by `lift-ios`'s own build history).
Do not add the Associated Domains entitlement or attempt to intercept
`https://www.dugcanlift.com/coach/#...` links via Universal Links. A link
reaches Coach four ways instead. The first three carry a log, all through
`ShareLinkImporter.importLink`, so they accept and refuse exactly the same
text; the fourth carries a recipe:

1. **Paste a Link** (`PasteLinkView`).
2. **`dugcanliftcoach://import#1z...`**, a custom URL scheme
   (`CFBundleURLTypes` in project.yml, `RootView.onOpenURL`). It needs no
   entitlement.
3. **The share extension** (`CoachShare`, `Sources/ShareExtension/`). "Coach"
   appears in the share sheet for a URL or text, or a web page in Safari; it
   decodes the link to show "Add Jordan Reyes's log · 56 days" (or says it
   isn't a LIFT link), and on Add queues the *fragment* in the App Group
   `group.com.dugcanlift.coach` (`PendingShareLinks`). `RootView` drains the
   queue whenever the scene becomes active and imports each one.
4. **`dugcanliftcoach://recipe#r1...`**, the "Send to Coach" bookmarklet's
   link: the same scheme, host `recipe`, and never a log. `CoachURLRoute`
   decides by host before anything reads the fragment, so `recipe` goes to
   `RecipeLink` and the recipe review and every other host goes to
   `ShareLinkImporter` as before -- a recipe fragment on `import` is refused as
   a log, and a log fragment on `recipe` as a recipe. See "Recipes from any
   browser" below.

The extension **does not open the app and does not write SwiftData.** iOS
gives a share extension no supported way to open its containing app
(`NSExtensionContext.open` is for Today widgets; the responder-chain walk to
`UIApplication` is undocumented), and importing from the extension would mean
moving the store into the App Group — a migration for a feature that doesn't
need one. The cost is one step: the coach opens Coach afterwards, which the
confirmation says in words. App Groups, unlike Associated Domains, sign on a
free Personal Team — `lift-ios`'s widget ships with one, and its
`Lift-free.entitlements` keeps it. The extension compiles only
`ShareLinkExtractor.swift`, `PendingShareLinks.swift`,
`PendingRecipeImports.swift` and `RecipePageShare.swift` from `Sources/Shared`
and links `LiftCore` only: never add SwiftData models or `LiftReference` to it.
A page shared from Safari also carries its JSON-LD, through `RecipePage.js`; a
link always wins over a recipe. It has its own `PrivacyInfo.xcprivacy` (an
extension is its own bundle).

**`ShareLinkExtractor` is the one rule for finding a link in text.** The first
`www.dugcanlift.com/coach/#1z…` / `#1u…` (or `dugcanliftcoach:` URL) anywhere
in the text wins, whatever surrounds it; otherwise the whole text may be a bare
fragment. Another site's URL carrying a `#1z…` fragment is refused. This is
stricter than Coach Android's paste field, which keeps whatever follows the
last `#` — that breaks on "week #3: https://…". **Safari shares the web
Coach's address without the log**: `coach/app.js` strips the fragment with
`history.replaceState` as soon as it has read it, so sharing from Safari after
the page loaded sends `https://www.dugcanlift.com/coach/`. The extension says
so (`isCoachPageWithoutLog`); share from the message or mail it arrived in, or
long-press the link, instead.

**The wire format is a contract with `lift-ios`, not just a doc.**
`SHARE-FORMAT.md`/`BACKUP-FORMAT.md` (in the `LIFT` superproject's
`coach/` submodule and mirrored at `dugcanlift-site/coach/`) describe the
intended shape; `lift-ios`'s `Sources/Shared/CoachShare.swift` (encoder)
and `Sources/Shared/PlanLinkCodec.swift` (a real decoder for the reverse
direction, and this app's direct template) are the actual, shipped,
tested behavior. Where the two disagree, match the real code, not the
prose — see the design spec's "Decoding" section for three specific,
already-identified discrepancies.

Note on itemized-food servings: `lift-ios`'s encoder always sends
`servings: 1` with already-multiplied totals, so "never multiply" looked
like a safe reading of the wire format when only that encoder was
checked. That's `lift-ios`-specific behavior, not a general wire-format
rule — Android's real encoder sends true per-serving macros plus a real
servings count, so the importer must multiply on decode (a no-op for
`lift-ios` payloads, correct for Android ones). See
`Sources/Shared/ShareLinkImporter.swift`.

**Weights are pounds on the wire, always** (`SHARE-FORMAT.md`), regardless
of what unit a client's own app displays. Don't convert on decode; store
what the wire says, mirroring `lift-ios`'s "canonical unit, display
converts at the view layer only" rule for its own `WeightUnit`.

`Client.displayUnit` is that view-layer conversion, and it is wired as of
issue #7 — `ClientDisplay.weightValue` / `weightText` / `weightWithUnit`,
dividing by 2.2046226218 for a "kg" client. It was decoded, stored and
round-tripped for weeks while no view read it, so a client who logs in
kilograms saw 209.4 where Android showed 95. A converted value must never
reach storage, a statistic or a comparison: convert at the point of
display and nowhere else.

**A lift's identity is name *and* equipment.** The exercise dictionary is
keyed `"name|equipment"` because a cable pulldown and a machine pulldown
are not the same lift. Grouping the e1RM chart on `exerciseName` alone
merged them into one zig-zagging trend line — use `ClientDisplay.liftKey`.

**Coach's UI matches LIFT's brand colors, on every platform.** `Theme` —
"design tokens extracted from the Android build of LIFT... sampled directly
from app screenshots," already an established cross-platform token set
(Android → iOS once) — now lives in `dugcanlift-kit`'s `LiftCore` product,
not a per-app file. Use that shared `Theme` (same hex values, same token
names: `background`, `surface`, `accent`, `accentMuted`, `textPrimary`,
`textSecondary`, `hairline`) rather than inventing a separate Coach palette
or porting a copy — a trainer using both LIFT and Coach should never wonder
if they're in a different product. When Coach Android or Coach Watch are
built, port the same hex values there too (read them from `LiftCore`'s
`Theme.swift`, the one canonical source now) rather than resampling
screenshots independently.

**Light and dark both exist, and System is the default.** `Theme`'s tokens
resolve per interface style (LiftKit 1.7.0), so use them rather than any fixed
colour. Apply `.liftAppearance()` — never `.preferredColorScheme(.dark)` — on
the root and on any sheet that needs it, and draw a card with `LiftCard` or
`.liftCardBackground()` rather than `.background(Theme.surface, ...)`: light
cards need `Theme.cardBorder`, which a bare background leaves off.

## Languages

English and Spanish (LIFT superproject,
`docs/superpowers/specs/2026-12-05-languages-design.md` and its Spanish
glossary, which every build translates from). Each target has its own String
Catalog: `Sources/App/Localizable.xcstrings` (Coach, which also covers
`Sources/Shared`) and `Sources/ShareExtension/Localizable.xcstrings`
(CoachShare, for the four Shared files it compiles). A tester picks Spanish in
Settings > Coach > Language, without changing the phone's language.

- **A word a person reads goes through the catalog.** SwiftUI literals
  (`Text("...")`, `Button("...")`) are keys already. Text built as a `String`
  is not: use `String(localized:)`, and pass a kit view that takes a `String`
  (`LiftCard(title:)`, `LiftButton`, `LiftChip`) a `String(localized:)`. A
  sentence is one key with placeholders, never parts joined in code, and a
  count is a plural entry in the catalog, never `"day\(n == 1 ? "" : "s")"`.
  An enum's `rawValue` is an identity, not a label: give it a `title`.
- **Format numbers first, then interpolate the text.** `String(localized:)`
  formats an interpolated `Double` its own way; every number keeps the
  formatter it already had, and no parser changes.
- **Every Spanish entry is "Needs Review"** until a tester's correction or OK
  lands. `LocalizationTests` fails on a key with no Spanish, on a plain
  `String(localized:)` literal missing from the catalog, and on an entry marked
  reviewed, and checks that Spanish resolves under `es`.
- **Tests run in English**: the scheme's test action sets the language and
  region, because many tests read English sentences. Change the English of a
  "same in every build" sentence in all builds or in none, as before; its
  Spanish is in the glossary.
- **The kit's own words are the kit's** (LiftKit 1.23.0 on): meal types,
  dough, day totals, shopping and recipe text and the map sheet read from
  LiftCore's and LiftMap's String Catalogs, in the language this app shows.
  Their Spanish is corrected in the kit, never copied into this catalog.
- `xcodebuild` does not write new keys into a catalog; Xcode does when it
  builds. A key added from the command line needs its entry added by hand
  (the compiler's keys are in the build's `.stringsdata` files).

## Constraints

- iOS 17.0 minimum (SwiftData).
- No backend, no accounts, no push notifications.
- Cook and Train are v2 (merged 2026-09-12) — see the `LIFT`
  superproject's `docs/superpowers/specs/2026-09-11-coach-ios-v2-design.md`.

## Large screens

Coach runs on iPhone and iPad (`TARGETED_DEVICE_FAMILY "1,2"`, all four iPad
orientations, no `UIRequiresFullScreen`, so Split View, Stage Manager and
iPadOS windows work). **Layout follows the space a view actually has, never
the device.** An iPad in a narrow window gets the iPhone layout; a large or
folding iPhone gets the wide one as soon as it is wide enough.

- **The shell follows the horizontal size class.** Compact is the wordmark and
  top tab row, unchanged. Regular is a `NavigationSplitView` sidebar
  (`RootView.regularShell`). The sidebar starts shown only in a window at least
  `pinnedSidebarMinWindowWidth` (1100 pt) wide -- an iPad Pro in landscape --
  and hidden behind its toggle otherwise. That start is applied after a short
  delay on purpose: set during the split view's first layout, it was ignored.
- **Everything inside follows width, through `AdaptiveLayout`** in
  `Sources/App/Adaptive.swift` -- the only place the numbers live. A card
  column needs 320 pt (recipes 280); the week becomes seven day columns at
  968 pt of content; the client page gives sessions and weeks their own 340 pt
  column at 1004 pt; pages stop growing at 1240 pt and centre; Connect's form
  and the segmented pickers hold to 700 pt. At every iPhone portrait width each
  rule is one column, and `AdaptiveLayoutTests` pins that.
- **Build wide screens from `AdaptiveScrollPage` and `AdaptiveGrid`**, not a
  `ScrollView` with its own numbers. One column is the same `VStack` the phone
  always had; several are a `Grid`, whose rows line up because card content is
  marked `.fillsGridCell()`.
- **The Roster at regular width is `RosterSplitView`**: the list (the same
  `RosterView`, in selection mode) beside the selected client's page, the
  selection restored from `@SceneStorage`. Narrower than
  `rosterSplitMinWidth` (an iPad mini with its sidebar open) it falls back to
  the phone's list-then-push.
- **The wordmark header clears iPadOS window controls** with
  `.clearsWindowControls()`, read from UIKit's corner-adapted safe area. A
  navigation bar makes that room itself; a custom header does not.
- **Keyboard**: `CoachCommands` -- ⌘1-4 for the sections, ⌘N for New Recipe /
  New Workout where that screen is showing, ⇧⌘V for Paste a Link (not ⌘V, which
  belongs to text fields; it does nothing while a Safari recipe is under
  review). Screens publish what the commands act on as focused
  scene values.
- Sheets use the system's iPad form-sheet presentation; nothing sizes them.

Checking layouts in the simulator: `xcrun devicectl device orientation set -d
<udid> landscapeLeft` rotates a simulator (there is no `simctl` command for it),
and dragging an iPadOS window's corner gives a narrow, compact-width window.
There is no foldable or "Ultra" iPhone simulator; the width rules are what
cover one.

## App Store

`Resources/PrivacyInfo.xcprivacy` declares no tracking and no collected data,
which stays true only while nothing reaches the developer. Coach makes no
network calls beyond the coach-started map download, which reaches OpenFreeMap
(the tile coordinates of the area picked -- around a client's route -- and the
coach's IP address) and not the developer, and `NoNetworkTests` enforces that Coach itself holds no
network code — see "Coach makes no network calls except a map download the
coach starts". Adding any request, SDK or required-reason API
(`UserDefaults` is CA92.1; file timestamps C617.1, for SQLite; system boot time 35F9.1, for MapLibre) means revisiting
it. `ITSAppUsesNonExemptEncryption` is `false` in `project.yml`: the one request
is the system's HTTPS, so nothing here uses encryption beyond the system's own.
Listing text is in `fastlane/metadata/en-US`, screenshots in
`fastlane/screenshots/en-US`: iPhone 6.9" (`N_iPhone69_*`, 1320x2868) and, since
Coach runs on iPad, iPad 13" landscape (`N_iPadPro13_*`, 2752x2064), all sample
data, light mode except one dark. deliver sorts each by pixel size; the 13"
files must not contain `app_ipad_pro_129` or "2nd generation", which would file
them as the older 12.9" slot. No alpha channel: App Store Connect rejects it. Keep the description to what the app does.

## Shared code lives in LiftKit

Domain models, wire codecs, the theme and day keys live in
`dugcanlift-kit`, not here. Two products, and the split matters:

- **`LiftCore`** — no SQLite dependency, so LIFT's widget extension can
  link it.
- **`LiftReference`** — GRDB and the 2.3 MB of reference databases. Apps
  only. Adding this to a widget target would hand it a SQLite dependency
  and data it never opens.

A change there reaches two shipped apps. `@Model` types are shared, so a
property change is a schema change for both — and `lift-ios`'s
`LiftSchemaVersions.swift` explains what that costs.

Day keys are **local**, and day arithmetic goes through `Calendar`. Never
`now - days * 86400`: it repeats a day across a DST fall-back.

## `ClientFoodEntry`, and why it is not `FoodEntry`

`LiftCore` carries its own `FoodEntry` — the athlete-side one — and
**SwiftData identifies an entity by its class's simple name, not
module-qualified**. Two `@Model` classes named `FoodEntry` in one schema do
not clash loudly: the schema builds with no error, reports a single entity
holding whichever type was listed last, and then fails at `save()` with a
Core Data validation error naming the *other* type's properties.

Coach reaches that state as soon as Cook stores `LiftCore.PlannedMeal` here,
because `PlannedMeal.makeFoodEntry()` returns a `LiftCore.FoodEntry`.
Qualifying the Swift name as `Coach.FoodEntry` does not help; that is symbol
lookup, one level above entity identity.

`EntityNameCollisionTests` pins this. Do not rename the type back.

**The rename dropped existing rows, deliberately.** Renaming a `@Model`
class renames its entity, and Coach has no migration plan — the store opens
cleanly and the old rows are simply gone. Chosen on 2026-09-12 over writing
a full frozen-graph migration, because Coach was days old and its data is
re-creatable: re-paste a client's share link, or restore a backup file,
whose JSON uses plain field names independent of the entity name. If Coach
ever holds data that is not re-creatable, that calculation changes and a
future rename needs a real migration.

## Train

Workout templates are `LiftCore`'s `Routine` / `RoutineExercise` /
`RoutinePrescribedSet`. Scheduling is Coach's own `ScheduledSession`, which
holds `clientID` and `routineID` as plain values rather than relationships —
a template is reused across clients and weeks, and cascade rules do not match
how a coach thinks about that. The cost is that SwiftData's delete rules never
reach a session, so deleting a `Routine` directly would orphan its bookings.
`ScheduledSession.deleteRoutineAndSessions` deletes the routine and every
session booked against it in one action; call it from anywhere a `Routine` is
deleted, never `context.delete(routine)` alone. `TrainView` confirms first and
says how many booked days the delete empties, across every client
(`bookingCount` / `deleteWarning`), matching Coach web and Coach Android.

**A week can be printed.** "Print or save as PDF" beside "Send this week"
writes `PlanPrintout`'s PDF (the booked days, each workout, and each exercise
read by `PrescriptionText.summary`, as the workout cards read it) to a
temporary file and opens the share sheet, which offers Print and Save to Files.
It is not a send, so nothing is recorded: a printout is not a plan the client's
app received. `PlanPrintoutTests` pins the lines and that a long week runs onto
a second page.

An orphan can still exist in a store written before the reaper, or restored
from such a backup. It shows in the week as "Removed workout"
(`TrainPlanView.name(of:)`), where the coach can remove it, and the encoder
drops it from a send, because `x` must index a workout that is in `w`.

**`RoutinePrescribedSet` stores kilograms. `PLAN-FORMAT`'s set tuple is
pounds.** `PlanLinkEncoder.kgToLb` converts on the way out, LIFT's
`PlanImporter` converts back on the way in, and both delegate to
`LiftCore.WeightUnit` rather than carrying their own factor. A missing
conversion is silent and 2.2x wrong on a client's phone.
`PlanLinkEncoderTests` pins it — removing the conversion fails four tests.

`PlanLinkInteropTests` decodes `Tests/Fixtures/web-plan-link.txt`, a link the
**Coach web app's own encoder** produced. It is the only test here that
proves interoperability rather than agreement with itself. Do not regenerate
it from this code; that would defeat its entire purpose.

A set's fields are all optional. `[null, 5]` is "five reps, you pick the
weight". Blank must never become zero, in the payload or on screen.

Only **trailing** nulls are trimmed from a set tuple. A conditioning piece is
`[null, null, null, 600, 1600]`, and trimming leading nulls would slide
distance into the weight slot.

Coach has no floating bottom tab bar (the sections are a top row, or the
iPad sidebar), so Train's screens, built on `AdaptiveScrollPage`, apply no
bottom inset of their own.

## Cook

Recipes, ingredients, planned meals and shopping ticks are `LiftCore`'s
`Recipe` / `RecipeIngredient` / `PlannedMeal` / `ShoppingListCheck`. Coach adds
no recipe models of its own. `LiftCore.FoodEntry` is deliberately **not** in the
schema: `PlannedMeal.makeFoodEntry()` can build one, but a coach plans meals
rather than logging them.

**`IngredientParser` and `CookFormat` live in `LiftCore`** as of 1.1.0. The
parsing rules exist in four places — the package, `coach/parser.js`, and the
Android and web builds of LIFT — and `parser.js` says plainly that all four must
give the same answer for the same line. Do not add a local copy.

**The count sentinel is `"\u{0000}count"`.** An ingredient with no unit ("2
eggs") still needs a grouping key, so two eggs are never added to two cups of
anything — but it is not a unit and must never reach a screen.
`CookFormat.amountsLabel` and the kit's `ShoppingAmountFormat.label` drop it.
The sentinel does not survive SwiftData's SQLite store -- a string is cut at its
first NUL, so a saved "2 lemons" reads back with an empty unit. Since LiftKit
1.20.0 the kit reads that empty unit as a count itself
(`IngredientParser.isCount`), so Coach's own repair (`restoringCounts`) is gone;
`testACountReadBackFromTheStoreIsStillACount` checks the kit alone.

**Only weights get costed.** `g`, `kg`, `mg`, `oz`, `lb`, `lbs`. Pricing "2 tbsp
olive oil" means inventing a density, and a confident wrong calorie count is
worse than a gap the coach can see. The gap is stated in words, with a count,
in the recipe editor's macro section and on the library card.

**A typed macro wins over a computed one, and blank stays blank.**
`MacroFields` holds both rules, as a value type with no view in it, because a
rule living in a view's `@State` cannot be tested. A zero written by an
untouched form becomes a zero-calorie dinner in a client's day total.

**Match the formatter to the parser that reads the text back.** There are two
parsers with opposite locale behaviour in Cook, and pairing either with the
other's formatter is a silent corruption, not a crash. `OptionalNumberField
.value(from:)` is locale-aware (a `NumberFormatter`, grouping off) — pair it
with `OptionalNumberField.string(from:)`, and nothing else: `CookFormat
.trimmed` emits a `.` decimal that a German parser reads as a thousands
separator, so a reopened recipe's 36.5 g of protein comes back nil and the
`?? 0` fallback writes a zero into a client's day. `IngredientParser.parse` is
locale-invariant and reads digits and `.` only — pair it with `CookFormat
.trimmed`, and never `OptionalNumberField.string`, which would write
"600,5 g" in `de_DE` and be read back as 600. `RecipeEditorView.load()` is the
servings field, the first kind; `ingredientLine(for:grams:)` is an ingredient
line, the second. Both defects were found in code the plan supplied;
`MacroTallyTests` pins the first under an explicit `de_DE` locale.

**`onChange` fires on programmatic writes, not just on typing.**
`MacroFields.applyComputed` records the exact string it wrote to each field,
and `macroField`'s `onChange` calls `userEdited(_:to:)`, which marks a field
typed only when the new text differs from that record. Calling `markTyped`
from `onChange` directly froze every macro at the first looked-up
ingredient's contribution, because the first `applyComputed` marked all four
fields as typed before a second ingredient's numbers could ever land. Do not
"simplify" it back to `markTyped`.

**`u` is omitted from the wire when macros are nil or all-zero.**
`MacroFields.entered()` returns non-nil the moment any field has content, so a
coach typing `0` into calories would otherwise ship `u:[0,0,0,0,0]` — a
zero-calorie dinner in a client's day total. `PlanLinkEncoder.planRecipe`
guards it explicitly rather than trusting `entered()` alone.

**A recipe's weight is `totalWeightGrams`, always grams.** The editor shows
grams or ounces as the coach's `@AppStorage("recipeWeightUnit")` preference —
never a volume, for the reason only weights get costed. **Switching the unit
converts through grams; it never relabels the number.** Relabelling turned
1200 g into 1200 oz, a dish 28 times heavier, before `reweigh()` existed. Do not
"simplify" the picker's `onChange` away. Zero, negative or non-finite is "not
weighed" (`BackupCodec.weighed`), never a dish that weighs nothing. The field
travels in `BackupCodec` and `WebLibraryImporter` under the same spelling Coach
web and Coach Android write, so a weight survives moving between any of them.

**`PlannedMeal.snapshotNutrition` is per serving, never pre-scaled.** Scaling
happens at the point of use. This is the invariant the 2026-09-10 half-calories
bug came from breaking.

**A planned meal's client lives in `@AppStorage`, not on the model.**
`LiftCore.PlannedMeal` has no client field — on LIFT it belongs to the only
person on the device. Adding one is a schema change for two shipped apps, so
Coach keeps a UUID→clientID map under `cookPlanOwners` instead. It is the
smaller of two bad options and it is reversible: if Cook ever needs to query
meals by client at scale, the fix is a Coach-owned `MealBooking` model, not a
package change. The map is a contract between five participants, not three:
`CookPlanView` (writes), `ShoppingView` (reads), `CookView.delete` (sweeps
entries for the meals it deletes, via `sweepOwners`), and `BackupCodec.restore`
and `WebLibraryImporter.importLibrary` (both write it via the shared
`MealOwners` helper). Decode it once per body evaluation and thread the
result down — `CookPlanView`'s `mealRow` alone is called 7 days x 4 meal
types = 28 times per render, and the map was being decoded on every one of
those calls before review.

**A test that takes the default `defaults:` writes into the shipped app.**
`BackupCodec.restore`/`export` and `WebLibraryImporter.importLibrary` default
`defaults:` to `UserDefaults.standard`, and `CoachTests` is hosted by the Coach
app — so `.standard` in a test *is* the installed app's own preference domain
on the simulator, not a sandbox. A `make test` run left a `cookPlanOwners`
entry mapping a UUID that matches no `PlannedMeal` to the fixtures' client id
`"a1b2c3d4"` in the app a coach actually uses, where nothing would ever clean
it up. Every `BackupCodec` and `importLibrary` call in a test passes an
isolated suite instead — `export` too, because it *reads* the map and would
otherwise pull the real app's into an exported payload. Each test file that
calls them has an `isolatedDefaults()` helper naming a suite after `#function`,
clearing it, and registering its own `addTeardownBlock`. The rule is "no test
call takes the default", not "isolate the ones that write": the defaulted
parameter warns about nothing, and the defect reached a newly written test file
on its own before it was caught.

**Shopping ticks belong to one client.** `LiftCore.ShoppingListCheck` is keyed
by item name alone, because on LIFT the list has one owner; in Coach that made a
tick for one client a tick for all of them. Coach stores `ClientShoppingCheck`
instead — its own `@Model`, `clientID` plus `itemKey` — and `ShoppingListCheck`
is not in Coach's schema. The name is chosen so it cannot collide with a
`LiftCore` entity (see "`ClientFoodEntry`, and why it is not `FoodEntry`").
"Clear ticks" clears the selected client's only (`ClientShoppingList.clearTicks`).

`itemKey` is `ShoppingListLine.key`, stored exactly as `ShoppingList.build`
derived it. The normalisation (lowercase, trimmed) lives inline in that package
function with no public helper, so Coach never re-derives a key — a second copy
of the rule could only drift. `ShoppingListTests` pins the per-client rules.

Dropping `ShoppingListCheck` from the schema dropped whatever shared ticks an
older build had stored. That was checked, not assumed: a store written by main
with clients, meals and two ticks opened under the new schema with everything
but the ticks intact. Ticks are one week's shop, so losing them was accepted
over a migration. The schema list itself is `CoachSchema.models`, which
`CoachApp` and the tests both read, so the two cannot drift.

**The list can be written on** (LIFT superproject,
`plans/2026-11-29-dough-and-shopping-list.md` Phase B; the words are its
"Shared details", identical in all six Cook builds). A coach adds lines ("Add an
item"), notes on any line ("Note"), and a recipe's ingredients from its card
("Add ingredients to the list", a servings stepper by 0.5 starting at the
recipe's own). Storage is Coach's own `ClientShoppingItem` (`id`, `text`, `note`,
`addedAt`) and `ClientShoppingNote` (`itemKey`, `text`), each with a `clientID`
plain value and named, like `ClientShoppingCheck`, so neither can collide with a
`LiftCore` entity -- LIFT iPhone has an `AddedShoppingItem` of its own that a kit
release could one day share. The rules are `ClientShoppingList`, a value-type
enum with no view in it, pinned by `ShoppingAdditionsTests`:

- Derived and added lines are one list sorted by lowercased name; for one name
  the plan's line comes first, then added lines by `addedAt`.
- An added line's tick is `added:<lowercase id>` in `ClientShoppingCheck`, so it
  never ticks a derived line of the same name. A derived line's note is keyed by
  `ShoppingListLine.key` like its tick: shown while the plan makes the line, kept
  and not shown while it does not. An empty note removes it.
- Add ingredients is `ShoppingList.build(recipe:servings:)` and
  `addedItemText`, the plan list's own aggregate, so the two cannot disagree.
  Lines go to `planClientID` (the sheet's picker sets it); with no clients the
  action is disabled and says "Add a client first." Twice is twice: added lines
  never merge.
- **Clear ticks unticks every line and deletes the ticked added ones**, with
  the footnote "Ticked items you added are removed." Derived lines are only
  unticked, because the plan makes them.
- Remove is a swipe (`SwipeToRemove`, drawn by hand because `.swipeActions` only
  exists in a `List` and this page is an `AdaptiveGrid`), a context menu and an
  accessibility action, all three removing the line and its tick.
- Share and Print are the kit's `ShoppingListText`, through `ShareLink` and
  `TextPrinting`, grouped by aisle when "Group by aisle" is on (see "Aisles"
  below). Notes are in that text and never in the plan link
  (`testPlanLinkByteIdenticalWithNotesAndItems`).
- Cook → Shopping has its own client and week card (`PlanClientCard`), since a
  list now holds things only one client's list should.

- **An unparsed line reads once** (LiftKit 1.19.1): unparsed text equal to the
  line's own name, trimmed and case-insensitive, is left out, both in Share and
  Print and in an added line, so "1 tbsp olive oil" plus a bare "olive oil"
  reads "olive oil, 1 tbsp", never "+ olive oil".

Coach gets no Scan: it holds no camera permission, and a coach builds a list
from the plan. `Tests/Fixtures/shopping-text-cases.json` and its `.sha256` are
the kit's bytes; copy both over together and never regenerate them from Swift.

**Each planned day shows its totals** (LIFT superproject,
`docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`). Under each day's
heading in Cook → Plan, two lines in the secondary text style, wrapped and never
truncated: "1640 of 1748 kcal" and "Protein 120 of 160 g · Carbs 150 of 167 g ·
Fat 55 of 49 g", or nothing. The lines are the kit's `PlanDayTotals.lines`
(LiftKit 1.20.0), checked against `Tests/Fixtures/plan-day-totals-cases.json`,
the kit's bytes, pinned by its `.sha256` -- copy both, never regenerate. What
Coach owns is where the figures come from, `PlanDayFigures`, a value type with
no view in it:

- **A meal's figures are its recipe's current `nutritionPerServing` times
  `meal.servings`**, what `PlanLinkEncoder` sends as `u` and `q`, so the day reads
  what the client's LIFT will show -- never the booking's snapshot. A meal whose
  recipe is gone, or whose recipe has no macros or the all-zero "macros not set"
  shape, has no nutrition: it is left out, never counted as zero, and the first
  line says "· from N of M meals".
- **The goal is the selected plan client's own `Client.goal`**, the one they
  sent. No goal, or 0 calories, reads totals only. Measured against, never
  graded: no colour, no bar, no "over".
- Nothing is stored and the plan link is byte for byte what it was.
  `PlanDayTotalsTests` pins the spec's six behaviours.

**`LiftReference.FoodRecord` has no public initializer.** Its stored
properties are `public`, but Swift's synthesized memberwise init is
`internal`, so `FoodRecord(id:name:...)` does not compile outside the
package. Tests build one by decoding JSON instead — see
`RecipeEditingTests.record(...)`. A public init belongs in a future kit
release; don't work around the gap with `@testable import` tricks that would
stop working the day the package adds one.

Cook has a fourth section, **Road** -- see "Road picks" below. It reads
bundled data and sends nothing of its own. A fifth, **Dough**, follows it --
see "Dough, search, Share and Print" below.

**Coach makes no network calls except a map download the coach starts.**
Nothing in the app or its share extension requests anything from any server
the coach did not point it at -- the in-house rule (LIFT superproject,
`2026-10-06-in-house-runtime-design.md`), enforced by `NoNetworkTests`, which
fails the build on `URLSession`, `URLRequest`, `NWConnection`, `import Network`,
`import MapKit`, `import WebKit` or `AsyncImage(` in any Swift file under
`Sources/`, the share extension's included, and on `fetch(`, `XMLHttpRequest`,
`WebSocket`, `sendBeacon` or `import(` in any JavaScript file there
(`RecipePage.js`). The one exception lives in `dugcanlift-kit`, not here: the
street download in `LiftMapCore`'s `MapDownload.swift`, which runs only after
the coach taps Download in `StreetsSheet` (from "Download streets for this
route" on a client's route card, or Connect's Maps section) and tells OpenFreeMap
which area was asked for, once (the tile coordinates of the area around a
client's route, roughly where that client runs, plus the coach's IP address;
nothing reaches the developer). Viewing a map makes no request: the style names
only local files and `MapNetworkGuard.install()` (`CoachApp.init`) refuses
anything MapLibre asks for anyway. Coach itself holds no network code, so the
scan above is unchanged and still passes. **The share extension never links
`LiftMap` or `LiftMapCore`** -- `MapTargetsTests` reads `project.yml` and fails
if either reaches a target other than `Coach`, or if `CoachShare` links anything
but `LiftCore`.

Cook has **four** import sources: the bundled catalogue
(`RecipeCatalogView`), a pasted caption (`RecipePasteImportView`), a recipe
page **shared from Safari**, and the same page sent by the **"Send to Coach"
bookmarklet** from any other browser (below). Safari runs the extension's `RecipePage.js` on the
page and hands over its schema.org JSON-LD; the extension queues the raw block
(`PendingRecipeImports`) and the app re-reads it with `LiftCore.RecipeJSONLD`
and opens `RecipeLinkImportView` to review it. Coach never fetches the page.
Servings come from the page's own yield when it states one and from a stepper
when it does not — never guessed.

**Recipes from any browser.** The contract is `dugcanlift-kit`'s
`bookmarklet/README.md` (its "Rules every build follows" are binding), and
`recipe-link.mjs` there is the reference decoder. The bookmarklet reads the
page's JSON-LD in the browser and opens `dugcanliftcoach://recipe#r1...`;
`RecipeLink` (a port, same refusals, same 512 KiB cap, `Compression`'s raw
deflate) decodes it to the `SharedRecipePage` Safari's extension produces, and
`RecipeIntake.received` files it in the same App Group inbox and queue, so it
follows every rule below. A link that does not decode, and one that holds no
Recipe, each get a "Couldn't import" report in the bookmarklet's shared wording
(`RecipeLink.unreadableMessage` / `noRecipeMessage`), which every build uses
word for word. Cook → Import → "Send recipes from your
browser" (`BrowserBookmarkletView`) shows the `coachApp` string and how to save
it in Chrome. `Resources/bookmarklets.json` and `.sha256` are the kit's bytes,
pinned by `RecipeLinkTests` as `road-food.json` is; copy both over together,
never edit either here. `Tests/Fixtures/recipe-link.txt` and
`recipe-link-expected.json` are the kit's fixture pair (written for the
`liftApp` target; the payload is the same for every target). Never regenerate
them from Swift.

**A shared recipe opens through `RecipeReviewQueue`, one at a time.** SwiftUI
shows one presentation at a time on a view and silently drops a second:
presenting a review behind another sheet or alert could strand it. So the queue holds the rules, as a value type with no view in it
for the reason `MacroFields` is one. One review at a time. A review waits for
the link report's alert and the ⇧⌘V Paste a Link sheet, and ⇧⌘V does nothing
while a review is open. A review whose sheet never appeared (`markAppeared`
never came) was dropped, and is retried on the next activation as a new item,
so the sheet sees something new to present. A link report arriving mid-review
is held, and every held report is shown in order, before the next recipe. The
same recipe queued twice is one review. The sheet closes only by Cancel or
Save — no swipe. `RecipeReviewQueueTests` pins all of it. Do not simplify back
to binding the sheet to the first waiting item: that is the version that loses
a recipe whenever anything else is on screen.

**A recipe's file stays until its review ends** (`RecipeIntake`, pinned by
`RecipeIntakeTests`). Every activation reads the App Group folder without
emptying it, and the queue's own dedup stops a file read again from opening
twice. A file is deleted in exactly these cases:

- **Save or Cancel**, as the sheet starts to close (`closing()`), not after its
  animation, so being ended in between cannot reopen a saved recipe. Only a
  review that came on screen can finish this way; a close for one that never
  appeared is a dropped sheet, retried, and deletes nothing.
- **Given up on a launch.** Opening a review counts a try in the recipe's own
  file (`markOpened`), and a sheet SwiftUI dropped gives its try back. The first
  activation in a process deletes a recipe opened `mostOpens` (3) times without
  a Save or Cancel, so a page whose review crashes Coach cannot reopen on every
  launch for ever. Later activations in the same process never give up: the
  third review may be the one on screen.
- **Unreadable**: a file that no longer decodes is deleted when read.
- **Over the limit**: queuing a 21st recipe deletes the oldest (`limit`, 20).

So killing Coach mid-review costs nothing the first two times: the recipe
reopens on the next launch, with the page's own servings and nothing the coach
had changed in the review. After three opens with no Save or Cancel it is gone,
and the coach shares the page again. Cancel is the coach saying no, and also
deletes it.

**A pasted caption is edited, not reviewed.** `RecipeLinkImportView` can review
because JSON-LD is labelled — the publisher already said which strings are
ingredients. A caption is prose, so `LiftCore.CaptionRecipe` only ever
*proposes* a split and `RecipePasteImportView` is an editor. That is what makes
the feature safe: a wrong split costs the coach an edit, never a number,
because `IngredientParser` still reads the quantities on save from the text
finally approved. Do not turn it into a review screen, and do not let the
parser infer past what the text states — its title rule (the first line or
none) and its yield rule (a line must open with a yield word and carry a
number) are both pinned, and both exist because the looser version silently
removed a real line or halved every macro in a dish.

The two boxes are deliberate. A per-line Ingredient/Step picker is a day of UI
to solve what cut-and-paste solves, and reparsing the boxes on save is the rule
`WebLibraryImporter` already follows: the raw text is the contract.

**Social video is out of reach and that is not a bug to fix.** TikTok, Instagram
and Reels publish no schema.org `Recipe`; YouTube publishes a `VideoObject`. So
Safari has no recipe block to hand over, and Coach does not fetch pages to look
for one. Pasting the caption is the supported path, not a workaround waiting on
a better scraper.

**Where an imported recipe's macros come from is a tested rule, not view
code.** `LinkImportMacros` decides it: a source's own figures win, and costing
only fills a gap, because a site publishing nutrition has measured a whole
dish while costing can only price what converts to a weight. Nothing costable
leaves the macros nil rather than zero — the same "blank stays blank" rule
`MacroFields` holds on the typed side. It lives in `Sources/Shared/` with no
view in it for the reason `MacroFields` does: a rule in a view's `@State`
cannot be tested, and this one decides whether a number reaches a client's day
total. `LinkImportMacrosTests` pins all four branches.

**Dough, search, Share and Print.** All six Cook builds share these, so the
rules live in LiftKit (1.19.0 on) and Coach adds screens: `DoughFormula` and
`DoughStyles` (maths, style table, every word printed), `RecipeText` (a recipe
as plain text) and `ShoppingAmountFormat` (the one shopping amount formatter,
so the list reads "416.67 g" where `%g` gave "416.667 g"). Dough's input rules
are `DoughForm`, a value type for `MacroFields`' reason: a style resets pieces,
weight, diameter and percentages and keeps yeast type and fermentation; a yeast
type or fermentation keeps edited water, salt, oil and sugar and resets yeast to
the style's, converted; "Use the style's percentages" clears every edit; a blank,
junk or negative percentage is 0; typing a weight unpicks the diameter. Grams
are canonical and `recipeWeightUnit` changes only what is shown, read through
`DoughUnit(ServingUnit)` -- Coach stores "grams"/"ounces", never the kit's
"g"/"oz". The section is in memory only. `DoughSave` writes an ordinary recipe
through `IngredientParser` and opens its editor; macros stay nil. The
section picker falls back to a scrolling chip row when five segments do not fit
whole (`ViewThatFits`). `RecipeSearch` is a case-insensitive substring of title
or ingredient text, cleared on a section change. Share and Print are on every
recipe card and on Dough, never a send: `ShareLink` with the kit's text, and
`TextPrinting` (`UISimpleTextPrintFormatter`, no PDF code). `dough-cases.json`
and `.sha256` in `Tests/Fixtures/` are the kit's, pinned by
`DoughFixtureTests`; copy both together, never regenerate.

## Aisles, Cook mode, tags and photo import

ReciMe (LIFT #5): the binding design is the LIFT superproject's
`docs/superpowers/specs/2026-11-11-recipe-features-from-recime-design.md`, built
from `plans/2026-11-30-recime-features.md`. Every rule below is shared by all six
Cook builds and lives in LiftKit (1.21.0); Coach adds screens and storage. The
words are the approved ones -- copy them from the constants named here, never
retype them.

**Aisles.** `ShoppingAisle` (the kit) files a line under one of ten headings,
Produce to Other, in the kit's order. A derived line takes `ShoppingListLine
.aisle`, stamped by `ShoppingList.build`; an added line takes
`ShoppingAisle.aisle(forAddedText:)` on its own text. `ShoppingRow.aisle` carries
it and `ClientShoppingList.sections(_:grouped:)` is the one place that groups:
one section per non-empty aisle, the list's own order kept inside it (derived
before added of one name, then `addedAt`), a note staying with its line. A can,
jar or tin unit is Canned & jarred whatever the name; no parsed item is Other.
"Other is fine, a wrong aisle is not" -- the table is the kit's, pinned by its
`aisles-cases.json`, and never copied here. **Nothing is stored**: the aisle is
derived each time the list is built. "Group by aisle" is
`@AppStorage("shoppingGroupByAisle")`, on by default, per device, never in a
backup; Share and Print pass `grouped:` from it. Grouping changes no number,
amount or tick, and ticks stay per client (`testGroupingLeavesTicksPerClient`).
`ShoppingAislesTests` pins Coach's half.

**Cook mode.** "Cook" on every recipe card opens `CookModeView` full screen: one
step a page (swipe, or Back and Next), "Step 3 of 8", and Ingredients in a sheet
with a servings stepper by 1, floor 1, starting at the recipe's servings. The
paging, the label and the scaled lines are the kit's `CookMode`; numbers inside
a step never scale. A recipe with no steps says `CookMode.noSteps` and offers
Edit, which opens the editor once the cover has gone (`editAfterCooking`), never
on top of it. **Coach holds the screen itself**: it has no other screen hold, so
`CookModeView` sets `isIdleTimerDisabled` while open and active and clears it on
close and on leaving the foreground (`holdsScreen`). If Coach ever gains a
second reason to hold the screen, it needs one owner, as LIFT iPhone's
`ScreenHold` is.

**Tags.** `RecipeTagStore` is a `UserDefaults` side-car, `recipeTags`, `{recipe
uuidString: [tag]}`, the shape `RoadPicks` has -- never a property on the shared
`Recipe` `@Model`, which would be a schema change for LIFT iPhone. A recipe with
no tags has no key at all. Every write goes through the kit's
`RecipeTags.normalize` (trimmed, blank dropped, first-typed case kept, one tag
per spelling ignoring case); a junk side-car reads as no tags. The editor stages
tags in `TagsDraft` and writes them on Done only, so Cancel changes nothing; its
field stops at 40 characters (`RecipeTagStore.editorLimit`) and the rule itself
never cuts, so a longer tag from another build's file survives. The library's
chip row is All plus `RecipeTags.chips`, one at a time, in memory only; it and
the search text both narrow the list, and a chip whose last recipe is gone reads
as All (`selection(after:)`). `CookView.delete` sweeps a recipe's tags with its
meals. **In a backup** `tags` is an array on each recipe, omitted when empty,
read leniently (`RecipeTagStore.FileTags`: not an array is none, non-strings
dropped), and **unioned** on restore -- the device's first, then the file's not
already there ignoring case; nothing is ever removed, and a recipe the device
already has gains the file's tags though the rest of it is skipped. Written
after the restore's save, so a failed restore leaves none behind.
`WebLibraryImporter` reads Coach web's same key the same way. **Tags never
reach a number**: not the plan link, a total, an amount or the shopping list
(`testATagNeverReachesAPlanLink`). `RecipeTagsTests` pins all of it, every call
on an isolated suite.

**Photo import.** "Import from a photo" (Cook → Import, and a row in the paste
editor) opens the system `PhotosPicker` -- out of process, no permission string,
no camera button -- for up to four pictures, in the order picked. The kit's
`LiftPhotoText.VisionRecipeReader` reads them on the device (Vision, accurate,
language correction on) and `PhotoRecipeText.join` joins them; the text replaces
the caption box, as `PasteButton` does, and nothing after that changes: the
coach taps Read it, checks the split, and `IngredientParser` reads every number
on Save. `PhotoImport` holds the states and the words ("Reading the photo…",
the "Couldn't read…" line only when every picture is empty, "Check the numbers.
A photo can misread them." under the box). The picture is decoded once with its
EXIF orientation passed to Vision, held only for the read, and never stored,
backed up or sent. **Only the Coach target links `LiftPhotoText`**
(`testOnlyTheAppLinksLiftPhotoText`); the share extension never does. Vision
makes no request, so `NoNetworkTests` and the privacy manifest are unchanged.

## Cook week tools

Fill this week, Move, Add all to the list and Duplicate (LIFT build plan items
19, 20, 30, 31): the binding design is the LIFT superproject's
`docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`.
The shared rules are LiftKit's (1.22.0): `FillWeek`, `CopyName`,
`Recipe/Routine.duplicated`, `ShoppingList.build(portions:)`. The words are the
spec's, held in constants (`FillWeekInput`, `PlanMove`, `Duplication`,
`ClientShoppingList`); copy them, never retype them. No wire, backup or kit
`@Model` change, and no new Coach model.

**Fill this week aims at the client's own goal and grades nothing.** The goal
is the plan client's `Client.goal`, the one day totals read against; no goal or
0 calories disables the button with "Jordan hasn't sent a goal, so there is
nothing to aim at.", no recipe with macros with "None of your recipes has
macros yet.", and no client hides it. `FillWeekInput` builds the kit's request
(this client's meals in the shown week, their figures as `PlanDayFigures` reads
them, the recipes' tags, the chip) and `FillWeekReview` is the review: its day
lines are `PlanDayTotals.lines` over planned plus suggested meals, it books
nothing until "Add N meals to the plan", and that one save writes a
`cookPlanOwners` entry for every new meal. Back and Cancel book nothing; nothing
is sent. No Fill string says best, optimal, perfect, balanced, match or a
percentage, and nothing is colored (`testFillWordsNeverGrade`). The meals to
fill are `fillWeekSlots` in `UserDefaults`, per device, never in a backup.
`Tests/Fixtures/fill-week-cases.json` and `copy-name-cases.json` with their
`.sha256` are the kit's bytes; copy each pair together, never regenerate.

**Move.** Every booked meal has a visible "Move" (a sheet: Day over the shown
week, Meal) and drags (`.draggable` with `PlannedMealDrag`, the meal's id only,
as the private type `com.dugcanlift.coach.planned-meal` exported in
`project.yml`) onto any slot, outlined in the accent while over it. `PlanMove`
changes only `dayKey`/`plannedFor` together and the meal type: the id, and so
the `cookPlanOwners` entry, stays. A drop on its own slot does nothing; on an
occupied slot it adds beside. VoiceOver hears "Moved Turkey chili to Tuesday,
dinner."

**Add all to the list** sits under the chips when a tag is picked: the recipes
shown (chip and search, `RecipeSearch.shown`), each with the Add ingredients
stepper, aggregated once by `ShoppingList.build(portions:)` into added lines for
the plan client (`ClientShoppingList.addAll`). A collection is a tag: the word
"collection" is on no screen.

**Duplicate** follows Edit on a recipe card and a workout card, saves the copy
at once and opens its editor. `Duplication` names it with `CopyName.next`,
copies a recipe's tags to the new id, and writes the copy's `EachSideExercise`,
`PrescribedSetSide`, `ExerciseGroup` and `PrescribedSetKind` rows under its new
ids in the same save as the copy. Nothing booked is copied: no planned meal,
owner entry, scheduled session or sent plan. `DuplicationTests` pins that
deleting either leaves the other whole.

`CoachUITests` (its own scheme, `make uitest`) drives these on a simulator:
Move with no drag, Fill, Add all, both Duplicates, and the drag on iPad. A debug
build launched with `-coachUITestSample` opens `UITestSample`, an in-memory
store with sample clients, recipes and a workout; a release build has no such
code, and no launch without the argument touches it.

## Road picks

A coach marks the Road Food items they are happy with for a client, in
**Cook → Road** -- a fourth section beside Recipes, Plan and Shopping, on the
same client selector, exactly where Coach web puts it. That page is where it
belongs because it is something the coach *makes for* a client and sends, not a
record of what the client did; Train would have been the other candidate and is
the wrong half of the app.

**On the wire: `rf`**, a flat array of Road Food **item ids**, sibling of
`r`/`m`/`w`/`k`, omitted entirely when empty (never `[]`), `v` stays 1
(PLAN-FORMAT.md "Road picks"). No chain ids travel: "Pick all" ticks the items
the coach could see when they ticked them, so a chain that gains an item next
quarter does not gain a pick nobody looked at. **Coach never filters picks
against its own copy of the data** -- the coach's bundle and the client's are
two builds updated at different times, so only the receiver can say what it
has, and it skips an id it does not know silently and without counting it.
`RoadPicks.missing` exists only so a coach is not puzzled by a count that does
not match the ticks on screen.

`rf` is written by `PlanLinkEncoder.PayloadWithAppKeys`, an `Encodable`
wrapper that **delegates every other key to `LiftCore`'s own `PlanPayload`
encoder** and adds its own (`rf`, and `w` so an exercise can carry `g` -- see
"Set types"). Not a field on `PlanPayload` itself: the kit is pinned
to an exact tag that two shipped apps consume, and a list of item ids is not
worth a kit release plus a version bump in both. LIFT iOS reads it app-side
from the same fragment for the same reason. `PlanLinkRoadPicksTests` pins that a
plan with no picks is byte for byte what the old encoder wrote, by re-encoding
the payload through that same `PlanPayload` encoder and comparing bytes.

**Picks ride in Cook's plan link only**, not Train's. Coach web sends one link
per client and Coach iOS sends two, so this is a choice web did not have to
make: picks are food, and Cook → Plan is the food send. A picks-only send is a
legitimate plan -- "Send this week" shows when a client has picks even with no
meals booked, and the picks are in `CookPlanView.RebuildKey`, or a pick ticked
in Road would not change the link Share is holding.

**Storage is `UserDefaults`, keyed by client id** (`RoadPicks`), like
`cookPlanOwners` and `EachSideChoices` and the shape Coach web's
`coach.roadPicks` has: one short list of strings per client, replaced whole,
with the ticking order kept for free and no schema change for either app. A
client with no picks has **no key at all**, never an empty list.

**In a backup** it is `roadPicks`, an object keyed by client id, omitted when
there are none -- Coach Android's and Coach web's spelling, so one file moves
between all three. **Restoring is per client, not per id**: a client this
device already has picks for keeps them (an older backup must never delete
newer work), a client it has none for takes the file's list, and a file written
before road picks changes nothing.

**A removed client's picks go with them** (`ClientRemoval`), swept after the
store commits like the `cookPlanOwners` entries, so a rolled-back removal keeps
them. **The confirmation sentence does not change**: it is Coach Android's word
for word and was written before road picks existed, so it gains a clause in
both places at once or in neither -- the call Coach web made too.

`Tests/Fixtures/web-plan-road-picks.txt` is a link Coach web's own encoder
wrote, carrying six picks of which one is deliberately not in anyone's
`road-food.json`. Never regenerate it from Swift.

**A chain carries two dates, and Coach says both.** `checkedOn` is the day a
person read its chart; `publishedOn` is the date the chart **states about
itself**, optional and only as precise as the document is -- `"2021-03-29"`
where Whataburger's says "as of March 29, 2021", `"2022-11"` where Burger
King's says only "NOVEMBER 2022", absent where the document states none. A
place card reads "Published 2022-11 · checked 2026-09-23", and a chain with no
document date reads exactly as it did before the field existed. `RoadFoodDates`
holds that, a value type with no view in it for the reason `MacroFields` is.
**Coach does not warn**: LIFT warns from `publishedOn` at six months, and no
Coach build says anything about staleness, so this line gains a clause in all
three or in none.

**A date a coach reads is written the way a person writes one.**
`RoadFoodDates` formats `checkedOn` and `publishedOn` -- "Checked Sep 20, 2026",
"Published Nov 2022" -- rather than echoing the ISO key, which is a wire shape.
A document that names only a month is printed only to the month: no day is
invented for the reader, the rule LIFT web's `roadDocDate` and LIFT Android's
`publishedLabel` both hold. **The locale is the reader's**, because none of the
three LIFT builds pins en-US either (`toLocaleDateString(undefined, ...)`,
`Locale.getDefault()`, `Locale.current`); the tests pin one only so they can
assert a string. A value that is not `YYYY-MM-DD` or `YYYY-MM` reads as no date
at all and its clause is left out, as LIFT iPhone and LIFT Android both do --
only LIFT web prints "Invalid Date", and that is the web's bug, not a shape to
copy. The day log, the Weeks table and the nutrient headings keep the raw key
on purpose: Coach Android's print it raw too, and those strings change in both
builds or in neither. The outdoor Recent row does not -- Android formats that
one (`formatShortDay`), so `OutdoorDisplay.shortDayText` does.

`Resources/road-food.json` is a verbatim copy of `dugcanlift-kit/data/`, the
same file LIFT bundles. Item ids are the whole contract, so the copies must not
drift: edit it in the kit and copy it here, never here alone. It is app-side
rather than in `LiftReference` for the reason `rf` is app-side.

`Resources/road-food.sha256` is the kit's checksum of those bytes, copied across
with the JSON, and `RoadPicksTests.testTheBundledFileIsTheKitsBytes` hashes
**what the test bundle actually holds** and asserts it matches. Every other
check there is on what the data *means* — ids resolve, the dated charts carry
their dates — and a copy several chains behind passes all of them. That matters
here more than anywhere: an id the client's build does not have is skipped in
silence by design, so a coach on a stale copy is a coach whose picks vanish on
the client's phone with nothing said.

**When that test fails**, copy `road-food.json` *and* `road-food.sha256` from
`dugcanlift-kit/data/` over together. Never edit either file here, and never
re-write the checksum by hand to make the test pass: the kit writes it with
`node data/validate-road-food.mjs --write-checksum`, and the other four app
repos pin the same one, so a hand-written hash only moves the failure somewhere
further away.

## Backups

`BackupCodec` is **v2** and carries the whole library. v1 carried only clients,
which meant every workout template written since Train shipped was absent from
every backup — silently, while Connect said a backup was the only way to move a
coach's work.

**Clients restore by replace; the library merges by id.** The inconsistency is
deliberate. Replace is what Coach has always done for the roster and its tests
pin it. The library follows the web app's rule instead — "an older backup must
never delete newer work sitting on this device" — and a v1 file, which has no
library at all, must leave the phone's library alone rather than emptying it.

**Shopping lists follow the library's rule, not the roster's.**
`shoppingItems` (`{id, text, note?, addedAt, clientId}`, `addedAt` in epoch ms,
ids written lowercase and read in any case) and `shoppingNotes` (`{key, text,
clientId}`) sit at the top level, each omitted when empty. Items merge by id and
notes on `(key, clientId)`, the device's copy winning where both have one, and
an older file never deletes either. Junk rows (no id, blank text, blank key) are
skipped, never fatal; a missing `addedAt` is the time of the restore. Because
the roster is replaced, a restore ends by sweeping the items, notes and
`added:` ticks of every client the file did not bring
(`ClientShoppingList.sweep`), as a removal would. A file written before lists
restores unchanged. `WebLibraryImporter` reads the same two keys out of a Coach
web backup through the same function (`BackupCodec.mergeShopping`) and ends with
the same sweep; it imports no roster, so "on the device" is the clients this
device already has, and a list for a client not added here is skipped.

`WebLibraryImporter` reads the **web Coach** backup, which is a different file:
the two apps store a client's days differently, so only the library halves line
up. Ingredient lines are **reparsed** on the way in rather than field-mapped —
the raw text is the contract, and reparsing is how both sides stay in agreement
about what a line means. Set weights in that file are **pounds**; a missing
conversion is silent and 2.2x wrong.

**`PlanLinkEncoder` omits an empty `r`/`m`/`w`/`k` rather than sending `[]`.**
PLAN-FORMAT says a training-only week carries no `r` or `m` key at all, and
`Tests/Fixtures/web-plan-meals.txt` — captured from the web app's own
encoder — has no `w` or `k` keys. That is not the same rule the web app
follows for `r`/`m`, though: `Tests/Fixtures/web-plan-link.txt` decodes to
`"r":[],"m":[]` — the web app's `encodePlan` always emits `r` and `m`, even
empty, and emits `w`/`k` only when there are workouts. Coach's own
omit-all-four-when-empty rule is Coach's own choice, permitted by
PLAN-FORMAT and safe because every decoder treats all four keys as
optional. `PlanLinkMealInteropTests` checks the fixture's raw JSON key order
(`{"v"` first, never `{"l"`) before decoding, specifically because `Codable`
discards key order and would otherwise let a Coach-regenerated fixture pass
as if it still proved interop.

Meal ownership travels in the backup too, as `BackupMeal.clientID`, and is
written back into `cookPlanOwners` on restore and on web import via the
shared `MealOwners` helper: `PlannedMeal` has no client field of its own (see
"A planned meal's client lives in `@AppStorage`, not on the model" above), so
a restored or imported meal with no entry in that map is stored in SwiftData
but permanently invisible to every screen that reads it.

## Booked — what you sent, beside what they logged

`PlanAndLog` puts the week a coach sent beside the week the client logged, on
the client page above Sessions. **Coach web's `coach/plan-log.js` is the
reference implementation**, as `sides.js` and `prescriptions.js` are; this is a
port of it, and `Tests/Fixtures/plan-log-sent-plan.json`,
`plan-log-share-link.txt` and `plan-log-expected.json` are web's own fixture
pair, copied unchanged. **Never regenerate them from Swift** — a fixture
regenerated from the code under test proves only that the code agrees with
itself, and Coach Android checks its port against the same three files.

**Counting is allowed; grading is not.** No score, no percentage, no colour on
an absence, no roster column, nothing carried across weeks and nothing
comparing one client to another. The words are `not logged`, never "missed" or
"skipped": a client may have trained and not sent, been ill, or been told to
rest, and Coach cannot tell those apart. `outside the log they sent` is a
fourth state and exists so the third is never claimed wrongly. The word
"adherence" never reaches a screen — it is the name of the spec. `lines(_:)`
flattens every sentence the card can produce so
`testNothingInThisCardTellsACoachWhatToDo` and
`testNothingHereAggregatesAClientIntoAScore` can read them as strings, the
shape `PerLimbTests.testNothingInTheseLinesTellsACoachWhatToDo` already uses.
**The roster's protein percentage stays**, deliberately: a goal the client set
for themselves can be measured against and coloured; a plan the coach wrote is
counted and never graded.

**Days join on client and date, and nothing else.** A session lifted the day
after the one it was booked for is a booked day with nothing logged plus a
session of its own; the two sit next to each other on screen and Coach claims
no connection between them. Exercises join on name and equipment, then on name
alone over what is left — the substitution, paired and labelled ("Asked Barbell
· logged Smith machine"). Sets are counted, never paired one to one: if they
did three of four, Coach cannot say which one they dropped. **Both rows come
from pounds**, converted once through `ClientDisplay`; never from a
`RoutinePrescribedSet`, which stores kilograms. A day row carries its month
("Mon 12 Oct"); the head line's range does not repeat it. The locale is the
reader's, as `RoadFoodDates` already decided, and the tests pin one only so
they can assert a string.

**`SentPlan` is the record that makes it possible.** Coach built a plan link
fresh on every render and handed it straight to a `ShareLink`, so once a
template was edited the store no longer said what the client got. One row per
send: the payload as JSON exactly as encoded, with the canonical SHA-256 of it;
a send whose hash matches this client's newest send replaces that row and keeps
its id; newest 26 per client. Coach's own `@Model`, like `ScheduledSession` —
nothing in LiftKit moves, so LIFT iOS's schema is untouched.

**`PlanLinkEncoder.recordSend` is the one call that writes**, so a screen that
sends a plan cannot forget to record it — the rule `json` already follows for
prescribed sides. `fragment`/`json` stay side-effect-free, because a size note
and a `.task(id:)` re-encode on every render and recording from there would
file a plan nobody sent. **Train's "Send this week" is a `Button` that records
and then presents the system share sheet**, not a `ShareLink`: `ShareLink` has
no action of its own, and a `.simultaneousGesture` beside it would fail
silently — the sheet would still open, the plan would still go, and Coach would
record nothing. **A send that books no day is not recorded at all**: Cook's
week and "Send programme" book nothing, would show as no group on the card, and
would take one of the 26 rows. Coach Android draws the line in the same place,
so the three builds hold the same rows.

**Two facts the browser already had and this app did not.**
`ExerciseSet.orderIndex` is the wire's own order, which the importer had in its
hand and dropped — `day.sets` is an unordered to-many, so without it Coach
cannot say which logged set was the third. `Client.coveredFrom`/`coveredTo` is
`r`..`t`, the window the client chose to send, unioned across links (Coach
web's `absorb` rule, whose cost is stated: a gap between two windows reads as
covered). Without it a booked Tuesday with no `TrainingDay` cannot be told from
one outside what the client sent, and one of those is "not logged" while the
other is "we do not know". Both are optional with no default on models Coach
owns: a lightweight migration, **checked by installing the new build over a
real store** (2 clients, 8 days, 40 sets, a goal each) — every row and value
identical, the two new columns and `orderIndex` NULL on every existing row, and
`ZSENTPLAN` created empty. Nil `orderIndex` prints both rows and aligns
nothing, which is what the card does with them anyway, and days are replaced
whole by the next link, so it heals in a week. The names `coveredFrom` and
`coveredTo` are the spec's and Coach Android's, in the backup's client
envelope, so one file moves between the three builds.

In a backup it is **`sentPlans`** (BACKUP-FORMAT.md), five fields under Coach
web's and Coach Android's spelling — `clientId`, `sentAt`, `payloadHash`, and
`payload` **as the object it is**, never escaped text. Merged by id and never
deleted by an older file — the library half's rule, not the roster's — with the
26-row cap applied after the merge. `WebLibraryImporter` reads the same key out
of a Coach web backup, so a coach who plans in the browser carries the record
across. A set's `orderIndex` rides along, written only when it is known, and
sets are written in log order anyway so a reader that ignores the key still
sees the day as it happened.

**Meals are not compared**, now or as a follow-up (decided 2026-09-23). The
payload is stored whole so the same machinery could be pointed at `m` later,
but food is where "never targeted" is at its sharpest.

## Removing a client

A coach can remove a client, which the privacy policy
(`www.dugcanlift.com/coach/privacy/`, "Deleting data") has always promised on
"the web and iPhone" while only Coach web and Coach Android could do it.

**`ClientRemoval` decides what goes, and it is not in a view** — the rule
`MacroFields` and `LinkImportMacros` follow, for the same reason: a rule in a
view's `@State` cannot be tested, and this one decides what a coach loses.
`ClientRemovalTests` is a port of Coach Android's `ClientRemovalTest.kt`, case
for case.

**What goes:** the `Client` and, by SwiftData's cascade rules, its `Goal`, its
`TrainingDay`s and through those every `ExerciseSet` and `ClientFoodEntry` —
plus the six kinds of row that name a client as a plain value, which no
cascade reaches: `ScheduledSession`s booked for them, `PlannedMeal`s owned by
them through the `cookPlanOwners` map (swept through `MealOwners`, and only
after the store commits), their `ClientShoppingCheck` ticks (derived and
`added:` alike), the `ClientShoppingItem`s and `ClientShoppingNote`s on their
shopping list, and their `SentPlan` rows -- a payload addressed to one person, readable on no screen
once they are gone, and otherwise riding in every backup; a row in this store
rather than a `UserDefaults` side-car, so it goes inside the one save and rolls
back with everything else. **Recipes and
routines stay** — the coach's own library. It is one `save()`: a failure rolls
back whole and says "Nothing was changed", so there is no half-removed client.
Android's third outcome flag, `problem`, has no analogue here, because its two
JSON library files can be unreadable one at a time and one SwiftData store
cannot.

**The confirmation is Coach Android's sentence, word for word**, counts and
all -- sent plans, road picks and shopping-list items and notes are all outside
it, for the same reason: it was written before any of them existed, so it gains a clause in all three Coach
builds at once or in none. Including its two rules about zero: the logged-day
count is always said, even when it is none; a planned-meal or booked-session count is left out
entirely when it is zero. Coach web asks a shorter question and deletes less
(it orphans its plans and sessions in local storage); Android is the deliberate
upgrade and iOS follows Android. `ClientRemovalTests` pins both full sentences.

**One confirmation, two ways in.** `RemoveClientAlert` is attached by both the
client page's "Remove this client" (at the foot of the page, as web and Android
both have it) and the roster row's long-press menu, so they cannot drift apart.

**The roster row is a context menu, not a swipe, and that was measured.** With
`.swipeActions` the app died every time the coach confirmed, on an iPhone and
an iPad both: `attempt to delete item 1 from section 0 which only contains 1
items before the update`. A swiped-open row is mid-animation and the store's
own removal of it coalesces with the swipe's update into two deletes of one
row; deferring the removal a turn did not help. The removal had already
committed each time, so the roster was right and only the screen was gone.
A context menu closes before its action runs, and it is what Android's roster
already does. Never `.onDelete` either: a flick past a row is not consent.

**After a removal the client's page must not be read again.**
`ClientDetailView` sets a `removed` flag that empties its own body before it
leaves, because every line of that page reads a `Client` that no longer exists.
At regular width `RosterSplitView.cleared(after:)` empties the pane and sets
`justRemoved`, which `restoreSelection` consumes: without it the roster answers
a delete by opening whoever is now quietest. Cook's and Train's
`planClientID` is cleared too when it was the removed client.

## Outdoor

A client's runs, walks and hikes arrive in the share link (SHARE-FORMAT.md
"Outdoor", decoded by `LiftCore` 1.8.0): a day's `o` tuples, all-time bests
`ob`, and `lr`, the newest route — sent only when the client opted in. They are
stored as the wire's own JSON in optional `Data` properties
(`TrainingDay.outdoorData`, `Client.outdoorBestsData` / `lastRouteData`), read
through typed accessors. No new `@Model` types, so adding them was a
lightweight migration; it was checked by installing over a real store holding
an imported client, not assumed.

**`o` goes with its day.** Days are replaced whole, so a run deleted at home
disappears here too.

**`ob` and `lr` follow the newest send, and absent clears them.** A payload
whose `z` is at least `Client.exportedAtEpochSec` replaces both, including with
nothing: a client who turns route sharing off expects the route gone, not
frozen at the last one they sent. An older link changes neither, or pasting a
stale link late would bring an old route back. Name, unit, platform and goal
follow the same rule (an absent goal leaves the stored one alone), and days do
not: each link is the truth for the days it covers, whenever it arrives. `exportedAtEpochSec`
travels in backups, or a restore would let the next stale link win.
In a backup these are `outdoor`, `outdoorBests`, `lastRoute` and
`exportedAtEpochSec`, as **objects with named fields, not the wire's tuples** —
Coach Android's names and shapes exactly, so one file moves between the two
apps. `lastRoute.polyline` is the encoded string as received.

**The route is already trimmed by the sender.** Its first and last 200 m are
cut off by the client's app, so a client's front door never leaves their
phone. Coach draws exactly what arrives and never trims, extends or smooths it;
the card says so in words.

**Formatting is `OutdoorDisplay`**, a port of Coach web's `coach/route.js`:
miles for a client whose unit is `lb`, kilometres for `kg`; a pace only from
1 km up; a best that is null or zero shows "—", never a zero. Distances keep
`toFixed`'s rounding of the binary value (2795 m is "2.79 km"), which
`OutdoorShareTests` pins against the web app's own output.

**The route is drawn over streets the coach downloaded, or as a plain line.**
`RouteMap` (the kit's `LiftMap`) draws it over MBTiles files on the device
when one covers the route, with MapLibre Native, the bundled Noto glyphs and no
server behind it; otherwise it is the kit's `RouteCanvas`, a port of Coach web's
canvas and LIFT Android's `RoutePolylineCanvas`, through `RouteProjection`,
which is checked point for point against a fixture Coach web's `route.js`
wrote. The route card offers "Download streets for this route"
(`RouteStreetsOffer`) only while it is drawn as the line; the sheet says the
size, the source and what OpenFreeMap learns, plus "This asks for the area
around your client's route." Connect's Maps section lists, updates and deletes
areas (no "around here": Coach has no location). No tile server is asked while
a map is *viewed*, on any Coach build; the one request is the download the coach
starts. This is the in-house rule (LIFT superproject,
`2026-10-06-in-house-runtime-design.md`) with the exception named under "Coach
makes no network calls except a map download the coach starts". The credits
(OpenStreetMap ODbL, OpenFreeMap, Noto OFL, MapLibre Native BSD-2) are
`MapCreditsView`, in Connect.

`Tests/Fixtures/outdoor-share-link.txt` and `outdoor-share-expected.json` were
written by LIFT web. Do not regenerate them from Swift.

## Left and right

A client may log a set a limb at a time. `ExerciseSet.sideRaw` holds it, read
through `side`, and **absent is "both", forever** — every row written before
this, and every link and backup written before it, means a two-sided lift or a
lift whose sides nobody recorded. Optional with no default, so an existing
store opens with it nil and no migration guesses at history. `SetSide` and the
maths are ports of lift-ios's `SetSide` / `LiftProgression` and LIFT web's
`lift/sides.js`. Port them; do not re-derive them.

**`flags` is a bitfield: mask, never compare.** Bit 0 is warmup, bits 1-2 are
the side (0 both, 1 left, 2 right; `3` is never written and reads as both).
`flags == 1` was right while warmup was the only bit and is wrong now — a
left-side working set sends 2 and a left-side warmup sends 3. Android has no
warmup flag at all and sends 0, 2 or 4; only the iPhone and the browser send 3
or 5. `SetFlags` is the one place that reads the byte, and
`PerLimbTests.testFlagsAreMaskedNotCompared` pins all six values.

**Side joins name and equipment in `ClientDisplay.liftKey`.** This is the whole
point, not a nicety: measured against a build that read the bits and grouped as
before, the per-lift estimated-1RM chart merges two limbs into one series and
zig-zags set for set — worse than ignoring the bits, because the sides are now
genuinely interleaved. `exerciseKey` is the lift without its side, which is
what a chart card is titled with and what the two series hang under. A
two-sided lift is unchanged: one key, one series, the same numbers.

**The imbalance figure is a cross-platform rule.** `LiftProgression`, a value
type with no view in it, for the reason `MacroFields` is one: this decides a
number a trainer reads about a client's body. Each side is the **mean of its
last three sessions'** estimated 1RM (Epley, best working set of a day — a
session is a day, not a set), the gap is `(strong − weak) / strong`, shown only
with **three sessions a side**, and the trend compares it against the first
three and needs **four** — with exactly three, the two ends are the same
sessions. Half a percentage point of movement is steady.
`testImbalanceAgreesWithTheReferenceImplementation` checks the port against a
case worked through `sides.js` by hand.

**The words are Coach web's, not ours.** `LiftImbalance.headline` / `.detail`
port `coach/sides.js`'s `imbalanceLines` exactly — "Right ahead by 5.3%",
"Sides level", "Mean estimated 1RM of the last 3 sessions each · gap closing"
(no clause when the trend cannot be judged), and "—" with "Needs 3 sessions a
side · 2 left, 2 right so far". A coach who reads the sentence in the browser
reads the same sentence here and on Android. The percent is rounded to a tenth
with a trailing zero dropped, because that is what JavaScript prints: "5%",
never "5.0%". Change these strings in all three Coach builds or in none.

**Tracked and shown, never targeted**, exactly as saturated fat, sugar and
sodium are: no threshold, no colour, no advice. A gap of a few per cent is
ordinary, the app is not qualified to say what one client's means, and the
trainer reading it is. `testNothingInTheseLinesTellsACoachWhatToDo` makes the
same check Coach web's own tests make on the two strings.

**Sets logged before per-side logging are drawn, not dropped.** A lift can
carry all three series, and the unmarked one is a real third line labelled
"Both" — muted when it sits beside Left and Right, and the page's accent when
it is the only line (Coach web's `seriesColour` rule). Drawn in the accent
beside them it was the same red as Left. The figure itself appears only when
a lift has **both** limbs, so a client who has only ever logged one side gets
no standing count of what they have not done.

**Volume counts both sides.** One leg at a time is still two sets of work, and
the day's volume, the set counts and the week summary are untouched — those
only ever needed weight and reps, which is why side rides in the byte that
already exists rather than in a seventh tuple position.

In a backup, side is a **named field**, `side: "left" | "right"`, omitted
entirely when both — not `"both"`, not `null`, not a bit. An unrecognised
string reads as both rather than failing the import, and a file written before
this restores unchanged. PLAN-FORMAT is unchanged in v1: a coach prescribes as
before and the client chooses sides when logging.

## Per-side prescriptions

A coach can say an exercise is **each side** (every prescribed set done on both
sides: "3 × 8 each side" is three rows and six sets) and that a set is for **one
side only** (an extra set on the left). PLAN-FORMAT.md "Sides"; Coach web's
`prescriptions.js` is the reference implementation, and its fixture
`Tests/Fixtures/web-plan-per-side.txt` is checked in here. Never regenerate it
from Swift.

**On the wire** each side is `b: 1`, omitted when not (never `0`), and a named
side is a sixth set-tuple position, `flags` bits 1-2 (`2` left, `4` right; read
masked through `LiftCore.PlanSetFlags`, never compared). A both-sides set writes
no sixth position, and only trailing nulls are trimmed, so a left conditioning
piece is `[null, null, null, 600, 1600, 2]` and a plan without sides is
byte-for-byte what main wrote -- `PerSidePrescriptionTests` pins that against a
frozen copy of the old encoder.

**Storage is Coach's own**: `EachSideExercise` and `PrescribedSetSide`, rows
keyed by `RoutineExercise.id` / `RoutinePrescribedSet.id` as plain values. Not
properties on `RoutineExercise` / `RoutinePrescribedSet`: those are LiftKit's
shared `@Model`s, and a property there is a schema change for LIFT iOS too,
which would have to freeze all three routine models in every version since V3.
New entities are a lightweight migration here; installing over a real store
(2 clients, 56 days, 4 recipes, 20 meals, 2 routines, 8 sessions) kept every
row. The cost is the same as `ScheduledSession`'s: no cascade reaches them, so
`deleteRoutineAndSessions` sweeps them (`PrescriptionSides.deleteAll`).
`PlanLinkEncoder` reads them from the routines' own store when not handed them,
so no call site can send a plan and forget its sides.

**The editor**: an "Each side" toggle per exercise, pre-ticked by
`UnilateralGuess` (LIFT web and Android's whole-word term list, not LIFT iOS's
substring one) or by the coach's last answer for that `name|equipment`
(`EachSideChoices`, `UserDefaults`). The Both / L / R control shows only for an
each-side exercise, one with a sided set, or after "Set a side", so a bench
press editor is unchanged; it sits beside the numbers from
`AdaptiveLayout.sideControlInlineMinWidth` and under them below it. A named side
on a lift that is not each side is allowed -- it means that set is single-limb.

**Backup**: `eachSide: true` on an exercise and `side: "left" | "right"` on a
prescribed set, each omitted otherwise, read leniently (junk is not / both).
`WebLibraryImporter` reads Coach web's same spellings.

## Set types

A coach can group exercises into a **superset** (two, done round by round: one
set of each, then the rest) or a **circuit** (three or more), and mark a set as
a **drop set** (straight after the one before, no rest, normally lighter) or
**rest-pause** (a short pause, about 15 seconds, normally the same weight).
PLAN-FORMAT.md "Set types"; the binding design is the LIFT superproject's
`docs/superpowers/specs/2026-10-28-set-types-design.md`. Coach web's
`prescriptions.js` is the reference implementation, as it was for sides, and its
fixture `Tests/Fixtures/web-plan-set-types.txt` is checked in here. Never
regenerate it from Swift.

**On the wire** a group is `g`, a positive integer on each member. **Adjacency
makes the group, not the number**: `g` is written only on a run of two or more
adjacent exercises sharing a stored group, renumbered 1, 2, 3... in order of
appearance, so a group of one is no group and is never written, and `g` is
never `0`. A reader takes only a JSON positive integer -- a string, a fraction,
a negative or a bool is not grouped (`ExerciseGrouping.groupOf(json:)`). A set's
kind is `flags` bits 3-4 (drop `8`, rest-pause `16`), OR'd with the side bits,
so a left-side drop is `10`; read masked (`SetKind.fromPlanFlags`), never
compared, and `3` or junk is straight. **An exercise's first set is always
straight** -- there is no set before it -- so it is never written with a kind
and never read as one (`PrescriptionTypes.kinds(of:)` is the one place that
rule lives, and the encoder, the summary and the backup all read through it). A
straight both-sides set still writes no sixth position, and only trailing nulls
are trimmed. A plan with no groups and no kinds is byte-for-byte what main
wrote -- `SetTypesTests` pins that against a frozen copy of the old encoder,
including a lone group and a first-set kind, which change no byte.

**`g` is app-side, like `rf`.** `LiftCore.PlanWorkoutExercise` has no `g`, and
the kit is pinned to an exact tag two shipped apps consume, so
`PlanLinkEncoder.PayloadWithAppKeys` writes `w` itself, each exercise encoded by
the kit's own `PlanWorkoutExercise` encoder plus `g`. Coach iPhone writes
**sorted keys**, as it always has, not PLAN-FORMAT's `n q b g s c` insertion
order; every decoder reads by name. The kit's `PlanLinkCodec` is therefore the
old decoder: it ignores `g`, and its masked `PlanSetFlags.sideBits` reads the
side through the kind bits -- `SetTypesTests` checks the fixture through it.

**Coach writes what Coach web wrote, as text.**
`testCoachWritesWhatCoachWebWroteByteForByte` builds the fixture's templates in
a store through the editor's own writes, encodes them, and compares the JSON
text with the fixture's payload re-serialised with sorted keys. The only thing
set aside is the fixture's `"r":[],"m":[]`, which Coach web always sends and
Coach leaves out (see "Backups"). Every number matches to the character,
because pounds that went through kilograms come back exact for every weight in
it; if a future fixture's weights do not, compare rounded, never regenerate.

**Storage is Coach's own**: `ExerciseGroup` (`exerciseID`, `group`) and
`PrescribedSetKind` (`setID`, `kindRaw`), keyed by id as plain values, for the
reason `EachSideExercise` is, and named so neither can collide with a `LiftCore`
entity. Storage holds groups **as the wire numbers them**: every write goes
through `PrescriptionTypes`, which regroups after a join, a split or a removal,
so no row is a group of one and no row is "not grouped". A kind row is never
kept on a first set -- removing a set clears the kind of whichever set became
first. The new entities are a lightweight migration, checked by
`testAStoreWrittenBeforeSetTypesOpensWithEveryRow`, which writes an on-disk
store with the schema minus the two and opens it with the full one. No cascade
reaches them, so `deleteRoutineAndSessions` sweeps them
(`PrescriptionTypes.deleteAll`), and `PrescriptionSides.removeExercise` /
`removeSet` -- the editor's one path for each -- sweep and regroup.
`PlanLinkEncoder` reads them from the routines' own store when not handed them,
as it reads sides.

**The editor**: "Superset with next" beside "Each side", on every exercise but
the last. **Joining onto a group takes the whole group** -- on the exercise
before a superset it makes a circuit, and between two groups it merges them --
and **splitting keeps the earlier exercises in the group** and gives the later
ones a new one, or none if one remains. The rules are `ExerciseGrouping`, values
with no store and no view in them, for the reason `MacroFields` is one. A set's
Straight / Drop / Rest-pause control shows only on sets after the first, and only
once a set has a kind or the coach taps "Drop / rest-pause" (offered from a
second set), so a straight-sets editor is unchanged. With the side control
too, the pair sits beside the numbers from
`AdaptiveLayout.setControlsPairInlineMinWidth` and under them below it. A
grouped exercise is headed "Superset A · A1"; the workout list names the group
once over its first member and prefixes each member "A1 · ". "Superset" is two,
"Circuit" three or more, letters run on past Z as AA, AB. A set reads side then
kind: "30 × 12 L drop". These are Coach web's and LIFT's words; change them
in every build or in none.

**Backup**: `group: <positive integer>` on an exercise and `kind: "drop" |
"restPause"` on a prescribed set, each omitted otherwise, read leniently (case
and space forgiven; junk is not grouped / straight; a kind on a first set is
dropped), and regrouped on restore so a lone group is not kept.
`WebLibraryImporter` reads Coach web's same spellings. A file written before
this restores unchanged.

**Nothing here is graded.** The Booked card counts sets and never pairs them,
so a set type changes no count, and logging set types (SHARE-FORMAT) is out of
scope: a drop set a client logs reaches Coach as an ordinary set.

## Saturated fat, sugar and sodium

Tracked and shown, **never targeted**: no goal, bar or colour anywhere
(SHARE-FORMAT.md, PLAN-FORMAT.md "Saturated fat, sugar and sodium", LiftKit
1.9.0).

**Storage follows the outdoor pattern.** A day's `fx` is
`TrainingDay.nutrientTotalsData`, the wire's own `WireNutrientTotals` as JSON,
stored exactly as sent and never re-derived from the foods. An itemised food's
`fe` is `ClientFoodEntry.nutrientDetailsData`, a `WireNutrientDetails` held
**as eaten** — multiplied by servings on import like the macros, though `fe` is
per serving. `fe` aligns with `f` by *position*, so the importer indexes it by
the `f` position, not by the foods it kept. Null stays null; all-unknown is
stored as nil. Days are replaced whole, so a link without `fx` clears it.

LiftKit 1.9.0 added `NutritionFacts.saturatedFatG`, a new column on `Recipe`
and two on `PlannedMeal`. Coach has no migration plan and needs none: installing
over a real store (2 clients, 56 days, 4 recipes, 20 planned meals, ticks,
routines) opened cleanly with every row and value identical and the new columns
nil. Checked, not assumed.

**A partial total is a floor, not a day.** `NutrientDisplay` (a port of Coach
Android's `NutrientDisplay.kt` and `Stats.nutrientAverages`) says "Sodium
1,840 mg · from 3 of 5 foods" when coverage is partial, and averages only over
days that recorded that nutrient, always saying how many. A nutrient nobody
recorded gets no line — not a zero, not a dash.

**The recipe editor has fields for all three**, following fibre's rules in
`MacroFields`, not the four macros': blank loads blank and untyped, costing
fills them only when the ingredients carried a figure (grams to one decimal,
sodium whole), a typed value wins, blank saves nil. `entered(merging:)` is gone
— with a field, a merge would bring back a value the coach just cleared. A form
holding only sodium saves zeros in the four macros, the only shape
`NutritionFacts` allows; `PlanLinkEncoder` and `CookView.macroLine` both read
that as "macros not set".

**`ux` is the kit's**: `ShareNutrients.itemRow(perServing:)` rounds and trims
trailing nulls, and nil omits the key. It can travel without `u`.

**Backup names are Coach Android's, exactly.** A day carries
`nutrientTotals: {saturatedFatG, sugarG, sodiumMg, foods, withSaturatedFat,
withSugar, withSodium}` — omitted when none, an unknown total an explicit
`null`. A food carries `saturatedFatG`/`sugarG`/`sodiumMg` as eaten, each
omitted when unknown. Recipes and planned meals get `saturatedFatG` for free,
because `NutritionFacts` is encoded directly. Files written before any of this
still restore. `WebLibraryImporter` reads the three from a web recipe's
`nutritionPerServing` leniently: a non-number is unknown, not a failed import.

## Tape measurements

A client's tape measurements arrive on the day they were taken, as a day's `tm`
(SHARE-FORMAT "Tape measurements"; spec: LIFT superproject
`docs/superpowers/specs/2026-12-02-train-from-alpha-progression-design.md`,
item 25). The kit reads `tm` (`WireDay.tm`, `TapeSite`, LiftKit 1.22.0)
leniently: a `tm` that is not an object, a code it does not know, or a value
that is not a finite number above 0 drops only itself, and the rest of the day
stays. `TapeDisplay` is a port of Coach web's `coach/tape.js`, as Coach
Android's `Tape.kt` is.

- **Inches, always, as sent.** `TrainingDay.tapeData` is the wire's own JSON
  (wire code to inches), read through `tape`, the outdoor pattern. A kilogram
  client reads centimeters to one decimal, trimmed ("78 cm"), through
  `ClientDisplay.tapeText`, at the point of display and nowhere else.
- **A day holding only `tm` is still a day**, and days are replaced whole, so
  a reading the client deleted goes with its day. It counts as the client
  reporting in for the roster's "days since", as a body-weight-only day does
  (Coach Android's call too); it is not a session (`sessionDays` lists sets and
  outdoor days), Booked reads no training in it, and it is in no count.
- **The migration** is lightweight: one optional property with no default on a
  model Coach owns. `TapeMigrationTests` writes an on-disk store with the five
  client-log models exactly as `main` declared them (`BeforeTape`, same entity
  names, no `tapeData`) and opens it with `CoachSchema.models`; it was also
  checked by installing over a real store.
- **In a backup** a day carries `tape`, the backup's site names (`waist`,
  `leftArm`, ...) to inches, omitted when none, never `{}` (BACKUP-FORMAT "The
  Coach backup's tape"). `BackupTape` reads it as leniently as the wire and
  never fails a restore; a file written before tape restores unchanged.
- **The card** is "Tape measurements", under Bodyweight, only when a day has
  tape: one line per site measured, in site order, `Waist 32.5 in · Nov 28
  (33.5 in · Nov 3)` -- the latest, and the earliest in the log beside it, the
  date in the reader's short form (`OutdoorDisplay.shortDayText`). At two
  columns it spans both, so the Volume chart beside it is not left empty.
  **Shown, never graded**: plain text, no color, no arrow, no "lost", no roster
  column. `testNothingInTheTapeCardGrades` checks the words and scans the
  card's and the roster's source.
- `tape-share-link.txt` / `tape-share-expected.json` were written by LIFT web's
  encoder and copied from Coach web unchanged (`TapeShareInteropTests`);
  `tape-sites.json` is the kit's, pinned by its `.sha256`. Never regenerate
  them.

## Effort as RIR

Connect → Training → "Show effort as RIR", off by default (spec item 27),
stored per device under `effort` (`EffortSetting`, `@AppStorage`), not in the
backup. The footer is Coach web's sentence, word for word. Every place Coach
prints effort goes through the kit's `Effort`: a logged set in Sessions reads
"@ RPE 8" or "@ RIR 2" (`ClientDisplay.loggedSetText`, Coach Android's words;
Sessions printed no effort before), and a prescription, a Booked row and the
printout read "@8" or "RIR 2" (`PrescriptionText`, `PlanAndLog`,
`PlanPrintout`). The template editor's field is labelled RPE or RIR and a
typed RIR stores `10 - RIR` (`EffortSetting.fieldValue` / `storedRPE`, through
`OptionalNumberField` both ways, so the locale rule holds); outside 0 to 10 is
refused, as Coach web refuses it. An RPE outside 0 to 10 keeps its RPE text in
either scale. **Only the words change**: storage, the backup, every link and
every encoder stay RPE, and `EffortDisplayTests` fails if an encoder, the
backup or an importer so much as names `Effort`. `effort-cases.json` is the
kit's, pinned by its `.sha256`.

# Montra

Montra is a personal finance app for macOS, iPhone and iPad. Track accounts in
multiple currencies, expenses and income, mandatory spending, and a financial
month that runs **from payday to payday**. The Mac keeps its sidebar; iPhone and
iPad move the same sections into a bottom Liquid Glass menu, with every form in a
bottom sheet.

Built with SwiftUI and SwiftData. macOS updates use Sparkle. The interface
uses Onest typography, SF Rounded numerals, warm graphite tones, and raised cards.

The [Montra website](website/README.md) includes a Mac showcase and changelog.
Montra is distributed under the [MIT License](LICENSE).

![Overview](Docs/screenshots/overview.png)

| Transactions | Settings |
|---|---|
| ![Transactions](Docs/screenshots/operations.png) | ![Settings](Docs/screenshots/settings.png) |

| Search | No results |
|---|---|
| ![Search](Docs/screenshots/search-hit.png) | ![Empty search results](Docs/screenshots/search-empty.png) |

| Transfer | Transfer details |
|---|---|
| ![Transfer](Docs/screenshots/transfer.png) | ![Transfer details](Docs/screenshots/transfer-detail.png) |

![New transaction](Docs/screenshots/new-operation.png)

| Categories | Category picker |
|---|---|
| ![Categories](Docs/screenshots/categories.png) | ![Category picker](Docs/screenshots/category-picker.png) |

| Analytics | Analytics (light) |
|---|---|
| ![Analytics](Docs/screenshots/analytics.png) | ![Analytics light](Docs/screenshots/analytics-light.png) |

## iPhone and iPad

On iOS, sheets close with the header **X** or a downward swipe; there is no
Cancel button, and the primary action spans the sheet. The Analytics heat-map
day detail is a bottom sheet. The iPad bottom bar is one glass platter with an
accent selection fill; the iPhone uses the system tab bar.

The port keeps the Mac's screens, data, onboarding and animations, and changes
only the way they are reached.

| | macOS | iPhone | iPad |
|---|---|---|---|
| Navigation | sidebar | native bottom tab bar | custom bottom Liquid Glass bar |
| Settings | sidebar page | rightmost tab | rightmost tab |
| About | sidebar page | bottom sheet from Settings | bottom sheet from Settings |
| Forms | sheets | bottom sheets with detents | bottom sheets / form sheets |

![Overview on macOS, iPhone and iPad](Docs/screenshots/ios-port/compare-overview.png)

| Settings | Analytics |
|---|---|
| ![Settings on macOS, iPhone and iPad](Docs/screenshots/ios-port/compare-settings.png) | ![Analytics on macOS, iPhone and iPad](Docs/screenshots/ios-port/compare-analytics.png) |

| About | Onboarding |
|---|---|
| ![About on macOS, iPhone and iPad](Docs/screenshots/ios-port/compare-about.png) | ![Onboarding on macOS, iPhone and iPad](Docs/screenshots/ios-port/compare-onboarding.png) |

The five destinations are **Overview**, **Transactions**, **Categories**,
**Analytics** and **Settings**. Accounts and savings accounts open from Overview;
About and iCloud sync live inside Settings. iPadOS adds multi-window
(`⌥⌘N`), the menu bar and hardware keyboard shortcuts, pointer hover, context
menus, Stage Manager/Split View resizing, and all four orientations. The iPad
bar is built from `GlassEffectContainer` and `glassEffect` because iPadOS has no
system bottom tab bar; iPhone uses the native `TabView`.

The Local API, MCP bridge, Touch Bar and Spotlight integration remain macOS
features. iCloud sync is **opt-in**: Settings → iCloud → **Sync with iCloud** is
off by default. After enabling it and relaunching, a signed device/TestFlight
build with the iCloud entitlement uses CloudKit; simulator and unsigned/ad-hoc
builds stay local. App settings (appearance, language, currency, period rule) are not
synced yet, and the CloudKit production schema and App Store profile are still
deployment steps.

## Onboarding

The Mori intro has no Skip button and no sound toggle: it runs its timeline and
hands off to the welcome step. The Categories and Expense steps keep their
step-level Skip, because they are the only way to finish without choosing
starter categories or recording a first expense.

| Welcome | First account |
|---|---|
| ![Welcome](Docs/screenshots/onboarding-welcome.png) | ![First account](Docs/screenshots/onboarding-account.png) |

| First expense | Done |
|---|---|
| ![First expense](Docs/screenshots/onboarding-expense.png) | ![Done](Docs/screenshots/onboarding-done.png) |

Onboarding opens on a fresh store. To preview it with a temporary store, run
`open -n -a Montra.app --args -preview-onboarding`. The existing-ledger
screen is `open -n -a Montra.app --args -preview-cloud-onboarding`.

The [feature inventory](Docs/Feature-Inventory.md) lists feature IDs, scenarios,
checks, and edge cases.

## Features

- **Scheduled payment preview.** Hover over a scheduled expense in an account
  to see the remaining balance, then move away to return to the current balance.

- **Balance adjustments.** Enter an account's actual balance in New Transaction.
  Montra previews the difference and records it as an editable operation.
  Negative adjustments count as expenses and positive adjustments count as income.

- **Local reminders (macOS).** Get a reminder the day after a missed scheduled
  payment, then every three days until you record or link the payment. You can
  also get an evening reminder on days with no recorded transactions. Configure
  each time in Settings or during onboarding. Enable launch at login to keep
  reminders updated when the window is closed.

- **Onboarding.** Create a real account, choose starter categories, and record
  your first expense. You can skip category selection and keep Other, or skip the
  first expense. On completion the account animates into the sidebar, with a
  fade when Reduce Motion is on. If you quit midway, onboarding resumes with the
  account you already created. The mascot's appearance does not cross-fade into
  the welcome screen: it flies into the welcome icon and shrinks onto the mascot
  painted inside it, and the icon focuses up underneath it. On a new Mac, Montra
  looks for an existing iCloud ledger before asking for a first account. When it
  finds one, it shows savings and all-time spending and does not create anything.
- **Accounts.** Track cash, cards, bank accounts, or crypto in one of seven
  currencies. Choose an icon, color, and opening balance. The balance reflects
  recorded transactions. Savings
  accounts appear in a separate sidebar group and still support deposits and
  withdrawals. Accounts hidden from Overview stay in the sidebar, account detail,
  and Analytics. A row below the Overview list opens the hidden accounts.
  In the Overview accounts and Period blocks the icons show without a backdrop.
- **Period recap (macOS).** The sidebar card opens the salary period that is running
  now, including a boundary moved by hand. A full-window story counts income, spending,
  the largest expense, and net savings through the current local day, then offers a
  share screen. Arrow keys and the side edges move between scenes. In both recaps, moving to a scene restarts its
  progress bar and timer. Space pauses. Save or copy any settled slide as a
  1080 × 1350 PNG. The export respects hidden balances and the category filter in Analytics.
- **Year recap (macOS).** In December, Analytics on the current year shows a plaque
  under the expenses / income / left summary. It opens a year story: cover, top three
  spending categories, the most expensive day, the largest purchase, the most
  profitable day, a typical day beside the heaviest one, and the net amount set
  aside. An empty frame is skipped. Transfers stay out of the categories.
- **Transactions.** Record expenses and income in the account currency. In lists,
  transaction and plan icons show in the category color without a tile backing.
  The date defaults to now and can be changed. After a transaction is saved for
  another day, the next new transaction opens on that date and time until the
  next calendar day. Enter a place by hand or use geolocation,
  and add a note. Edit or select multiple transactions, then review the deletion
  list and see a confirmation when deletion succeeds. Open the full list from
  Overview or with ⌘2.
- **Transfers.** The Transfer tab in the new transaction form uses the same
  account picker as expenses and income. Sent and received amounts show their
  currency codes. For different currencies, Montra estimates the received amount
  using the exchange rate. You can enter the actual amount instead. The two
  linked transactions are excluded from period income and expenses.
- **Recurring payments.** Enable recurrence in the transaction form and choose a
  daily, weekly, monthly, or yearly schedule, weekdays, and an end date. Planned
  payments appear with a Plan badge and do not affect balances. You can link a
  due or missed payment to an existing transaction, record it as a new one, or
  delete the occurrence or series. The full transaction list and account page
  offer **Missed** and **Upcoming** filters. Upcoming payments are shown up to two
  years ahead or to the end of the series.
- **Reset and onboarding preview.** Delete All Data starts onboarding on the live
  store. Any newly created account persists across launches and Overview opens
  when onboarding completes. The onboarding preview under About uses temporary
  data and also returns to Overview.
- **Day groups.** Lists group transactions by Today, Yesterday, Tomorrow, or a
  date such as October 7. Day headers stay visible as you scroll.
- **Search.** The search field matches category, account, place, note, amount,
  and date. Header counts and totals update with the results. The empty state
  offers Clear Search. Use ⌘F to focus search and Escape to clear it.
- **Categories.** Start with 14 categories, including mandatory and optional
  spending, or create your own with an icon or emoji and color. Categories,
  accounts and transfers use [Phosphor Bold](https://phosphoricons.com/)
  vectors from @phosphor-icons/core 2.1.1 ([MIT license](Montra/Resources/Phosphor-LICENSE.txt)).
  Existing icon names and colors are preserved. The category
  sheet uses the same Appearance control as the account sheet: an Icon/Emoji
  switch, five one-tap glyphs for the kind, the full catalog in a popover, and
  the color dots below. Categories support one
  level of subcategories. Choose the parent at creation and its mandatory status
  is inherited. The transaction form shows the five most-used categories and a
  searchable hierarchy under More. In the list and the picker the icons show in
  the category color without a backdrop. Deleting a category reassigns its
  transactions to Other and promotes its subcategories to top-level categories.
- **Financial periods.** Use a payday or fixed length. Adjust individual months
  and neighboring boundaries update to keep the history continuous.
- **Settings.** Choose system, light, or dark appearance, the interface
  language (System, Russian, or English), hide amounts, set the
  primary currency, export CSV, or delete all data. A language change applies
  the next time Montra launches; on a Mac, Settings offers to restart.
  On a Mac, showing amounts
  again asks for the system password or Touch ID. iPhone and iPad do not.
- **Backups.** Save and load a single `.montra` file from Settings. Montra checks
  the version, checksum, and references, then previews the contents before
  replacing the ledger. You can save the current state first. [Backup format and rules](Docs/Backup.md)
- **About.** See Montra's illustration, version, total across accounts, and a
  feature summary. Restart onboarding in a temporary store from here.
- **Overview.** See the converted balance across visible accounts, allocation
  bar, mandatory expenses, remaining spendable balance for the period, and recent
  transactions. Hidden accounts stay out of the total and bar and are accessible
  through a row below the account list. Open the date range to choose a period.
  A checkmark identifies the displayed period, and each row shows its duration and transaction count.
- **Analytics.** See expenses, income, and what is left for the financial period
  or a calendar month. Savings transfers use the original spending-account
  debit or credit. Transfers in the display currency affect expenses and the
  period remainder. Other currencies appear in separate savings rows. Switch
  between category and account breakdowns. Only filters with matching expenses
  appear. If the active filter becomes empty, the breakdown shows all categories.
  Expand a row for its latest operations,
  compare the cumulative pace with the previous period, and scan the spending
  calendar with a day readout and above-average days in the app accent. Click a day for a
  popup with one row per category that sums the day; it opens on the side of the
  cell that has room and stays clear of it. Switch
  to Year for income, spending, a pace chart with month labels, and a 12-month
  summary. Category rows are informational; categories below 1% of spending are
  grouped into an expandable "Other". The full list lives in Operations.
  Period and year stories report savings transfers as money set aside, grouped by currency.
- **Exchange rates.** USD and EUR use National Bank of Belarus rates, and crypto
  uses a public feed. Rates are cached for six hours, can be refreshed manually,
  and show their source. Hover over an account to see its original and converted
  balance.
- **Sidebar.** Accounts appear under Overview with balances. Click an account
  to open its page. Savings accounts appear in a separate group. Account pages
  support multi-select, Select All, deletion preview and confirmation, and
  All, Expenses, Income, Missed, and Upcoming filters.
- **Animated lists.** New transactions slide into place with a brief highlight.
  Amounts and counts animate digit changes.
- **iCloud sync.** The ledger mirrors through CloudKit into the person's private
  database, so the same Apple Account sees the same books on every Mac. The
  sidebar and Settings report the account state and the time of the last
  successful pull, including a pull that brought nothing new. The sidebar reload
  control and Settings ask iCloud to pull first, then send pending changes.
  Opening the app and a two-minute heartbeat retry quietly. A failed pull or
  send remains visible until that direction succeeds. Reconciliation preserves
  records with the same ID and different contents and flags the conflict.
  The conflict sheet previews balances and lets you keep one version of an
  ordinary operation. Transfers, linked plans, and ambiguous accounts are protected.
- **Updates.** On the Mac, opening the app checks for an update in the background and leaves Sparkle's window closed.
  When a newer signed build exists, **Update now** appears centered at the bottom of
  the page, in the logo's blues, with a short gradient along that edge. The sidebar stays where it is. The button downloads
  that build and replaces the app. The ledger and iCloud stay. The application menu
  can check at any time.
  The same build is installed with `brew tap rGradov/tap` and
  `brew install --cask rGradov/tap/mori`. See [Homebrew](Docs/Homebrew.md).

  ![Update now](Docs/screenshots/update-now.png)

## Backups

| Settings → Backup | Restore |
|---|---|
| ![Backup settings](Docs/screenshots/settings-backup.png) | ![Restore](Docs/screenshots/backup-restore.png) |

A file such as `Montra-2026-11-09-2057.montra` stores a JSON snapshot of accounts,
transactions and both sides of transfers, categories and subcategories, planned
payments, periods, settings, exchange rates, and Local API switches. Amounts use
strings so a value such as `0.0128 BTC` restores exactly. Montra validates the
format version, SHA-256 checksum, and record references before replacing data.
The Local API token stays on its Mac. [Backup format, fields, and compatibility](Docs/Backup.md)

## Build and run

```bash
# macOS
xcodebuild -project Montra.xcodeproj -scheme Montra -configuration Debug build
open ~/Library/Developer/Xcode/DerivedData/Montra-*/Build/Products/Debug/Montra.app
```

Open `Montra.xcodeproj` in Xcode, choose the Montra scheme, and press ⌘R. The
scheme offers the Mac, iPhone and iPad destinations. Montra requires macOS 15+
and Xcode 16+ for the Mac, and iOS/iPadOS 26+ for the phone and tablet. The
project was built with Xcode 27 and the iOS 27 SDK.

For a simulator build from the command line:

```bash
xcodebuild -project Montra.xcodeproj -scheme Montra -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  OTHER_SWIFT_FLAGS=-disable-sandbox CODE_SIGNING_ALLOWED=NO build
xcrun simctl install booted build/DerivedData-*/Build/Products/Debug-iphonesimulator/Montra.app
xcrun simctl launch booted app.finance.montra
```

`CODE_SIGNING_ALLOWED=NO` is for local simulator builds without a provisioning
profile. Device and App Store builds use normal signing.

### Notarized Mac build

The Mac release uses Developer ID plus the `Montra Developer ID` profile, which
carries iCloud Production and APS Production. Pass the profile explicitly:

```bash
MONTRA_PROVISIONING_PROFILE="Montra Developer ID" \
  Scripts/make-dmg.sh mac-all --distribute
```

The script builds Release, runs `-selftest`, signs with Developer ID, notarizes
and staples the DMG. Without the profile the iCloud entitlement is stripped and
the app stays local.

### TestFlight

A TestFlight build needs distribution signing, which is not part of a normal
simulator build. One-time setup:

1. Xcode → **Settings → Accounts**: add the Apple ID for team `97S3QGCCV4`.
2. Developer portal → **Identifiers** → `app.finance.montra`: enable iOS and
   iCloud/CloudKit with the container `iCloud.app.finance.montra`. A universal
   App Store record is needed too.
3. Let Xcode create/download an **Apple Distribution** certificate and an
   **App Store** provisioning profile (Automatic signing).

Then:

```bash
Scripts/make-testflight.sh
# or, for a second upload:
BUILD_NUMBER=2 Scripts/make-testflight.sh
```

The script archives Release for generic iOS, exports `build/TestFlight/Montra.ipa`
and prints the Transporter steps. It stops with the exact provisioning error when
the account or the iCloud capability is missing. The local ad-hoc DMG from
`Scripts/make-dmg.sh` is a separate, non-TestFlight artifact.

## App language

Montra supports English and Russian. Settings → General chooses System,
Russian, or English. System follows the device language. The new catalog
applies the next time Montra launches; on a Mac, Settings offers to restart.

The Xcode string catalogs in `Montra/Resources` are `Localizable.xcstrings` for
the interface, `AppShortcuts.xcstrings` for Spotlight phrases, and
`InfoPlist.xcstrings` for system permissions.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘N | New transaction |
| ⇧⌘N | New account |
| ⌘1…⌘5 | Overview, Transactions, Categories, Analytics, Settings (iPad) |
| ⌘, | Settings (iPad) |
| ⌥⌘N | New window on a tab (iPad) |

Exchange rates refresh automatically. The Exchange Rates group in Settings
shows the source and rate table and offers a manual refresh.

On a MacBook with a Touch Bar, the active Montra window offers Overview,
Analytics, New Transaction, and a scrollable account list with icons.
The open account is preselected in the new transaction form.

## Spotlight

On macOS 26+, after onboarding, press ⌘Space and then ⌘3. (Spotlight and App
Intents are not ported to iOS/iPadOS yet.) Search for Add Expense,
Add Income, Transfer Between Accounts, Create Account, Create Category, Create
Subcategory, Account Balance, or All Accounts. Fill in the fields in Spotlight
and press Enter. For cross-currency transfers, enter both amounts. All Accounts
shows balances and the total in the selected currency.

## Development

```bash
# Check period arithmetic, balances, signs, and categories
.../Montra.app/Contents/MacOS/Montra -selftest

# Render all screens to PNG using an in-memory store
.../Montra.app/Contents/MacOS/Montra -snapshot /tmp/montra-snaps

# Check the data layer on iOS (money, periods, transfers, .montra, settings)
xcrun simctl launch booted app.finance.montra -iostest
# Read Documents/iostest.log from the app container for the result.

# Capture the same screens on macOS, iPhone and iPad and build the comparison
# images under Docs/screenshots/ios-port.
Scripts/ios-port-evidence.sh

# Preview onboarding with a temporary store
open -n -a .../Montra.app --args -preview-onboarding

# Preview the existing-ledger welcome on a temporary store
open -n -a .../Montra.app --args -preview-cloud-onboarding

# Regenerate the app icon from MontraArtwork.imageset
swift Scripts/make-icon.swift Montra/Resources/Assets.xcassets/AppIcon.appiconset
```

See the [feature inventory and smoke scenarios](Docs/Feature-Inventory.md).

### Feature workflow

Each feature goes through code, backup, Local API and MCP, localization, tests,
and DMG packaging. The agent uses
`.agents/skills/montra-feature-release/SKILL.md`. [Release workflow and commands](Docs/Feature-Workflow.md)

```bash
# Check synchronization across backup, API, MCP, and translations
python3 Scripts/audit-feature-sync.py

# Build Release, run self-test, and create the installer image
Scripts/make-dmg.sh <tag> --open
```

### Repository layout

```
Montra/
  App/          Entry point, window, routing, app model
  Platform/     Cross-platform shims, QA fixtures, iOS self-test
  Features/Navigation/  iPhone tab shell, iPad glass bar, bottom-sheet host
  Design/       Tokens, components, forms, branding
  Models/       Currency, Account, Category, Operation, Period
  Store/        Settings, periods, finance math, repositories, seed data, CSV
  Backup/       .montra format, capture and restore, file panels
  Sync/         CloudKit groundwork
  Features/     Sidebar, Overview, Operations, Accounts, Categories, Analytics,
                Settings, About
  Snapshot/     Snapshot rendering and self-test
  Resources/    Onest, assets
Docs/           iCloud setup, backup format, entitlements template, screenshots
```

SwiftData stores the ledger. Writes go through repositories to give a future
sync engine a single integration point. [Product and design specification](MasterPrompt.md) · [Implementation plan](PLAN.md)

## iCloud

Sync is enabled: SwiftData mirrors the store through CloudKit, with no sign-in
screen — the Apple Account already signed in on the Mac is the identity.
[Operator runbook](Docs/iCloud-Setup.md)

## License

Onest is licensed under the SIL Open Font License 1.1. The bundled font has
its numerals removed because Montra uses the system's SF Rounded numerals.
See `Montra/Resources/Fonts/Onest-OFL.txt`.

### PLAN-EDIT — изменение планов

Меню «…» и карточка платежа позволяют изменить или удалить один платёж либо серию.
Проверка: изменить аренду с 760 на 810 для всех неоплаченных дат, сохранить индивидуальные
заметки и проведённые операции, удалить одну дату и затем серию. Проверить счётчик 11 в узком окне.

# iCloud / CloudKit Sync — Static Release Critic

**Verdict: NOT READY for TestFlight.** The plumbing compiles and the entitlement wiring is
mostly right, but the build ships sync **on by default** while the app still tells users their
data never leaves the device, the CloudKit **production schema is undeployed** (so TestFlight
sync is silently dead), the new `Info.plist` is **untracked**, and the only archive in the tree
is **development-signed** (cannot be uploaded). Details below.

- **Scope:** static review only. No `xcodebuild`, no simulator, no source edits. Files read from
  the working tree; existing build artifacts inspected read-only.
- **Snapshot:** `HEAD 4506af2` + working tree. The tree moved twice *during* this review:
  `MontraApp.swift`, `AppRootView.swift` and `SyncService.swift` were rewritten at **13:09:25**
  (the first read showed no `cloudInitFailed`/`markUnavailable`), and `Docs/iCloud-Setup.md`,
  `Docs/Feature-Inventory.md`, `README.md` and `Progress.md` were updated at ~**13:19**. Code
  findings are against the 13:09:25 tree — re-check line numbers before patching. P1-10 has been
  re-based on the 13:19 docs.
- `Docs/prototypes/*` ignored per instructions.

---

## What checked out (recorded so nobody "fixes" it)

1. **`GENERATE_INFOPLIST_FILE = YES` + per-SDK `INFOPLIST_FILE` does merge correctly.** Verified
   from a product built from this tree at 13:08 today:
   `build/DerivedData-final-ios/Build/Products/Debug-iphonesimulator/Montra.app/Info.plist`
   contains `UIBackgroundModes = [remote-notification]` **and** the generated
   `CFBundleExecutable`, `CFBundleIdentifier = app.finance.montra`, `UIApplicationSceneManifest`,
   `UIDeviceFamily`, `MinimumOSVersion = 26.0`, `CFBundleIcons`. No action needed.
2. **macOS is untouched by the plist split.** `INFOPLIST_FILE` is only set for
   `sdk=iphoneos*`/`sdk=iphonesimulator*` (`project.pbxproj:218-219`, `:267-268`); macOS keeps the
   generated plist (`INFOPLIST_KEY_NSPrincipalClass[sdk=macosx*]` still applies).
3. **`Montra/Info.plist` is excluded from target membership** via
   `PBXFileSystemSynchronizedBuildFileExceptionSet` (`project.pbxproj:14-22`), so it is not copied
   into the bundle as a stray resource. Single native target, so no second target needs the
   exception.
4. **Entitlement ↔ container ↔ code agree.** iOS entitlements expand to
   `iCloud.app.finance.montra` (`Montra/Montra-iOS.entitlements:7-14`,
   `PRODUCT_BUNDLE_IDENTIFIER = app.finance.montra` at target level, `project.pbxproj:242/291`,
   overriding the `com.example.montra` base in `Montra.xcconfig:1`), macOS entitlements
   (`Montra/Montra.entitlements:7-10`) and `SyncService.containerIdentifier`
   (`Montra/Sync/SyncService.swift:42`) all resolve to the same identifier.
5. **Simulator builds carry no entitlements at all** (`codesign -d --entitlements` on the 13:08
   sim product is empty), so `aps-environment` cannot break simulator builds, and
   `cloudSyncAvailable == false` for simulator is at least consistent with reality — though it
   also means the simulator can never test the sync path (see P2-8).
6. **QA/self-test paths never open the real store.** `-selftest`/`-iostest`/`-snapshot`/
   `-preview-onboarding`/QA fixtures all run *before* the real container is created
   (`Montra/App/MontraApp.swift:23-28` precedes `:43-45`) and use `make(inMemory: true)`
   (`Montra/Snapshot/SelfTest.swift:51,64`, `Montra/Platform/IOSSelfTest.swift:26`). The DMG
   script's `-selftest` gate therefore cannot touch a user's iCloud-synced data.
7. **Models are CloudKit-shaped:** every non-optional attribute has a default, relationships are
   optional with declared inverses (`Montra/Models/Models.swift:28,115,119`), no
   `@Attribute(.unique)` anywhere. `json` for `Localizable.xcstrings` is valid; all eight new
   `sync.*` keys exist in `en` and `ru`; `Scripts/audit-feature-sync.py` reports
   **6 passed, 1 warning, 0 failures** (the warning is the stale DMG, expected mid-change).

---

## P0 — release blockers

### P0-1. Sync is on by default, while the app still promises "your data stays on this device"
`Montra/App/MontraApp.swift:326` enables `.private(SyncService.containerIdentifier)` for **every**
signed build with the entitlement, and no code path asks the user first. On iOS device/TestFlight
builds the entitlement is guaranteed by `Montra/Montra-iOS.entitlements`, so every tester and
eventual App Store user syncs from their first launch; whether the macOS DMG does depends on its
Developer ID profile (P1-9). The shipping copy says otherwise:

- `Montra/Features/Onboarding/OnboardingFlowView.swift:454,456` →
  `onboarding.your_data_stays_on_this_device`: *"Your data stays on this device. You can enable
  iCloud later."* / macOS `onboarding.your_data_stays_on_this`: *"Your data stays on this Mac.
  You can enable iCloud later."*
- `about.your_data_stays_on_this` / `about.your_data_stays_on_this_device`: same claim, *"You can
  enable iCloud sync later."*
- `Docs/iOS-AppStore-Review.md:305` states the only network traffic is "two HTTPS GETs".

**Why it matters.** Every user's accounts, operations, locations and notes are now uploaded to
their iCloud private database on first launch, with no consent, no notice, and an in-app promise
that this does not happen. That is a privacy misstatement in shipping UI (App Review 2.3.1
accurate metadata, 5.1.1 privacy) and a real-world consent problem for a finance app. Worse, the
copy implies an opt-in that does not exist — there is no way to keep it local.

**Fix.** Add a real choice, defaulting to **off** until the person says yes: a `SyncPreference`
persisted per device, a Settings row and a one-time sheet ("Turn on iCloud sync? Your accounts and
operations will be stored in your iCloud account"), and have `ModelContainerFactory.make()` choose
`.private(...)` **only** when the preference is on (this also converts the risky implicit store
migration into an explicit, explainable step). Update the onboarding/About copy to match whatever
you choose, and never say "stays on this device" while CloudKit is active.

### P0-2. CloudKit production schema is not deployed — TestFlight sync will be silently dead
The app now writes to the CloudKit **Development** environment on dev-profile builds, but
TestFlight/App Store builds are signed with a distribution profile, where
`com.apple.developer.icloud-container-environment` resolves to **Production**
(`build/TestFlight/Montra.xcarchive/.../embedded.mobileprovision` shows
`[Production, Development]` for the dev profile; distribution profiles are Production-only).
Nothing in the repo records a schema deployment: no runbook entry with a date/record-type list, no
exported `.ckdb`/`cktool` artifact, and `Progress.md` did not mention one before today's edit.

**Why it matters.** This is the failure mode where the app "works" internally and fails for every
tester. SwiftData mirroring does not create schema in Production, so if the deploy step was
skipped, every export/import fails **silently** — nothing surfaces, because the only status check
is `CKContainer.accountStatus` (`Montra/Sync/SyncService.swift:85-91`), which succeeds regardless.
Testers get a green "Connected" badge
(`Montra/Features/Settings/ICloudSheet.swift:76,96`) and zero data, and the diagnosis costs days
because the account check looks healthy.

**Fix.** Before archiving: run a Development build long enough to create every record type, open
CloudKit Console → the container → **Deploy Schema Changes to Production**, and record the
deployment (date, environment, record types) in `Docs/iCloud-Setup.md`. Then archive, install via
TestFlight, and verify a real record crosses devices **with the app killed in between**. Until
that passes, the release gate is red.

### P0-3. `Montra/Info.plist` is untracked — a clean checkout cannot build iOS
`git status` shows `?? Montra/Info.plist`, but `project.pbxproj:218-219,267-268` points
`INFOPLIST_FILE` at it for both iPhone SDKs.

**Why it matters.** Any clean clone, CI runner, or second machine fails the iOS build
(`Info.plist` not found). Committing the pbxproj without the file also means the remote-notification
background mode exists only on this workstation — the archive you upload from elsewhere would
silently lack it (CloudKit push then degrades to launch-time sync only).

**Fix.** `git add Montra/Info.plist` in the same commit as the pbxproj change, and add a check to
`Scripts/audit-feature-sync.py` (or the release skill) that every `INFOPLIST_FILE`/`
CODE_SIGN_ENTITLEMENTS` path referenced by the project exists in git.

### P0-4. No distribution-signed build exists; the only archive is development-signed
`build/TestFlight/Montra.xcarchive/Products/Applications/Montra.app` codesigns to
`get-task-allow = true`, `aps-environment = development`, and contains no `aps-environment` key in
the app's own entitlements. App Store Connect rejects `get-task-allow=true` uploads outright.

**Why it matters.** The new requirement is that the **distribution** profile for
`app.finance.montra` carries `aps-environment = production` plus the iCloud container (the profile
in the tree is a Development profile with iCloud but no guarantee about the App Store profile).
If the App Store profile was not regenerated after Push was enabled in the portal, `xcodebuild
archive` either fails to sign or strips the entitlement. There is currently **no evidence** a
valid distribution build exists, so "ready for TestFlight" is unproven at the artifact level, not
just the code level.

**Fix.** Regenerate the App Store distribution profile (iCloud + Push for `app.finance.montra`),
then `xcodebuild archive` + `-exportArchive -exportOptionsPlist` (method `app-store-connect`) and
assert on the exported `.app`:
`codesign -d --entitlements :-` must show `aps-environment = production`,
`com.apple.developer.icloud-container-identifiers = [iCloud.app.finance.montra]`,
`com.apple.developer.icloud-container-environment = [Production]`, and **no** `get-task-allow`.
Add those greps next to the existing `codesign --verify` in `Scripts/make-dmg.sh:131-132`
(macOS) and to the TestFlight runbook.

---

## P1 — fix before shipping

### P1-1. The sidebar hardcodes "iCloud not connected" while Settings says "Connected"
`Montra/App/AppRootView.swift:209` passes `iCloudConnected: false` as a literal into
`SidebarView` (`Montra/Features/Sidebar/SidebarView.swift:25,192-217`). Nothing observes
`SyncService` in `AppRootView` (`@StateObject`/`@ObservedObject` are only `app`, `headerHost`).

**Why it matters.** Two surfaces of the same app contradict each other in the same session: the
sidebar shows `icloud.slash` + "iCloud not connected" with a "Open sync settings" accessibility
label, the sheet shows a green "Connected". Whichever one the person believes, one is lying; a QA
pass following the inventory's `SYN-03` through the sidebar would also conclude sync is off. (The
new `SYN` rows in `Docs/Feature-Inventory.md` describe the right behavior — the sidebar just was
not updated to match, which is exactly what `SYN-03` is supposed to catch.)

**Fix.** Inject the service (`sheet`/sidebar via `.environmentObject(SyncService.shared)`, or pass
`SyncService.shared.isConnected` and observe it), and make the sidebar reflect the same state the
sheet uses — including the checking/unavailable distinction.

### P1-2. "Connected" only proves an iCloud account exists — not that anything syncs
`CloudKitProvider.start()` (`Montra/Sync/SyncService.swift:82-91`) does one thing:
`CKContainer(identifier:).accountStatus() == .available`. `CloudSyncState.isConnected` is true for
`.ready` **and** `.syncing` (`:22-27`), and the sheet renders that as a green `.safe` badge
(`Montra/Features/Settings/ICloudSheet.swift:74-80,96`) with "Accounts, operations, categories and
periods sync automatically."

**Why it matters.** That status is true when: the container identifier is not in the profile
(`accountStatus` can still succeed), the Production schema is undeployed, the store fell back to
local, the user is out of quota, or the first export failed. So the app's strongest claim is
displayed under exactly the conditions where sync is broken. This is the "false Connected" risk in
its purest form.

**Fix.** Treat account status as a *precondition*, not health. Observe
`NSPersistentCloudKitContainer.eventChangedNotification` (SwiftData's container is backed by it)
for setup/import/export events: show "Connected — last synced 2 min ago", "Waiting for iCloud
data", or the actual `event.error`; badge `.safe` only after a successful event. Keep
`.notConfigured`/`.failed` for the precondition. Rename the `ready` string to something honest like
"iCloud account available" if you keep account-only status. (The 13:19 `Docs/iCloud-Setup.md`
already concedes "treat connected as iCloud account available" — the UI and the `sync.connected` /
`sync.subtitle_connected` strings have not caught up.)

### P1-3. `Period` rows sync, but the period rule that defines them is per-device
`SettingsStore` keeps `periodMode` / `paydayDay` / `fixedLengthDays` / `periodAnchor` in local
`UserDefaults` (`Montra/Store/SettingsStore.swift:102-116`) and is explicitly not synced. But
`Period` is in the CloudKit schema (`Montra/App/MontraApp.swift:295`) and is regenerated from the
**local** rule: `PeriodService.ensurePeriods` inserts every non-overlapping candidate
(`Montra/Store/PeriodService.swift:25-43`) and `regenerate` deletes every non-manual period and
rebuilds them (`:98-104`).

**Why it matters.** Device A (payday 10) syncs periods to iCloud; device B (payday 15, default) sees
those rows as "existing", inserts its own non-overlapping set alongside them, and the two devices
now hold a mixed, **overlapping** timeline that `PeriodsSheet` renders as one list
(`Montra/Features/Settings/PeriodsSheet.swift:12-51`). Any change to the local rule triggers
`regenerate`, which deletes the other device's synced periods and re-uploads its own — a
delete/create ping-pong of shared records. The sheet's "app settings … are not synced yet"
(`Montra/Features/Settings/ICloudSheet.swift:25`) understates this as cosmetic; it changes derived
data.

**Fix.** Pick one: (a) sync the rule via `NSUbiquitousKeyValueStore` (whitelist `primaryCurrency`,
`periodMode`, `paydayDay`, `fixedLengthDays`, `periodAnchor`, `appearance`, `spendMetric` — **not**
`didSeedDemo`, onboarding flags, `lastBackupAt`, or the Local API token), or (b) stop syncing
`Period`: give it a second, local-only `ModelConfiguration` in the same container (nothing
references `Period` by relationship — `Operation` has no period link, so a split schema is viable)
and keep periods derived per device. Document whichever you choose in the sheet.

### P1-4. First-run seeding races the initial CloudKit import → permanent duplicates
`AppRootView.task` runs `bootstrap()` immediately (`Montra/App/AppRootView.swift:600-604`), which
calls `SeedData.bootstrap` → `ensureCategories` → inserts 14 starter categories whenever the
**local** store is empty (`Montra/Store/SeedData.swift:48-61`), plus `ensurePeriods`.

**Why it matters.** A newly installed device has an empty local store while SwiftData is still
downloading from iCloud asynchronously. Seeding therefore races the import: the device inserts its
own starter categories/periods, then iCloud data arrives, and both sets coexist. CloudKit forbids
unique constraints, so nothing can dedupe them afterwards — every new install of an existing
account can duplicate categories, hit analytics totals twice, and add a second period timeline.
`Docs/iCloud-Setup.md:73-74` admits "each device seeds demo data independently" but that advice
predates sync being on by default, and no user reads it.

**Fix.** Don't seed while a CloudKit import may still be pending: when CloudKit is enabled and the
store is empty, wait for the first import event (or show "Restoring from iCloud…") before creating
defaults; alternatively write a deterministic seed marker (a fixed `id`/name on the seed record) and
treat "seed exists" as the guard. Add a one-off reconciliation note/action for anyone who already
ran the race.

### P1-5. CloudKit failure falls back into the *same* store file, then silently into memory
`make()` retries with a second `ModelConfiguration("Montra", …, cloudKitDatabase: .none)` — the
same name ⇒ same `Montra.store` file — (`Montra/App/MontraApp.swift:339-352`) and, if that also
throws, returns an **in-memory** container (`:355-359`) with only `assertionFailure` (a Debug-only
trap, a Release no-op) before it.

**Why it matters.** (a) The fallback is not an isolation boundary: if the CloudKit open already
touched/migrated the store, the local retry can fail too, so the "safe" path loses its value
exactly when it is needed. (b) When both fail, a Release build launches an **empty app with no
warning**; a person sees zero accounts, assumes data loss, and may re-enter data that vanishes on
quit. This path is now much more reachable than before (no account, entitlement/profile mismatch,
undeployed schema, iCloud throttling). (c) `try!` on the memory container can still crash.

**Fix.** Make failure loud and recoverable: log the underlying error via `os.Logger` (category
`cloudkit`), and on fallback present a blocking screen — "Montra couldn't open your data" with the
store path, a Retry, and an Export/Reset action — instead of booting memory silently. Never ship an
in-memory fallback in Release without telling the user; remove `try!`; keep the same store file for
the cloud path so existing local data uploads rather than disappearing.

### P1-6. `cloudSyncAvailable` is asymmetric: macOS inspects the entitlement, iOS assumes `true`
`Montra/App/MontraApp.swift:298-313`: macOS runs `SecTaskCreateFromSelf` +
`SecTaskCopyValueForEntitlement("com.apple.developer.icloud-container-identifiers")`; iOS returns
`true` for **every** non-simulator build with no check at all.

**Why it matters.** On iOS the app cannot distinguish "entitled" from "not entitled" — an ad-hoc/personal-team
build, a build with a stale profile, or a build missing the container all take the CloudKit path,
throw, and then permanently display "iCloud unavailable, your data stays on this device"
(`sync.subtitle_unavailable`) even though the real cause is the build. The two platforms also
disagree about the same store, which makes bug reports unreadable.

**Fix.** Use one explicit, reviewable switch instead of heuristics — e.g. a `MONTRA_CLOUDKIT`
build setting per configuration (on for iOS device Release/Debug-with-entitlement, off for the DMG
path until you commit to syncing there) — or apply the same `SecTask` check on iOS. Keep the
entitlement check as the *verification*, not the decision, and log which mode was chosen at launch.

### P1-7. No recovery when iCloud becomes available; retry is nearly unreachable
`startIfNeeded` only proceeds when `state` is `.failed` or `didStart == false`
(`Montra/Sync/SyncService.swift:50-59`). Nothing observes `CKAccountChanged`, `scenePhase`, or
foreground. `ICloudSheet.task` bails immediately unless `isUsingCloudKit` is true
(`Montra/Features/Settings/ICloudSheet.swift:51-56`), and when the container fell back to local
that flag is `false` — so opening the sheet never retries the case that most needs retrying.

**Why it matters.** Sign into iCloud after launch (a very common flow: fresh device, app installed
first) and the app keeps reporting "Not connected"/"Unavailable" until relaunch; the sheet, which
looks like the place to fix it, does nothing. `didStart` never resets on account change.

**Fix.** Add a single `refreshStatus()` driven by `.onChange(of: scenePhase)` (`.active`) and
`NotificationCenter` for `CKAccountChanged`, and let `startIfNeeded` re-run when the account state
changed (track the last observed status instead of a boolean). Remove the `isUsingCloudKit` guard
in the sheet and let the retry be explicit ("Check again").

### P1-8. Remote-notification half-wired: background mode added, nothing registers for push
`Montra/Info.plist:5-8` declares `UIBackgroundModes = [remote-notification]` and
`Montra/Montra-iOS.entitlements:5-6` adds `aps-environment`, but a repo-wide grep finds **no**
`UIApplicationDelegateAdaptor`/`NSApplicationDelegateAdaptor`, **no**
`registerForRemoteNotifications()`, and no `didReceiveRemoteNotification` handling anywhere.

**Why it matters.** CloudKit mirroring needs silent pushes to pull other devices' changes while the
app is foregrounded/backgrounded; the background mode alone does not create a device token. If
SwiftData does not register internally, the added plist key is inert and cross-device changes only
appear on launch/foreground — which will read as "sync is broken/slow" in TestFlight, and it is
unverifiable by inspection. Right now nobody knows which of the two is true.

**Fix.** Add a minimal `AppDelegate` (`@UIApplicationDelegateAdaptor`) that calls
`application.registerForRemoteNotifications()` and logs
`didFailToRegisterForRemoteNotificationsWithError`, plus a `didReceiveRemoteNotification` log line.
Then prove it with the two-device test: edit on A, background B, and watch B update within
seconds. If it already works without registration, document that finding — do not leave it
ambiguous.

### P1-9. macOS entitlements hardcode `aps-environment = development` while iOS uses the variable
`Montra/Montra.entitlements:5-6` is `com.apple.developer.aps-environment = development` (unchanged
by this diff); `Montra/Montra-iOS.entitlements:5-6` is `$(APS_ENVIRONMENT)` resolved per
configuration (`project.pbxproj:206` development, `:255` production). macOS Release still signs with
`CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development` (`:210,259`), and the `--distribute` path
(`Scripts/make-dmg.sh:103-108`) switches to `CODE_SIGN_STYLE=Manual` + Developer ID +
`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` with **no** `PROVISIONING_PROFILE_SPECIFIER`.

**Why it matters.** Three outcomes, all bad: the Developer ID profile lacks iCloud/APS → the
notarized DMG build now fails to sign (release pipeline break); the profile has them → every DMG
user silently starts syncing (see P0-1) with a *development* APS value in a production build; or
the entitlement is stripped → macOS silently flips to local-only while iOS syncs, and the same
Apple ID shows different data per platform. Also, macOS CloudKit does not need an APS entitlement
at all, so the key is likely dead weight that App Review will ask about.

**Fix.** Drop `com.apple.developer.aps-environment` from the macOS entitlements (CloudKit on macOS
does not require it), or set it to `$(APS_ENVIRONMENT)`. Give the distribution path an explicit
Developer ID provisioning profile, and assert the resulting entitlements before notarizing:
`codesign -d --entitlements :- "$app" | grep icloud-container-identifiers`.

### P1-10. Docs were updated mid-review; three claims still overstate the code
`Docs/iCloud-Setup.md`, `Docs/Feature-Inventory.md` (SET-07, new `SYN-01…04`), `README.md` and
`Progress.md` were rewritten at ~13:19 and now describe the enabled build — that fixes the worst
drift this review started with. Residual problems:

- `Docs/iCloud-Setup.md:56` still instructs `cp Docs/Montra.entitlements Montra/Montra.entitlements`,
  and the template (`Docs/Montra.entitlements:1-14`) still has **no `aps-environment` key**. Running
  that step reverts part of this change on macOS (and would do the same if pointed at the iOS file).
- The new overview says a CloudKit failure "falls back to the **existing local store** (not memory)".
  The code only does that if the local open *succeeds*; if it throws, the next fallback is in-memory
  (`Montra/App/MontraApp.swift:352-359`, P1-5). The doc should not promise more than the fallback
  delivers.
- The doc says `ICloudSheet` "retries it when opened". It only retries when `isUsingCloudKit` is true
  (`ICloudSheet.swift:52`, P1-7) — precisely not the case after a container fallback.
- `Docs/iOS-AppStore-Review.md:305` still says the only network traffic is "two HTTPS GETs".

**Fix.** Delete or correct the `cp` step and add `aps-environment` to `Docs/Montra.entitlements`
(or point the copy at the iOS file explicitly); either implement the promised loud-local fallback
(P1-5) or soften the wording; fix the retry claim or the guard (P1-7); update the review doc's
traffic sentence. Note that `Scripts/audit-feature-sync.py` cannot detect any of this — it passed
with `0 failures` while the docs contradicted the binary.

---

## P2 — worth fixing, not blocking

### P2-1. `@StateObject` on a `@MainActor` singleton
`Montra/Features/Settings/ICloudSheet.swift:5`: `@StateObject private var sync = SyncService.shared`.
It is the only such pattern in the codebase (every other shared object is injected). It compiles
under `SWIFT_VERSION = 5.0` but reads main-actor-isolated static state from a nonisolated property
initializer — a Swift 6/strict-concurrency error waiting to happen, and `StateObject` implies
ownership the view does not have. Inject it instead: `.environmentObject(SyncService.shared)` from
the presenter, or `@ObservedObject var sync` passed in.

### P2-2. Global flags are clobbered by in-memory containers
`isUsingCloudKit` / `cloudInitFailed` (`Montra/App/MontraApp.swift:320-323`) are process-global and
written by **every** `make(...)` call, including `make(inMemory: true)` (`:326,335`). Any later
in-memory container — onboarding replay at `Montra/App/AppRootView.swift:305`, snapshot runner,
previews — resets them to `false`. Then `ICloudSheet.task`'s guard (`ICloudSheet.swift:52`) skips
the status check and reports "Sync is off for this build" while the real store is CloudKit-backed.
Fix: only assign on the non-in-memory path (`guard !inMemory`), or return the mode from `make()` and
store it on `AppModel`.

### P2-3. Failure detail is dropped and English-only
`CloudSyncState.failed(String)` (`SyncService.swift:11,75`) is never rendered; the sheet shows badge
`common.error` ("Error") plus a generic subtitle (`ICloudSheet.swift:63,78,96`), and
`markUnavailable()` (`SyncService.swift:61-63`) and `CloudKitProvider` (`:88-93`) hardcode English
sentences. A user cannot distinguish "no iCloud account" (fixable) from "container unavailable"
(build problem) from a transient network error; nor from "quota exceeded". Fix: split `.failed`
into actionable cases with localized copy ("Sign in to iCloud in Settings", "Retry", "Contact
support" + a diagnostics detail), and surface the reason in the sheet.

### P2-4. `.syncing` is presented as connected and green
`isConnected` includes `.syncing` (`SyncService.swift:22-27`), and `syncTone` maps it to `.safe`
with the solid `icloud` icon (`ICloudSheet.swift:74-80,85-86`) before any check completes. Fix: use
neutral/pending styling until the first success.

### P2-5. Dead localization keys left by the sheet rewrite
Zero call sites (verified): `sync.setup_steps`, `sync.your_data_stays_on_this`,
`sync.your_data_stays_on_this_device`, `sync.not_connected_user_explanation`. The audit's
localization check only proves call sites resolve, so rot accumulates silently. Fix: delete them
and consider an unused-key check.

### P2-6. `assertionFailure` contradicts the "don't keep the app closed" comment
`MontraApp.swift:358` traps in Debug for **any** store-open failure, right above the comment saying
a corrupt store should not keep the app closed. With the new CloudKit failure paths this is now
reachable during normal development (no iCloud account on a signed Mac build). Fix: log and fall
back in all configurations.

### P2-7. Cross-record invariants can be split by concurrent edits
Model invariants span records and use raw UUIDs rather than relationships:
`Operation.transferID` (`Montra/Models/Models.swift:180`) and
`PlannedOperation.linkedOperationID` (`Montra/Models/Plan.swift:200`). CloudKit merges per record
(last-write-wins), so editing/deleting one half of a transfer or a plan link on two devices can
leave a dangling id, and the operation then renders as a one-sided transfer. `Docs/iCloud-Setup.md:70-72`
mentions last-write-wins but not these invariants. Fix: document it, and add a diagnostics pass
(find `transferID`s with one side, `linkedOperationID`s without an operation) surfacing a "repair"
action.

### P2-8. Nothing exercises the new decision logic; the simulator structurally cannot
`-selftest`/`-iostest` only build in-memory containers (`SelfTest.swift:51,64`, `IOSSelfTest.swift:26`),
and `cloudSyncAvailable` is hard-`false` on simulator while the sim product carries no entitlements.
So entitlement detection, the fallback chain (`MontraApp.swift:325-360`), and the `SyncService`
state machine (`startIfNeeded` transitions, `markUnavailable`, retry) have **zero** coverage, by
construction. Fix: extract pure functions (`cloudMode(entitlementPresent:preference:)`,
`fallbackChoice(cloudError:localError:)`, `nextState(current:event:)`) and unit-test them; add a
documented manual matrix: fresh install, existing store upgrade, no iCloud account, sign-in
mid-session, undeployed schema, airplane mode, edit on A while B is killed, delete on A → disappears
on B.

### P2-9. No rollback story
Reverting to `cloudKitDatabase: .none` leaves local data intact but the CloudKit records remain;
re-enabling later re-uploads and duplicates (no unique constraints). There is no in-app switch to
stop syncing and no way to clear the container from the app. Fix: decide this before TestFlight —
keep a build-level kill switch, document "Settings → Apple ID → iCloud → Manage Account → Montra →
Delete Data" as the user-facing reset, and state that a revert keeps local data and requires the
duplicate cleanup described in P1-4.

### P2-10. App Store privacy answers and review text need a pass
Even if "Data Not Collected" remains defensible (iCloud private DB is the user's own storage), the
privacy policy must disclose iCloud sync and `Docs/iOS-AppStore-Review.md:305` is no longer true.
Also reconcile P0-1's copy before any review submission. Fix: update the policy/review doc and the
ASC notes together with the copy change.

### P2-11. Quote-only pbxproj churn in the diff
`project.pbxproj:208-209,257-258` re-quote `CODE_SIGN_ENTITLEMENTS[sdk=…]` values with no semantic
change. Harmless, but it hides the real additions (`APS_ENVIRONMENT`, `INFOPLIST_FILE`, the
exception set) and invites conflicts with Xcode rewrites. Fix: drop it before committing. (No
`INFOPLIST_KEY_NSPrincipalClass` or string-catalog rewrite noise was found — the xcstrings diff is
56 clean additions and valid JSON.)

---

## Release / ops gate (in order)

1. `git add Montra/Info.plist` (P0-3); drop the quote-only pbxproj churn (P2-11).
2. Decide the consent model (P0-1) and make the copy true; update onboarding/About + privacy.
3. Fix the store/status semantics: loud fallback (P1-5), real sync health (P1-2), sidebar parity
   (P1-1), period-rule/seed correctness (P1-3, P1-4), retry on account change (P1-7).
4. Resolve the macOS APS entitlement and the Developer ID profile (P1-9); regenerate the App Store
   profile with iCloud + Push (P0-4).
5. Build → run to create schema → **Deploy to Production** → archive → `-exportArchive` → assert
   entitlements (`aps-environment=production`, iCloud Production, no `get-task-allow`) → upload to
   TestFlight → two-device verification with the app killed between edits (P0-2).
6. Close the three doc residuals (P1-10): drop the `cp Docs/Montra.entitlements` step (or add
   `aps-environment` to the template), match the fallback/retry claims to the code, and update
   `Docs/iOS-AppStore-Review.md:305`. Then re-run
   `python3 Scripts/audit-feature-sync.py --require-dmg` and rebuild the DMG (the audit currently
   warns the image predates `AppRootView.swift`).

## Verdict

**NOT READY for TestFlight.** The code is close — entitlement/container/plist wiring is correct
and the model layer is genuinely CloudKit-safe — but the release is blocked by four things that
would each fail on their own: sync is enabled without consent while the UI promises local-only
storage (P0-1), the production schema is undeployed so TestFlight sync is silently dead behind a
green "Connected" badge (P0-2), the iOS build depends on an untracked `Info.plist` (P0-3), and no
distribution-signed build with the new APS entitlement has ever been produced (P0-4).

**Highest-value fixes, in order:**

1. **Consent + honest copy** (P0-1): default sync off, explicit enable, and delete every "your data
   stays on this device / enable iCloud later" claim that is no longer true.
2. **Ship the build artifacts correctly** (P0-3, P0-4): commit `Montra/Info.plist`; regenerate the
   App Store profile and prove a distribution-signed archive with `aps-environment=production` and
   no `get-task-allow`.
3. **Deploy the schema and stop lying about health** (P0-2, P1-2): Deploy to Production, then drive
   the badge from real CloudKit events with a last-synced timestamp instead of `accountStatus`.
4. **Fix multi-device data correctness** (P1-3, P1-4): either sync the period rule or stop syncing
   `Period`, and stop seeding defaults before the first iCloud import finishes.
5. **Make failure loud and recoverable** (P1-5, P1-1, P1-7): never boot memory silently, show one
   status everywhere including the sidebar, and re-check on foreground/account change.

## Author response (post-review)

Fixed after this review:

- **P0-1:** sync is opt-in and off by default; onboarding/About copy updated.
- **P0-3:** `Montra/Info.plist` is tracked.
- **P1-1:** the Mac sidebar observes `SyncService.isConnected`.
- **P1-2:** "Connected" is now "iCloud available" with an accent badge and no
  last-sync claim; `.syncing` is not connected.
- **P1-7:** foreground and `CKAccountChanged` refresh the status.
- **P1-8:** `IOSAppDelegate` registers for remote notifications.
- **P1-5 (partial):** failures are logged; `cloudInitFailed` is surfaced as
  unavailable. The in-memory last resort and a recovery screen remain open.
- **P1-10 (partial):** stale "sync off"/"two GETs" claims corrected.

Not fixed / still blocking TestFlight:

- **P0-2:** CloudKit Production schema deployment (user action).
- **P0-4:** App Store distribution profile + signed-entitlement assertion
  (user action).
- **P1-3:** period rule vs synced `Period` rows; KVS/split-schema decision.
- **P1-4:** seed-vs-first-import duplicate race.
- **P1-9:** macOS APS/profile in the `--distribute` path.
- **P2s:** last-sync event tracking, settings KVS, loud recovery UI, rollback.

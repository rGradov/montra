# Setting up iCloud

Montra has a CloudKit-backed store. Signed device/TestFlight builds use it;
the simulator and unsigned/ad-hoc builds deliberately stay local.

## Current implementation (November 15, 2026)

- Sync is **opt-in** (`montra.icloudSyncEnabled`, default `false`). The iCloud
  sheet has a **Sync with iCloud** toggle and says a relaunch is required.
- With the opt-in on, `ModelContainerFactory` opens
  `.private(SyncService.containerIdentifier)` when the build has the iCloud
  entitlement. It checks `SecTask` on macOS, uses `false` in the iOS simulator
  and `true` on iOS devices. If CloudKit cannot open, it tries the existing
  local store; if that also fails it currently falls back to memory (known
  P1 — make the failure loud before shipping).
- iOS builds carry `aps-environment` (`development` in Debug, `production` in
  Release) and `UIBackgroundModes = remote-notification` from `Montra/Info.plist`.
- `SyncService` checks `CKContainer.accountStatus`; `ICloudSheet` shows
  checking/iCloud available/unavailable/off and says that app settings and the
  period rule are not synced. Foregrounding or `CKAccountChanged` retries.
- The notarized Mac release uses the **Montra Developer ID** profile with
  `aps-environment = production`, iCloud container `iCloud.app.finance.montra`
  and the Production CloudKit environment. Build it with
  `MONTRA_PROVISIONING_PROFILE="Montra Developer ID" Scripts/make-dmg.sh <tag> --distribute`.
- Still required before TestFlight: App Store provisioning profile with iCloud
  + Push, CloudKit schema deployed to **production**, and a two-device check.
  Settings KVS is not implemented.

Follow these steps to finish the deployment.

## Existing setup

1. **CloudKit-compatible models.** Every attribute has a default, relationships
   are optional with declared inverses, and the models use no `@Attribute(.unique)`.
   `PlannedOperation.account` inverses `Account.plannedOperations` (cascade) and
   `PlannedOperation.category` inverses `Category.plannedOperations` (nullify).
   CloudKit refuses to open the store when any relationship has no inverse, and
   the app then stays on the local store. `-selftest` checks the schema.
2. **Single container factory.** `ModelContainerFactory` in
   `Montra/App/MontraApp.swift` creates the model container.
3. **Repository writes.** Sync hooks belong in `AccountRepository`,
   `OperationRepository`, `CategoryRepository`, and `PeriodService`.
4. **Status and UI.** `SyncService` exposes `CloudSyncState`. The sidebar shows
   that iCloud is disconnected and Settings includes an explanatory sheet.
5. **Entitlements template.** See `Docs/Montra.entitlements`. The local
   `Montra/Montra.entitlements` already targets `iCloud.app.finance.montra`.
6. **Separate settings store.** `SettingsStore` uses `UserDefaults`. To sync
   settings, switch it to `NSUbiquitousKeyValueStore` and call `synchronize()`.
7. **One universal App ID.** macOS, iPhone and iPad use the same bundle id
   `app.finance.montra`, so they share one iCloud container. Adding the iOS
   destination must not create a second container.

## Steps

1. In your Apple Developer account, go to **Certificates, Identifiers & Profiles**
   → **iCloud Containers** and create `iCloud.app.finance.montra`. If you use
   another domain, update `SyncService.containerIdentifier` and the entitlements.
2. Under **Signing & Capabilities** for the Montra target, add **iCloud** for
   **both** the macOS and iOS/iPadOS destinations. Enable CloudKit and select
   `iCloud.app.finance.montra`. Xcode can create `Montra.entitlements`, or you
   can copy the template and set the target's `CODE_SIGN_ENTITLEMENTS` to the
   copied file. Signing the iCloud entitlement requires a development team.
   For iOS, also enable **Push Notifications** when sync is turned on (CloudKit
   uses silent pushes to refresh the store) and add the `remote-notification`
   background mode. The port leaves sync disabled, so it ships without that
   background mode.

   Do **not** copy `Docs/Montra.entitlements` over
   `Montra/Montra-iOS.entitlements`: the iOS file is tracked and carries
   `aps-environment`. Configure the macOS and iOS entitlements separately in
   Xcode. The macOS template is local and does not include the iOS APS key.

3. `ModelContainerFactory` already selects
   `.private(SyncService.containerIdentifier)` for signed builds with the
   entitlement **and the opt-in on**. No further code edit is needed.

4. Run the app with the container enabled on a Mac and on an iPhone/iPad signed
   into the same Apple ID. SwiftData creates records in the development
   environment. Inspect them in **CloudKit Console → Database**, then deploy the
   schema to production before distributing the build.
5. `CloudKitProvider` already reports the account status and the sheet retries
   it when opened. It does not prove that the last record synced: treat
   "connected" as "iCloud account available".

6. Create a transaction on the Mac and check for it on the iPhone/iPad (and
   vice versa) using the same Apple ID. If it does not appear, verify that both devices use the
   same container and that you deployed the schema. Filter Console.app by
   `CloudKit` and `Montra`.

## Limitations

- CloudKit does not support unique constraints, and the models use none.
- Transfers and conflict merging have no custom sync handling. Concurrent
  edits follow SwiftData's last-write-wins behavior.
- Each device seeds demo data independently. Clear the demo data on one device
  when enabling sync. A new device can race the first CloudKit import and create
  duplicate starter categories/periods; this is a known P1 to fix before
  TestFlight (deterministic seed marker or wait for the first import).
- The period rule is local while `Period` rows sync; until the rule moves to
  KVS, two devices with different rules can hold overlapping/mixed periods and
  `regenerate` can delete/recreate the other device's rows. This is a known P1.
- If both the CloudKit store and the local store fail, the current code still
  falls back to an in-memory container; make this a visible recovery screen
  before shipping.
- Settings use `UserDefaults` and are **not** synced. Enabling key-value sync
  needs `NSUbiquitousKeyValueStore`, a KVS entitlement and a migration for
  existing per-device settings.
- Simulator and unsigned/ad-hoc builds are local by design; only a signed
  device, TestFlight or Mac build with the iCloud entitlement exercises
  CloudKit.

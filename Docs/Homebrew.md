# Installing Montra with Homebrew

Phase 1 installs Montra from a personal tap and updates it from the app.
A pull request to Homebrew/homebrew-cask is phase 2 and is not part of this
release.

## Phase 1

The cask token is `mori`. The installed bundle stays `Montra.app` with bundle
id `app.finance.montra`, so the CloudKit container `iCloud.app.finance.montra`
stays attached. Sparkle and `brew upgrade` replace that bundle. The ledger in
Application Support and the private CloudKit database stay where they are.

```bash
brew tap rGradov/tap
brew install --cask rGradov/tap/mori
brew upgrade --cask rGradov/tap/mori
```

Inside the app, a newer build shows **Update now** (Обновить сейчас) centered
at the bottom of the page, with a short gradient along that edge. The sidebar does not move. That button asks Sparkle to read `appcast.xml` and,
when the build number is newer, download the notarized DMG, replace
`/Applications/Montra.app`, and relaunch. The same action is in the
application menu. The app does not run `brew`.

The first time an app is already in `/Applications` from a dragged DMG,
`brew install` stops until that same bundle is adopted:

```bash
brew install --cask rGradov/tap/mori --adopt
```

`zap` runs only for `brew uninstall --zap`. It removes the local store and
preferences. It does not delete records in the private iCloud database.

Every image published to the tap or the appcast must be the Developer ID build
signed with the `Montra Developer ID` profile. An ad-hoc image is not an
update. `Scripts/make-dmg.sh <tag> --distribute` notarizes that image, checks
that Sparkle's nested binaries are Developer ID signed with a timestamp, and
prints the appcast `<item>` after stapling. The private EdDSA seed stays at
`~/.montra/sparkle-private-key` and is never committed. The public key is
`SUPublicEDKey` in `Montra/Info-macOS.plist`.

Sparkle compares `CFBundleVersion`. Homebrew compares the cask `version`.
Both move together: `MARKETING_VERSION` is the cask version and
`CURRENT_PROJECT_VERSION` is Sparkle's build number. The published asset name
is `Montra-<version>.dmg` on tag `v<version>`.

One-time tap setup, after the first notarized release exists:

1. Create a public repository `rGradov/homebrew-tap`.
2. Commit `packaging/homebrew/mori.rb` as `Casks/mori.rb`, with `version` and
   `sha256` taken from that release.
3. Add a `HOMEBREW_TAP_TOKEN` secret on `rGradov/montra` that can push to the
   tap. `.github/workflows/update-homebrew-tap.yml` updates the cask when a
   stable release is published.

The checked-in cask matches the notarized `Montra-1.2.11.dmg` release. Later releases update `version` and `sha256` through the workflow.

## Phase 2

Later, the same cask can be proposed to
[Homebrew/homebrew-cask](https://github.com/Homebrew/homebrew-cask). That
repository only accepts pull requests from maintainers' review; this repo
cannot push to it. Homebrew currently rejects a new cask when the project has
fewer than 75 stars or fewer than 30 forks or watchers. Until that review
lands, the commands above are the install path. After it lands, people can
use `brew install --cask mori` and `brew upgrade --cask mori` without tapping.

The phase 2 pull request adds `Casks/m/mori.rb` on a fork, then:

```bash
brew tap --force homebrew/cask
cd "$(brew --repository homebrew/cask)"
git checkout -b mori-cask origin/HEAD
```

Copy the cask, then from that checkout:

```bash
export HOMEBREW_NO_INSTALL_FROM_API=1
brew audit --cask --new mori
brew style --fix --cask mori
brew install --cask mori
brew uninstall --cask mori
brew lgtm --online
git commit -m "mori <version> (new cask)"
```

Open the pull request against `Homebrew/homebrew-cask`. Later versions are
bumped with `brew bump-cask-pr` or by BrewTestBot. Do not start this phase
from the phase 1 change.

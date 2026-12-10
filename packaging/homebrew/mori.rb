cask "mori" do
  version "1.2.9"
  # Later releases replace this checksum in .github/workflows/update-homebrew-tap.yml.
  sha256 "8fec04e8e7da04af96723b7ecb97b556f67c05ef574c3c781124339d02eb67c5"

  url "https://github.com/rGradov/montra/releases/download/v#{version}/Montra-#{version}.dmg"
  name "Montra"
  desc "Personal finance ledger with payday periods"
  homepage "https://github.com/rGradov/montra"

  auto_updates true
  depends_on macos: :sequoia

  app "Montra.app"

  uninstall quit: "app.finance.montra"

  zap trash: [
    "~/Library/Application Support/Montra",
    "~/Library/Application Support/Montra.store",
    "~/Library/Application Support/Montra.store-shm",
    "~/Library/Application Support/Montra.store-wal",
    "~/Library/Caches/app.finance.montra",
    "~/Library/HTTPStorages/app.finance.montra",
    "~/Library/Preferences/app.finance.montra.plist",
    "~/Library/Saved Application State/app.finance.montra.savedState",
  ]
end

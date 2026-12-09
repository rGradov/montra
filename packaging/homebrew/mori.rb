cask "mori" do
  version "1.2.5"
  # Later releases replace this checksum in .github/workflows/update-homebrew-tap.yml.
  sha256 "f9d2f17065a5196367d1e6039e45eef6cec9ee342dd2fad97c344d6efb9e3c2f"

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

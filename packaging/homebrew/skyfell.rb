# Homebrew cask template, filled at release: the Release workflow sets `version`
# and `sha256` (the SHA-256 of Skyfell-macOS.dmg as listed in SHA256SUMS) and
# attaches the filled skyfell.rb to the release. The zero placeholder below
# never matches a real download, so an unfilled cask fails closed.
cask "skyfell" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/PSNarayananmc/skyfell-ai/releases/download/v#{version}/Skyfell-macOS.dmg",
      verified: "github.com/PSNarayananmc/skyfell-ai/"
  name "Skyfell"
  desc "Open-source voice and screen agent that clicks and types in your apps"
  homepage "https://skyfell.run/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "Skyfell.app"

  zap trash: [
    "~/.config/skyfell",
    "~/.skyfell",
    "~/Library/Application Support/Skyfell",
    "~/Library/Logs/Skyfell",
    "~/Library/Preferences/ai.skyfell.app.plist",
  ]

  caveats <<~EOS
    Skyfell is not notarized yet. The first time you open it, macOS blocks it:
    open System Settings > Privacy & Security and click Open Anyway.
  EOS
end

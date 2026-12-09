cask "claritypad" do
  version "1.16.0"
  sha256 "10a62a29404c881923a0efd1c859e038bcb1e13052bbad92d1a92c5d766f59c6"

  url "https://github.com/Akifulutas/claritypad/releases/download/v#{version}/ClarityPad-v#{version}.zip"
  name "ClarityPad"
  desc "Lightning-fast native Markdown viewer and workspace"
  homepage "https://github.com/Akifulutas/claritypad"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura

  app "ClarityPad.app"

  zap trash: [
    "~/Library/Preferences/pl.falami.studio.ClarityPad.plist",
    "~/Library/Saved Application State/pl.falami.studio.ClarityPad.savedState",
  ]
end

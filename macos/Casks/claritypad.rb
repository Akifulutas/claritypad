cask "claritypad" do
  version "1.16.0"
  sha256 "56eed4d8f2ea3179f58cb5e273e7c693825c037ef90a575e80e5fe58d660a006"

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

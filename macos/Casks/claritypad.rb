cask "claritypad" do
  version "1.16.0"
  sha256 "b33734834e03eb474b702f80fb21fef503961b994774ca66dcb1af59fd6dca5a"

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

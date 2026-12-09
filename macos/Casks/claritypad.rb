cask "claritypad" do
  version "1.16.0"
  sha256 "68210c7b8917dcb8d0e7386f6ca5919cd8ba100234a89f4e596ad235c0f7ee95"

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

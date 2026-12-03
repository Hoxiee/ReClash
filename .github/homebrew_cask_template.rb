cask "rainclash" do
  version "VERSION"

  on_macos do
    arch arm: "arm64", intel: "amd64"

    sha256 arm:   "ARM_SHA256",
           intel: "AMD_SHA256"

    url "https://github.com/Hoxiee/RainClash/releases/download/v#{version}/RainClash-#{version}-macos-#{arch}.dmg"
  end

  name "RainClash"
  desc "Multi-platform proxy client based on ClashMeta"
  homepage "https://github.com/Hoxiee/RainClash"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on :macos

  app "RainClash.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-rd", "com.apple.quarantine", "{{appdir}}/RainClash.app"],
        writable_paths: ["RainClash.app"],
        writable_base:  :appdir
  end

  uninstall quit: "com.rainclash"

  zap trash: [
    "~/Library/Application Support/com.rainclash",
    "~/Library/Caches/com.rainclash",
    "~/Library/Preferences/com.rainclash.plist",
    "~/Library/Saved Application State/com.rainclash.savedState",
  ]
end

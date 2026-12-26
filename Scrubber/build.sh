#!/bin/zsh
# Usage: ./build.sh          builds Scrubber.app
#        ./build.sh test DIR builds a test copy in DIR that keeps its files in a test folder
set -euo pipefail
cd "${0:a:h}"
if [[ "${1:-}" == test ]]; then
  app="$2/ScrubberTest.app"; id=local.scrubber.menubar.test
  sources=(Sources/*.swift Tests/*.swift); flags=(-D TESTING)
else
  app="Scrubber.app"; id=local.scrubber.menubar
  sources=(Sources/*.swift); flags=(-O)
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
plutil -replace CFBundleIdentifier -string "$id" "$app/Contents/Info.plist"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" $flags $sources -o "$app/Contents/MacOS/Scrubber"
# Signing with a real certificate gives every build the same identity, so macOS keeps
# the Screen Recording permission. Without one, each build needs the permission again.
identity=-
if [[ "${1:-}" != test ]]; then
  found=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2; exit}')
  if [[ -n "$found" ]]; then identity=$found; else echo "No Apple Development certificate found; signing without one."; fi
fi
codesign --force --timestamp=none --sign "$identity" "$app"
echo "Built $app"

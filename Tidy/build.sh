#!/bin/zsh
# Usage: ./build.sh          builds Tidy.app
#        ./build.sh test DIR builds a test copy in DIR that only touches dummy folders
set -euo pipefail
cd "${0:a:h}"
if [[ "${1:-}" == test ]]; then
  app="$2/TidyTest.app"; id=local.tidy.menubar.test
  sources=(Sources/*.swift Tests/*.swift); flags=(-D TESTING)
else
  app="Tidy.app"; id=local.tidy.menubar
  sources=(Sources/*.swift); flags=(-O)
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
plutil -replace CFBundleIdentifier -string "$id" "$app/Contents/Info.plist"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" $flags $sources -o "$app/Contents/MacOS/Tidy"
codesign --force --sign - "$app"
echo "Built $app"

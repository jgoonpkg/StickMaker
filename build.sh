#!/bin/sh
# Builds StickMaker.app next to this script, signed for this Mac only.
set -eu
cd "$(dirname "$0")"
xcrun --find actool >/dev/null 2>&1 || {
  echo "StickMaker needs the full Xcode app. Install it, open it once, then run:" >&2
  echo "  sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 1
}
swift build -c release --product StickMaker
app=StickMaker.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun actool AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 27.0 --output-partial-info-plist .build/icon.plist --errors --warnings
cp Info.plist "$app/Contents/Info.plist"
cp "$(swift build -c release --show-bin-path)/StickMaker" "$app/Contents/MacOS/StickMaker"
codesign --force --sign - "$app"
# Makes Finder and the Dock pick up a changed icon.
touch "$app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
echo "Built $PWD/$app"

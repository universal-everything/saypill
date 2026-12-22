#!/bin/zsh
# Builds SayPill.app in this folder.  ./build.sh universal  also includes Intel Macs.  OUT=<folder>  puts it somewhere else.
# release.sh also sets SIGN (certificate), SIGN_FLAGS, and UPDATE_FEED and UPDATE_KEY: without those two the app never looks for updates.
set -e
cd "$(dirname "$0")"
swift build -c release --product SayPill
APP="${OUT:-.}/SayPill.app"; A="$APP/Contents"; mkdir -p "$A/MacOS" "$A/Resources"
if [[ "$1" == universal ]]; then
  swift build -c release --product SayPill --arch x86_64 --scratch-path .build-intel
  lipo -create .build/release/SayPill .build-intel/release/SayPill -output "$A/MacOS/SayPill"
else
  cp .build/release/SayPill "$A/MacOS/SayPill"
fi
cp Icon.icns "$A/Resources/"
# Sparkle installs updates. Its two XPC services are only for sandboxed apps.
F="$A/Frameworks/Sparkle.framework"; rm -rf "$A/Frameworks"; mkdir -p "$A/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$F"
rm -rf "$F/XPCServices" "$F/Versions/B/XPCServices"
otool -l "$A/MacOS/SayPill" | grep -q '@executable_path/../Frameworks' || install_name_tool -add_rpath @executable_path/../Frameworks "$A/MacOS/SayPill" 2>/dev/null
rm -rf "$A/Resources/Licenses"; mkdir -p "$A/Resources/Licenses"; cp Licenses/*.txt LICENSE.md NOTICE.md "$A/Resources/Licenses/"
cat > "$A/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SayPill</string><key>CFBundleIdentifier</key><string>io.universaleverything.saypill</string>
<key>CFBundleName</key><string>SayPill</string><key>CFBundleIconFile</key><string>Icon</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.3</string><key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>LSUIElement</key><true/>
<key>NSHumanReadableCopyright</key><string>© 2026 Universal Everything GmbH</string>
<key>NSMicrophoneUsageDescription</key><string>SayPill turns your speech into text on this Mac. Audio is never saved or sent anywhere.</string>
</dict></plist>
P
if [[ -n "$UPDATE_FEED" && -n "$UPDATE_KEY" ]]; then
  for entry in "SUFeedURL string $UPDATE_FEED" "SUPublicEDKey string $UPDATE_KEY" "SUEnableAutomaticChecks bool true" "SUVerifyUpdateBeforeExtraction bool true"; do
    /usr/libexec/PlistBuddy -c "Add :$entry" "$A/Info.plist"
  done
fi
# A stable certificate lets macOS remember the permissions after a rebuild.
ID=${SIGN:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
for part in "$F/Versions/B/Autoupdate" "$F/Versions/B/Updater.app" "$F"; do codesign --force ${=SIGN_FLAGS} --sign "${ID:--}" "$part"; done
codesign --force ${=SIGN_FLAGS} ${SIGN:+--entitlements} ${SIGN:+SayPill.entitlements} --sign "${ID:--}" "$APP"
echo "Built $APP"

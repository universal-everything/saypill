#!/bin/zsh
# Builds SayPill.app in this folder.  ./build.sh universal  also includes Intel Macs.  OUT=<folder>  puts it somewhere else.
# release.sh also sets SIGN (certificate), SIGN_FLAGS, and UPDATE_FEED and UPDATE_KEY: without those two the app never looks for updates.
set -e
INPUT_ID=io.universaleverything.inputmethod.saypill
cd "$(dirname "$0")"
swift build -c release --product SayPill
swift build -c release --product SayPillInput
APP="${OUT:-.}/SayPill.app"; A="$APP/Contents"; mkdir -p "$A/MacOS" "$A/Resources"
if [[ "$1" == universal ]]; then
  swift build -c release --product SayPill --arch x86_64 --scratch-path .build-intel
  swift build -c release --product SayPillInput --arch x86_64 --scratch-path .build-intel
fi
# Copies a finished program, or joins the ones for both kinds of Mac.
program() { if [[ -n "$UNIVERSAL" ]]; then lipo -create ".build/release/$1" ".build-intel/release/$1" -output "$2"; else cp ".build/release/$1" "$2"; fi }
[[ "$1" == universal ]] && UNIVERSAL=1
program SayPill "$A/MacOS/SayPill"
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
<key>CFBundleShortVersionString</key><string>0.2.5</string><key>CFBundleVersion</key><string>10</string>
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
# SayPill Input, the input source that types. SayPill copies it to ~/Library/Input Methods.
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$A/Info.plist"); BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$A/Info.plist")
I="$A/Helpers/SayPill Input.app"; rm -rf "$A/Helpers"; mkdir -p "$I/Contents/MacOS" "$I/Contents/Resources"
program SayPillInput "$I/Contents/MacOS/SayPillInput"; cp Icon.icns "$I/Contents/Resources/"
cat > "$I/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SayPillInput</string><key>CFBundleIdentifier</key><string>$INPUT_ID</string>
<key>CFBundleName</key><string>SayPill Input</string><key>CFBundleIconFile</key><string>Icon</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>LSUIElement</key><true/>
<key>NSHumanReadableCopyright</key><string>© 2026 Universal Everything GmbH</string>
<key>InputMethodConnectionName</key><string>${INPUT_ID}_Connection</string><key>InputMethodServerControllerClass</key><string>SayPillInputController</string>
<key>InputMethodType</key><string>palette</string><key>TISInputSourceID</key><string>$INPUT_ID</string><key>tsInputMethodIconFileKey</key><string>Icon.icns</string>
<key>SayPillID</key><string>io.universaleverything.saypill</string>
</dict></plist>
P
codesign --force ${=SIGN_FLAGS} --sign "${ID:--}" "$I"
codesign --force ${=SIGN_FLAGS} ${SIGN:+--entitlements} ${SIGN:+SayPill.entitlements} --sign "${ID:--}" "$APP"
echo "Built $APP"

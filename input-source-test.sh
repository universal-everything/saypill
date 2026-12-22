#!/bin/zsh
# Builds dist/SayPill Test.app: SayPill as an input source, which needs no access to other apps.
# It has its own ID, settings and history, and works only from ~/Library/Input Methods.
set -e
cd "$(dirname "$0")"
APP="dist/SayPill Test.app"; P="$APP/Contents/Info.plist"; NEW=io.universaleverything.inputmethod.saypilltest
rm -rf dist/input-source "$APP"; mkdir -p dist/input-source
OUT=dist/input-source ./build.sh
mv dist/input-source/SayPill.app "$APP"; rmdir dist/input-source
mv "$APP/Contents/MacOS/SayPill" "$APP/Contents/MacOS/SayPillTest"
for entry in "CFBundleExecutable SayPillTest" "CFBundleIdentifier $NEW" "CFBundleName SayPill Test"; do /usr/libexec/PlistBuddy -c "Set :$entry" "$P"; done
for entry in "InputMethodConnectionName string ${NEW}_Connection" "InputMethodServerControllerClass string SayPillInputController" "InputMethodType string palette" \
             "TISInputSourceID string $NEW" "tsInputMethodIconFileKey string Icon.icns"; do /usr/libexec/PlistBuddy -c "Add :$entry" "$P"; done
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${ID:--}" "$APP"
echo "Built $APP"

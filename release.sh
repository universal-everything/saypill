#!/bin/zsh
# Builds dist/SayPill.dmg for other Macs: signed by the publisher and, with  ./release.sh notarize , notarized by Apple.
# Before a release: raise both version numbers in build.sh and describe the changes in RELEASE_NOTES.md.
# After it: publish dist/SayPill.dmg on GitHub as v<version> first, then push docs/appcast.xml, which tells every SayPill about the update.
#
# Once per Mac:
#   xcrun notarytool store-credentials saypill --team-id GF84T788R2                  the login for Apple
#   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account saypill             the key that signs updates (keep a backup)
set -e
cd "$(dirname "$0")"
ID="Developer ID Application: Universal Everything GmbH (GF84T788R2)"
TOOLS=.build/artifacts/sparkle/Sparkle/bin
[[ -s update-key.pub ]] || { echo "update-key.pub is missing: it holds the public half of the update key." >&2; exit 1; }
export UPDATE_FEED=https://saypill.universaleverything.io/appcast.xml UPDATE_KEY="$(cat update-key.pub)"
rm -rf dist; mkdir -p dist/disk
OUT=dist/disk SIGN="$ID" SIGN_FLAGS="--options runtime --timestamp" ./build.sh universal
codesign --verify --strict --deep dist/disk/SayPill.app
VERSION=$(defaults read "$PWD/dist/disk/SayPill.app/Contents/Info" CFBundleShortVersionString)
BUILD=$(defaults read "$PWD/dist/disk/SayPill.app/Contents/Info" CFBundleVersion)
ln -s /Applications dist/disk/Applications
# macOS sometimes fails here for a moment, so try up to three times.
for TRY in 1 2 3; do
  hdiutil create -volname SayPill -srcfolder dist/disk -format UDZO -ov dist/SayPill.dmg && break
  [[ $TRY == 3 ]] && { echo "Could not create dist/SayPill.dmg." >&2; exit 1; }
  sleep 5
done
codesign --timestamp --sign "$ID" dist/SayPill.dmg
if [[ "$1" != notarize ]]; then echo "Not notarized yet: run ./release.sh notarize to send it to Apple."; exit; fi
xcrun notarytool submit dist/SayPill.dmg --keychain-profile saypill --wait
xcrun stapler staple dist/SayPill.dmg
spctl --assess --type open --context context:primary-signature --verbose dist/SayPill.dmg
./appcast.sh dist/SayPill.dmg "$VERSION" "$BUILD" "https://github.com/universal-everything/saypill/releases/download/v$VERSION/SayPill.dmg" > dist/appcast.xml
cp dist/appcast.xml docs/appcast.xml
echo "Built dist/SayPill.dmg $VERSION and docs/appcast.xml"

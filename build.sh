#!/bin/zsh
# Builds Nook.app into ~/Applications. The build cache lives outside synced folders.
# Release mode (GitHub Actions): RELEASE_VERSION=1.2 GITHUB_REPO=owner/repo ./build.sh
#   builds a universal app into dist/ and packs dist/Nook-<version>.dmg; installs nothing.
set -e
cd "$(dirname "$0")"
SCRATCH="$HOME/Library/Caches/NookBuild"
VERSION="${RELEASE_VERSION:-0.1}"

if [[ -n "$RELEASE_VERSION" ]]; then
  APP="$PWD/dist/Nook.app"
  rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  BINS=()
  for ARCH in arm64 x86_64; do
    swift build -c release --scratch-path "$SCRATCH" --triple $ARCH-apple-macosx14.0
    BINS+=("$(swift build -c release --scratch-path "$SCRATCH" --triple $ARCH-apple-macosx14.0 --show-bin-path)/Nook")
  done
  lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Nook"
else
  APP="$HOME/Applications/Nook.app"
  swift build -c release --scratch-path "$SCRATCH"
  pkill -x Nook 2>/dev/null || true
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$SCRATCH/release/Nook" "$APP/Contents/MacOS/Nook"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The Now Playing reader for other players: a library that /usr/bin/perl loads.
NP_ARCHS=(-arch arm64); [[ -n "$RELEASE_VERSION" ]] && NP_ARCHS=(-arch arm64 -arch x86_64)
clang -dynamiclib -fobjc-arc -O2 "${NP_ARCHS[@]}" -mmacosx-version-min=14.0 -framework Foundation -framework AppKit \
  NowPlaying/NowPlaying.m -o "$APP/Contents/Resources/NookNowPlaying.dylib"
cp NowPlaying/nowplaying.pl "$APP/Contents/Resources/nowplaying.pl"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Nook</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string></array>
  <key>CFBundleDisplayName</key><string>Nook</string>
  <key>CFBundleIdentifier</key><string>local.nook.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Nook</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NookLogDirectory</key><string>__LOGDIR__</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Nook reads what is playing in Spotify and Music and controls playback.</string>
</dict>
</plist>
PLIST
if [[ -n "$RELEASE_VERSION" ]]; then
  # A downloaded copy keeps its logs on its own Mac and checks GitHub for new versions.
  /usr/libexec/PlistBuddy -c "Delete :NookLogDirectory" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :GitHubRepo string ${GITHUB_REPO:-michaeldolejs/nook}" "$APP/Contents/Info.plist"
  codesign --force --sign - "$APP"
  STAGE=$(mktemp -d)
  cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Nook" -srcfolder "$STAGE" -ov -format UDZO "dist/Nook-$VERSION.dmg"
  rm -rf "$STAGE"
  echo "Done: dist/Nook-$VERSION.dmg"
  exit 0
fi
# Tells Nook where the project folder is (see ProjectFolder.swift); its own log stays in ~/Library/Logs/Nook.
/usr/libexec/PlistBuddy -c "Set :NookLogDirectory $PWD/logs" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Done: $APP"
# An "if", so a plain build still ends with success (launch.sh checks it).
if [[ "$1" == "run" ]]; then open "$APP"; fi

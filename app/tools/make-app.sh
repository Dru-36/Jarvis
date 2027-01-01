#!/bin/bash
# tools/make-app.sh [path]   builds Jarvis.app next to the app folder, or at another path to try it. Quit Jarvis first.
# macOS asks for the microphone again after every new build, because the signature is a local one.
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:-$(dirname "$app")/Jarvis.app}"
build="$app/Mac/.build"
if pgrep -f "$target/Contents/MacOS/Jarvis" >/dev/null; then echo "Jarvis is running. Quit it first." >&2; exit 1; fi

# The page runs only a script with the right fingerprint, so one that was changed by hand would stay dead.
page="$(mktemp)"; /usr/bin/python3 "$app/Display/build.py" "$page" >/dev/null
if ! cmp -s "$page" "$app/Display/display.html"; then rm -f "$page"; echo "display.html isn't what its sources make. Run Display/build.py" >&2; exit 1; fi
rm -f "$page"

swift build -j 4 --package-path "$app/Mac" -c release --product Jarvis
# His voice is its own program, built in our folder so that the Voice package stays untouched.
swift build -j 4 --package-path "$app/Voice" --scratch-path "$build/voicebox" -c release --product voicebox

swift build -j 4 --package-path "$app/Work" --scratch-path "$build/gate" -c release --product jarvis-gate

new="$build/Jarvis.app"
rm -rf "$new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Helpers" "$new/Contents/Resources"
cp "$build/release/Jarvis" "$new/Contents/MacOS/"
# Not in MacOS: there macOS names his temporary files after Jarvis, and voice.sb refuses them.
cp "$build/voicebox/release/voicebox" "$build/gate/release/jarvis-gate" "$new/Contents/Helpers/"
cp "$app/Display/display.html" "$app/Voice/voice.sb" "$app/../docs/security-tests/voice-files.json" "$new/Contents/Resources/"
cp -R "$app/../docs/security-tests/index-files" "$new/Contents/Resources/"
cp "$app/Vendor/FluidAudio/LICENSE" "$new/Contents/Resources/FluidAudio-LICENSE.txt"
cp -R "$app/Vendor/FluidAudio/ThirdPartyLicenses" "$new/Contents/Resources/"
# Cards of other apps he may control. They are the owner's own and not part of the project.
cards="${JARVIS_CARDS-$(git -C "$app" config --get jarvis.cards || true)}"
if [ -n "$cards" ] && ls "$cards"/*.json >/dev/null 2>&1; then mkdir "$new/Contents/Resources/apps"; cp "$cards"/*.json "$new/Contents/Resources/apps/"; fi
cat > "$new/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.jarvis</string>
  <key>CFBundleName</key><string>Jarvis</string>
  <key>CFBundleExecutable</key><string>Jarvis</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Jarvis waits for “Hey Jarvis” and then listens to your question. Everything stays on this Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Jarvis plays, pauses and changes your music when you ask him to.</string>
</dict>
</plist>
PLIST
plutil -lint -s "$new/Contents/Info.plist"
codesign --force --sign - --identifier local.jarvis.voicebox "$new/Contents/Helpers/voicebox"
codesign --force --sign - --identifier local.jarvis.gate "$new/Contents/Helpers/jarvis-gate"
codesign --force --sign - --identifier local.jarvis "$new"
codesign --verify --strict --deep "$new"
rm -rf "$target"
mv "$new" "$target"
echo "$target"

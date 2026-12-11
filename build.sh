#!/bin/zsh
# Builds "Voice Typing.app" into ./build. Needs only Apple's command line tools
# (run `xcode-select --install` once if `swiftc` is missing). Full Xcode is not needed.
#
#   ./build.sh                 build for this Mac
#   UNIVERSAL=1 ./build.sh     build for both Apple Silicon and Intel Macs
#   SIGN_IDENTITY="My Cert" ./build.sh
#                              sign with a certificate from your Keychain instead of
#                              ad-hoc, so macOS keeps the app's permissions across rebuilds
set -euo pipefail
cd "${0:A:h}"

VERSION="1.0.0"
APP_NAME="Voice Typing"
EXECUTABLE="VoiceTyping"
BUNDLE_ID="io.github.wakeupjeff-ai.voice-typing"
MIN_MACOS="14.0"

APP="build/$APP_NAME.app"
BIN="$APP/Contents/MacOS/$EXECUTABLE"
SOURCES=(Sources/VoiceTyping/**/*.swift)

if ! command -v swiftc >/dev/null; then
  echo "swiftc not found. Run this once, then try again:  xcode-select --install" >&2
  exit 1
fi

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

compile() {  # compile <arch> <output>
  swiftc -O -module-name "$EXECUTABLE" -target "$1-apple-macos$MIN_MACOS" \
    -file-prefix-map "$PWD=." $SOURCES -o "$2"
}

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  compile arm64 build/arm64
  compile x86_64 build/x86_64
  lipo -create build/arm64 build/x86_64 -output "$BIN"
  rm build/arm64 build/x86_64
else
  compile "$(uname -m)" "$BIN"
fi

# Icon and the two languages of the microphone permission text.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key><string>Voice Typing records your voice only while you hold the dictation shortcut, then sends that recording to OpenAI to turn it into text.</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

# Ad-hoc signature by default: enough to run on the Mac that built it.
# There is no Apple Developer ID behind this project.
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier "$BUNDLE_ID" "$APP"
echo "Built: $APP"

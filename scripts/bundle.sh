#!/usr/bin/env bash
# Builds build/Saltty.app. With --install, copies it to ~/Applications so Spotlight finds it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
bin="$(swift build -c release --show-bin-path)/Saltty"

app=build/Saltty.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Saltty"
cp -R vendor/ghostty/zig-out/share/ghostty vendor/ghostty/zig-out/share/terminfo "$app/Contents/Resources/"
cp Sources/Saltty/Resources/theme "$app/Contents/Resources/theme"

iconset=build/AppIcon.iconset
rm -rf "$iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

cat >"$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Saltty</string>
  <key>CFBundleIdentifier</key><string>com.thevahidal.saltty</string>
  <key>CFBundleName</key><string>Saltty</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>$(git rev-list --count HEAD)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Programs running in the terminal, such as Claude Code voice mode, use the microphone.</string>
  <!-- The browser pane loads plain http, such as *.localhost dev servers. -->
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict>
</plist>
EOF

codesign --force --sign - "$app"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/Saltty.app
  cp -R "$app" ~/Applications/
  echo "Installed ~/Applications/Saltty.app"
else
  echo "Built $app"
fi

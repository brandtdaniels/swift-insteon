#!/bin/sh
# Builds the Mac app and puts it in Insteon.app, signed for this Mac only.
# Usage: Scripts/package-mac-app.sh [OUTPUT-DIRECTORY]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/.build/mac-app"}
app="$output/Insteon.app"

# The versions Package.resolved names, so that what is packaged is what was reviewed.
build() {
  swift build -c release --force-resolved-versions --package-path "$root/Apps/InsteonApp" "$@"
}

build --product InsteonAppHost
binaries=$(build --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binaries/InsteonAppHost" "$app/Contents/MacOS/Insteon"
# A package's resources, such as the device catalog, sit beside the program.
for bundle in "$binaries"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$app/Contents/Resources/"
done
if [ ! -d "$app/Contents/Resources/swift-insteon_InsteonDeviceCatalog.bundle" ]; then
  echo "The device catalog's bundle wasn't built beside the program." >&2
  exit 1
fi

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>Insteon</string>
  <key>CFBundleIdentifier</key>
  <string>com.github.brandtdaniels.insteon</string>
  <key>CFBundleName</key>
  <string>Insteon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Insteon reaches your service on the local network.</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST

plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"

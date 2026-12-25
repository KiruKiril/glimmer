#!/bin/zsh
# Builds build/Glimmer.app and build/Glimmer.dmg. "test" only runs the tests, "snapshot" redraws docs/glimmer.png.
set -e
cd "$(dirname "$0")"
unset SDKROOT
mkdir -p build
SWIFTC=(xcrun --sdk macosx swiftc -swift-version 5)
MIN=14.0
if [[ "$1" == test ]]; then
  # Compile both test programs at the same time.
  $SWIFTC -target arm64-apple-macos$MIN Sources/Core.swift Tests/main.swift -o build/tests & core=$!
  $SWIFTC -target arm64-apple-macos$MIN Sources/{Core,Bridge,HotKey,Model}.swift Tests/bridge/main.swift -o build/bridge-tests
  wait $core
  build/tests
  tmp=$(mktemp -d)
  python3 Tests/bridge/fake_bridge.py $tmp & fake=$!
  trap 'kill $fake; rm -rf $tmp' EXIT
  for i in {1..50}; do [[ -f $tmp/port ]] && break; sleep 0.1; done
  build/bridge-tests $tmp
  exit
fi
if [[ "$1" == snapshot ]]; then
  $SWIFTC -target arm64-apple-macos$MIN Sources/{Core,Bridge,HotKey,Model,Views}.swift Tools/snapshot/main.swift -o build/snapshot
  build/snapshot Tests/demo.json docs/glimmer.png
  exit
fi
APP=build/Glimmer.app
rm -rf $APP build/AppIcon.iconset
mkdir -p $APP/Contents/{MacOS,Resources} build/AppIcon.iconset
$SWIFTC Tools/icon.swift -o build/icon && build/icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o $APP/Contents/Resources/AppIcon.icns
pids=()
for arch in arm64 x86_64; do
  $SWIFTC -O -parse-as-library -target $arch-apple-macos$MIN Sources/*.swift -o build/Glimmer-$arch & pids+=($!)
done
for pid in $pids; do wait $pid; done
lipo -create build/Glimmer-{arm64,x86_64} -output $APP/Contents/MacOS/Glimmer
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.glimmer</string>
<key>CFBundleName</key><string>Glimmer</string>
<key>CFBundleExecutable</key><string>Glimmer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleVersion</key><string>3</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Glimmer finds your Hue Bridge on the local network and controls your lights through it.</string>
<key>NSBonjourServices</key><array><string>_hue._tcp</string></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - $APP

rm -rf build/dmg build/Glimmer.dmg
mkdir build/dmg
ditto $APP build/dmg/Glimmer.app
ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname Glimmer -srcfolder build/dmg -format UDZO build/Glimmer.dmg
rm -rf build/dmg build/icon build/AppIcon.iconset build/Glimmer-{arm64,x86_64}
echo "Done: $APP and build/Glimmer.dmg"

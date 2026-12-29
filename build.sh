#!/bin/sh
# Compile Démarrage.app dans ce dossier, pour Mac Intel et Apple Silicon.
set -e
cd "$(dirname "$0")"
APP=Démarrage.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN=$(mktemp -d)
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $ARCH-apple-macosx14.0 main.swift modele.swift impact.swift temperature.swift -o "$BIN/$ARCH"
done
lipo -create "$BIN/arm64" "$BIN/x86_64" -output "$APP/Contents/MacOS/Demarrage"
rm -r "$BIN"
if [ ! -f "$APP/Contents/Resources/Icone.icns" ]; then
  TMP=$(mktemp -d)
  mkdir "$TMP/Icone.iconset"
  swift outils/icone.swift "$TMP/Icone.iconset"
  iconutil -c icns "$TMP/Icone.iconset" -o "$APP/Contents/Resources/Icone.icns"
  rm -r "$TMP"
fi
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.demarrage</string>
<key>CFBundleName</key><string>Démarrage</string>
<key>CFBundleExecutable</key><string>Demarrage</string>
<key>CFBundleIconFile</key><string>Icone</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleDevelopmentRegion</key><string>fr</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppleEventsUsageDescription</key><string>Démarrage passe par System Events pour lire et modifier la liste des apps ouvertes avec ta session.</string>
</dict></plist>
P
codesign --force --sign - "$APP"

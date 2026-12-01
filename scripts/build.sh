#!/usr/bin/env bash
# Builds build/MarkView.app: universal (arm64 + x86_64), with the Quick Look
# extension in Contents/PlugIns and the `mdv` script in Contents/Resources.
# Ad-hoc signed — fine for this Mac; see README for sharing with others.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(arm64 x86_64)
MIN_OS=15.0

# --- App (SwiftPM) ---
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MarkView"

# --- Quick Look extension (swiftc: app extensions need the _NSExtensionMain entry point) ---
QL_OBJ=build/ql
mkdir -p "$QL_OBJ"
for arch in "${ARCHS[@]}"; do
  swiftc -O -swift-version 5 -parse-as-library -application-extension \
    -module-name MarkViewQL -target "$arch-apple-macos$MIN_OS" \
    Sources/MarkViewQL/*.swift Sources/Shared/*.swift \
    -framework Quartz -framework WebKit \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$QL_OBJ/MarkViewQL-$arch"
done
lipo -create "$QL_OBJ"/MarkViewQL-* -output "$QL_OBJ/MarkViewQL"

# --- Assemble ---
APP=build/MarkView.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MarkView"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/web "$APP/Contents/Resources/web"
cp bin/mdv "$APP/Contents/Resources/mdv"
chmod +x "$APP/Contents/Resources/mdv"

if [ ! -f build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

APPEX="$APP/Contents/PlugIns/MarkViewQL.appex"
mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
cp "$QL_OBJ/MarkViewQL" "$APPEX/Contents/MacOS/MarkViewQL"
cp Resources/QuickLook/Info.plist "$APPEX/Contents/Info.plist"
# KaTeX and Mermaid are loaded from the app's copy (see PreviewPage.vendorURL).
rsync -a --exclude 'vendor/katex/' --exclude 'vendor/mermaid.min.js' Resources/web/ "$APPEX/Contents/Resources/web/"

# --- Sign (inside-out) ---
codesign --force --sign - --timestamp=none \
  --entitlements Resources/QuickLook/MarkViewQL.entitlements "$APPEX" >/dev/null
codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "Built $APP ($(du -sh "$APP" | cut -f1), $(lipo -archs "$APP/Contents/MacOS/MarkView"))"

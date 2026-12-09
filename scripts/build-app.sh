#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MODE="${1:-all}"
APP_VERSION="${APP_VERSION:-1.0.0}"
APP_BUILD="${APP_BUILD:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
APP="$ROOT/dist/JavaCom.app"

if [ "$MODE" != "--dmg-only" ]; then
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

TMPDIR="${TMPDIR:-/tmp}" CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-cache}" swift build -c release --disable-sandbox
cp .build/release/JavaRun "$APP/Contents/MacOS/JavaRun"

ICONSET="$ROOT/.build/AppIcon.iconset"
ICON_SOURCE="$ROOT/Resources/AppIcon.png"
mkdir -p "$ICONSET"
for SIZE in 16 32 128 256 512; do
  sips -s format png -z "$SIZE" "$SIZE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
  DOUBLE=$((SIZE * 2))
  sips -s format png -z "$DOUBLE" "$DOUBLE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"

if [ -d "$ROOT/Resources/jdk/Contents/Home" ]; then
  echo "Bundling JDK from Resources/jdk/Contents/Home..."
  ditto "$ROOT/Resources/jdk/Contents/Home" "$APP/Contents/Resources/jdk"
  rm -f "$APP/Contents/Resources/jdk/lib/src.zip"
  rm -rf "$APP/Contents/Resources/jdk/man"
elif [ -d "$ROOT/Resources/jdk" ]; then
  echo "Bundling JDK from Resources/jdk..."
  ditto "$ROOT/Resources/jdk" "$APP/Contents/Resources/jdk"
  rm -f "$APP/Contents/Resources/jdk/lib/src.zip"
  rm -rf "$APP/Contents/Resources/jdk/man"
else
  echo "Warning: Resources/jdk not found; JavaCom.app will look for a system JDK."
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>JavaRun</string>
  <key>CFBundleIdentifier</key><string>com.javarun.offline</string>
  <key>CFBundleName</key><string>JavaCom</string>
  <key>CFBundleDisplayName</key><string>JavaCom</string>
  <key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
  <key>CFBundleVersion</key><string>${APP_BUILD}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST

xattr -cr "$APP" 2>/dev/null || true
if [ -n "$SIGN_IDENTITY" ]; then
  ENTITLEMENTS="$ROOT/scripts/entitlements.plist"
  if [ -d "$APP/Contents/Resources/jdk" ]; then
    find "$APP/Contents/Resources/jdk" -type f \( -name "*.dylib" -o -perm -111 \) -print0 | while IFS= read -r -d '' bin; do
      if file "$bin" | grep -q "Mach-O"; then
        codesign --force --options runtime --entitlements "$ENTITLEMENTS" --timestamp --sign "$SIGN_IDENTITY" "$bin"
      fi
    done
  fi
  codesign --force --options runtime --entitlements "$ENTITLEMENTS" --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP (version $APP_VERSION ($APP_BUILD))"
fi

if [ "$MODE" = "--app-only" ]; then
  exit 0
fi

DMG="$ROOT/dist/JavaCom.dmg"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/java-run-dmg.XXXXXX")"
MOUNT="$WORK/mount"
mkdir -p "$MOUNT"
trap 'hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

APP_MB=$(du -sm "$APP" | awk '{print $1}')
DMG_MB=$((APP_MB + 96))
RW_IMAGE="$WORK/JavaCom-rw.dmg"
hdiutil create -size "${DMG_MB}m" -fs HFS+ -volname "JavaCom" -type UDIF -layout SPUD "$RW_IMAGE" >/dev/null
hdiutil attach -readwrite -noverify -noautoopen -mountpoint "$MOUNT" "$RW_IMAGE" >/dev/null
mkdir -p "$MOUNT/.background"
ditto "$APP" "$MOUNT/JavaCom.app"
cp "$ROOT/Resources/DMGBackground.png" "$MOUNT/.background/DMGBackground.png"
ln -s /Applications "$MOUNT/Applications"

osascript - "$MOUNT" <<'APPLESCRIPT' || true
on run argv
  set mountPath to item 1 of argv
  tell application "Finder"
    tell disk "JavaCom"
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set bounds of container window to {80, 60, 980, 960}
      set viewOptions to icon view options of container window
      set arrangement of viewOptions to not arranged
      set icon size of viewOptions to 96
      set background picture of viewOptions to POSIX file (mountPath & "/.background/DMGBackground.png")
      update without registering applications
      delay 2
      close
      open
      update without registering applications
    end tell
  end tell
end run
APPLESCRIPT

hdiutil detach "$MOUNT" -quiet
trap 'rm -rf "$WORK"' EXIT
hdiutil convert "$RW_IMAGE" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG" >/dev/null
if [ -n "$SIGN_IDENTITY" ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  if [ -n "$NOTARY_PROFILE" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi
echo "Created $DMG"

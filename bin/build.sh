#!/bin/bash
# Сборка программы на DStudioKit:  bin/build.sh <программа> [--universal] [--out <папка>]
#   <программа> — папка в DStudioApps (id из REGISTRY.json: screenshot, no-sleep, kit-demo…), в ней app.conf и Sources/*.swift.
#   --universal — arm64 + x86_64 (для выпуска); без него — только архитектура этого Mac (быстро).
#   Подпись: SIGN_ID=<sha1|имя> или автоматически: Developer ID Application → Apple Development → ad-hoc.
# Результат: build/<программа>/<APP_NAME>.app
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROG="${1:?Укажите программу: bin/build.sh screenshot}"; shift || true
UNIVERSAL=0; OUT=""
while [ $# -gt 0 ]; do case "$1" in --universal) UNIVERSAL=1;; --out) OUT="$2"; shift;; esac; shift; done
DIR="$ROOT/$PROG"
[ -f "$DIR/app.conf" ] || { echo "Нет $DIR/app.conf"; exit 1; }
# shellcheck disable=SC1091
source "$DIR/app.conf"
: "${APP_NAME:?}" "${BUNDLE_ID:?}" "${EXEC:?}" "${VERSION:?}"
BUILD="${BUILD:-1}"; MIN_OS="${MIN_OS:-14.0}"; FRAMEWORKS="${FRAMEWORKS:-AppKit SwiftUI}"
OUT="${OUT:-$ROOT/build/$PROG}"
APP="$OUT/$APP_NAME.app"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# PREBUILD (app.conf) — подготовить свои части до компиляции (например, собрать вспомогательную программу)
[ -n "${PREBUILD:-}" ] && (cd "$DIR" && bash -c "$PREBUILD")
ARCHS="$(uname -m)"; [ "$UNIVERSAL" = 1 ] && ARCHS="arm64 x86_64"
FW=(); for f in $FRAMEWORKS; do FW+=(-framework "$f"); done
# мост к C (необязательно): <программа>/Sources/Bridging.h — например, движок, подгружаемый через dlopen (dictation)
[ -f "$DIR/Sources/Bridging.h" ] && FW+=(-import-objc-header "$DIR/Sources/Bridging.h")
BINS=()
for A in $ARCHS; do
  echo "· компиляция $PROG ($A)"
  swiftc -O -swift-version 5 -parse-as-library -module-name "$EXEC" -target "$A-apple-macos$MIN_OS" \
    "$ROOT"/DStudioKit/Sources/*.swift "$DIR"/Sources/*.swift "${FW[@]}" -o "$TMP/$EXEC-$A"
  BINS+=("$TMP/$EXEC-$A")
done
if [ "${#BINS[@]}" -gt 1 ]; then lipo -create "${BINS[@]}" -output "$TMP/$EXEC"; else mv "${BINS[0]}" "$TMP/$EXEC"; fi

rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$TMP/$EXEC" "$APP/Contents/MacOS/$EXEC"

# значок: программа сама рисует его (знак DStudio + свой символ)
"$APP/Contents/MacOS/$EXEC" --render-icon "$TMP/icon.png"
IS="$TMP/AppIcon.iconset"; mkdir -p "$IS"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$IS/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$IS/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$IS" -o "$APP/Contents/Resources/AppIcon.icns"
[ -d "$DIR/Resources" ] && cp -R "$DIR/Resources/." "$APP/Contents/Resources/"

{
cat <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>CFBundleName</key><string>$APP_NAME</string>
 <key>CFBundleDisplayName</key><string>$APP_NAME</string>
 <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
 <key>CFBundleExecutable</key><string>$EXEC</string>
 <key>CFBundleIconFile</key><string>AppIcon</string>
 <key>CFBundlePackageType</key><string>APPL</string>
 <key>CFBundleShortVersionString</key><string>$VERSION</string>
 <key>CFBundleVersion</key><string>$BUILD</string>
 <key>CFBundleDevelopmentRegion</key><string>en</string>
 <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
 <key>LSApplicationCategoryType</key><string>${CATEGORY:-public.app-category.utilities}</string>
 <key>NSHighResolutionCapable</key><true/>
 <key>NSHumanReadableCopyright</key><string>© $(date +%Y) DStudio · dstudio.com.ua</string>
PL
[ "${MENU_BAR:-0}" = 1 ] && echo ' <key>LSUIElement</key><true/>'
# откуда узнавать о новой версии — по очереди: GitHub releases/latest (не зависит от нашего сайта), затем FEED (сайт)
if [ -n "${REPO:-}" ] || [ -n "${FEED:-}" ]; then
  echo ' <key>DSUpdateFeeds</key><array>'
  [ -n "${REPO:-}" ] && echo "  <string>https://github.com/dstudiolabs/$REPO/releases/latest/download/latest.json</string>"
  [ -n "${FEED:-}" ] && echo "  <string>$FEED</string>"
  echo ' </array>'
fi
# название в Finder и описания разрешений — из словарей (InfoPlist.strings на каждом языке, см. tools/strings.py)
echo ' <key>LSHasLocalizedDisplayName</key><true/>'
echo '</dict></plist>'
} > "$APP/Contents/Info.plist"
# языки: словари DStudioKit/i18n + <программа>/i18n → <код>.lproj (сборка падает, если что-то не переведено)
python3 "$ROOT/tools/strings.py" "$DIR" "$APP/Contents/Resources" "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

# подпись: hardened runtime + entitlements программы
ENT="$DIR/entitlements.plist"
[ -f "$ENT" ] || ENT="$ROOT/DStudioKit/entitlements-base.plist"
if [ -z "${SIGN_ID:-}" ]; then
  SIGN_ID=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
  [ -z "$SIGN_ID" ] && SIGN_ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
  [ -z "$SIGN_ID" ] && SIGN_ID="-"
fi
TS=""; case "$SIGN_ID" in *"Developer ID"*) TS="--timestamp";; esac
# HELPERS (app.conf) — вспомогательные исполняемые файлы программы → Contents/MacOS, подписываются отдельно (до бандла)
for H in ${HELPERS:-}; do
  [ -x "$DIR/$H" ] || { echo "Нет $DIR/$H (HELPERS в app.conf)"; exit 1; }
  cp "$DIR/$H" "$APP/Contents/MacOS/"
  codesign --force --options runtime $TS --sign "$SIGN_ID" "$APP/Contents/MacOS/$(basename "$H")" 2>&1 | grep -v "replacing existing signature" || true
done
codesign --force --options runtime $TS --entitlements "$ENT" --sign "$SIGN_ID" "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP"
echo "Собрано: $APP  [$(lipo -archs "$APP/Contents/MacOS/$EXEC")]  подпись: $SIGN_ID"

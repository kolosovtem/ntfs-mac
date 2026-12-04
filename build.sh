#!/bin/bash
# Сборка и установка приложения «NTFS для Mac».
# Нужны только Command Line Tools: xcode-select --install
# Движок (fuse-t, ntfs-3g, помощник) ставит install.sh.
set -e
cd "$(dirname "$0")"

APP_NAME="NTFS для Mac"
BIN="NTFSForMac"
BUILD="build"
APP="$BUILD/$APP_NAME.app"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Нет компилятора Swift. Установите инструменты командой: xcode-select --install"
  exit 1
fi

echo "Компиляция..."
rm -rf "$BUILD"; mkdir -p "$BUILD"
FLAGS=(-O -parse-as-library -swift-version 5
       -framework AppKit -framework DiskArbitration -framework ServiceManagement -framework UserNotifications)
ARCH="$(uname -m)"
swiftc "${FLAGS[@]}" -target "${ARCH}-apple-macos13.0" main.swift -o "$BUILD/$BIN"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$BIN" "$APP/Contents/MacOS/$BIN"
cp Info.plist "$APP/Contents/Info.plist"

if [ -f icon-1024.png ]; then
  ICONSET="$BUILD/AppIcon.iconset"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2)); sips -z $d $d icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -x "$BIN" 2>/dev/null || true
for i in $(seq 1 20); do pgrep -x "$BIN" >/dev/null || break; sleep 0.3; done
pkill -9 -x "$BIN" 2>/dev/null || true
rm -rf "$DEST/$APP_NAME.app"
cp -R "$APP" "$DEST/"
xattr -dr com.apple.quarantine "$DEST/$APP_NAME.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$APP_NAME.app" >/dev/null 2>&1 || true
sleep 1
STARTED=0
for i in 1 2 3; do
  if open "$DEST/$APP_NAME.app" 2>/dev/null; then STARTED=1; break; fi
  sleep 2
done
if [ "$STARTED" = 0 ]; then
  nohup "$DEST/$APP_NAME.app/Contents/MacOS/$BIN" >/dev/null 2>&1 &
fi
echo "Приложение: $DEST/$APP_NAME.app"

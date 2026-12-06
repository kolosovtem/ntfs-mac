#!/bin/bash
# NTFS для Mac - установка и обновление одной командой:
#   curl -fsSL https://raw.githubusercontent.com/kolosovtem/ntfs-mac/main/install.sh | bash
#
# Что ставится:
#   1. fuse-t 1.2.6 - официальный подписанный установщик Apple Developer ID (github.com/macos-fuse-t/fuse-t)
#   2. ntfs-3g 2026.7.7 - собирается из официального исходного кода Tuxera прямо на вашем Mac
#   3. служебный помощник и приложение «NTFS для Mac» в строке меню
# Контрольные суммы файлов проверяются. Gatekeeper и защита macOS не отключаются.

set -euo pipefail

# запуск из скачанной папки: bash install.sh
SELF="${BASH_SOURCE[0]:-}"

main() {

REPO="kolosovtem/ntfs-mac"
BRANCH="main"
BASE="/Library/Application Support/ntfs-mac"

FUSET_VER="1.2.6"
FUSET_URL="https://github.com/macos-fuse-t/fuse-t/releases/download/${FUSET_VER}/fuse-t-macos-installer-${FUSET_VER}.pkg"
FUSET_SHA="fcfd95e4c09fb1f90efa134ef9b328b5757c59b43d6c7c23384a6a7001db4eb3"

NTFS_VER="2026.7.7"
NTFS_URL="https://tuxera.com/opensource/ntfs-3g_ntfsprogs-${NTFS_VER}.tgz"
NTFS_SHA="d67b769025d32860549d35c2147e45024d172f81c540d750390ce3602c059dab"

# Язык: NTFS_MAC_LANG=ru|en, иначе как в системе / Language: NTFS_MAC_LANG=ru|en, otherwise system
RU=0
case "${NTFS_MAC_LANG:-}" in
  ru) RU=1 ;;
  en) RU=0 ;;
  *) case "$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p)" in *ru*) RU=1 ;; esac ;;
esac
t() { if [ "$RU" = 1 ]; then printf '%s' "$1"; else printf '%s' "$2"; fi; }

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
die()  { printf '\n\033[31m%s: %s\033[0m\n' "$(t 'Ошибка' 'Error')" "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "$(t "это установщик для macOS" "this installer is for macOS")"
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MAJOR" -ge 13 ] || die "$(t "нужна macOS 13 Ventura или новее" "macOS 13 Ventura or newer is required")"
[ "$(id -u)" != "0" ] || die "$(t "запускайте команду без sudo, пароль спрошу сам" "run without sudo, the password will be requested")"

echo "$(t "NTFS для Mac - бесплатная запись на флешки и диски NTFS" "NTFS for Mac - free writing to NTFS flash drives and disks")"
echo "$(t "Реклама: Агентство Добрых Дел - https://dobroe.agency/" "Ad: Dobroe Agency - https://dobroe.agency/")"

# --- Инструменты разработчика Apple (компилятор) ---
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swiftc >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
  say "$(t "Нужны «Инструменты командной строки» Apple. Открываю установщик..." "Apple Command Line Tools are required. Opening the installer...")"
  xcode-select --install >/dev/null 2>&1 || true
  echo "$(t "Нажмите «Установить» в появившемся окне, дождитесь конца и запустите эту команду ещё раз." "Click Install in the window, wait until it finishes and run this command again.")"
  exit 1
fi

say "$(t "Понадобится пароль администратора Mac (символы при вводе не видны - это нормально)." "Your Mac administrator password is needed (characters are not shown while typing - this is normal).")"
sudo -v < /dev/tty || die "$(t "без пароля администратора установить не получится" "installation requires the administrator password")"
# держим sudo активным, пока идёт установка
( while true; do sudo -n true 2>/dev/null; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
KEEP=$!
disown "$KEEP" 2>/dev/null || true

TMP="$(mktemp -d /tmp/ntfs-mac.XXXXXX)"
cleanup() { kill "$KEEP" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

sha_ok() { [ "$(shasum -a 256 "$1" | awk '{print $1}')" = "$2" ]; }

# --- 1. Код приложения ---
if [ -n "$SELF" ] && [ -f "$SELF" ] && [ -f "$(dirname "$SELF")/main.swift" ]; then
  say "1/5 $(t "Беру код из папки" "Using code from") $(dirname "$SELF")"
  SRC="$(cd "$(dirname "$SELF")" && pwd)"
else
  say "1/5 $(t "Скачиваю NTFS для Mac..." "Downloading NTFS for Mac...")"
  curl -fsSL "https://codeload.github.com/${REPO}/zip/refs/heads/${BRANCH}" -o "$TMP/src.zip"
  unzip -q "$TMP/src.zip" -d "$TMP"
  SRC="$TMP/ntfs-mac-${BRANCH}"
fi
[ -f "$SRC/main.swift" ] || die "$(t "архив скачался не полностью, повторите команду" "download was incomplete, run the command again")"

# --- 2. fuse-t ---
if [ -e /usr/local/lib/libfuse-t.dylib ] && [ -d "/Library/Application Support/fuse-t" ]; then
  say "2/5 $(t "fuse-t уже установлен" "fuse-t is already installed")"
else
  say "2/5 $(t "Устанавливаю" "Installing") fuse-t ${FUSET_VER} $(t "(без драйвера ядра)..." "(no kernel extension)...")"
  if [ -d "/Library/Application Support/fuse-t" ]; then
    die "$(t "найдена неполная установка fuse-t. Удалите её и запустите команду снова:" "an incomplete fuse-t installation was found. Remove it and run the command again:") sudo \"/Library/Application Support/fuse-t/uninstall.sh\""
  fi
  curl -fL --progress-bar "$FUSET_URL" -o "$TMP/fuse-t.pkg"
  sha_ok "$TMP/fuse-t.pkg" "$FUSET_SHA" || die "$(t "контрольная сумма fuse-t не совпала, установка остановлена" "fuse-t checksum mismatch, installation stopped")"
  SIG="$(pkgutil --check-signature "$TMP/fuse-t.pkg" 2>&1 || true)"
  case "$SIG" in *"Developer ID Installer"*) ;; *) die "$(t "у fuse-t нет подписи Apple Developer ID" "fuse-t is not signed with Apple Developer ID")" ;; esac
  sudo installer -pkg "$TMP/fuse-t.pkg" -target / >/dev/null
  [ -e /usr/local/lib/libfuse-t.dylib ] || die "$(t "fuse-t не установился" "fuse-t was not installed")"
fi

FUSE_INC="/usr/local/include/fuse"
[ -f "$FUSE_INC/fuse.h" ] || FUSE_INC="/Library/Application Support/fuse-t/include/fuse"
[ -f "$FUSE_INC/fuse.h" ] || die "$(t "не найдены заголовки fuse-t" "fuse-t headers not found")"

# --- 3. ntfs-3g ---
NEED_NTFS=1
if [ -x "$BASE/bin/ntfs-3g" ]; then
  case "$("$BASE/bin/ntfs-3g" --version 2>&1 || true)" in *"$NTFS_VER"*) NEED_NTFS=0 ;; esac
fi
if [ "$NEED_NTFS" = 1 ]; then
  say "3/5 $(t "Собираю" "Building") ntfs-3g ${NTFS_VER} $(t "из исходного кода (1-3 минуты)..." "from source (1-3 minutes)...")"
  curl -fL --progress-bar "$NTFS_URL" -o "$TMP/ntfs.tgz"
  sha_ok "$TMP/ntfs.tgz" "$NTFS_SHA" || die "$(t "контрольная сумма ntfs-3g не совпала, установка остановлена" "ntfs-3g checksum mismatch, installation stopped")"
  mkdir -p "$TMP/build"
  tar xzf "$TMP/ntfs.tgz" -C "$TMP/build"
  NSRC="$TMP/build/ntfs-3g-${NTFS_VER}"
  [ -d "$NSRC" ] || NSRC="$(find "$TMP/build" -maxdepth 1 -type d -name 'ntfs-3g*' | head -1)"

  # pkg-config в macOS нет - подставляем ответы про fuse-t
  cat > "$TMP/pkg-config" <<'PKG'
#!/bin/sh
case "$*" in
  *--version*) echo "0.29.2"; exit 0 ;;
  *--atleast-pkgconfig-version*) exit 0 ;;
esac
case "$*" in *fuse*) ;; *) exit 1 ;; esac
for a in "$@"; do
  case "$a" in
    --cflags) echo "$FAKE_FUSE_CFLAGS"; exit 0 ;;
    --libs-only-L) echo "-L/usr/local/lib"; exit 0 ;;
    --libs) echo "$FAKE_FUSE_LIBS"; exit 0 ;;
    --modversion) echo "2.9.9"; exit 0 ;;
  esac
done
exit 0
PKG
  chmod +x "$TMP/pkg-config"

  (
    cd "$NSRC"
    export PKG_CONFIG="$TMP/pkg-config"
    export FAKE_FUSE_CFLAGS="-I$FUSE_INC -D_FILE_OFFSET_BITS=64"
    export FAKE_FUSE_LIBS="-L/usr/local/lib -lfuse-t -Wl,-rpath,/usr/local/lib"
    export FUSE_MODULE_CFLAGS="$FAKE_FUSE_CFLAGS"
    export FUSE_MODULE_LIBS="$FAKE_FUSE_LIBS"
    export CFLAGS="-O2 -Wno-error"
    ./configure --prefix="$TMP/inst" --with-fuse=external \
      --disable-shared --enable-static --disable-crypto --disable-ldconfig \
      --disable-mount-helper --disable-plugins --disable-mtab \
      > "$TMP/configure.log" 2>&1 || { tail -30 "$TMP/configure.log"; exit 1; }
    make -j"$(sysctl -n hw.ncpu)" > "$TMP/make.log" 2>&1 || { tail -40 "$TMP/make.log"; exit 1; }
  ) || die "$(t "не удалось собрать ntfs-3g (подробности выше)" "failed to build ntfs-3g (details above)")"

  for b in src/ntfs-3g ntfsprogs/mkntfs ntfsprogs/ntfsfix ntfsprogs/ntfslabel; do
    [ -f "$NSRC/$b" ] || die "$(t "после сборки нет файла" "missing after build:") $b"
    case "$(file "$NSRC/$b")" in *Mach-O*) ;; *) die "$b: $(t "собрался не как программа macOS" "is not a macOS binary")" ;; esac
  done
  case "$("$NSRC/src/ntfs-3g" --version 2>&1 || true)" in *"$NTFS_VER"*) ;; *) die "$(t "собранный ntfs-3g не запускается" "the built ntfs-3g does not run")" ;; esac

  sudo mkdir -p "$BASE/bin"
  for b in src/ntfs-3g ntfsprogs/mkntfs ntfsprogs/ntfsfix ntfsprogs/ntfslabel; do
    sudo install -m 755 -o root -g wheel "$NSRC/$b" "$BASE/bin/"
  done
else
  say "3/5 ntfs-3g ${NTFS_VER} $(t "уже установлен" "is already installed")"
fi

# --- 4. Помощник ---
say "4/5 $(t "Ставлю служебный помощник..." "Installing the helper...")"
sudo mkdir -p "$BASE"
sudo chown root:wheel "$BASE" "$BASE/bin"
sudo chmod 755 "$BASE" "$BASE/bin"
sudo install -m 755 -o root -g wheel "$SRC/ntfs-helper" "$BASE/ntfs-helper"
sudo "$BASE/ntfs-helper" version >/dev/null || die "$(t "помощник не запускается" "the helper does not run")"
# правило «не спрашивать пароль» обновляем, только если пользователь его уже включал
if [ -f /etc/sudoers.d/ntfs-mac ]; then sudo "$BASE/ntfs-helper" sudoers-on >/dev/null; fi

# --- 5. Приложение ---
say "5/5 $(t "Собираю приложение..." "Building the app...")"
bash "$SRC/build.sh"

# Счётчик скачиваний: анонимно прибавляет 1, никаких данных не передаёт
curl -fsS -m 5 "https://abacus.jasoncameron.dev/hit/kolosovtem/ntfs-mac" >/dev/null 2>&1 || true
say "$(t "Готово!" "Done!")"
echo "$(t "Значок диска появился в строке меню. Вставьте флешку NTFS и нажмите «Разрешить запись»." "The disk icon is now in the menu bar. Insert an NTFS drive and click «Enable writing».")"
echo "$(t "Чтобы не вводить пароль каждый раз, включите в меню «Не спрашивать пароль»." "To skip the password each time, turn on «Don't ask for password» in the menu.")"
echo "$(t "Реклама: Агентство Добрых Дел - https://dobroe.agency/" "Ad: Dobroe Agency - https://dobroe.agency/")"
}

# Весь скрипт читается до запуска (важно для curl | bash)
main "$@" < /dev/null

#!/bin/bash
# Автотест «NTFS для Mac» на виртуальном NTFS-диске (флешка не нужна).
# Запуск: bash ~/Downloads/ntfs-mac/test.sh
# Ставит приложение из этой папки, затем проверяет запись, извлечение и целостность.
# Отчёт: test-log.txt рядом со скриптом.

DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$DIR/test-log.txt"
exec > >(tee "$LOG") 2>&1

H="/Library/Application Support/ntfs-mac/ntfs-helper"
BIN="/Library/Application Support/ntfs-mac/bin"
IMG="/tmp/ntfs-mac-test.dmg"
LABEL="Тест Флешка"
PASS=0; FAIL=0
pass() { echo "  ✅ $*"; PASS=$((PASS+1)); }
fail() { echo "  ❌ $*"; FAIL=$((FAIL+1)); }
hdr()  { echo; echo "=== $* ==="; }

# мусор от прошлого прогона (папка с текстом ошибки в домашней папке)
rm -rf "$HOME/ERR 12 это не NTFS (или диск зашифрован BitLocker)"
cd /tmp || exit 1

hdr "Система"
sw_vers; uname -m; xcode-select -p; swiftc --version 2>&1 | head -1
date

if [ "${SKIP_INSTALL:-0}" != "1" ]; then
  hdr "Установка (install.sh из этой папки)"
  bash "$DIR/install.sh" || { echo "УСТАНОВКА НЕ УДАЛАСЬ"; exit 1; }
fi
sudo -v < /dev/tty

hdr "Компоненты"
ls -la /usr/local/lib/libfuse-t.dylib && pass "fuse-t есть" || fail "fuse-t нет"
"$BIN/ntfs-3g" --version 2>&1 | head -2
[ -x "$BIN/ntfs-3g" ] && pass "ntfs-3g собран" || fail "ntfs-3g нет"
otool -L "$BIN/ntfs-3g" | head -5
R="$(sudo "$H" version)"; echo "$R"; [[ "$R" == OK* ]] && pass "помощник отвечает" || fail "помощник"
pgrep -x NTFSForMac >/dev/null && pass "приложение запущено" || fail "приложение не запущено"

hdr "Готовлю виртуальный NTFS-диск 300 МБ"
hdiutil detach "/Volumes/$LABEL" -force >/dev/null 2>&1
rm -f "$IMG"
hdiutil create -size 300m -layout MBRSPUD -fs ExFAT -volname TMPX -o "$IMG" >/dev/null || fail "hdiutil create"
OUT="$(hdiutil attach -nomount "$IMG")"; echo "$OUT"
PART="$(echo "$OUT" | grep -Eo '^/dev/disk[0-9]+s1' | head -1)"; PART="${PART#/dev/}"
WHOLE="${PART%s1}"
echo "Раздел: $PART"
sudo "$BIN/mkntfs" -f -L "$LABEL" "/dev/$PART" >/dev/null 2>&1 && pass "mkntfs отформатировал" || fail "mkntfs"
hdiutil detach "$WHOLE" >/dev/null
OUT="$(hdiutil attach "$IMG")"; echo "$OUT"
PART="$(echo "$OUT" | grep -Eo '^/dev/disk[0-9]+s1' | head -1)"; PART="${PART#/dev/}"
WHOLE="${PART%s1}"
sleep 2
diskutil info "$PART" | grep -E "File System Personality|Mount Point|Volume Read-Only|Volume Name"
MP0="$(diskutil info -plist "$PART" | plutil -extract MountPoint raw -o - - 2>/dev/null)"
[ -n "$MP0" ] && pass "macOS подключила только для чтения: $MP0" || fail "macOS не подключила том"
touch "$MP0/x" 2>/dev/null && fail "запись без приложения прошла (странно)" || pass "без приложения записать нельзя (как и должно быть)"

hdr "Тест 1: включить запись"
R="$(sudo "$H" mount "$PART")"; echo "$R"
MP="${R#OK }"
if [[ "$R" == OK* ]] && [ -d "$MP" ]; then pass "mount: $MP"; else fail "mount: $R"; echo "ДАЛЬШЕ ТЕСТИРОВАТЬ НЕЛЬЗЯ"; hdiutil detach "$WHOLE" -force >/dev/null 2>&1; echo "=== ИТОГ: успешно $PASS, ошибок $FAIL ==="; exit 1; fi
mount | grep -F " on $MP (" ; cat "/var/run/ntfs-mac/$PART" 2>/dev/null

hdr "Тест 2: запись от имени пользователя"
mkdir -p "$MP/Папка с файлами" && pass "создана папка с кириллицей" || fail "mkdir"
echo "Привет, NTFS! 😀" > "$MP/Папка с файлами/привет.txt" && pass "текстовый файл" || fail "txt"
dd if=/dev/urandom of=/tmp/ntfs-big.bin bs=1m count=60 2>/dev/null
cp /tmp/ntfs-big.bin "$MP/большой файл.bin" && pass "скопирован файл 60 МБ" || fail "cp 60MB"
S1="$(shasum -a 256 /tmp/ntfs-big.bin | awk '{print $1}')"
S2="$(shasum -a 256 "$MP/большой файл.bin" | awk '{print $1}')"
[ "$S1" = "$S2" ] && pass "контрольная сумма совпала сразу" || fail "сумма не совпала"
mv "$MP/Папка с файлами/привет.txt" "$MP/Папка с файлами/переименован.txt" && pass "переименование" || fail "mv"
touch "$MP/удалить.tmp" && rm "$MP/удалить.tmp" && pass "удаление" || fail "rm"
xattr -w com.test.tag "метка" "$MP/большой файл.bin" 2>/dev/null && echo "  ℹ️ доп. атрибуты пишутся" || echo "  ℹ️ доп. атрибуты отключены (так задумано, чтобы не было мусора для Windows)"
echo "файл как из интернета" > /tmp/ntfs-xattr.txt
xattr -w com.apple.quarantine "0081;00000000;Safari;" /tmp/ntfs-xattr.txt
xattr -w com.apple.metadata:_kMDItemUserTags "Красный" /tmp/ntfs-xattr.txt
cp /tmp/ntfs-xattr.txt "$MP/скачанный файл.txt" && pass "копирование файла с атрибутами (как Finder)" || fail "копирование файла с атрибутами"
ditto /tmp/ntfs-xattr.txt "$MP/ditto файл.txt" && pass "ditto" || fail "ditto"
rm -f /tmp/ntfs-xattr.txt
ls -la "$MP" "$MP/Папка с файлами"
if ls -la "$MP" | grep -q '\._'; then
  echo "  ℹ️ есть служебные ._ файлы macOS (в Windows они будут скрытыми)"
else
  pass "нет служебных ._ файлов"
fi
df -h "$MP"

hdr "Тест 3: выключить запись (данные сохраняются)"
R="$(sudo "$H" unmount "$PART")"; echo "$R"
[[ "$R" == OK* ]] && pass "unmount" || fail "unmount: $R"
pgrep -f "ntfs-3g /dev/$PART " >/dev/null && fail "ntfs-3g ещё работает" || pass "ntfs-3g завершился"
sleep 2
MP2="$(diskutil info -plist "$PART" | plutil -extract MountPoint raw -o - - 2>/dev/null)"
[ -n "$MP2" ] && pass "macOS снова подключила только для чтения" || fail "не вернулось чтение"
S3="$(shasum -a 256 "$MP2/большой файл.bin" 2>/dev/null | awk '{print $1}')"
[ "$S1" = "$S3" ] && pass "после отключения файл цел (читает драйвер Apple)" || fail "файл повреждён или пропал"
cat "$MP2/Папка с файлами/переименован.txt" 2>/dev/null | grep -q "Привет" && pass "текст на месте" || fail "текст"

hdr "Тест 4: проверка файловой системы"
diskutil unmount "$PART" >/dev/null
sudo "$BIN/ntfsfix" -n "/dev/$PART"; RC=$?
[ $RC -eq 0 ] && pass "ntfsfix: ошибок нет" || fail "ntfsfix код $RC"

hdr "Тест 5: диск занят"
R="$(sudo "$H" mount "$PART")"; MP="${R#OK }"; echo "$R"
[[ "$R" == OK* ]] || fail "повторное включение: $R"
( exec 3<"$MP/большой файл.bin"; sleep 8 ) &
sleep 1
R="$(sudo "$H" unmount "$PART")"; echo "$R"
[[ "$R" == "ERR 40"* ]] && pass "занятый диск не отключается, понятная ошибка" || echo "  ⚠️ ответ: $R"
wait
mount | grep -qF " on $MP (" || R="$(sudo "$H" mount "$PART")"

hdr "Тест 6: Извлечь"
R="$(sudo "$H" eject "$PART")"; echo "$R"
[[ "$R" == OK* ]] && pass "eject" || fail "eject: $R"
sleep 1
diskutil info "$WHOLE" >/dev/null 2>&1 && fail "диск не извлечён" || pass "диск извлечён"
ls /var/run/ntfs-mac/ 2>/dev/null

hdr "Тест 7: повторное подключение, проверка после извлечения"
OUT="$(hdiutil attach "$IMG")"
PART="$(echo "$OUT" | grep -Eo '^/dev/disk[0-9]+s1' | head -1)"; PART="${PART#/dev/}"; WHOLE="${PART%s1}"
sleep 2
diskutil unmount "$PART" >/dev/null
sudo "$BIN/ntfsfix" -n "/dev/$PART" >/dev/null 2>&1 && pass "после извлечения ФС чистая" || fail "ФС после извлечения"
R="$(sudo "$H" mount "$PART")"; MP="${R#OK }"
[[ "$R" == OK* ]] || fail "включение после извлечения: $R"
S4="$(shasum -a 256 "$MP/большой файл.bin" | awk '{print $1}')"
[ "$S1" = "$S4" ] && pass "файл цел после цикла извлечения" || fail "файл после цикла"

hdr "Тест 8: отключение через Finder (без приложения)"
diskutil unmount "$MP" >/dev/null 2>&1 || umount "$MP"
for i in $(seq 1 20); do pgrep -f "ntfs-3g /dev/$PART " >/dev/null || break; sleep 0.5; done
pgrep -f "ntfs-3g /dev/$PART " >/dev/null && fail "ntfs-3g не завершился после отключения" || pass "ntfs-3g сам завершился"
sudo "$H" cleanup
[ -f "/var/run/ntfs-mac/$PART" ] && fail "осталась запись о томе" || pass "cleanup"

hdr "Тест 9: защита от неверных аргументов"
R="$(sudo "$H" mount 'disk1;rm -rf /')"; [[ "$R" == "ERR 2"* ]] && pass "инъекция отклонена" || fail "инъекция: $R"
R="$(sudo "$H" mount disk999s9)"; [[ "$R" == "ERR 30"* ]] && pass "несуществующий диск" || fail "несуществующий: $R"

hdr "Уборка"
hdiutil detach "$WHOLE" -force >/dev/null 2>&1
rm -f "$IMG" /tmp/ntfs-big.bin

hdr "ИТОГ: успешно $PASS, ошибок $FAIL"

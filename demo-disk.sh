#!/bin/bash
# Подключить виртуальную NTFS-флешку «Демо NTFS» для проверки меню приложения.
# Убрать: bash demo-disk.sh off
IMG=/tmp/ntfs-mac-demo.dmg
BIN="/Library/Application Support/ntfs-mac/bin"
if [ "${1:-}" = "off" ]; then
  hdiutil detach "/Volumes/Демо NTFS" -force >/dev/null 2>&1
  for d in $(hdiutil info | awk '/ntfs-mac-demo/{f=1} f&&/^\/dev\/disk[0-9]+\t/{print $1; f=0}'); do hdiutil detach "$d" -force; done
  rm -f "$IMG"; echo "Убрано"; exit 0
fi
sudo -v || exit 1
rm -f "$IMG"
hdiutil create -size 200m -layout MBRSPUD -fs ExFAT -volname TMPX -o "$IMG" >/dev/null 2>&1
P="$(hdiutil attach -nomount "$IMG" 2>/dev/null | grep -Eo '^/dev/disk[0-9]+s1')"
sudo "$BIN/mkntfs" -f -L "Демо NTFS" "$P" >/dev/null 2>&1
hdiutil detach "${P%s1}" >/dev/null 2>&1
hdiutil attach "$IMG" 2>/dev/null | tail -1
echo "Готово: в меню NTFS появилась «Демо NTFS» (только чтение)."

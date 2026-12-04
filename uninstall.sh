#!/bin/bash
# Полное удаление «NTFS для Mac»:
#   curl -fsSL https://raw.githubusercontent.com/kolosovtem/ntfs-mac/main/uninstall.sh | bash
# fuse-t не удаляется (им могут пользоваться другие программы). Удалить его отдельно:
#   sudo "/Library/Application Support/fuse-t/uninstall.sh"
main() {
  RU=0
  case "${NTFS_MAC_LANG:-}" in
    ru) RU=1 ;; en) RU=0 ;;
    *) case "$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p)" in *ru*) RU=1 ;; esac ;;
  esac
  t() { if [ "$RU" = 1 ]; then printf '%s' "$1"; else printf '%s' "$2"; fi; }
  BASE="/Library/Application Support/ntfs-mac"
  echo "$(t "Удаляю NTFS для Mac. Понадобится пароль администратора." "Removing NTFS for Mac. The administrator password is needed.")"
  sudo -v < /dev/tty || exit 1
  # сначала аккуратно отключить диски с включённой записью
  if [ -d /var/run/ntfs-mac ] && [ -x "$BASE/ntfs-helper" ]; then
    for f in /var/run/ntfs-mac/disk*; do
      [ -f "$f" ] || continue
      sudo "$BASE/ntfs-helper" unmount "$(basename "$f")"
    done
  fi
  pkill -x NTFSForMac 2>/dev/null || true
  rm -rf "/Applications/NTFS для Mac.app" "$HOME/Applications/NTFS для Mac.app"
  defaults delete kg.produmano.ntfsmac 2>/dev/null || true
  sudo rm -f /etc/sudoers.d/ntfs-mac
  sudo rm -rf "$BASE" /var/run/ntfs-mac
  echo "$(t "Удалено. fuse-t оставлен; удалить его:" "Removed. fuse-t was kept; to remove it:") sudo \"/Library/Application Support/fuse-t/uninstall.sh\""
}
main "$@" < /dev/null

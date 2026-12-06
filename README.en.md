# NTFS for Mac

![downloads](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fabacus.jasoncameron.dev%2Fget%2Fkolosovtem%2Fntfs-mac&query=%24.value&label=downloads&color=2ea44f&cacheSeconds=3600)

<sub>Download counter: the installer anonymously adds 1 to it, no data about you or your Mac is sent.</sub>

[Русский](README.md) · **English**

Free writing to Windows (NTFS) flash drives and external disks on macOS. Insert the drive, click «Enable writing», and copy files as usual. Interface in English and Russian.

> Ad: **[Dobroe Agency](https://dobroe.agency/)** - marketing, websites, SEO and advertising.

## Why

macOS can read NTFS but cannot write to it. Paid apps cost from about $20 a year, and free guides require Terminal, disabling macOS security, or a kernel extension with a reboot into Recovery.

NTFS for Mac does the same for free, with one click:

- a disk icon in the menu bar listing all NTFS disks
- «Enable writing», «Disable writing», «Open in Finder», «Eject»
- «Enable writing automatically» mode for external disks
- optional: «Don't ask for password»
- open at login
- English and Russian interface: follows the system language or set it in the «Language» menu

## Safety

- **No kernel extension.** No Recovery mode, no lowering your Mac's security.
- **Gatekeeper and SIP stay on.**
- **Does not damage Windows disks.** If Windows is hibernated or uses «Fast Startup» on the disk, the app will not write and explains how to fix it. The hibernation file is never deleted.
- **Safe eject.** «Eject» waits until all data is written to the disk.
- **Open source.** The installer downloads components from official sources and verifies checksums and the Apple signature.

## Install

One command in Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/kolosovtem/ntfs-mac/main/install.sh | bash
```

You will need your Mac administrator password. If a «Command Line Tools» window appears, click Install and run the command again. Installer messages follow your system language; force English with `NTFS_MAC_LANG=en` before `bash`.

What gets installed:

1. [fuse-t](https://github.com/macos-fuse-t/fuse-t) - file systems without a kernel extension (official installer signed by Apple Developer ID)
2. [ntfs-3g](https://github.com/tuxera/ntfs-3g) - the proven open-source NTFS driver, built from source right on your Mac
3. the «NTFS for Mac» app in Applications

Requirements: macOS 13 Ventura or newer, Apple Silicon or Intel.

## How to use

1. Insert an NTFS flash drive or disk.
2. Click the disk icon in the menu bar → «Enable writing». Enter your Mac password.
3. Work with files in Finder.
4. Before removing the drive, click «Eject» in the app menu.

## Troubleshooting

- **«Windows did not shut down completely»** - connect the disk to Windows and shut down with «Shut down» while holding Shift. Better: turn off «Fast Startup» (Control Panel → Power Options → Choose what the power buttons do).
- **«The disk is busy»** - close files and Finder windows from the disk.
- **BitLocker** disks are not supported.
- **`._` files** that macOS creates for tags and attributes are marked hidden, so Windows does not show them.
- **Speed** is lower than native Mac disks: fuse-t works through a network protocol inside the computer. This is noticeable for large amounts of data.

## Tested

Self-test `test.sh` on macOS 27 (Apple Silicon): 31 checks, no errors. Writing, Cyrillic file names, a 60 MB file with checksum verification before and after eject, file system check with ntfsfix, «disk busy», eject, unmount from Finder, helper protection against command injection.

Run it yourself (creates a virtual NTFS disk, real disks are not touched):

```bash
bash test.sh
```

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/kolosovtem/ntfs-mac/main/uninstall.sh | bash
```

fuse-t is kept (other apps may use it). To remove it: `sudo "/Library/Application Support/fuse-t/uninstall.sh"`.

## Licenses

App code - MIT. ntfs-3g - GNU GPL v2 (Tuxera). fuse-t - its authors' license, free for non-commercial use. Components are not included in this repository: the installer downloads them from official sources.

---

Say thanks: [t.me/dobroeagency](https://t.me/dobroeagency) · Made by [produmano.kg](https://produmano.kg/)

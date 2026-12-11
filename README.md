# M7C10

File and app-data manager for iOS 26 and 27 by iOSVN — no jailbreak.

[Tiếng Việt](README.vi.md)

## Features

- Browse other apps' data, App Groups, extensions, VPN containers and daemons.
- Back up, restore, clear and share app data; back up App Groups.
- Cache Cleaner.
- Plist, hex, SQLite, text and media viewers and editors.
- **Patches** (`.3105`): file replacements in app data, with optional password; originals are backed up first and can be restored.
- **Wallpapers** (`.tendies`): install and reset PosterBoard wallpapers with preference refresh & rollback.
- **Dialer Themes** (`.passthm`): back up, apply and restore phone keypad images.
- **System Tweaks**: MobileGestalt tweaks (Device Subtype, Model Name, `CacheData` slots, manual `CacheExtra` editor with SHA-256 original backup/restore), Configuration Profiles (Lock Screen Footnote & Supervision), and **NeoSpring** respring.
- **Dual Backend**: `worse_query` by default (AltStore / SideStore, iOS 26.0–27.3 beta 1), with automatic **MobileHouseArrest** ContainerManager fallback when signed with `com.apple.mobile.MobileHouseArrest` (supporting iOS 18, 26, and 27 beta 1–4).
- System Groups include a read-only InstallCoordination location.
- Wi-Fi Sharing and Shortcuts actions.
- Dark GitHub-style interface with the Open Sans font.

## Supported iOS

iOS **26.0 – 26.7.3** and **27.0 – 27.3 beta 1**. It does not work on iOS 27.3 beta 2 or later, or on iOS 18 and older.

Dialer Themes needs iOS 27 system access. It defaults to `TelephonyUI-10`; open the Phone keypad once before applying and restart the device manually afterward.

M7C10 already has compatible Filza-style file tools through WQ Files: archives, safe deletion and recovery, app/extension/VPN containers, system groups, update checks and LiveContainer support. FilzaSlop's InstallCoordination path is available read-only. See [FilzaSlop](https://github.com/0xjohnnydev/FilzaSlop) and [FilzaJailedDS](https://github.com/34306/FilzaJailedDS); their kernel sandbox-exploit paths are not included in M7C10.

## Install

1. Download `M7C10.ipa` from the latest [release](../../releases).
2. Sign it with **AltStore** or **SideStore**: they keep the App Group the app needs. Wildcard `.p12` certificates don't.

## Build

GitHub Actions builds every push to `main` on macOS and publishes the IPA as a release. `build.sh` runs all tests before packaging.

## License

GNU General Public License v3.0 or later — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Open Sans is under the SIL Open Font License 1.1 (`Fonts/OFL.txt`).

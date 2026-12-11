# M7C10

File and app-data manager for iOS 26 and 27 by iOSVN — no jailbreak.

[Tiếng Việt](README.vi.md)

## Features

- Browse other apps' data, App Groups, extensions and daemons.
- Back up, restore, clear and share app data; back up App Groups.
- Cache Cleaner.
- Plist, hex, SQLite, text and media viewers and editors.
- **Patches** (`.3105`): file replacements in app data, with optional password; originals are backed up first and can be restored.
- **Wallpapers** (`.tendies`): install and reset PosterBoard wallpapers.
- Wi-Fi Sharing and Shortcuts actions.
- Dark GitHub-style interface with the Open Sans font.

## Supported iOS

iOS **26.0 – 26.7.3** and **27.0 – 27.3 beta 1**. It does not work on iOS 27.3 beta 2 or later, or on iOS 18 and older.

## Install

1. Download `M7C10.ipa` from the latest [release](../../releases).
2. Sign it with **AltStore** or **SideStore**: they keep the App Group the app needs. Wildcard `.p12` certificates don't.

## Build

GitHub Actions builds every push to `main` on macOS and publishes the IPA as a release. `build.sh` runs all tests before packaging.

## License

GNU General Public License v3.0 or later — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Open Sans is under the SIL Open Font License 1.1 (`Fonts/OFL.txt`).

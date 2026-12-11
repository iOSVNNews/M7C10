# M7C10

**M7C10** is a file manager and app-data modding tool for iOS 26 and 27,
made by iOSVN from two open-source projects:

- **[WQ Files](https://github.com/kolbicz/WQFiles)** by kolbicz — the base:
  file browser for other apps' data, backups and restores, Cache Cleaner,
  plist / hex / SQLite editors, Wi-Fi Sharing, Shortcuts. Built on the
  worse_query sandbox technique (no jailbreak, no kernel exploit).
- **[3105](https://github.com/YangJiiii/3105)** by YangJiii — the **Patch**
  (`.3105`) and **Wallpaper** (`.tendies`) tools.

[Tiếng Việt](README.vi.md)

## Supported iOS

iOS **26.0 to 26.7.3** and **27.0 to 27.3 beta 1**.
Apple patched worse_query in iOS 27.3 beta 2: M7C10 can't open other apps'
folders there or later. iOS 18 and older are not supported.

On iOS 26 worse_query reaches app containers but not System Data or the
system groups; Wallpapers may work only on iOS 27.

## Install

1. Download `M7C10.ipa` from the latest [versioned release](../../releases).
   Every push to `main` creates a latest release named `v1.0.<run number>`.
2. Sign and install it with **AltStore** or **SideStore**. They give the app
   an App Group, which worse_query needs. Signers with wildcard profiles
   (most `.p12` certificate sellers) can't: the Log then says "No App Group".

## What's inside

| Tool | From | What it does |
|---|---|---|
| Apps, Files, Backups, Cache Cleaner, editors, Wi-Fi Sharing, Shortcuts | WQ Files | See [WQ Files' README](docs/WQFiles-README.md) |
| Patches | 3105 | Make, import, export, apply, reset and restore `.3105` packages (file replacements in app data, optional password, private patches) |
| Wallpapers | 3105 | Check PosterBoard access, install `.tendies` packages, reset custom collections |

### How the two fit together

The 3105 code reaches other apps' data through **one gate only**,
[`M7C/Host/M7CAccess`](M7C/Host/M7CAccess.h): the app's container is found
in the LaunchServices database and opened with WQ Files' `wq_grant`
(worse_query). 3105's own access paths — the kernel exploit, `bad_query`,
the MobileHouseArrest identity and enterprise signing — are **not** included.

```
M7C/
  Engine/   3105's Patch and Wallpaper engines (Swift, unchanged except where noted)
  UI/       3105's SwiftUI screens, M7C10's About and toolbar
  Host/     M7CAccess (the gate), ContainerStore, M7CHost (shows the screens)
```

## Build

No Mac needed: GitHub Actions builds every push on `macos-26`
(`.github/workflows/build.yml`). `build.sh` runs all tests first — WQ Files'
suite, the M7C10 access-gate and engine tests, strict iOS compile/link checks
— and only then packages the IPA.

On a Mac with Xcode 26: `./build.sh`.

## Credits and license

GPL-3.0-or-later. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
M7C10 is not affiliated with the authors of WQ Files or 3105.

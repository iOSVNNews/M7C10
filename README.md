# M7C10

Technical jailed iOS file manager, container toolkit, and system-tweaking suite maintained by **iOSVN** ([iOSVNNews/M7C10](https://github.com/iOSVNNews/M7C10)).

[Tiếng Việt](README.vi.md) · [Third-Party Notices](THIRD_PARTY_NOTICES.md)

---

## Architecture & Access Backends

M7C10 automatically selects the best available non-jailbreak access mechanism at runtime via `WQAccess` (`WQAccess.m`), `WQMCMBridge`, and `WQHotd0gBridge`:

| Backend | Target iOS Range | Mechanism & Entry Point | Notes |
| --- | --- | --- | --- |
| **`worse_query`** | iOS `26.0 – 26.7.3`, `27.0 – 27.3 beta 1` | Exploits App Group sandbox query flags (`wq_query` / `WQWorseQueryPatchedBuild` in `WQAccess.m` & `WQAccessSafety.h`) | Requires App Group entitlement (`group.vn.iosvn.m7c10`) preserved during signing (AltStore / SideStore). Disabled automatically on iOS 27.3 beta 2+. |
| **`MobileHouseArrest`** | iOS `26.x`, `27 beta 1–4` in this IPA | `WQMCMBridge.m` (`wq_set_mcm_hooks`) querying `ContainerManager` | Activates when signed with bundle ID `com.apple.mobile.MobileHouseArrest` (`wq_mcm_is_mobile_house_arrest`). The bridge code also supports older iOS releases, but this IPA requires iOS 26. Covers System Data & System Groups as well as App containers. |
| **`hotd0g` / `blobswap`** | iOS `15.0 – 27.3` | `WQHotd0gBridge.m` (`wq_set_hotd0g_hooks`) connecting to `com.apple.siri.VoiceShortcuts.xpc` (`VCVoiceShortcutManagerXPCInterface`) to resolve forged `fp:` (`0x2070`) FileProvider bookmarks (`PhotosFileProvider` traversal + `com.apple.FileProvider.LocalStorage` `fid=<inode>` fallback) | Works alongside `worse_query` (and without an App Group). Unlocks `/private/var/mobile/Containers`, `/private/var/mobile/Media`, and `/private/var/mobile/Library` mobile-owned paths. Requires a FileProvider carrier bookmark (`Mobile Documents/com~apple~CloudDocs` or `File Provider Storage`) and a signing certificate with `com.apple.developer.siri` (free AltStore/SideStore certs without Siri entitlement fail with XPC `NSCocoaErrorDomain 4097`). |
| **AirLift (Lockdown / AFC Bridge)** | In-app pairing requires iOS `27+`; device services are OS-dependent | `M7CAirliftBridge.h/.m` (`vendor/AirliftFFI/ios-arm64/libairlift_ffi.a`) + `AirliftTransportService.swift` | Runs the existing AirliftFFI RemotePairing host in-app over Local Network, without Local VPN. The resulting file is saved to AirLift's managed location; manual `.plist` / `.mobiledevicepairing` import is also supported. A pairing file does not grant root or guarantee every service/path is available. |

## iOS Support, Screenshots & Access Limits

The current IPA requires iOS 26.0 or later. The documented access backends target iOS 26.0–26.7.3 and iOS 27.0–27.3 beta 1; direct in-app pairing requires iOS 27 or later. `worse_query` is not supported on iOS 27.3 beta 2 or later. These ranges depend on signing entitlements and the exact iOS build; compatibility outside them is unverified. The screenshots below show browsing on iOS 27.2.1.

M7C10 can browse app containers and, when the matching backend and signing requirements are met, some App Groups and mobile-owned paths such as parts of `/private/var/mobile/Library`, `/Media`, and `/Containers`. This is not root access or unrestricted access to the whole filesystem. A listed directory does not guarantee every child can be read or changed; some system areas are read-only or remain blocked. `worse_query` requires the App Group entitlement, `hotd0g` requires a Siri-enabled signature and a File Provider carrier, and `MobileHouseArrest` requires its supported bundle ID/profile. AirLift requires pairing and compatible device services; pairing alone does not create a tunnel or elevate privileges.

These screenshots show M7C10 1.1.0 (2) browsing `/private/var/mobile/Library` on an iPhone 17 Pro Max (`iPhone18,2`) running iOS 27.2.1 (24B156). They document that path on this device; they do not mean every listed folder can be read or changed.

![M7C10 browsing Library on iOS 27.2.1](screenshots/M7C10-iOS-27.2.1-library-1.png)

![More folders in Library on iOS 27.2.1](screenshots/M7C10-iOS-27.2.1-library-2.png)

### Search by bundle ID

Tap the search field in a folder and select **Bundle ID**. A partial ID such as `com.apple.io` matches the example filename `com.apple.IOExample.plist`. Folder search and the Apps tab also accept a pasted plist path. The search uses the current listing only. A domain inferred from a plist filename is a search alias and does not establish file ownership.

When there are no direct matches, **Similar Bundle IDs** offers a separate list if a matching namespace has extra components before the last prefix. If the Show filter hides matches, **Show All** clears that filter and keeps your query.

### Pairing status in M7C10

In **Tools → Pairing File**, **Starting** means the request is still pending. The screen reports a timeout after 30 seconds at startup. The confirmation and code screens each allow 2 minutes. **Stop waiting** discards late results.

Confirmation in iOS is a manual step. **Pairing file saved** reports local file presence. It does not confirm a working connection.

Direct pairing requires iOS 27 or later and Local Network access; it does not use a Local VPN. Keep M7C10 open while pairing is active. The pairing file contains device credentials, so only share it with an app you trust. Changing or resetting the passcode can invalidate it. Creating the file does not establish an RSD tunnel or grant root access.

### Inspect files in a certificate bundle

In M7C10, browse to a folder the app can read and open the `.bundle` directory. Tap a certificate file to preview it, or long-press and choose **Open As → Text / Image** for PEM/XML or **Hex Viewer** for binary DER. On iPhone, view installed root certificates at **Settings → General → About → Certificate Trust Settings**. M7C10 shows raw contents only; it does not parse X.509 fields, build certificate chains, or validate trust. iOS may block some system folders.

> **System Areas & Performance Safeguards:**
> - `WQAccess.m` skips legacy full-inode scans when `worse_query` is patched/unavailable and `hotd0g` directory enumeration (`wq_hotd0g_enumerate_dir`) is active, and uses `ENOENT` parent checks + bounded `kMaxGrants` (`192`) LRU handle caching with `gGrantLock` released across slow fallback grants.
> - System Data (`/private/var/containers/Data/System`) and System Groups (`MobileGestalt`, `Supervision`, read-only `InstallCoordination`) unlock on iOS 27 (`wq_system_areas_reachable`) or when `MobileHouseArrest` is active.

---

## Key Modules & Capabilities

### Open from Files and Device Info

- **Tools → Open from Files** opens the iOS folder picker. Search names, extensions and relative paths across subfolders. Sort by name, modification date or size, then tap a file for Quick Look or use its share button to send a copy. A scan checks up to 10,000 items and skips hidden files, packages and symbolic links. **Close folder** clears the results and ends the access session. To search a folder already open in M7C10, use **Search Inside Folders** in its menu.
- **Tools → Device Info** shows OS version, CPU core count, physical memory, memory M7C10 can still allocate, battery status, Low Power Mode, thermal state and storage. Pull to refresh. iOS reports thermal state as a category.

Both tools use public iOS APIs. **Open from Files** keeps no persistent folder bookmark.

### Core File & Container Manager (`WQ*`)
- **Container & Root Browser (`main.m`, `WQAccess.m`, `WQApps.m`):** Browse `App Data`, `App Groups`, `Extension Data`, `VPN Data`, `Internal Daemons`, `Mobile Home` (`/private/var/mobile`), `Media` (`/private/var/mobile/Media`), plus `App Bundles` and `System Data` when reachable. Includes synthesized child fallback in `Mobile Home` if parent `opendir` is sandbox-denied while sub-roots are accessible.
- **Data Vault & Safe Mutation (`WQAccess.m`, `WQTrash.m`, `WQSQLiteSave.m`):** Atomic backups/restores for App Data & App Groups, Cache Cleaner, safe soft-delete & restore (`Recently Deleted`), and durable pre-write staging.
- **Inspectors & Editors:** Plist (`WQPlistEditor.m`), Hex (`WQHexViewer.m`), SQLite (`WQSQLiteViewer.m`), Syntax-highlighted text (`WQSyntax.m`), Media streaming (`WQMediaStream.m`), Archive extraction/compression (`WQArchive.m`), Wi-Fi Web Server (`WQWebServer.m`, `WQSharing.m`), and Shortcuts Intents (`WQShortcuts.swift`).
- **Live Multilingual UI (`WQLocalization.h/.m`, `Localization.swift`, `M7CHost.swift`):** Ships 44 `.lproj` localizations (`en`, `vi`, `zh-Hans`, etc.) and updates both UIKit (`WQReloadLanguage` + `WQLanguageDidChangeNotification`) and SwiftUI (`M7CLanguageObserver`) live in-app without restarting or exiting.

### Tweaks, Patches, Wallpapers & AirLift (`M7C/`)
- **Patches (`PatchProjectsView.swift`, `DevicePatchService.swift`, `PatchDraftCoordinator.swift`):** `.3105` container file-replacement packages with optional encryption keys, durable original backups, rollback, plus **Share Code (`3105:...`) / `threeoneosfive://import?url=...` link** import & copy.
- **Wallpaper Lab (`WallpaperLabView.swift`, `WallpaperInstaller.swift`, `wallpaper_zip.c`):** `.tendies` PosterBoard wallpaper installation, preference refresh, and stock restore.
- **Dialer Themes (`DialerThemeView.swift`, `DialerThemeService.swift`):** `.passthm` keypad artwork backup/apply/restore (defaults to `TelephonyUI-10` on iOS 27).
- **System Tweaks (`SystemTweaksView.swift`, `SystemTweaksService.swift`, `MobileGestaltLayout.swift`, `RespringHelper.swift`):**
  - MobileGestalt `Device Subtype`, `Model Name`, `CacheData` presets, and raw `CacheExtra` dictionary editor with SHA-256 baseline backup/restore.
  - Configuration Profiles (`Lock Screen Footnote`, `Supervision` toggle + Organization Name).
  - Unified **NeoSpring** / AirLift `respringBestAvailable()` helper (`RespringHelper.swift`).
- **AirLift Tweaks (`AirLiftTweaksView.swift`, `AppleWalletService.swift`, `CallRecordingSilenceService.swift`, `FeatureFlagsService.swift`):**
  - Pairing Manager (`PairingFileView.swift`, `AirliftTransportService.swift`) with in-app RemotePairing through AirliftFFI, automatic save to AirLift's managed location, optional export, manual `.plist`/`.mobiledevicepairing` import, Grappa token generation (`ALGetGrappaToken`), and syslog/respring diagnostics.
  - **Apple Wallet (`AppleWalletService.swift`):** Custom card artwork (`FrontFace`, `PlaceHolder`, `Preview`, retina toggle, `pass.json`) deployed to `/var/mobile/Library/Passes/Cards`.
  - **Silence Call Recording (`CallRecordingSilenceService.swift`):** Backs up original tones from `/var/mobile/Library/CallServices/Greetings/default` with SHA-256 manifests and deploys silent `.caf`/`.m4a` tones (`Resources/AirLift/`).
  - **Feature Flags (`FeatureFlagsService.swift`):** Curated + custom `/var/preferences/FeatureFlags/Global.plist` manager with safe backup/restore.

---

## Repository Structure

```text
M7C10/
├── main.m                      # UIKit Prism & Classic UI, browser, Settings, live language switch
├── WQAccess.{h,m}, WQCore.{h,m}# Sandbox extension engine, container discovery, safe IO, backups
├── WQHotd0gBridge.{h,m}        # hotd0g VoiceShortcuts + FileProvider bookmark escape backend
├── WQMCMBridge.{h,m}           # MobileHouseArrest ContainerManager fallback backend
├── WQLocalization.{h,m}        # Dynamic runtime localization reload + 44 .lproj tables
├── M7C/
│   ├── Engine/                 # Swift services (AirLift, Wallet, CallSilence, FeatureFlags, Tweaks, Patch, Wallpaper, Dialer)
│   ├── Host/                   # ObjC/Swift bridges, including the AirliftFFI pairing wrapper
│   └── UI/                     # SwiftUI screens, including AirLiftTweaksView and PairingFileView
├── Resources/AirLift/          # Bundled silent greeting tones & Wallet placeholder assets
├── vendor/AirliftFFI/ios-arm64 # Prebuilt libairlift_ffi.a + airlift.h headers
├── icons/                      # 1024x1024 AppIcon variants (default, dark, tinted) compiled into Assets.car
├── build.sh                    # Compiles C/ObjC/Swift + AppIntents + actool icons and signs M7C10.ipa
└── tests/run_all_tests.sh      # Full macOS host C/ObjC/Swift test suites, Python localization/policy tests & arm64 checks
```

---

## Build, Testing & Installation

### CI & Local Build (`macOS` + `Xcode`)
Every push to `main` triggers `.github/workflows` on `macos-26`, running `tests/run_all_tests.sh` and `build.sh` before publishing `M7C10.ipa` to Releases:

```bash
./tests/run_all_tests.sh   # C/ObjC regression binaries, M7CEngineTests, localization parity (44 .lproj), policy & arm64 link checks
./build.sh                 # Produces build/M7C10.ipa with AppIntents metadata, Assets.car icons, and entitlements.plist
```

### Installing on iPhone
1. Download from [Releases](https://github.com/iOSVNNews/M7C10/releases):
   - **`M7C10.ipa`** — for **AltStore / SideStore** (preserves the App Group entitlement `group.vn.iosvn.m7c10` needed for `worse_query`).
2. Or sign with `com.apple.mobile.MobileHouseArrest` where `MobileHouseArrest` is supported.

### Sign M7C10 so `hotd0g` receives the Siri entitlement

`hotd0g` requires both the app signature and its provisioning profile to authorize `com.apple.developer.siri`. Free AltStore/SideStore certificates do not provide it. A profile that has Siri while the app signature omits it is not enough; the release IPA declares only the App Group by default.

1. Prepare a matching `.p12` and `.mobileprovision` for the same Bundle ID, with `com.apple.developer.siri = true`. To keep `worse_query`, the profile must also authorize `group.vn.iosvn.m7c10`.
2. In **ESign → Settings → Import certificate and provisioning profile**, import both files.
3. Import `M7C10.ipa`, select that certificate/profile, then add Siri in the signer's **Custom Entitlements** options. Use [entitlements-hotd0g.plist](entitlements-hotd0g.plist) as a template if the signer accepts an entitlement plist. Keep the Bundle ID matched to the profile, then sign and install the app directly.
4. Open M7C10's Log. The diagnostic should show `siri=1`. If it shows `siri=0` or XPC error `4097`, the profile or signature did not provide Siri. If your ESign build cannot edit custom entitlements, use a signer that can; merely choosing a Siri-capable profile does not add that entitlement to the app.

Initialize iCloud Drive / **File Provider Storage** in Files for `hotd0g` / `blobswap`. iOS still restricts some other folders.

---

## Upstream Forks, Acknowledgments & Credits

Thank you to all the developers, security researchers, and open-source projects whose work made **M7C10** possible. **M7C10** is maintained by **iOSVN** ([iOSVNNews/M7C10](https://github.com/iOSVNNews/M7C10)) under **GNU GPL v3.0 or later** and builds directly on / integrates code and research from:

| Project / Author | Repository | Contribution to M7C10 |
| --- | --- | --- |
| **WQ Files** — *kolbicz* | [kolbicz/WQFiles](https://github.com/kolbicz/WQFiles) | Base file/container browser architecture, `WQAccess` / `WQApps` / `WQTrash` / editors, Prism & Classic UI, localization framework |
| **3105** — *YangJiii* | [YangJiiii/3105](https://github.com/YangJiiii/3105) | `.3105` Patch engine, share link scheme & UI, `.tendies` Wallpaper Lab, GitHub-dark `DesignSystem` & `M7C` Swift UI integration |
| **hotd0g** — *Simon Münch (lostfnm)* | [lostfnm/hotd0g](https://github.com/lostfnm/hotd0g) | Original iOS 15.0–27.3 RC sandbox escape (`VoiceShortcuts.xpc` + bookmark `0x2070` serializer + `PhotosFileProvider` traversal + `LocalStorage` `fid=`) |
| **blobswap** — *roooot* | [rooootdev/blobswap](https://github.com/rooootdev/blobswap) | Minimal `blobswap` PoC (`PhotosFileProvider` traversal & `0x2070` `fpid` bookmark mutation for iOS 17.0–27.3) |
| **blobswap (Logging & Guide)** — *YangJiii* | [YangJiiii/blobswap](https://github.com/YangJiiii/blobswap) | In-app diagnostics logging model & `com.apple.developer.siri` Esign signing documentation explaining VoiceShortcuts XPC `4097` |
| **worse_query** — *Taj C (forcequit)* | [forcequitOS/worse_query](https://github.com/forcequitOS/worse_query) | iOS 26.0–27.3 beta 1 sandbox container token technique |
| **EnsWilde** — *nguyenls3005-cell* | [nguyenls3005-cell/EnsWilde](https://github.com/nguyenls3005-cell/EnsWilde) | MobileGestalt layout/CacheExtra editor, Config Tweaks, Dialer `.passthm` themes, AirLift tweaks (Apple Wallet, Silence Call Recording, Feature Flags), NeoSpring (`@neonmodder123` & `@skadz108`) |
| **FilzaSlop** — *0xjohnnydev* | [0xjohnnydev/FilzaSlop](https://github.com/0xjohnnydev/FilzaSlop) | `InstallCoordination` read-only path & **MobileHouseArrest** ContainerManager bridge patterns |
| **FilzaJailedDS** — *34306* | [34306/FilzaJailedDS](https://github.com/34306/FilzaJailedDS) | Filza-style jailed container workflow references & Mobile/Media/Containers access integration |
| **KAMUI** — *murk-sus* | [murk-sus](https://github.com/murk-sus) | Kernel / sandbox exploration references credited in `M7CAboutView` |
| **Pocket Poster / Nugget** — *leminlimez* | [leminlimez/Pocket-Poster](https://github.com/leminlimez/Pocket-Poster) | `.tendies` PosterBoard wallpaper package format |
| **Open Sans** | SIL OFL 1.1 (`Fonts/OFL.txt`) | Bundled UI & code typography |

See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full license terms and copyright headers.

# M7C10

Trình quản lý tệp, dữ liệu vùng chứa (container) và tinh chỉnh hệ thống iOS không cần jailbreak, do **iOSVN** phát triển và duy trì ([iOSVNNews/M7C10](https://github.com/iOSVNNews/M7C10)).

[English](README.md) · [Ghi nhận bên thứ ba (THIRD_PARTY_NOTICES.md)](THIRD_PARTY_NOTICES.md)

---

## Kiến trúc & Cơ chế truy cập Sandbox

M7C10 tự động chọn cơ chế vượt sandbox phù hợp nhất lúc khởi chạy thông qua `WQAccess` (`WQAccess.m`), `WQMCMBridge` và `WQHotd0gBridge`:

| Cơ chế | iOS hỗ trợ | Cách hoạt động & Mã nguồn | Ghi chú kỹ thuật |
| --- | --- | --- | --- |
| **`worse_query`** | iOS `26.0 – 26.7.3`, `27.0 – 27.3 beta 1` | Cấp token sandbox container qua `wq_query` (`WQAccess.m`, `WQWorseQueryPatchedBuild` trong `WQAccessSafety.h`) | Yêu cầu ký giữ quyền App Group (`group.vn.iosvn.m7c10` bằng AltStore / SideStore). Tự động ngắt từ iOS 27.3 beta 2+. |
| **`MobileHouseArrest`** | iOS `18.x`, `26.x`, `27 beta 1–4` | `WQMCMBridge.m` (`wq_set_mcm_hooks`) giao tiếp với `ContainerManager` | Tự kích hoạt khi ký bằng Bundle ID `com.apple.mobile.MobileHouseArrest`. Hỗ trợ thêm `System Data` và `System Groups`. |
| **`hotd0g` / `blobswap`** | iOS `15.0 – 27.3` | `WQHotd0gBridge.m` (`wq_set_hotd0g_hooks`) kết nối `com.apple.siri.VoiceShortcuts.xpc` (`VCVoiceShortcutManagerXPCInterface`) để giải mã bookmark `fp:` (`0x2070`) giả mạo qua `PhotosFileProvider` & `com.apple.FileProvider.LocalStorage` (`fid=<inode>`) | Chạy song song với `worse_query` (và chạy được kể cả khi không có App Group). Mở các nhánh quyền `mobile` dưới `/private/var/mobile/Containers`, `/private/var/mobile/Media` và `/private/var/mobile/Library`. Cần có carrier FileProvider (`Mobile Documents/com~apple~CloudDocs` hoặc `File Provider Storage`) và **chứng chỉ ký có quyền `com.apple.developer.siri`** (chứng chỉ Apple miễn phí trên AltStore/SideStore thiếu quyền Siri nên sẽ báo lỗi `NSCocoaErrorDomain 4097`). |
| **AirLift (Lockdown / AFC Bridge)** | Tới iOS `27.2 beta 2+` (khi có pairing) | `M7CAirliftBridge.h/.m` (`vendor/AirliftFFI/ios-arm64/libairlift_ffi.a`) + `AirliftTransportService.swift` | Kiến trúc `AirliftTransportProviding` và thông báo `.m7cAirliftExternalConfigDidUpdate` cho phép ghép nối không cần LocalVPN theo cơ chế StikDebug mà không phụ thuộc app StikDebug ngoài, kèm nhập thủ công `.plist` / `.mobiledevicepairing`. |

> **Tối ưu hiệu năng & Fallback:**
> - Khi `worse_query` đã bị vá hoặc thiếu App Group nhưng `hotd0g` hoạt động, `WQAccess.m` bỏ qua bước quét toàn bộ inode chậm chạp và liệt kê trực tiếp qua `wq_hotd0g_enumerate_dir`, dùng kiểm tra `ENOENT` thư mục cha và khóa LRU `kMaxGrants` (`192`) giải phóng `gGrantLock` trước khi chạy fallback.
> - Nếu `Thư mục Mobile` (`/private/var/mobile`) bị chặn `opendir` ở thư mục cha nhưng các nhánh con mở được, `WQDirViewController` (`main.m`) tự dò và hiển thị các thư mục con truy cập được (`Containers`, `Library`, `Media`, ...).

---

## Tính năng kỹ thuật chính

### Quản lý tệp & dữ liệu ứng dụng (`WQ*`)
- **Duyệt vùng chứa & Thư mục (`main.m`, `WQAccess.m`, `WQApps.m`):** `App Data`, `App Groups`, `Extension Data`, `VPN Data`, `Internal Daemons`, `Mobile Home` (`/private/var/mobile`), `Media` (`/private/var/mobile/Media`), cùng `App Bundles` và `System Data` khi thiết bị hỗ trợ.
- **Sao lưu & Ghi dữ liệu an toàn (`WQAccess.m`, `WQTrash.m`, `WQSQLiteSave.m`):** Sao lưu/khôi phục `App Data` và `App Groups`, dọn cache (`Cache Cleaner`), Thùng rác khôi phục tệp đã xóa (`Recently Deleted`), kiểm tra trùng khớp sau ghi bằng `fsync` + `fstat`.
- **Trình xem & chỉnh sửa chuyên sâu:** Plist (`WQPlistEditor.m`), Hex (`WQHexViewer.m`), SQLite (`WQSQLiteViewer.m`), highlight cú pháp (`WQSyntax.m`), phát media (`WQMediaStream.m`), nén/giải nén ZIP (`WQArchive.m`), chia sẻ Wi-Fi (`WQWebServer.m`, `WQSharing.m`) và Phím tắt (`WQShortcuts.swift`).
- **Đổi ngôn ngữ tức thì không cần thoát app (`WQLocalization.h/.m`, `Localization.swift`, `M7CHost.swift`):** Đóng gói 44 gói `.lproj` (`en`, `vi`, `zh-Hans`...); khi chọn ngôn ngữ, `WQReloadLanguage()` phát `WQLanguageDidChangeNotification`, cập nhật cả UIKit và SwiftUI (`M7CLanguageObserver`) + đổi hướng LTR/RTL ngay lập tức.

### Tinh chỉnh, Bản vá, Hình nền & AirLift (`M7C/`)
- **Bản vá (`.3105`)** (`PatchProjectsView.swift`, `DevicePatchService.swift`, `PatchDraftCoordinator.swift`): thay file vào dữ liệu app có sao lưu gốc, khôi phục an toàn, kèm nhập/sao chép **mã chia sẻ (`3105:...`)** và liên kết **`threeoneosfive://import?url=...`**.
- **Hình nền (`.tendies`)** (`WallpaperLabView.swift`, `WallpaperInstaller.swift`, `wallpaper_zip.c`): cài/khôi phục hình nền PosterBoard.
- **Chủ đề bàn phím gọi (`.passthm`)** (`DialerThemeView.swift`, `DialerThemeService.swift`): mặc định `TelephonyUI-10` trên iOS 27.
- **Tinh chỉnh hệ thống (`SystemTweaksView.swift`, `SystemTweaksService.swift`, `MobileGestaltLayout.swift`, `RespringHelper.swift`):**
  - Chỉnh MobileGestalt (`Device Subtype`, `Model Name`, `CacheData`, trình sửa `CacheExtra` có sao lưu SHA-256).
  - Chỉnh Config Tweaks (`Lock Screen Footnote`, bật/tắt `Supervision` và tên tổ chức).
  - Dùng chung `respringBestAvailable()` (**NeoSpring** / AirLift respring).
- **AirLift Tweaks (`AirLiftTweaksView.swift`, `AppleWalletService.swift`, `CallRecordingSilenceService.swift`, `FeatureFlagsService.swift`):**
  - Quản lý Pairing (`.plist`/`.mobiledevicepairing` hoặc hook không LocalVPN kiểu StikDebug), sinh token Grappa (`ALGetGrappaToken`), stream syslog & respring.
  - **Apple Wallet:** Tùy chỉnh ảnh thẻ (`FrontFace`, `PlaceHolder`, `Preview`, `pass.json`) triển khai vào `/var/mobile/Library/Passes/Cards`.
  - **Tắt âm báo ghi âm cuộc gọi:** Sao lưu âm gốc ở `/var/mobile/Library/CallServices/Greetings/default` theo SHA-256 và chép file im lặng trong `Resources/AirLift/`.
  - **Feature Flags:** Quản lý `/var/preferences/FeatureFlags/Global.plist` có sao lưu & khôi phục bản gốc.

---

## Build, Kiểm thử & Cài đặt

1. Mỗi lần đẩy code lên nhánh `main`, GitHub Actions (`macos-26`) tự động chạy toàn bộ `./tests/run_all_tests.sh` (test C/ObjC, `M7CEngineTests`, đồng bộ 44 `.lproj`, policy & kiểm tra link `arm64`) và `./build.sh` để xuất bản 2 gói IPA tại [Releases](https://github.com/iOSVNNews/M7C10/releases):
   - **`M7C10.ipa`**: dành cho **AltStore / SideStore** (giữ App Group `group.vn.iosvn.m7c10` cho `worse_query`).
   - **`M7C10-Siri.ipa`**: đã khai báo sẵn quyền `com.apple.developer.siri` + App Group để khi ký bằng **Esign / Feather** với chứng chỉ mua có SiriKit thì app giữ được quyền này cho `hotd0g` / `blobswap`.
2. Cài trực tiếp ra màn hình chính (không chạy lồng trong LiveContainer), hoặc ký với Bundle ID `com.apple.mobile.MobileHouseArrest` nếu chứng chỉ cho phép dùng `MobileHouseArrest`.
3. Để `hotd0g` / `blobswap` hoạt động trên iOS 15–27.3, cần file `.mobileprovision` thực sự có `com.apple.developer.siri` (nếu thiếu sẽ báo `siri=0` và lỗi XPC `4097`), đồng thời thiết bị cần có sẵn mục trong `/private/var/mobile/Library/Mobile Documents` (ví dụ bật iCloud Drive / app Tệp) hoặc `File Provider Storage`.

---

## Cảm ơn & Ghi công các Tác giả / Dự án Nguồn (Credits)

Xin chân thành cảm ơn các tác giả, nhà nghiên cứu bảo mật và các dự án mã nguồn mở đã đóng góp nền tảng và kỹ thuật cho **M7C10**. **M7C10** thuộc bản quyền phát triển của **iOSVN** ([iOSVNNews/M7C10](https://github.com/iOSVNNews/M7C10)), phát hành theo giấy phép **GNU GPL v3.0 trở lên**, được xây dựng trên nền tảng và tích hợp từ:

| Dự án / Tác giả | Kho lưu trữ | Đóng góp trong M7C10 |
| --- | --- | --- |
| **WQ Files** — *kolbicz* | [kolbicz/WQFiles](https://github.com/kolbicz/WQFiles) | Nền tảng quản lý file/container gốc, `WQAccess` / `WQApps` / `WQTrash`, bộ trình xem/sửa file, giao diện Prism & Classic |
| **3105** — *YangJiii* | [YangJiiii/3105](https://github.com/YangJiiii/3105) | Bộ `.3105` Patches, URL chia sẻ & mã chia sẻ, `.tendies` Wallpaper Lab, hệ thống giao diện tối GitHub `DesignSystem` & tích hợp SwiftUI |
| **hotd0g** — *Simon Münch (lostfnm)* | [lostfnm/hotd0g](https://github.com/lostfnm/hotd0g) | Cơ chế vượt sandbox gốc iOS 15.0–27.3 RC (`VoiceShortcuts.xpc` + serialize bookmark `0x2070` + `PhotosFileProvider` & `LocalStorage fid=`) |
| **blobswap** — *roooot* | [rooootdev/blobswap](https://github.com/rooootdev/blobswap) | PoC `blobswap` sửa record `0x2070` qua `PhotosFileProvider` traversal cho iOS 17.0–27.3 |
| **blobswap (UI & Hướng dẫn ký)** — *YangJiii* | [YangJiiii/blobswap](https://github.com/YangJiiii/blobswap) | Cơ chế log chẩn đoán & hướng dẫn yêu cầu `com.apple.developer.siri` qua Esign giải thích mã lỗi XPC `4097` |
| **worse_query** — *Taj C (forcequit)* | [forcequitOS/worse_query](https://github.com/forcequitOS/worse_query) | Kỹ thuật lấy token vùng chứa iOS 26.0–27.3 beta 1 |
| **EnsWilde** — *nguyenls3005-cell* | [nguyenls3005-cell/EnsWilde](https://github.com/nguyenls3005-cell/EnsWilde) | MobileGestalt / CacheExtra editor, Config Tweaks, `.passthm` Dialer Themes, bộ tinh chỉnh AirLift (Wallet, tắt âm ghi âm cuộc gọi, Feature Flags), NeoSpring (`@neonmodder123` & `@skadz108`) |
| **FilzaSlop** — *0xjohnnydev* | [0xjohnnydev/FilzaSlop](https://github.com/0xjohnnydev/FilzaSlop) | Đường dẫn `InstallCoordination` chỉ đọc & cơ chế bridge **MobileHouseArrest** |
| **FilzaJailedDS** — *34306* | [34306/FilzaJailedDS](https://github.com/34306/FilzaJailedDS) | Tham chiếu luồng duyệt container/Media/Mobile kiểu Filza jailed |
| **KAMUI** — *murk-sus* | [murk-sus](https://github.com/murk-sus) | Tài liệu nghiên cứu sandbox/hệ thống được ghi công trong app |
| **Pocket Poster / Nugget** — *leminlimez* | [leminlimez/Pocket-Poster](https://github.com/leminlimez/Pocket-Poster) | Định dạng gói hình nền `.tendies` PosterBoard |
| **Open Sans** | SIL OFL 1.1 (`Fonts/OFL.txt`) | Bộ font hiển thị chính trong giao diện & trình xem mã |

Chi tiết giấy phép và thông báo bản quyền xem tại [LICENSE](LICENSE) và [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

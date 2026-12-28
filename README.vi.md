# M7C10

Trình quản lý tệp, dữ liệu vùng chứa (container) và tinh chỉnh hệ thống iOS không cần jailbreak, do **iOSVN** phát triển và duy trì ([iOSVNNews/M7C10](https://github.com/iOSVNNews/M7C10)).

[English](README.md) · [Ghi nhận bên thứ ba (THIRD_PARTY_NOTICES.md)](THIRD_PARTY_NOTICES.md)

---

## Kiến trúc & Cơ chế truy cập Sandbox

M7C10 tự động chọn cơ chế vượt sandbox phù hợp nhất lúc khởi chạy thông qua `WQAccess` (`WQAccess.m`), `WQMCMBridge` và `WQHotd0gBridge`:

| Cơ chế | iOS hỗ trợ | Cách hoạt động & Mã nguồn | Ghi chú kỹ thuật |
| --- | --- | --- | --- |
| **`worse_query`** | iOS `26.0 – 26.7.3`, `27.0 – 27.3 beta 1` | Cấp token sandbox container qua `wq_query` (`WQAccess.m`, `WQWorseQueryPatchedBuild` trong `WQAccessSafety.h`) | Yêu cầu ký giữ quyền App Group (`group.vn.iosvn.m7c10` bằng AltStore / SideStore). Tự động ngắt từ iOS 27.3 beta 2+. |
| **`MobileHouseArrest`** | iOS `26.x`, `27 beta 1–4` trong IPA này | `WQMCMBridge.m` (`wq_set_mcm_hooks`) giao tiếp với `ContainerManager` | Tự kích hoạt khi ký bằng Bundle ID `com.apple.mobile.MobileHouseArrest`. Mã bridge còn tương thích các bản iOS cũ hơn, nhưng IPA này yêu cầu iOS 26. Hỗ trợ thêm `System Data` và `System Groups`. |
| **`hotd0g` / `blobswap`** | iOS `15.0 – 27.3` | `WQHotd0gBridge.m` (`wq_set_hotd0g_hooks`) kết nối `com.apple.siri.VoiceShortcuts.xpc` (`VCVoiceShortcutManagerXPCInterface`) để giải mã bookmark `fp:` (`0x2070`) giả mạo qua `PhotosFileProvider` & `com.apple.FileProvider.LocalStorage` (`fid=<inode>`) | Chạy song song với `worse_query` (và chạy được kể cả khi không có App Group). Mở các nhánh quyền `mobile` dưới `/private/var/mobile/Containers`, `/private/var/mobile/Media` và `/private/var/mobile/Library`. Cần có carrier FileProvider (`Mobile Documents/com~apple~CloudDocs` hoặc `File Provider Storage`) và **chứng chỉ ký có quyền `com.apple.developer.siri`** (chứng chỉ Apple miễn phí trên AltStore/SideStore thiếu quyền Siri nên sẽ báo lỗi `NSCocoaErrorDomain 4097`). |
| **AirLift (Lockdown / AFC Bridge)** | Pairing trong app cần iOS `27+`; dịch vụ trên thiết bị tùy phiên bản iOS | `M7CAirliftBridge.h/.m` (`vendor/AirliftFFI/ios-arm64/libairlift_ffi.a`) + `AirliftTransportService.swift` | Chạy RemotePairing host của AirliftFFI ngay trong app qua Mạng cục bộ, không cần Local VPN. File tạo ra tự lưu ở vùng AirLift quản lý; cũng hỗ trợ nhập thủ công `.plist` / `.mobiledevicepairing`. Có pairing không đồng nghĩa có quyền root hay mọi dịch vụ/đường dẫn đều truy cập được. |

## iOS hỗ trợ, ảnh chụp và giới hạn truy cập

IPA hiện tại yêu cầu iOS 26.0 trở lên. Các cơ chế truy cập được ghi nhận hướng tới iOS 26.0–26.7.3 và iOS 27.0–27.3 beta 1; pairing trực tiếp trong app cần iOS 27 trở lên. `worse_query` không hỗ trợ iOS 27.3 beta 2 trở lên. Các phiên bản này còn phụ thuộc entitlement ký và bản iOS cụ thể; tương thích ngoài phạm vi trên chưa được xác minh. Ảnh bên dưới ghi nhận duyệt thư mục trên iOS 27.2.1.

M7C10 duyệt được container ứng dụng và, khi backend cùng điều kiện ký tương ứng hoạt động, một số App Group và đường dẫn thuộc người dùng `mobile` như một phần của `/private/var/mobile/Library`, `/Media` và `/Containers`. App không có quyền root và không truy cập toàn bộ filesystem. Thấy một thư mục trong danh sách không đảm bảo đọc hay sửa được mọi mục con; một số vùng hệ thống chỉ đọc hoặc vẫn bị chặn. `worse_query` cần entitlement App Group; `hotd0g` cần chữ ký có quyền Siri cùng File Provider carrier; `MobileHouseArrest` cần Bundle ID/profile được hỗ trợ. AirLift cần pairing và dịch vụ thiết bị tương thích; pairing không tự tạo tunnel hay nâng quyền.

Hai ảnh dưới đây ghi lại M7C10 1.1.0 (2) trên iPhone 17 Pro Max (`iPhone18,2`), iOS 27.2.1 (24B156), đang duyệt `/private/var/mobile/Library`. Ảnh xác nhận đường dẫn này hiện ra trên máy đó; chúng không chứng minh mọi thư mục đều có thể đọc hoặc sửa.

![M7C10 duyệt Library trên iOS 27.2.1](screenshots/M7C10-iOS-27.2.1-library-1.png)

![Các thư mục khác trong Library trên iOS 27.2.1](screenshots/M7C10-iOS-27.2.1-library-2.png)

### Tìm theo Bundle ID

Chạm ô tìm kiếm trong thư mục, chọn **Bundle ID** rồi nhập một phần mã định danh. Chẳng hạn, `com.apple.io` khớp với tên mẫu `com.apple.IOExample.plist`. Bạn cũng có thể dán đường dẫn đến tệp `.plist` vào ô tìm ở thư mục hoặc tab Ứng dụng. M7C10 chỉ so khớp dữ liệu trong danh sách đang mở. Tên miền lấy từ tên tệp là gợi ý tìm kiếm, không xác nhận ứng dụng nào sở hữu tệp.

Nếu không khớp trực tiếp, **Bundle ID gần đúng** sẽ xuất hiện khi có ID cùng tiền tố và có thêm thành phần ở giữa. Nhấn nút này để xem riêng các gợi ý. Nếu bộ lọc đang ẩn kết quả, **Hiện tất cả** sẽ bỏ bộ lọc và giữ từ khóa.

### Trạng thái ghép đôi trong M7C10

Trong **Công cụ → Tệp Pairing**, trạng thái **Đang khởi động** có nghĩa là yêu cầu chưa sẵn sàng. Nếu sau 30 giây ứng dụng chưa sẵn sàng, màn hình sẽ báo hết thời gian. Ở bước chờ xác nhận hoặc hiển thị mã, mỗi bước có giới hạn 2 phút. Nhấn **Dừng chờ** để bỏ qua phản hồi đến muộn.

Bạn cần tự xác nhận yêu cầu trong iOS. Dòng **Đã lưu tệp** chỉ cho biết có tệp trên máy. Ứng dụng chưa kiểm tra kết nối ở bước này.

Luồng này cần iOS 27 trở lên, quyền Mạng cục bộ và không cần Local VPN. Giữ app mở trong khi ghép đôi. Pairing file chứa thông tin xác thực, nên chỉ chia sẻ với app bạn tin cậy. Đổi hoặc đặt lại mật mã có thể làm file mất hiệu lực. Tạo pairing file không tự tạo tunnel RSD và không cấp quyền root.

### Tự xem file trong bundle chứng chỉ

Trong M7C10, duyệt tới thư mục mà app đọc được, mở thư mục `.bundle`, rồi nhấn file chứng chỉ để xem tự động hoặc nhấn giữ và chọn **Open As → Text / Image** cho PEM/XML hay **Hex Viewer** cho DER nhị phân. Với chứng chỉ gốc đã cài trên iPhone, mở **Cài đặt → Cài đặt chung → Giới thiệu → Cài đặt tin cậy chứng chỉ**. M7C10 hiển thị nội dung thô; app chưa phân tích trường X.509, dựng chuỗi chứng chỉ hay xác minh trạng thái tin cậy. iOS có thể chặn một số thư mục hệ thống.

> **Tối ưu hiệu năng & Fallback:**
> - Khi `worse_query` đã bị vá hoặc thiếu App Group nhưng `hotd0g` hoạt động, `WQAccess.m` bỏ qua bước quét toàn bộ inode chậm chạp và liệt kê trực tiếp qua `wq_hotd0g_enumerate_dir`, dùng kiểm tra `ENOENT` thư mục cha và khóa LRU `kMaxGrants` (`192`) giải phóng `gGrantLock` trước khi chạy fallback.
> - Nếu `Thư mục Mobile` (`/private/var/mobile`) bị chặn `opendir` ở thư mục cha nhưng các nhánh con mở được, `WQDirViewController` (`main.m`) tự dò và hiển thị các thư mục con truy cập được (`Containers`, `Library`, `Media`, ...).

---

## Tính năng kỹ thuật chính

### Tìm tệp và xem thông tin thiết bị

- **Công cụ → Mở từ Tệp** cho phép chọn một thư mục trong ứng dụng Tệp. Tìm theo tên, đuôi tệp hoặc đường dẫn trong các thư mục con. Sắp xếp theo tên, ngày sửa hoặc kích thước, rồi chạm tệp để xem trước bằng Quick Look hoặc chạm nút chia sẻ để gửi bản sao. Mỗi lượt kiểm tra tối đa 10.000 mục và bỏ qua mục ẩn, gói ứng dụng, liên kết tượng trưng. Nút **Đóng thư mục** xóa danh sách khỏi màn hình và kết thúc phiên truy cập. Để tìm ngay trong thư mục đang duyệt ở M7C10, dùng lệnh tìm kiếm sẵn có trong menu thư mục.
- **Công cụ → Thông tin thiết bị** hiển thị phiên bản hệ điều hành, số lõi CPU, RAM vật lý, lượng bộ nhớ M7C10 còn có thể cấp phát, pin, chế độ nguồn điện thấp, trạng thái nhiệt và dung lượng lưu trữ. Kéo xuống để làm mới. Trạng thái nhiệt do iOS cung cấp theo mức, không có số đo nhiệt độ cụ thể.

Hai công cụ này dùng API công khai của iOS. Mục **Mở từ Tệp** không lưu dấu trang của thư mục đã chọn.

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
  - Quản lý Pairing (`PairingFileView.swift`, `AirliftTransportService.swift`): chạy RemotePairing trong app qua AirliftFFI, tự lưu file vào vùng AirLift sử dụng, xuất file tùy chọn, nhập `.plist`/`.mobiledevicepairing`, sinh token Grappa (`ALGetGrappaToken`), stream syslog và respring.
  - **Apple Wallet:** Tùy chỉnh ảnh thẻ (`FrontFace`, `PlaceHolder`, `Preview`, `pass.json`) triển khai vào `/var/mobile/Library/Passes/Cards`.
  - **Tắt âm báo ghi âm cuộc gọi:** Sao lưu âm gốc ở `/var/mobile/Library/CallServices/Greetings/default` theo SHA-256 và chép file im lặng trong `Resources/AirLift/`.
  - **Feature Flags:** Quản lý `/var/preferences/FeatureFlags/Global.plist` có sao lưu & khôi phục bản gốc.

---

## Build, Kiểm thử & Cài đặt

1. Mỗi lần đẩy code lên `main`, GitHub Actions chạy `./tests/run_all_tests.sh` và `./build.sh`, rồi phát hành **một IPA `M7C10.ipa`** tại [Releases](https://github.com/iOSVNNews/M7C10/releases). IPA giữ App Group `group.vn.iosvn.m7c10` cho `worse_query`.
2. Cài trực tiếp ra Màn hình chính (không chạy lồng trong LiveContainer), hoặc ký với Bundle ID `com.apple.mobile.MobileHouseArrest` nếu profile cho phép cơ chế đó.

### Ký M7C10 để `hotd0g` nhận quyền Siri

`hotd0g` cần cả chữ ký ứng dụng lẫn provisioning profile cho phép entitlement `com.apple.developer.siri`. Chứng chỉ Apple miễn phí của AltStore/SideStore không cấp entitlement này. Profile có entitlement nhưng app signature không chứa nó vẫn chưa đủ; IPA phát hành mặc định chỉ khai báo App Group.

1. Chuẩn bị `.p12` và `.mobileprovision` khớp nhau, đúng Bundle ID và có `com.apple.developer.siri = true`. Nếu muốn giữ `worse_query`, profile cũng cần cho phép App Group `group.vn.iosvn.m7c10`.
2. Trong **ESign → Settings → Import certificate and provisioning profile**, nhập hai file đó.
3. Nhập `M7C10.ipa`, chọn đúng certificate/profile, rồi trong tùy chọn **Custom Entitlements** của trình ký thêm entitlement Siri. Có thể dùng [entitlements-hotd0g.plist](entitlements-hotd0g.plist) làm mẫu nếu trình ký hỗ trợ nhập plist entitlement. Giữ Bundle ID trùng với App ID trong profile; ký rồi cài app trực tiếp.
4. Mở Log trong M7C10. Dòng chẩn đoán cần có `siri=1`. Nếu hiện `siri=0` hoặc lỗi XPC `4097`, profile hoặc chữ ký chưa cấp entitlement Siri. Nếu ESign bạn dùng không cho sửa custom entitlements, cần trình ký có tính năng đó; chỉ chọn profile có Siri không tự thêm entitlement vào app.

Để `hotd0g` / `blobswap` hoạt động, bật iCloud Drive hoặc khởi tạo **File Provider Storage** trong app Tệp. Một số thư mục khác vẫn bị iOS giới hạn.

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

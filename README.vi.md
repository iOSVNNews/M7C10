# M7C10

**M7C10** là app quản lý file và mod dữ liệu app cho iOS 26 và 27, do iOSVN
làm từ hai dự án mã nguồn mở:

- **[WQ Files](https://github.com/kolbicz/WQFiles)** của kolbicz — nền tảng:
  duyệt dữ liệu của app khác, sao lưu/khôi phục, dọn cache, sửa
  plist/hex/SQLite, chia sẻ qua Wi-Fi, Phím tắt. Dùng kỹ thuật worse_query
  (không jailbreak, không khai thác kernel).
- **[3105](https://github.com/YangJiiii/3105)** của YangJiii — công cụ
  **Bản vá** (`.3105`) và **Hình nền** (`.tendies`).

## iOS hỗ trợ

**iOS 26.0 – 26.7.3** và **27.0 – 27.3 beta 1**. Apple đã vá worse_query từ
27.3 beta 2: từ bản đó trở đi M7C10 không mở được thư mục của app khác.
Không hỗ trợ iOS 18 trở xuống.

Trên iOS 26, worse_query vào được container của app nhưng không vào System
Data hay system group, nên **Hình nền có thể chỉ chạy trên iOS 27**.

## Cài đặt

1. Tải `M7C10.ipa` ở mục [Releases](../../releases) (`build-latest` được
   build lại sau mỗi lần đẩy code lên `main`).
2. Ký và cài bằng **AltStore** hoặc **SideStore** — hai công cụ này tự tạo
   App Group mà worse_query cần. Ký bằng chứng chỉ `.p12` wildcard (đa số bên
   bán cert) sẽ **không chạy**: Log báo "No App Group".

## Bên trong có gì

| Công cụ | Lấy từ | Làm gì |
|---|---|---|
| Apps, Files, Backups, Cache Cleaner, trình sửa, Wi-Fi, Phím tắt | WQ Files | Xem [README của WQ Files](docs/WQFiles-README.md) |
| Bản vá | 3105 | Tạo, nhập, xuất, áp dụng, đặt lại, khôi phục gói `.3105` (thay file trong dữ liệu app, mật khẩu tuỳ chọn, bản vá riêng tư) |
| Hình nền | 3105 | Kiểm tra quyền PosterBoard, cài gói `.tendies`, đặt lại bộ sưu tập tuỳ chỉnh |

Mã của 3105 chỉ chạm vào dữ liệu app khác qua **một cửa duy nhất**,
`M7C/Host/M7CAccess`: tìm container trong cơ sở dữ liệu LaunchServices rồi mở
bằng `wq_grant` (worse_query) của WQ Files. Các đường truy cập riêng của 3105
(khai thác kernel, `bad_query`, giả danh MobileHouseArrest, ký enterprise)
**không** được đưa vào.

## Build

Không cần Mac: GitHub Actions build mỗi lần đẩy code (`macos-26`). `build.sh`
chạy toàn bộ test trước rồi mới đóng gói IPA.

## Ghi công và giấy phép

GPL-3.0-or-later. Xem [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
M7C10 không liên kết với tác giả của WQ Files hay 3105.

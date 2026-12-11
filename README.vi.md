# M7C10

App quản lý file và dữ liệu app cho iOS 26 và 27 của iOSVN — không cần jailbreak.

## Tính năng

- Duyệt dữ liệu app khác, App Group, extension, VPN và daemon.
- Sao lưu, khôi phục, xoá, chia sẻ dữ liệu app; sao lưu App Group.
- Dọn cache.
- Xem và sửa plist, hex, SQLite, văn bản, media.
- **Bản vá** (`.3105`): thay file trong dữ liệu app, có mật khẩu tuỳ chọn; file gốc được sao lưu và khôi phục lại được.
- **Hình nền** (`.tendies`): cài và đặt lại hình nền PosterBoard kèm làm mới tuỳ chọn hệ thống.
- **Chủ đề bàn phím** (`.passthm`): sao lưu, áp dụng và khôi phục ảnh bàn phím gọi.
- **Tinh chỉnh hệ thống**: MobileGestalt (Device Subtype, đổi tên máy, `CacheData` slot, trình sửa khoá `CacheExtra` kèm sao lưu gốc SHA-256), Config Tweaks (chữ màn hình khoá & Supervision) và **NeoSpring** respring không cần jailbreak.
- **2 cơ chế truy cập**: mặc định `worse_query` (AltStore / SideStore, iOS 26.0–27.3 beta 1), tự bật **MobileHouseArrest** nếu được ký bằng Bundle ID `com.apple.mobile.MobileHouseArrest` (hỗ trợ iOS 18, 26 và 27 beta 1–4).
- System Groups có đường dẫn InstallCoordination chỉ đọc.
- Chia sẻ qua Wi-Fi và lệnh Phím tắt.
- Giao diện tối kiểu GitHub, font Open Sans.

## iOS hỗ trợ

**iOS 26.0 – 26.7.3** và **27.0 – 27.3 beta 1**. Không chạy trên iOS 27.3 beta 2 trở đi, hay iOS 18 trở xuống.

Chủ đề bàn phím cần quyền hệ thống trên iOS 27. Mặc định dùng `TelephonyUI-10`; hãy mở bàn phím Điện thoại một lần trước khi áp dụng và tự khởi động lại thiết bị sau đó.

WQ Files đã có các công cụ Filza tương thích: nén, xoá an toàn và khôi phục, container app/extension/VPN, system groups, kiểm tra cập nhật và LiveContainer. Đường dẫn InstallCoordination từ [FilzaSlop](https://github.com/0xjohnnydev/FilzaSlop) được mở chỉ đọc. Xem thêm [FilzaJailedDS](https://github.com/34306/FilzaJailedDS); không tích hợp khai thác sandbox kernel của hai repo vào M7C10.

## Cài đặt

1. Tải `M7C10.ipa` ở [bản phát hành](../../releases) mới nhất.
2. Ký bằng **AltStore** hoặc **SideStore** (giữ App Group mà app cần). Cert `.p12` wildcard không chạy.

## Giấy phép

GNU GPL v3.0 trở lên — xem [LICENSE](LICENSE) và [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Font Open Sans theo SIL Open Font License 1.1 (`Fonts/OFL.txt`).

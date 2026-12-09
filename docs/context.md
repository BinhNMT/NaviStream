# Context Kỹ thuật — NaviStream

> Tài liệu lưu trữ các quyết định kỹ thuật đã được chốt của dự án. Các mục phụ thuộc vào kết quả khảo sát thực tế từ Phase 1 sẽ được cập nhật bổ sung ở Phase 2.
> Hợp đồng giao tiếp dùng chung với repository MCU độc lập được chuẩn hóa tại [protocol.md](protocol.md) (`Protocol Version: 1.0`).

## Thông tin Khởi tạo (Phase 0)
- **Project Name:** `navistream`
- **Android Organization:** `dev.navistream`
- **Package ID (`applicationId`):** `dev.navistream.navistream`
- **Target Platform:** Android only (`flutter create --platforms=android`)

---

## 1. Wi-Fi Protocol & Network Topology
- **Giao thức truyền tải:** **TCP Socket** (Raw TCP, phân tách bản tin bằng JSON line `\n`).
- **Mô hình mạng (Topology):** **STA Mode** — Điện thoại phát Hotspot hoặc cả điện thoại và MCU cùng kết nối chung một Router LAN.
- **Địa chỉ & Port:** Dùng **IP tĩnh** cấu hình trực tiếp trên UI (mặc định tham chiếu `192.168.1.50:8080`, cho phép người dùng chỉnh sửa trên UI) và lưu bền vững tại `<filesDir>/mcu_config.json`.
- **Quyền & Hành vi kết nối (Phase 3):**
  - Khai báo `<uses-permission android:name="android.permission.INTERNET" />` trong `AndroidManifest.xml` để TCP Socket hoạt động trên cả bản debug và release (Android 15).
  - TCP client (`TcpMcuTransport`) tuần tự hóa hàng đợi ghi (`flush` từng gói `\n`), bật `TCP_NODELAY` (best-effort), tự động kết nối lại khi mất kết nối bất ngờ (tối đa 5 lần, trễ 3 giây/lần) và dừng hẳn khi người dùng bấm `Ngắt kết nối`.
  - Tầng điều khiển (`RawLogController`) tự động đẩy dữ liệu đã parse (`NavigationData`) sang MCU khi đang kết nối, khử trùng lặp các gói JSON line giống hệt nhau liên tiếp, và đồng bộ ngay trạng thái chỉ đường hiện tại khi kết nối/kết nối lại thành công.
  - Nút **Send Test** gửi gói mẫu `NavigationData` kèm bitmap mũi tên 32×32 1-bit (`ico` 172 ký tự Base64 = 128 byte) mà không ghi vào `TripLogStore`.

## 2. JSON Payload Schema
- **Cấu trúc JSON chính thức gửi sang MCU (Compact, ASCII-only, Tiếng Việt không dấu):**
  ```json
  {
    "st": 1,
    "dist": "700 m",
    "str": "D. Le Van Viet",
    "ico": "<base64-128-byte-1bit-32x32>",
    "dur": "25 phut",
    "rem": "13 km",
    "eta": "15:35"
  }
  ```
- **Ánh xạ Key viết tắt:**
  - `st` (`int`): Trạng thái chỉ đường — `0` (`stopped`), `1` (`navigating`), `2` (`arrived`).
  - `dist` (`string`): Khoảng cách tới điểm rẽ tiếp theo (`android.title`).
  - `str` (`string`): Tên đường / chỉ dẫn (`android.text`).
  - `ico` (`string`): Chuỗi Base64 (172 ký tự khi có icon) của mảng **128 byte đơn sắc 1-bit 32×32** (định dạng **Horizontal row-major, MSB-first** — tương thích `Adafruit_GFX::drawBitmap` / TFT_eSPI / LVGL). Luôn gửi kèm trong mọi gói `st: 1` (`navigating`) và `st: 2` (`arrived`); rỗng `""` khi `st: 0` (`stopped`) hoặc không có icon.
  - `dur` (`string`): Thời gian dự kiến còn lại.
  - `rem` (`string`): Quãng đường còn lại.
  - `eta` (`string`): Giờ dự kiến đến.
- **Định dạng chuỗi:** Chuẩn hóa toàn bộ giá trị chuỗi sang **Tiếng Việt không dấu (ASCII-only)** trước khi đóng gói JSON.

## 3. Google Maps Raw Fields & Parsing Rules
- **Điều kiện lọc:** Chỉ parse các notification có `category == "navigation"`.
- **Ánh xạ trường thô (từ mẫu thực tế Android 15):**
  - `android.title` -> `dist` (khoảng cách tới điểm rẽ tiếp theo, vd: `"700 m"`).
  - `android.text` -> `str` (tên đường / chỉ dẫn, vd: `"Đ. Lê Văn Việt"` -> `"D. Le Van Viet"`).
  - `android.subText` -> tách theo ký tự `"·"` để lấy `dur` (`"25 phut"`), `rem` (`"13 km"`), và `eta` (lược bỏ tiền tố `"Dự kiến "` / `"ETA "`, vd: `"15:35"`).
- **Xử lý Bitmap Icon (`ico` 1-bit 32×32 Base64):**
  - Không còn trường `"dir"` trong JSON.
  - Tầng Native (`MapsNotificationService.kt`) scale `largeIcon` về **32×32** (`Bitmap.createScaledBitmap(..., 32, 32, true)`) và trích xuất kênh Alpha thô (`largeIconAlpha32`: mảng 1024 byte unsigned `0..255`, cache in-memory theo `largeIconHash`).
  - Tầng Dart (`lib/core/parser/mono_bitmap_encoder.dart`) lọc ngưỡng `alpha > 128 -> bit 1` (ngược lại `bit 0`), đóng gói theo hàng **Horizontal row-major, MSB-first** (byte index `y * 4 + (x >> 3)`, bit mask `0x80 >> (x & 7)`) thành **128 byte** và mã hóa **Base64** vào `"ico"`.
- **Nhận diện trạng thái `arrived` (`st: 2`):** Kiểm tra văn bản tổng hợp đã chuẩn hóa (`android.title`, `android.text`, `android.bigText`, `tickerText`) với các từ khóa đích đến (`den noi`, `da den`, `dich den`, `arrived`, `destination`).
- **Xử lý `removed`:** Dùng **debounce 500 ms** cho sự kiện `removed` trước khi phát `st: 0` (`stopped`) để tránh nhấp nháy khi Google Maps cập nhật notification (`removed` + `posted` trong cùng 1 ms).

## 4. Background Execution & Target Android SDK
- **Target Android SDK & Thiết bị test:** **Android 15** (`targetSdk = 35`; `minSdk` giữ theo mặc định `flutter.minSdkVersion` trừ khi có yêu cầu thay đổi).
- **Cơ chế chạy nền:** Chỉ sử dụng **`NotificationListenerService`** (không dùng thêm `Foreground Service` ở giai đoạn hiện tại).

## 5. UI Scope & State Management
- **State Management:** Thuần Flutter với **`ChangeNotifier` / `ValueNotifier`** (không dùng package state management bên thứ ba).
- **Phạm vi UI:** **Tối giản (1 màn hình chính)** phục vụ debug và vận hành nhanh:
  - Phase 1: Hiển thị trạng thái quyền `NotificationListenerService` + nút mở Android Settings, console hiển thị Raw Notification Log theo thời gian thực, nút Clear log và Copy log.
  - Các Phase sau: Bổ sung phần cấu hình IP/Port, trạng thái kết nối MCU và preview dữ liệu đã parse trên cùng màn hình chính.
  - Phase 2.5+: Hiển thị song song ảnh gốc (`largeIcon` PNG) và ảnh preview **1-bit 32×32** (decode từ `"ico"`) kèm `largeIconHash` ngay trong thẻ Parsed Preview trên `HomeScreen` và trong màn hình chi tiết `TripHistoryScreen` (`TripDetailScreen`) để dễ so sánh/debug.

## 6. Bitmap Icon Caching & Trip Log Persistence (Phase 2.5)
- **Truyền & Cache ảnh Bitmap (`largeIcon`):**
  - Tầng Native (`MapsNotificationService.kt`) tính `largeIconHash` (16 ký tự hex SHA-256), scale ảnh về 32×32 trích xuất `largeIconAlpha32` (1024 byte, cache in-memory theo `largeIconHash`) và chỉ nén Bitmap gốc sang PNG (`largeIconPng: ByteArray?`) khi `largeIconHash` chưa được gửi trong phiên hoặc chưa tồn tại file `<filesDir>/icon_cache/<hash>.png`.
  - Tầng Flutter lưu `<filesDir>/icon_cache/<hash>.png` để hiển thị song song với ảnh 1-bit 32×32 trong Parsed Preview (`HomeScreen`) và trong lịch sử Trip (`TripDetailScreen`) phục vụ so sánh/debug.
- **Thư mục lưu trữ nội bộ:** Lấy `context.filesDir.absolutePath` qua `MethodChannel` (`getAppStorageDir`), không dùng thêm thư viện bên thứ ba.
- **Lưu trữ Trip Log:**
  - Mỗi chuyến đi được lưu thành 1 file JSON tại `<filesDir>/trips/trip_<startEpochMs>.json`.
  - **Tự động phân tách Trip:** Tự động bắt đầu trip mới khi nhận sự kiện `navigating` (hoặc `arrived`) đầu tiên; ghi nhận từng bước chỉ đường (`timestamp`, `largeIconHash`, `data` theo chuẩn `NavigationData`); tự động kết thúc trip khi nhận `stopped` (sau debounce 500 ms) hoặc `arrived`. Dữ liệu được ghi xuống file ngay theo từng bước để tránh mất log nếu app bị đóng đột ngột.

## 7. Tách Repository MCU & Đồng bộ Giao thức
- **Mô hình tách repo:** Mã nguồn firmware phía MCU được phát triển trong một thư mục và Git repository độc lập với repo Android `navistream`.
- **Hợp đồng giao tiếp chuẩn:** Hai repository đồng bộ thông qua tài liệu đánh phiên bản [protocol.md](protocol.md) (hiện tại `Protocol Version: 1.0`), bao gồm đặc tả TCP Server/Client, JSON Schema 7 trường, chuẩn bitmap 1-bit `32×32` và các **Golden Test Fixtures** trích trực tiếp từ `Send Test` / `NavigationData`.
- **Nguyên tắc thay đổi giao thức:** Không thay đổi wire-format ở phía Android mà chưa tăng version trong `docs/protocol.md` và cập nhật song song sang repo MCU.

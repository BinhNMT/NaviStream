# Context Kỹ thuật — NaviStream

> Tài liệu lưu trữ các quyết định kỹ thuật đã được chốt của dự án. Các mục phụ thuộc vào kết quả khảo sát thực tế từ Phase 1 sẽ được cập nhật bổ sung ở Phase 2.

## Thông tin Khởi tạo (Phase 0)
- **Project Name:** `navistream`
- **Android Organization:** `dev.navistream`
- **Package ID (`applicationId`):** `dev.navistream.navistream`
- **Target Platform:** Android only (`flutter create --platforms=android`)

---

## 1. Wi-Fi Protocol & Network Topology
- **Giao thức truyền tải:** **TCP Socket** (Raw TCP, phân tách bản tin bằng JSON line `\n`).
- **Mô hình mạng (Topology):** **STA Mode** — Điện thoại phát Hotspot hoặc cả điện thoại và MCU cùng kết nối chung một Router LAN.
- **Địa chỉ & Port:** Dùng **IP tĩnh** cấu hình trực tiếp trên UI (mặc định tham chiếu `192.168.1.50:8080`, cho phép người dùng chỉnh sửa trên UI).

## 2. JSON Payload Schema
- **Cấu trúc JSON chính thức gửi sang MCU (Compact, ASCII-only, Tiếng Việt không dấu):**
  ```json
  {
    "st": 1,
    "dist": "700 m",
    "str": "D. Le Van Viet",
    "dir": "ST",
    "dur": "25 phut",
    "rem": "13 km",
    "eta": "15:35"
  }
  ```
- **Ánh xạ Key viết tắt:**
  - `st` (`int`): Trạng thái chỉ đường — `0` (`stopped`), `1` (`navigating`), `2` (`arrived`).
  - `dist` (`string`): Khoảng cách tới điểm rẽ tiếp theo (`android.title`).
  - `str` (`string`): Tên đường / chỉ dẫn (`android.text`).
  - `dir` (`string`): Mã hướng rẽ viết tắt — `ST` (straight), `TL` (turn_left), `TR` (turn_right), `SL` (slight_left), `SR` (slight_right), `UT` (u_turn), `RA` (roundabout), `AR` (arrived), `UNK` (unknown).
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
- **Nhận diện `dir` (Hướng rẽ):**
  - Tầng Native Kotlin tính `largeIconHash` (SHA-256 rút gọn 16 ký tự hex từ Bitmap của `largeIcon`).
  - Tầng Parser tra cứu bảng mapping `largeIconHash -> dir` (kết hợp fallback Text/Keyword nếu có); nếu chưa có trong bảng mapping thì trả `"UNK"`.
  - Bảng mapping đã chốt từ thiết bị test Android 15:
    - `13ed96aa7be74e96` -> `"ST"` (Đi thẳng)
    - `d3b4613b56437752` -> `"TR"` (Rẽ phải)
    - `6b3b9b43a4850093` -> `"TL"` (Rẽ trái)
- **Xử lý `removed`:** Dùng **debounce 500 ms** cho sự kiện `removed` trước khi phát `st: 0` (`stopped`) để tránh nhấp nháy khi Google Maps cập nhật notification (`removed` + `posted` trong cùng 1 ms).

## 4. Background Execution & Target Android SDK
- **Target Android SDK & Thiết bị test:** **Android 15** (`targetSdk = 35`; `minSdk` giữ theo mặc định `flutter.minSdkVersion` trừ khi có yêu cầu thay đổi).
- **Cơ chế chạy nền:** Chỉ sử dụng **`NotificationListenerService`** (không dùng thêm `Foreground Service` ở giai đoạn hiện tại).

## 5. UI Scope & State Management
- **State Management:** Thuần Flutter với **`ChangeNotifier` / `ValueNotifier`** (không dùng package state management bên thứ ba).
- **Phạm vi UI:** **Tối giản (1 màn hình chính)** phục vụ debug và vận hành nhanh:
  - Phase 1: Hiển thị trạng thái quyền `NotificationListenerService` + nút mở Android Settings, console hiển thị Raw Notification Log theo thời gian thực, nút Clear log và Copy log.
  - Các Phase sau: Bổ sung phần cấu hình IP/Port, trạng thái kết nối MCU và preview dữ liệu đã parse trên cùng màn hình chính.
  - Phase 2.5: Hiển thị ảnh Bitmap (`largeIcon`) kèm `largeIconHash` ngay trong thẻ Parsed Preview trên `HomeScreen`, và thêm màn hình `Trip History` để xem lại lịch sử chuyến đi & export JSON.

## 6. Bitmap Icon Caching & Trip Log Persistence (Phase 2.5)
- **Truyền & Cache ảnh Bitmap (`largeIcon`):**
  - Tầng Native (`MapsNotificationService.kt`) vẫn tính `largeIconHash` (16 ký tự hex SHA-256). Chỉ nén Bitmap sang PNG (`largeIconPng: ByteArray?`) và gửi qua `EventChannel` khi `largeIconHash` chưa được gửi trong phiên hoặc chưa tồn tại file `<filesDir>/icon_cache/<hash>.png`.
  - Tầng Flutter lưu `<filesDir>/icon_cache/<hash>.png` để hiển thị lại trong Parsed Preview và trong lịch sử Trip mà không tốn băng thông gửi lại byte trùng lặp.
- **Thư mục lưu trữ nội bộ:** Lấy `context.filesDir.absolutePath` qua `MethodChannel` (`getAppStorageDir`), không dùng thêm thư viện bên thứ ba.
- **Lưu trữ Trip Log:**
  - Mỗi chuyến đi được lưu thành 1 file JSON tại `<filesDir>/trips/trip_<startEpochMs>.json`.
  - **Tự động phân tách Trip:** Tự động bắt đầu trip mới khi nhận sự kiện `navigating` (hoặc `arrived`) đầu tiên; ghi nhận từng bước chỉ đường (`timestamp`, `largeIconHash`, `data` theo chuẩn `NavigationData`); tự động kết thúc trip khi nhận `stopped` (sau debounce 500 ms) hoặc `arrived`. Dữ liệu được ghi xuống file ngay theo từng bước để tránh mất log nếu app bị đóng đột ngột.

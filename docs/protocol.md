# NaviStream Protocol Specification

- **Protocol Version:** `1.0`
- **Scope:** Hợp đồng giao tiếp giữa **NaviStream Android App** (TCP Client) và **NaviStream MCU Firmware** (TCP Server) qua Wi-Fi LAN.
- **Chính sách đồng bộ:** Tài liệu này là chuẩn chung giữa hai repository độc lập (`navistream` và repo MCU). Không thay đổi cấu trúc gói tin, định dạng bitmap hoặc quy ước TCP khi chưa chốt tăng phiên bản (`1.1` / `2.0`) và cập nhật đồng thời ở cả hai repository.

---

## 1. Network Topology & TCP Transport

| Thuộc tính | Quy định chuẩn (`v1.0`) |
|---|---|
| **Mô hình mạng** | Wi-Fi **STA Mode** — Điện thoại phát Mobile Hotspot cho MCU kết nối, hoặc cả điện thoại và MCU cùng kết nối chung một Router LAN. |
| **Vai trò TCP** | **MCU = TCP Server** (lắng nghe kết nối đến), **App Android = TCP Client** (chủ động kết nối tới IP/Port tĩnh của MCU). |
| **Endpoint mặc định** | Port `8080` (IP tham chiếu mặc định trên UI app: `192.168.1.50`, người dùng chỉnh sửa được trên app). |
| **Đóng khung bản tin (Framing)** | **Raw TCP JSON Line** — Mỗi bản tin là một chuỗi JSON 1 dòng (không chứa `\r` hoặc `\n` bên trong), kết thúc bằng ký tự newline `\n` (`0x0A`). |
| **Bảng mã** | **ASCII-only** (UTF-8 tương thích ASCII, toàn bộ chuỗi tiếng Việt đã được chuyển sang không dấu). |
| **Tùy chọn phía Client (Android)** | Connect timeout `5s`, bật `TCP_NODELAY` (best-effort), tự động kết nối lại tối đa `5` lần (trễ `3s`/lần) khi rớt kết nối bất ngờ; dừng hẳn khi người dùng bấm ngắt kết nối. |
| **Buffer nhận khuyến nghị (MCU)** | Tối thiểu `512 bytes`, khuyến nghị `1024 bytes` cho mỗi dòng JSON để đủ chứa `ico` (`172` ký tự) cùng các trường text dài (`str`). |

---

## 2. JSON Payload Schema (`v1.0`)

Mỗi dòng gửi từ Android sang MCU là một JSON object phẳng gồm đúng **7 trường** (không còn trường `"dir"`):

```json
{"st":1,"dist":"700 m","str":"D. Le Van Viet","ico":"<172-chars-base64>","dur":"25 phut","rem":"13 km","eta":"15:35"}
```

| Key | Kiểu | Bắt buộc | Ý nghĩa & Ràng buộc |
|---|---|---|---|
| `st` | `int` | Có | Trạng thái chỉ đường: `0` = `stopped`, `1` = `navigating`, `2` = `arrived`. |
| `dist` | `string` | Có | Khoảng cách tới điểm rẽ tiếp theo (vd: `"700 m"`, `"1.2 km"`). Rỗng `""` khi `st: 0`. |
| `str` | `string` | Có | Tên đường / chỉ dẫn hiện tại, đã chuẩn hóa không dấu (vd: `"D. Le Van Viet"`). Rỗng `""` khi `st: 0`. |
| `ico` | `string` | Có | Bitmap mũi tên 1-bit `32×32` (`128` byte) mã hóa Base64 (`172` ký tự khi có icon; `""` khi `st: 0` hoặc notification không có `largeIcon`). |
| `dur` | `string` | Có | Thời gian dự kiến còn lại (vd: `"25 phut"`, `"1 gio 10 phut"`). Có thể là `""` nếu không parse được. |
| `rem` | `string` | Có | Quãng đường còn lại tới đích (vd: `"13 km"`). Có thể là `""` nếu không parse được. |
| `eta` | `string` | Có | Giờ dự kiến đến (vd: `"15:35"`, đã lược bỏ tiền tố `"Dự kiến "` / `"ETA "`). Có thể là `""`. |

### Ngữ nghĩa chuyển trạng thái phía App
- **`st: 1` (`navigating`):** Đang dẫn đường. App chỉ gửi khi payload JSON thay đổi so với gói vừa gửi ngay trước đó (khử trùng lặp).
- **`st: 2` (`arrived`):** Đã tới đích (nhận diện từ các từ khóa `den noi`, `da den`, `dich den`, `arrived`, `destination`). `ico` có thể rỗng `""` hoặc vẫn mang icon cuối từ Google Maps.
- **`st: 0` (`stopped`):** Dừng chỉ đường. Chỉ được phát sau khi thông báo navigation bị gỡ ổn định quá **500 ms** (debounce để tránh nhấp nháy khi Google Maps cập nhật thông báo). Toàn bộ trường chuỗi đều là `""`.
- **Đồng bộ khi vừa kết nối / kết nối lại:** Nếu Google Maps đang ở trạng thái `navigating` hoặc `arrived` tại thời điểm TCP vừa kết nối lại, App Android sẽ chủ động gửi lại gói trạng thái mới nhất sang MCU.

---

## 3. Quy chuẩn Bitmap đơn sắc `ico` (1-bit 32×32)

Thay vì gửi tên hướng rẽ cố định, App Android xử lý trực tiếp icon từ Google Maps và gửi sẵn ảnh bitmap đơn sắc để MCU vẽ trực tiếp lên màn hình OLED/TFT:

1. **Kích thước & dung lượng:** `32 × 32` pixel = `1024` pixel = **`128` byte** (`4` byte / hàng × `32` hàng).
2. **Ngưỡng nhị phân:** Từ kênh Alpha của ảnh gốc `32×32`, pixel có `alpha > 128` được gán bit `1` (pixel sáng/vẽ), ngược lại là bit `0` (nền).
3. **Thứ tự bit (Bit Packing):** **Horizontal row-major, MSB-first** (tương thích trực tiếp với `Adafruit_GFX::drawBitmap`, `TFT_eSPI::drawBitmap`, và buffer 1-bit row-major của LVGL):
   ```c
   // Vị trí của pixel (x, y) với x in [0..31], y in [0..31]:
   uint16_t byteIndex = y * 4 + (x >> 3);
   uint8_t  bitMask   = 0x80 >> (x & 7);
   bool     pixelOn   = (bitmap[byteIndex] & bitMask) != 0;
   ```
4. **Mã hóa truyền tải:** 128 byte được mã hóa Base64 chuẩn (`RFC 4648`, có padding `=`), tạo thành chuỗi dài cố định **`172` ký tự** (vì $\lceil 128 / 3 \rceil \times 4 = 172$).
5. **Xử lý khi `ico` rỗng (`""`):** MCU không được cố decode chuỗi rỗng; hãy xóa vùng hiển thị icon (hoặc chuyển sang màn hình chờ/đã đến đích tùy theo `st`).

---

## 4. Golden Test Fixtures (Gói mẫu chuẩn để test MCU)

Các dòng dưới đây khớp **byte-for-byte** với đầu ra thực tế từ App Android (`buildSampleTestNavigationData()` trong `Send Test` và `NavigationData.stopped()`), dùng để viết unit test cho bộ parser/Base64 trên MCU hoặc gửi thử qua TCP bằng script PC.

### Fixture 1 — `navigating` (Gói `Send Test` chính thức từ App Android)
```json
{"st":1,"dist":"700 m","str":"D. Le Van Viet","ico":"AAAAAAAAAAAAAAAAAAAAAAABgAAAA8AAAAfgAAAP8AAAH/gAAD/8AAB//gAA//8AAf//gAADwAAAA8AAAAPAAAADwAAAA8AAAAPAAAADwAAAA8AAAAPAAAADwAAAA8AAAAPAAAADwAAAA8AAAAPAAAAAAAAAAAAAAAAAAAAAAAA=","dur":"25 phut","rem":"13 km","eta":"15:35"}
```

- Độ dài `ico`: `172` ký tự Base64.
- Mảng `128` byte sau khi decode Base64 (hex, 4 byte/hàng từ `y = 0` đến `y = 31` — hình mũi tên chỉ lên ở giữa lưới `32×32`):
  ```text
  Row 00..03: 00 00 00 00 | 00 00 00 00 | 00 00 00 00 | 00 00 00 00
  Row 04..07: 00 01 80 00 | 00 03 c0 00 | 00 07 e0 00 | 00 0f f0 00
  Row 08..11: 00 1f f8 00 | 00 3f fc 00 | 00 7f fe 00 | 00 ff ff 00
  Row 12..15: 01 ff ff 80 | 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00
  Row 16..19: 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00
  Row 20..23: 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00
  Row 24..27: 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00 | 00 03 c0 00
  Row 28..31: 00 00 00 00 | 00 00 00 00 | 00 00 00 00 | 00 00 00 00
  ```

### Fixture 2 — `arrived` (Đã tới đích)
```json
{"st":2,"dist":"0 m","str":"Da den dich","ico":"","dur":"0 phut","rem":"0 m","eta":"15:40"}
```

### Fixture 3 — `stopped` (Dừng chỉ đường)
```json
{"st":0,"dist":"","str":"","ico":"","dur":"","rem":"","eta":""}
```

---

## 5. Checklist triển khai phía MCU & Quy tắc nâng cấp

### Checklist tối thiểu cho Firmware MCU
- [ ] Kết nối Wi-Fi STA (Hotspot điện thoại hoặc Router LAN) và khởi chạy TCP Server trên cổng mặc định `8080`.
- [ ] Đọc stream TCP theo dòng kết thúc bằng `\n` (loại bỏ `\r` nếu có, bỏ qua dòng rỗng, giới hạn độ dài buffer tránh tràn bộ nhớ).
- [ ] Parse JSON an toàn (chấp nhận thiếu/rỗng trường string, chỉ xử lý khi JSON hợp lệ và có `st`).
- [ ] Decode Base64 trường `ico` khi không rỗng và kiểm tra đúng `128` byte đầu ra trước khi gọi hàm vẽ `32×32`.
- [ ] Xử lý đủ 3 trạng thái `st = 0 / 1 / 2` trên màn hình và hiển thị trạng thái chờ khi TCP client ngắt kết nối.

### Quy tắc nâng cấp phiên bản Protocol
- **Thay đổi tương thích ngược** (vd: thêm trường mới tùy chọn, MCU bỏ qua key lạ): tăng minor (`1.0` → `1.1`).
- **Thay đổi phá vỡ tương thích** (đổi key, đổi kích thước/bit-order bitmap, đổi TCP framing): tăng major (`1.0` → `2.0`).
- Mọi thay đổi phải cập nhật cùng lúc file `docs/protocol.md` ở cả repo **Android (`navistream`)** và repo **MCU**.

# AGENTS.md — Quy tắc Quản trị Quy trình Dự án NaviStream

Tài liệu này quy định các nguyên tắc bắt buộc cho mọi phiên làm việc (agent sessions) trong dự án **NaviStream** (Flutter Android: bắt thông báo chỉ đường Google Maps -> parse -> gửi JSON qua Wi-Fi sang MCU).

---

## 1. Zero-Assumption Gate (Cổng Kiểm soát Không Suy diễn)
- Tuyệt đối **không tự ý suy diễn** các chi tiết kỹ thuật chưa được chốt trong `docs/context.md` (giao thức truyền tải, IP/Port, JSON schema, thư viện bên thứ ba, cơ chế chạy nền, cấu trúc notification của Google Maps, v.v.).
- Khi gặp điểm chưa rõ hoặc phát sinh quyết định kiến trúc mới, **bắt buộc dừng lại hỏi xác nhận** từ chủ dự án trước khi viết code.

## 2. Kiến trúc Tách tầng (Separation of Concerns)
Mọi mã nguồn phải tuân thủ ranh giới trách nhiệm giữa các tầng:
- **`android/...` (Kotlin Native):**
  - Chỉ chịu trách nhiệm lắng nghe `NotificationListenerService`, lọc gói `com.google.android.apps.maps` và đẩy dữ liệu thô (raw payload) qua Platform Channel (`EventChannel` / `MethodChannel`).
  - Không chứa logic parse nội dung chỉ đường hay logic mạng/Wi-Fi.
- **`lib/core/parser/`:**
  - Tách độc lập hoàn toàn với tầng Native và Transport để dễ cập nhật khi Google Maps thay đổi format thông báo và dễ viết unit test thuần Dart.
- **`lib/core/transport/`:**
  - Sử dụng Abstract class / Interface (`McuTransport`) làm hợp đồng giao tiếp chung để dễ thay đổi giao thức Wi-Fi (TCP/UDP/WebSocket/HTTP) hoặc mở rộng sang BLE trong tương lai mà không ảnh hưởng các tầng khác.
- **`lib/presentation/`:**
  - Tầng UI tách biệt hoàn toàn khỏi business logic, chỉ giao tiếp qua state/controller đã định nghĩa.

## 3. Phased Execution & Scope Lock (Thực thi theo Phase & Khóa Phạm vi)
- Chỉ triển khai mã nguồn đúng trong phạm vi của Phase đang thực hiện được ghi nhận tại `docs/progress.md`.
- Không tự ý chỉnh sửa hoặc thêm tính năng sang tầng khác ngoài phạm vi Phase hiện tại.
- **Quy trình kết thúc mỗi Phase (bắt buộc):**
  1. Chạy `flutter analyze` và đảm bảo không có lỗi/cảnh báo mới.
  2. Chạy `flutter test` (nếu Phase có unit/widget test).
  3. Cập nhật trạng thái hoàn thành vào `docs/progress.md`.
  4. **DỪNG LẠI** báo cáo kết quả và chờ xác nhận trước khi sang Phase tiếp theo.

## 4. Context Sync (Đồng bộ Ngữ cảnh)
- Mỗi khi có quyết định kỹ thuật mới được chốt (giao thức, schema, SDK, state management, v.v.), **bắt buộc cập nhật ngay** vào `docs/context.md` trước hoặc ngay khi bắt đầu triển khai.
- **Protocol Sync:** Mọi thay đổi ảnh hưởng đến giao tiếp Wi-Fi TCP, JSON schema hoặc định dạng bitmap 1-bit `32×32` phải được chốt nâng phiên bản trong `docs/protocol.md` và đồng bộ sang repository MCU độc lập.
- Ngôn ngữ giao tiếp và tài liệu: **Tiếng Việt**; tên file, thư mục, symbol và thuật ngữ kỹ thuật dùng **Tiếng Anh chuẩn**.

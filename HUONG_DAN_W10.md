# W10 – chủ shop sửa dữ liệu ngay trên web

## Có gì mới
Vai trò **chủ shop** có thêm tab **Quản lý › Sản phẩm**:
- Sửa tên, giá, kích thước, số lượng của từng mẫu (có nút tăng/giảm số lượng). Lưu xong khách thấy ngay.
- **Thêm mẫu mới** và chọn ảnh: mẫu đó tra cứu được bằng ảnh ngay, không phải dựng lại chỉ mục bằng lệnh.
- **Thêm ảnh khác** cho mẫu có sẵn (nhiều ảnh cho một mẫu giúp tra cứu đúng hơn).
- **Ngừng bán**: ẩn mẫu khỏi khách và khỏi kết quả tra cứu; bật lại khi bán tiếp.
- **Xoá mẫu**: biến mất khỏi web và khỏi Google Sheet (đơn hàng cũ vẫn giữ).
- **Lấy lại số liệu từ Google Sheet**: bỏ các chỗ đã sửa trên web của một mẫu, lấy theo Sheet (dùng khi chị sửa trực tiếp trên Sheet).

Số liệu sửa trên web lưu ở `data/catalog_edits.json` và được ưu tiên hơn Google Sheet. Google Sheet (nếu vẫn cấu hình) chỉ còn là nguồn nhập ban đầu: mẫu nào chưa sửa trên web thì vẫn lấy từ Sheet. Ảnh mới lưu trong `data/catalog/<mã mẫu>/`, vector vào `data/index.npy` và `data/ids.json`. Thư mục `data/` đã được gắn vào Docker nên không mất khi khởi động lại.

## Cách cập nhật
1. Giải nén đè vào thư mục `lm` (file mới: `api/catalog_store.py`, `api/tests/test_catalog_edit.py`; file đổi: `api/main.py`, `app/lib/main.dart`).
2. Chạy:
```powershell
cd D:\DoAn\LookMatch_W3_scaffold\lm
python -m pytest -q          # kỳ vọng: 142 passed
cd app
flutter build web --dart-define=LOOKMATCH_API_BASE=same
cd ..
docker compose up -d --build
```
3. Mở web, Ctrl+F5, đăng nhập chủ shop, vào Quản lý › Sản phẩm.

## Nên sao lưu
Thư mục `data/` giờ chứa dữ liệu thật của shop (sửa đổi, ảnh, chỉ mục, đơn hàng, tài khoản). Copy thư mục này ra chỗ khác mỗi tuần.

## Giới hạn đã biết
- Chỉ chủ shop sửa được danh mục; nhân viên chỉ xem.
- Chưa có nhật ký ai sửa gì lúc nào.
- Chưa xoá được từng ảnh riêng của một mẫu.
- Đơn hàng vẫn chưa xuất sang Google Sheet.

## Ghi sang Google Sheet (thêm, sửa, ngừng bán, xoá đều cập nhật theo)
Mỗi lần chủ shop lưu, máy chủ gửi một dòng sang Google Apps Script (cùng đường dẫn và khoá đang dùng để ghi nhật ký), script ghi vào tab `danh_muc`: sửa thì cập nhật đúng hàng của mẫu, thêm thì thêm hàng cuối, xoá thì xoá hàng, ngừng bán thì ghi `x` vào cột `ngung_ban` (script tự thêm cột này nếu chưa có). Mất mạng thì dòng xếp hàng đợi và gửi lại theo đúng thứ tự ở lần lưu kế tiếp.

**Cần làm một lần:**
1. Mở Google Sheet › Tiện ích mở rộng › Apps Script. Dán đè nội dung file `integration/apps_script.gs` mới.
2. Triển khai › Quản lý bản triển khai › Sửa (bút chì) › Phiên bản: **Phiên bản mới** › Triển khai. Không tạo bản triển khai mới để URL giữ nguyên. Khoá `KEY` giữ nguyên ở Thuộc tính tập lệnh.
3. Lần đầu script có thể xin cấp quyền sửa bảng tính: chọn tài khoản của anh và cho phép.
4. `.env` phải có `LOOKMATCH_LOG_WEBHOOK` và `LOOKMATCH_LOG_KEY` như đang dùng để ghi nhật ký (không cần đổi).

**Thử:** sửa giá một mẫu thử trên web, vài giây sau mở tab `danh_muc` thấy hàng đó đổi. Thêm mẫu thử thì thấy hàng mới; xoá thì hàng mất.

**Lưu ý:** cột `ngung_ban` ghi `x` trực tiếp trên Sheet cũng ẩn mẫu khỏi khách (trừ khi chủ shop đã bán lại trên web). Sửa trực tiếp trên Sheet một ô mà web đã sửa trước đó thì web chưa lấy: bấm "Lấy lại số liệu từ Google Sheet" ở mẫu đó.

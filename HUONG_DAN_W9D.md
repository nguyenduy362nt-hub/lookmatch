# W9d – sửa 5 điểm sau khi thử web

Giải nén đè vào thư mục `lm` (giữ nguyên đường dẫn `app/lib/main.dart`, `api/...`).

## Đã sửa
1. Giỏ hàng có chọn loại và cỡ (Bộ 4 món / Ga lẻ, m8 / m6 / m4). Đơn lưu thêm trường `loai`; nhân viên nhập giá theo từng loại; tồn kho tính chung cho mọi loại của cùng một mẫu.
2. Bong bóng Zalo mặc định ở góc phải, phía trên nút "Chọn ảnh mẫu", không còn che chữ.
3. Dòng hướng dẫn thứ 3 ở trang Tra cứu (khách) nói về giỏ hàng.
4. Thông báo "Đã thêm vào giỏ" tự tắt sau 3 giây.
5. Lỗi khi gửi đơn hiện ngay phía trên nút Gửi.

Danh sách loại/cỡ nằm ở hằng `kLoaiOptions` trong `app/lib/main.dart`; sửa tên hoặc thêm loại ở đó.

## Chạy lại
```powershell
cd D:\DoAn\LookMatch_W3_scaffold\lm
.\.venv\Scripts\Activate.ps1
python -m pytest -q api\tests          # trước đây 125 passed, giờ thêm 1 test nên phải thấy 126 passed
cd app
flutter build web --dart-define=LOOKMATCH_API_BASE=same
cd ..
docker compose up -d --build
```
Sau đó mở http://localhost:8000 và bấm Ctrl+F5.

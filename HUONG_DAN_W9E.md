# W9e – sửa số lượng trên Google Sheet, web tự cập nhật

## Đã đổi
- Máy chủ đọc lại Google Sheet mỗi 20 giây (trước là 5 phút). Biến `LOOKMATCH_CATALOG_TTL` mặc định 20.
- Trang Sản phẩm trên web tự tải lại âm thầm mỗi 20 giây (không nhấp nháy, không mất ô tìm kiếm).
- Nhân viên/chủ shop vẫn có nút "Làm mới danh mục" nếu muốn cập nhật ngay.

## Cần làm trên máy
1. Giải nén đè vào thư mục `lm`.
2. Mở file `.env` (KHÔNG dùng `.env.example`): tìm dòng `LOOKMATCH_CATALOG_TTL=300` và sửa thành `LOOKMATCH_CATALOG_TTL=20` (nếu không có dòng này thì thôi, mặc định đã là 20).
3. Chạy:
```powershell
cd D:\DoAn\LookMatch_W3_scaffold\lm
cd app
flutter build web --dart-define=LOOKMATCH_API_BASE=same
cd ..
docker compose up -d --build
```
4. Mở web, bấm Ctrl+F5.

## Độ trễ do Google (quan trọng)
Máy chủ đọc Sheet qua địa chỉ CSV đã "Xuất bản lên web". Chính Google có thể giữ bản cũ vài phút trước khi cập nhật địa chỉ này, nên sửa số xong có khi phải đợi thêm. Muốn nhanh hơn, đổi `LOOKMATCH_CATALOG_CSV_URL` trong `.env` sang địa chỉ xuất trực tiếp (Sheet phải để "Bất kỳ ai có đường liên kết đều xem được"):

`https://docs.google.com/spreadsheets/d/<ID_SHEET>/export?format=csv&gid=<GID_TAB_danh_muc>`

`<ID_SHEET>` là đoạn giữa `/d/` và `/edit` trên thanh địa chỉ; `<GID_TAB_danh_muc>` là số sau `gid=` khi bạn đang mở tab `danh_muc`. Sau khi đổi `.env`, chạy `docker compose up -d --force-recreate`.

## Thử
Sửa số lượng một mẫu trong Sheet, chờ khoảng 30–60 giây rồi nhìn tab Sản phẩm (không cần bấm gì): số "Còn hàng: N sản phẩm" tự đổi. Về 0 thì chuyển thành "Hết hàng", từ 1 đến 5 thì "Sắp hết".

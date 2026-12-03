# Hướng dẫn chạy thử tuần 8 (đường hầm Cloudflare)

## 0. Trước khi chạy
- Đổi LOOKMATCH_API_KEY và LOOKMATCH_LOG_KEY (đã từng lộ), sửa trong `.env` và Script Properties của Apps Script.
- Không đưa data/, .env, URL webhook lên GitHub hay vào ảnh báo cáo.

## 1. Build web (từ thư mục lm\app)
    flutter build web --dart-define=LOOKMATCH_API_BASE=same --dart-define=LOOKMATCH_API_KEY=<khoá trong .env>
Kết quả ở `app\build\web`.

## 2. Chạy máy chủ phục vụ luôn web
Thêm vào `.env`:
    LOOKMATCH_TRUST_PROXY=true
    LOOKMATCH_WEB_DIR=/web
Trong docker-compose.yml, mục volumes của dịch vụ api thêm: `./app/build/web:/web:ro`
Rồi `docker compose up --build -d` và mở http://127.0.0.1:8000 kiểm tra.
Lưu ý: CORS không còn cần vì cùng origin; LOOKMATCH_CORS_ORIGINS có thể đặt đúng URL đường hầm.

## 3. Mở đường hầm
    cloudflared tunnel --url http://127.0.0.1:8000
Gửi URL *.trycloudflare.com cho chủ shop. URL đổi mỗi lần chạy lại.

## 4. Ghi số liệu thật
- Ghi ngày bắt đầu, ai dùng (vai trò), thiết bị.
- Đo "Sau": bấm giờ từ lúc chọn ảnh đến khi có kết quả + giá, ít nhất 30 lần nếu được; ghi ngày, người đo, máy.
- Cuối tuần tải tab nhat_ky và phan_hoi thành CSV, chạy:
    python tools/pilot_report.py nhat_ky.csv phan_hoi.csv --tu <ngày bắt đầu>
- Xin chủ shop xác nhận bằng Zalo/email/phiếu; chụp ảnh, che thông tin cá nhân.
- Bạn cùng lớp dùng thử: ghi riêng và báo GVHD.

## 5. Lưu ý
Mã mới (LOOKMATCH_WEB_DIR trong api/main.py, LOOKMATCH_API_BASE trong main.dart) chưa có test tự động và chưa được chạy trên máy bạn khi viết; hãy chạy `pytest` và thử mở URL trước khi giao cho chủ shop.

# Cài tính năng #2 (Google Sheets) – làm theo thứ tự

## A. Tạo Google Sheet của shop (10 phút)
1. Tạo Google Sheet mới, đổi tên "LookMatch - Quý Hòa". Trang đầu đặt tên `danh_muc`.
2. Dòng 1 gõ đúng: `ma_mau | ten | gia | kich_thuoc` (mỗi chữ một ô).
3. Cột `ma_mau` điền 8 mã: canh_dao_xanh, dao_vang, hello_kitty_hong, hoa_xanh_duong, hoa_xanh_navy, panda_hong, panda_kem, soc_xanh_xam.
4. Cột `ten`, `gia`, `kich_thuoc`: điền theo thông tin THẬT chủ shop cung cấp. Không tự bịa giá.
5. Tệp > Chia sẻ > Công bố lên web > chọn trang `danh_muc`, định dạng **CSV** > Công bố > sao chép link. Đó là `LOOKMATCH_CATALOG_CSV_URL`.

## B. Webhook ghi nhật ký (10 phút)
1. Trong Sheet: Tiện ích mở rộng > Apps Script. Dán nội dung `integration/apps_script.gs`.
2. Cài đặt dự án (bánh răng) > Thuộc tính tập lệnh > Thêm: tên `KEY`, giá trị = chuỗi ngẫu nhiên dài (ví dụ 24 ký tự).
3. Triển khai > Tùy chọn triển khai mới > loại Ứng dụng web > Thực thi với tư cách: Tôi; Ai có quyền: Bất kỳ ai > Triển khai > cấp quyền > sao chép URL. Đó là `LOOKMATCH_LOG_WEBHOOK`.

## C. Chạy server (PowerShell, tại thư mục lm, đã bật venv)
```
$env:LOOKMATCH_CATALOG_CSV_URL="<link CSV>"
$env:LOOKMATCH_LOG_WEBHOOK="<URL webhook>"
$env:LOOKMATCH_LOG_KEY="<đúng giá trị KEY>"
python -m uvicorn api.main:app --port 8000
```
Không ghi 3 giá trị này vào file trong repo.

## D. Kiểm tra
- `python -m pytest -q` phải xanh (đã có 4 test mới).
- Chọn ảnh trong app: thấy tên + giá + câu trả lời mẫu; mở Sheet tab `nhat_ky` thấy thêm dòng mới.
- Tắt wifi rồi tìm: app vẫn ra tên/giá (nguồn "cache"); dòng nhật ký nằm ở `data/log_pending.jsonl`; bật wifi và khởi động lại server thì dòng đó được gửi bù.

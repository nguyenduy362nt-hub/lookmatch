# Hướng dẫn W06 (chạy trong D:\DoAn\LookMatch_W3_scaffold\lm)

## 1. Chép file (ghi đè)
Giải nén gói vào `lm`, chọn Replace khi hỏi. File mới/đổi:
api/main.py (v0.4.0), api/feedback.py, api/evaluation.py, api/sheets.py (không đổi),
api/tests/test_feedback.py, test_feedback_api.py, test_harvest.py,
eval/harvest_failures.py, eval/run_eval.py, integration/apps_script.gs, app/lib/main.dart

## 2. Chạy test (PowerShell, trong lm, đã bật .venv)
    python -m pytest -q
Kỳ vọng ~27 passed (9 cũ + 18 mới). Chép nguyên kết quả vào Bảng W6-2 / mục "Kết quả chạy toàn bộ".
Test nào đỏ thì GIỮ NGUYÊN dòng đỏ, ghi nguyên nhân + cách sửa (đề cho phép, thậm chí khuyến khích).
Lưu ý: test cũ test_sheets/test_search giờ tạo thêm thư mục data/queries; không sao, đã .gitignore.

## 3. Cập nhật Apps Script (bắt buộc, để tab phan_hoi có dữ liệu)
Mở Apps Script > dán đè apps_script.gs (KEY vẫn nằm ở Thuộc tính tập lệnh) >
Triển khai > Quản lý bản triển khai > bút chì > Phiên bản: "Phiên bản mới" > Triển khai.
(Không tạo bản triển khai mới, URL giữ nguyên.)

## 4. Chạy server + app như W05 (đặt 3 biến môi trường, uvicorn, flutter run -d chrome từ lm\app)
Chọn ảnh khách -> thấy hàng "Mẫu hạng 1 có đúng không?" -> bấm Đúng / Sai (chọn mã) / Shop không có.
Chụp Hình W6-1..3 (có ngày giờ).

## 5. Thu ca thật (việc QUAN TRỌNG NHẤT, chỉ em làm được)
- Dùng ảnh khách thật: eval/queries_raw/ và ảnh chủ shop gửi trên Zalo (kể cả ảnh KHÔNG có trong catalog thì bấm "Shop không có").
- Với MỖI ảnh: tìm trong app, nhìn mẫu hạng 1, bấm Đúng hoặc Sai + mã đúng (em xác định mã đúng bằng mắt / hỏi chủ shop).
- Mục tiêu tối thiểu: 30 ảnh thật, trong đó >=10 ca hệ thống trả sai thật. Nếu <10 ca sai: tiếp tục thêm ảnh khó
  (ảnh chụp màn hình, thiếu sáng, chụp cả giường, mẫu giống nhau khác màu). KHÔNG bấm Sai bừa để cho đủ số.
- Nhân viên/chủ shop bấm hộ càng tốt (nhãn càng đáng tin).

## 6. Gom ca + chạy eval
    python eval/make_scenarios.py                       (nếu chưa có eval/scenarios.csv)
    python eval/harvest_failures.py --simulated eval/scenarios.csv
Mở eval/cases.csv, xoá bớt ca mô phỏng dễ để còn ~10-20 ca mô phỏng (đề nói eval không được chỉ toàn ca dễ).
    python eval/run_eval.py
Ra: eval/report.md (tỉ lệ + bảng ca trượt), eval/hand_read.csv (10 ca để em đọc tay, điền cột em_doc_tay_dung_sai).
Nếu thấy "CẢNH BÁO ... không có trong chỉ mục": chạy python eval/build_index.py rồi chạy lại.

## 7. Điền tài liệu
Mở DACN_..._W06.docx, điền mọi ô chữ xanh bằng số/ảnh thật, sửa Chương 3 bằng lời của em,
xoá dòng ghi chú xanh, xuất PDF tên DACN_2380600360_NguyenQuocDuy_W06.pdf, nộp LMS + dán link repo/demo.

## 8. Lên GitHub
Upload các file .py/.gs/.dart/.md. File ẩn .gitignore sửa bằng nút bút chì trên GitHub: thêm các dòng
    eval/real/
    eval/cases.csv
    eval/report.md
    eval/hand_read.csv
    data/queries/
    data/feedback.jsonl
TUYỆT ĐỐI không đưa ảnh khách, KEY, URL webhook lên repo.

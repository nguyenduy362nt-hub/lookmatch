# Thêm ảnh mới của shop (giải nén gộp vào D:\DoAn\LookMatch_W3_scaffold\lm, chọn Replace)

Nội dung: data/catalog/ (18 mẫu mới, 1 ảnh mỗi mẫu) · eval/queries_raw/ (ảnh truy vấn (xem manifest)) · eval/manifest_real.csv
(nhãn do em xác nhận) · eval/import_real.py · api/evaluation.py + api/tests/test_harvest.py (cập nhật) · integration/danh_muc_moi.csv

1) Kiểm tra nhãn trước (BẮT BUỘC, 5 phút): mở eval\manifest_real.csv, xem từng dòng true_product có đúng không.
   Đặc biệt: mở data\catalog\hoa_hong_tim_nen_do\anh1.jpg và data\catalog\hoa_vang_nen_do\anh1.jpg.
   Nếu CÙNG họa tiết -> xoá thư mục hoa_hong_tim_nen_do khỏi catalog, và thêm vào manifest 1 dòng:
   eval/queries_raw/hoa_vang_nen_do_01.jpg,hoa_vang_nen_do,thuc,Ảnh khách thứ hai (chép ảnh từ ... vào queries_raw)
2) python -m pytest -q                      (kỳ vọng ~28 passed (9 cũ + 19 mới))
3) python eval/build_index.py               (NẠP LẠI CHỈ MỤC, nếu quên thì mẫu mới không bao giờ tìm thấy)
4) python eval/import_real.py               (thêm ca vào eval/cases.csv, in ra số ca theo nguồn)
5) python eval/run_eval.py                  (báo cáo eval/report.md)
6) Thêm 18 mã mẫu mới vào tab danh_muc của Google Sheet: dán các dòng trong integration/danh_muc_moi.csv
   (cột ten/gia/kich_thuoc để trống cho tới khi chủ shop xác nhận), rồi bấm làm mới danh mục trong app.
Không đưa ảnh khách/ảnh shop lên GitHub (data/ và eval/real/ đã nằm trong .gitignore).

Lưu ý khi đếm ca: các khung hình từ cùng một video (sao_xanh_be_do_video_*) KHÔNG độc lập với nhau; trong báo cáo ghi
"4 khung hình từ 1 video" chứ không gộp như 4 ảnh khách khác nhau. Các cặp ảnh gần như cùng lần chụp (hoa_lon_xanh_01,
duong_xi_xanh_denim_01) là ca dễ; ca khó nằm ở họ họa tiết sao (3 màu), kim cương (xanh ngọc/navy), lá dương xỉ.

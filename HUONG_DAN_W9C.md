# Tuần 9c – Web bán hàng: sản phẩm, giỏ hàng, đơn hàng, doanh thu

Bản này CHỒNG lên bản W9b (đăng nhập 3 vai trò + bong bóng Zalo). Cần chép đủ file của W9b trước nếu chưa có.

## Mỗi vai trò thấy gì
| Tab | Khách | Nhân viên | Chủ shop |
|---|---|---|---|
| **Tra cứu** bằng ảnh (nút "Thêm vào giỏ" cho khách) | có | có (kèm độ giống, sao chép tin, báo đúng/sai) | có |
| **Sản phẩm**: ảnh, giá, còn/sắp hết/hết + số lượng, tìm theo tên, lọc "Còn hàng" | có (thêm vào giỏ) | có (kèm mã mẫu) | có |
| **Giỏ hàng** + gửi đơn đặt hàng | có | – | – |
| **Đơn của tôi**: tra đơn bằng mã đơn + số điện thoại | có | – | – |
| **Đơn hàng**: danh sách, nhập giá, xác nhận → giao → hoàn thành / huỷ, nhắn Zalo khách, ghi đơn bán tại quầy | – | có | có |
| **Công việc**: hàng sắp hết/hết, ảnh khách "không thấy mẫu" | – | có | trong tab Quản lý |
| **Doanh thu**: theo ngày (7/30/90 ngày), hôm nay/7 ngày/tháng này, đơn hoàn thành, trung bình/đơn, sản phẩm bán chạy, đơn theo trạng thái | – | **không** | có |
| **Quản lý**: Hàng cần chú ý, Khách chưa tìm thấy, Thống kê, Nhân viên, Cài đặt (Zalo, tên shop) | – | – | có |

## Luồng bán hàng
1. Khách xem sản phẩm hoặc tra bằng ảnh → "Thêm vào giỏ" → nhập họ tên, số điện thoại, địa chỉ → **Gửi đơn đặt hàng** (nhận mã đơn dạng `DH261209-001`). Đây là YÊU CẦU đặt hàng, chưa có giá, chưa thanh toán trên app. Khách không tự đặt giá được.
2. Nhân viên mở tab **Đơn hàng** → bấm vào đơn → nhập đơn giá từng mẫu và phí giao → **Xác nhận đơn** → có thể nhắn Zalo khách ngay từ đơn → **Bắt đầu giao** → **Hoàn thành** (hoặc Huỷ).
3. Khách tra trạng thái ở **Đơn của tôi** bằng mã đơn + số điện thoại. Không cần nhắn hỏi shop.
4. Hàng bán trực tiếp hoặc chốt qua Zalo: nhân viên bấm **Ghi đơn tại quầy** (có đơn giá, hoàn thành ngay) để doanh thu đủ.
5. Chủ shop xem **Doanh thu**.

## Cài đặt
1. Chép đè file trong zip vào thư mục dự án `lm` (mới: `api/orders.py`, `api/tests/test_orders.py`, `api/tests/test_shop_api.py`; đã sửa: `api/main.py`, `api/shop.py`, `app/lib/main.dart`).
2. `python -m pytest -q api\tests` (phải xanh).
3. Build web (đang ở thư mục `lm`):
   ```
   cd app
   flutter build web --dart-define=LOOKMATCH_API_BASE=same
   cd ..
   ```
4. `docker compose up -d --build`, chờ 30–60 giây, vào web và nhấn Ctrl + F5.
5. **Ảnh sản phẩm**: server lấy ảnh đầu tiên trong `data\catalog\<mã mẫu>\` (cùng thư mục ảnh dùng để dựng chỉ mục). Mẫu nào không có ảnh thì hiện biểu tượng ảnh trống.
6. Thử theo thứ tự: Khách (thêm giỏ, gửi đơn, ghi lại mã đơn) → Nhân viên (nhập giá, xác nhận, hoàn thành) → Chủ shop (Doanh thu).

## Dữ liệu lưu ở đâu
- Đơn hàng: `data/orders.json`; tài khoản: `data/users.json`; cài đặt: `data/settings.json`; đếm lượt tra: `data/usage.log`. Tất cả nằm trong thư mục `data` (gắn vào Docker, còn sau khi build lại). **Sao lưu thư mục `data` thường xuyên**; xoá là mất đơn và doanh thu.

## Đã sửa so với bản trước
- Khách trước đó vẫn nhìn thấy thanh "độ giống (%)" ở kết quả tra cứu dù tài liệu W9 ghi là đã bỏ. Nay chỉ nhân viên và chủ shop thấy.

## Hạn chế (nói thẳng khi báo cáo)
- **Giao diện Flutter mới chưa được build và chạy thử bởi người viết** (phần máy chủ có 116 test tự động, phần Flutter chỉ qua kiểm cú pháp). Phải build, thử trên điện thoại và gửi lại lỗi nếu có.
- **Không có thanh toán trực tuyến**: tiền thu bằng cách của shop (COD/chuyển khoản/tiền mặt). App chỉ ghi nhận đơn và số tiền.
- **Không tự trừ tồn kho**: tồn kho vẫn do Google Sheet (cột `so_luong`), chị Tư phải cập nhật sau mỗi đơn. App không ghi vào Sheet.
- **Doanh thu chỉ gồm đơn ghi trong app**, tính theo ngày hoàn thành; hàng bán mà không ghi thì không được tính. Chưa có chi phí, giá vốn, lợi nhuận; chưa xuất Excel/CSV.
- Khách vào không cần mật khẩu: bất kỳ ai có link đều gửi được đơn (giới hạn 10 đơn/giờ/IP; tra đơn sai quá 8 lần/10 phút bị khoá tạm). Đơn rác có thể xuất hiện, nhân viên huỷ đơn.
- Chưa có thông báo đẩy: nhân viên phải mở tab Đơn hàng để thấy đơn mới (kéo xuống để làm mới).
- Chưa đo gì với khách thật: đừng nói "tiện hơn" hay "tăng doanh thu" khi chưa có số liệu và nhận xét của chị Tư.

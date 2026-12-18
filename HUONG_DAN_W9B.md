# Tuần 9b – Đăng nhập 3 vai trò + bong bóng Zalo

## Ai làm được gì
| | Khách | Nhân viên | Chủ shop |
|---|---|---|---|
| Vào app | bấm "Vào tra cứu ngay", không cần mật khẩu | tên đăng nhập + mật khẩu do chủ shop cấp | tên đăng nhập + mật khẩu trong `.env` |
| Tra cứu bằng ảnh, xem tên mẫu, giá, còn/sắp hết/hết và số lượng | có | có | có |
| Góp ý "Đúng mẫu mình cần" / "Không thấy mẫu của mình" | có | có | có |
| Xem độ giống (%), sao chép tin trả khách, báo mẫu đúng/sai, làm mới danh mục | không | có | có |
| Tab **Công việc**: hàng sắp hết/hết (kèm số lượng), hàng đợi ảnh khách "không thấy mẫu" + nút Đã xử lý | không | có | có |
| Tab **Tổng quan**: lượt tra hôm nay/7 ngày/tổng, góp ý của khách, tồn kho | không | không | có |
| Tab **Nhân viên**: tạo tài khoản, khoá/mở, đặt lại mật khẩu | không | không | có |
| Tab **Cài đặt**: đổi số Zalo và tên shop | không | không | có |
| Tự đổi mật khẩu | – | có | đổi trong `.env` |

Bong bóng **Zalo** (xanh, kéo thả được) hiện ở mọi màn hình, kể cả màn đăng nhập. Chạm vào thì mở app Zalo trên điện thoại (hoặc Zalo web trên máy tính) tới số Zalo của shop.
Quyền được máy chủ kiểm ở MỌI yêu cầu (khách gọi thẳng API chức năng nhân viên cũng bị 403); ẩn nút trên giao diện chỉ là phần trình bày.

## Cài đặt (làm theo thứ tự)
1. **Chép đè file** trong zip vào thư mục dự án `lm` (mới: `api/auth.py`, `api/shop.py`, 2 file test mới; đã sửa: `api/main.py`, `api/sheets.py`, `app/lib/main.dart`, `.env.example`).
2. **Thêm gói Flutter** (một lần): trong thư mục `lm\app` chạy `flutter pub add url_launcher`.
3. **Sửa `.env`** (mở bằng VS Code), thêm các dòng sau và điền giá trị thật:
   ```
   LOOKMATCH_REQUIRE_LOGIN=true
   LOOKMATCH_OWNER_USER=chushop
   LOOKMATCH_OWNER_PASSWORD=<mật khẩu chủ shop, ít nhất 8 ký tự>
   LOOKMATCH_SHOP_ZALO=<số Zalo của shop, ví dụ 09xxxxxxxx>
   LOOKMATCH_TRUST_PROXY=true
   ```
   Không đặt dấu nháy quanh giá trị. Không dán mật khẩu lên chat hay đưa vào báo cáo.
4. Chạy test: `python -m pytest -q api\tests` (phải xanh).
5. **Build web, lần này KHÔNG cần khoá API**:
   ```
   cd app
   flutter build web --dart-define=LOOKMATCH_API_BASE=same
   cd ..
   ```
6. `docker compose up -d --build`, chờ 30–60 giây, vào `http://127.0.0.1:8000` và nhấn Ctrl + F5.
7. Đăng nhập thử cả 3 mục. Chủ shop → tab Nhân viên → Thêm nhân viên → đăng xuất → đăng nhập bằng tài khoản vừa tạo.

## Việc cần làm trên Google Sheet (không đổi)
Cột `so_luong` (số nguyên) do chị Tư tự đếm kho và điền; app đọc lại sau tối đa 5 phút.

## Cách hoạt động (để trả lời hội đồng)
- Mật khẩu băm PBKDF2-HMAC-SHA256 (200.000 vòng, muối riêng); file `data/users.json` không chứa mật khẩu gốc.
- Phiên đăng nhập là token ký HMAC, hết hạn sau 12 giờ (nhân viên, chủ shop) hoặc 24 giờ (khách). Đổi mật khẩu hoặc khoá tài khoản thì token cũ vô hiệu ngay.
- Sai mật khẩu 5 lần trong 5 phút thì khoá tạm 5 phút theo (tên + IP); thêm khoá theo tên (20 lần/15 phút) chống đổi IP để đoán.
- Thông báo lỗi đăng nhập không cho biết tên đăng nhập có tồn tại hay không.
- Chủ shop tạo từ `.env`, đúng một tài khoản; quên mật khẩu thì sửa `.env` rồi chạy lại Docker.
- Khoá API không còn nằm trong bản web (khi `LOOKMATCH_REQUIRE_LOGIN=true`) – khắc phục hạn chế của W9.

## Hạn chế (nói thẳng khi báo cáo)
- **Mã Flutter mới chưa được build và chạy thử trên máy thật** (máy chủ có 93 test tự động; phần giao diện mới chỉ qua kiểm cú pháp). Phải build và thử trên điện thoại.
- **Khách vào không cần mật khẩu**: đây là "khách vãng lai", không có danh tính; ai có link đều lấy được token khách (chỉ giới hạn tần suất theo IP). Muốn chặn hẳn phải bắt khách đăng ký số điện thoại/OTP, chưa làm.
- Đăng nhập lưu trong bộ nhớ trình duyệt: tải lại trang là phải đăng nhập lại.
- Mỗi lần sai quá 5 lần, người lạ có thể khoá tạm tài khoản nhân viên 5 phút (đánh đổi của cơ chế khoá).
- App không sửa được Google Sheet: số lượng và giá vẫn sửa trên Sheet. Tab Công việc chỉ hiển thị và cảnh báo.
- Tổng quan chỉ đếm từ khi bật bản này (`data/usage.log`); tỉ lệ "đúng" là phản hồi tự nguyện của khách, không phải Recall@5.
- Một chủ shop duy nhất, chưa có nhật ký ai làm gì, chưa có xác thực hai lớp. Chưa có HTTPS riêng: khi dùng Cloudflare tunnel thì HTTPS do Cloudflare đảm nhiệm.

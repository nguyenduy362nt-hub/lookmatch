# Tuần 9 – Chế độ KHÁCH TỰ TRA

## Ý tưởng (theo góp ý của thầy: đặt mình vào vị trí khách hàng)
Trước: khách nhắn "mẫu này còn không?" → nhân viên tìm bằng app → nhân viên vào kho/Sheet kiểm → nhân viên trả lời.
Sau: khách tự gửi ảnh → app trả ngay mẫu giống nhất + tình trạng hàng + giá theo loại/cỡ. Nhân viên chỉ xử lý
ca khách bấm "Không thấy mẫu của mình" hoặc khách muốn chốt đơn.

## 1. Thêm cột tình trạng hàng trên Sheet (chủ shop tự điền, em KHÔNG tự bịa)
Tab `danh_muc`, thêm cột E tên đúng `con_hang`. Giá trị hiểu được: `còn`, `sắp hết`, `hết`
(không phân biệt hoa thường/dấu). Ô trống hoặc giá trị lạ → app hiện "Hỏi shop tình trạng hàng", KHÔNG nói còn hàng.
Chủ shop cập nhật cột này khi hết/nhập hàng; sau tối đa 5 phút (LOOKMATCH_CATALOG_TTL=300) khách thấy bản mới.
Cần chị Tư điền thật cho 30 mã; số lượng tồn chính xác chưa có (chỉ còn/sắp hết/hết).

### Cột số lượng `so_luong` (thêm ngày 09/12)
Thêm cột F tên đúng `so_luong`: số nguyên tồn kho thật của mẫu đó, chị Tư tự đếm và điền (không ước đoán).
- Có số lượng hợp lệ thì SỐ LƯỢNG quyết định trạng thái: 0 = hết; 1–5 = sắp hết (đổi ngưỡng bằng `LOOKMATCH_LOW_STOCK`); >5 = còn hàng.
  Web hiện "Còn hàng: 12 sản phẩm" / "Sắp hết hàng: chỉ còn 3 sản phẩm"; tin nhân viên sao chép cũng ghi số lượng.
- Ô trống hoặc không phải số nguyên ("nhiều", "3.5", "-2") thì dùng cột `con_hang` và KHÔNG hiện số.
- Số lượng chỉ đúng khi chị Tư cập nhật lại sau mỗi lần bán/nhập; web đọc lại Sheet sau tối đa 5 phút, nên có độ trễ.
- Đây là tổng số lượng của mẫu, chưa tách theo từng cỡ.

## 2. Cập nhật mã
Chép đè các file trong gói: api/main.py, api/sheets.py, api/feedback.py, app/lib/main.dart,
2 file test mới trong api/tests, .env.example (chỉ để tham khảo 2 biến mới). Thêm vào .env (không bắt buộc, có mặc định):
    LOOKMATCH_CATALOG_TTL=300
    LOOKMATCH_RETENTION_DAYS=30
Chạy `python -m pytest -q api\tests` (phải xanh).

## 3. Build và chạy
    cd app
    flutter build web --dart-define=LOOKMATCH_API_BASE=same --dart-define=LOOKMATCH_API_KEY=<khoá> --dart-define=LOOKMATCH_SHOP_CONTACT="Zalo 09xx xxx xxx"
    cd ..
    docker compose up -d --build
- Link cho KHÁCH: địa chỉ web bình thường.
- Link cho NHÂN VIÊN: thêm `?staff=1` sau địa chỉ (có thêm sao chép tin trả lời, làm mới danh mục, báo mẫu đúng).
  Đây chỉ là công tắc giao diện, không phải đăng nhập.
- `LOOKMATCH_SHOP_CONTACT` là thông tin liên hệ hiện cho khách: em tự điền số/Zalo thật của shop.

## 4. Khách thấy gì
Chọn ảnh → tên mẫu → huy hiệu Còn hàng/Sắp hết/Tạm hết/Hỏi shop → giá từng loại, từng cỡ → cách nhắn shop.
Khách chỉ có 2 nút góp ý: "Đúng mẫu mình cần" (ghi `dung`) và "Không thấy mẫu của mình" (ghi `khong_co`).
Tab phan_hoi vẫn dùng được với pilot_report.py; số "Đúng" lúc này là khách tự bấm, không phải nhân viên.

## 5. Còn thiếu / hạn chế (nói thẳng khi báo cáo)
- Mã Flutter mới đã qua kiểm cú pháp tự động nhưng CHƯA được build và thử trên máy em: phải `flutter build web` và thử bằng điện thoại.
- Tình trạng hàng chỉ đúng khi chủ shop cập nhật Sheet; app không đọc kho thật.
- Ảnh khách: giữ tối đa 30 ngày (đổi bằng LOOKMATCH_RETENTION_DAYS); lượt có phản hồi được giữ lâu hơn làm dữ liệu eval.
  Nên có câu thông báo cho khách (đã có trên màn hình đầu) và hỏi ý chị Tư về việc lưu ảnh.
- Khoá API nằm trong bản web, mọi người có link đều dùng được; chỉ có giới hạn tần suất theo IP (đặt LOOKMATCH_TRUST_PROXY=true khi đi qua Cloudflare).
- Chưa có ngưỡng "không có mẫu giống": hiện luôn trả 10 mẫu gần nhất. Cần dữ liệu ảnh thật của khách để chọn ngưỡng, không đặt bừa.
- Chưa đo gì với khách thật. Cần chị Tư thử và nhận xét rồi mới nói "nhanh hơn/tiện hơn".

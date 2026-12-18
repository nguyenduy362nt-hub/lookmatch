# LookMatch

**Xây dựng LookMatch: ứng dụng tìm sản phẩm chăn ga gối nệm từ ảnh khách gửi dựa trên truy hồi ảnh bằng vector đặc trưng**

Đồ án chuyên ngành CMP436, HK1 2026-2027, Khoa CNTT, HUTECH.
Sinh viên: Nguyễn Quốc Duy, MSSV 2380600360, lớp 23DTHC4. GVHD: TS. Nguyễn Quang Trung.
Shop thí điểm: Quý Hòa (chủ shop: chị Tư).

> Giải quyết việc **nhân viên shop chăn ga gối nệm online mất vài phút và hay nhầm khi tìm mẫu từ ảnh khách gửi**: khách (hoặc nhân viên) gửi ảnh, hệ thống trả 5 mẫu giống nhất cùng tên, giá, tình trạng hàng.

**Phiên bản: v1.0** (tag `v1.0`).
**Demo:** video 3-5 phút: `<dán link video>` · web chạy thử: `<dán link, đường hầm tạm đổi mỗi lần bật>`.

## Có gì trong bản này

- Tra cứu bằng ảnh: CLIP ViT-B/32 (vector 512 chiều), cosine, top-5; API FastAPI, web Flutter.
- **Chủ shop tự sửa dữ liệu ngay trên web** (Quản lý › Sản phẩm): tên, giá, kích thước, số lượng, thêm mẫu mới kèm ảnh (tra cứu bằng ảnh được ngay), ngừng bán, xoá. Khách thấy ngay. **Mỗi thay đổi tự ghi sang Google Sheet** (tab `danh_muc`, qua Apps Script `integration/apps_script.gs`); mất mạng thì xếp hàng gửi lại đúng thứ tự. Số liệu lưu ở `data/catalog_edits.json`, ô đã sửa trên web được ưu tiên hơn Sheet.
- Nhật ký tra cứu và phản hồi Đúng/Sai ghi vào Sheet; mỗi ca sai thành một ca đánh giá.
- Ba vai trò (khách, nhân viên, chủ shop), giỏ hàng, đơn hàng, doanh thu (chỉ tính đơn hoàn thành).
- **Ứng dụng Android (APK):** cùng mã Flutter, cài trực tiếp lên điện thoại. Địa chỉ máy chủ nhập ngay trong app (màn đăng nhập › Máy chủ), nên đường hầm đổi địa chỉ thì không cần build lại.
- **Đặt hàng xong mở Zalo của chủ shop:** app sao chép sẵn nội dung đơn, khách dán vào khung chat để trao đổi giá, phí giao hàng, cách thanh toán (chưa có thanh toán trực tuyến).
- Bảo mật đầu vào, Docker, CI (GitHub Actions), 143 test tự động.
- **Sao lưu:** thư mục `data/` chứa dữ liệu thật của shop (sửa đổi, ảnh, chỉ mục, đơn, tài khoản); copy ra nơi khác mỗi tuần.

## Cách chạy

Yêu cầu: Docker Desktop. Muốn build lại web cần thêm Flutter.

1. Sao chép `.env.example` thành `.env` và điền giá trị của em (không đưa `.env` lên repo). Các biến chính:
   - `LOOKMATCH_CATALOG_CSV_URL`: đường dẫn CSV của tab `danh_muc`
   - `LOOKMATCH_CATALOG_TTL`: số giây giữ danh mục trước khi đọc lại Sheet (nếu còn dùng Sheet, khuyến nghị 20)
   - `LOOKMATCH_LOG_WEBHOOK`, `LOOKMATCH_LOG_KEY`: ghi nhật ký lên Sheet (tuỳ chọn)
   - mật khẩu tài khoản chủ shop (đặt ít nhất 12 ký tự)
2. Dựng chỉ mục từ ảnh catalog (ảnh catalog không có trên repo công khai): `python eval/build_index.py`
3. Chạy:

```powershell
docker compose up -d
```

4. Mở http://localhost:8000/ . Kiểm tra: `docker compose ps` thấy `lm-api-1` ở trạng thái Up.
5. (Tuỳ chọn) Cho người khác vào qua đường hầm: `cloudflared tunnel --url http://localhost:8000`. Đường dẫn mới mỗi lần chạy.

Build lại web khi sửa mã Flutter:

```powershell
cd app
flutter build web --dart-define=LOOKMATCH_API_BASE=same
cd ..
docker compose up -d --build
```

Chạy test: `python -m pytest -q` (kỳ vọng: 143 passed).

Sau khi tắt máy rồi bật lại: bật Docker Desktop, chạy `docker compose up -d`, mở lại đường hầm nếu cần (lấy đường dẫn mới).

### Cài app Android (APK)

```powershell
cd app
flutter pub get
flutter build apk --release
```

Cần quyền `INTERNET` trong `app/android/app/src/main/AndroidManifest.xml`. Tệp ra ở `app/build/app/outputs/flutter-apk/app-release.apk`; gửi sang điện thoại và cho phép cài từ nguồn không xác định. Mở app, ở màn đăng nhập bấm dòng "Máy chủ", dán đường dẫn `https://...` rồi bấm "Kiểm tra và lưu". Máy chủ phải đang chạy (máy tính bật, Docker, đường hầm). Nếu build lỗi trên Windows khi dự án và thư viện Flutter ở hai ổ đĩa khác nhau, thêm `kotlin.incremental=false` vào `app/android/gradle.properties`.

## Bảng trước-sau

| Chỉ số | Cách đo | Trước | Sau | Ngày đo | Bằng chứng |
|---|---|---|---|---|---|
| 1. Recall@5 | Ảnh khách gửi thật có nhãn mã sản phẩm | chưa đo | 14/15 = 93,3% (Recall@1: 8/15 = 53,3%). **Chưa đủ 50 ảnh nên chưa kết luận H1**; 4 khung hình cùng một video | 19/11/2026 | `eval/run_eval.py`, báo cáo mục 3.3.2, phụ lục C |
| 2. Thời gian tìm đúng sản phẩm (giây/lượt) | Bấm giờ thủ công trọn lượt đến khi sao chép câu trả lời | 29,76 s (5 lần, danh mục 12 mẫu, tìm tay) | 6,84 s trung bình (10 lần, 30 mẫu); app trả kết quả 1,52 s; máy chủ 188-617 ms | 03/12/2026 | báo cáo mục 3.7.3 |
| 3. Chủ shop đổi giá/số lượng | Số bước và thời gian từ lúc sửa đến lúc khách thấy | W09: sửa Google Sheet, chờ web đọc lại (tối đa 5 phút, sau đó 20 giây cộng độ trễ Google) | Sửa trên web (1 bước), khách thấy ngay; Sheet tự cập nhật theo (`<điền: thời gian đo>`) | `<ngày>` | báo cáo mục 3.11 |

Giả thuyết: H1 Recall@5 >= 80% trên >= 50 ảnh thật (chưa kết luận); H2 thời gian <= 20 giây (đạt theo số đo tự bấm của em, chưa phải bằng chứng chắc với nhân viên thật).

Điều **chưa làm**: đo DINOv2 để so với CLIP; thu đủ 50 ảnh thật; xuất đơn hàng sang Excel/Google Sheet; nhật ký ai sửa danh mục; đưa máy chủ lên đám mây chạy liên tục (hiện chạy trên máy tính của em); Zalo OA để chủ shop nhận thông báo đơn mới; đưa app lên Google Play.

## Cấu trúc repo

```
lookmatch/
  api/          # FastAPI: main.py, auth.py, orders.py, sheets.py, tests/
  app/          # Flutter (web và Android APK)
  eval/         # build_index.py, run_eval.py, diagnose.py, ...
  integration/  # apps_script.gs (webhook Google Sheet)
  docs/         # C4, ADR, ERD, thẻ mô hình, hướng dẫn người dùng
  .github/workflows/ci.yml
  docker-compose.yml, .env.example
```

## Nguồn và giấy phép

- Mô hình: CLIP (Radford và cộng sự, 2021), trọng số `openai/clip-vit-base-patch32`; so sánh với DINOv2 chỉ dựa trên tài liệu, chưa đo.
- Thư viện: FastAPI, PyTorch, Transformers, Flutter, pytest... theo giấy phép của từng thư viện (xem `api/requirements*.txt`, `app/pubspec.yaml`).
- Giấy phép mã nguồn của đồ án: `<chọn giấy phép và thêm file LICENSE>`.
- Ảnh catalog và ảnh khách do shop Quý Hòa cung cấp chỉ dùng cho đồ án, không đưa lên repo công khai; ảnh khách gửi tự xoá sau 30 ngày.
- Phần lớn mã và test được viết với sự hỗ trợ của Claude (Anthropic); xem `AI_LOG.md` và Phụ lục A của báo cáo.

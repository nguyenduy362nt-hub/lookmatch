# Build APK LookMatch (W10f) - cách C: link tunnel tạm, đổi link không cần build lại

## 1. Cập nhật code
Giải nén zip đè vào thư mục lm (file app/lib/main.dart). Rồi trong thư mục app chạy MỘT LẦN:

    cd app
    flutter pub add shared_preferences
    flutter pub get

## 2. Tạo thư mục android (chỉ nếu chưa có app\android)

    flutter create --platforms=android .

## 3. Sửa app\android\app\src\main\AndroidManifest.xml
Thêm trong thẻ <manifest>, phía TRÊN thẻ <application>:

    <uses-permission android:name="android.permission.INTERNET"/>
    <queries>
      <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent>
      <intent><action android:name="android.intent.action.DIAL"/><data android:scheme="tel"/></intent>
    </queries>

Đổi android:label="..." trong thẻ <application> thành LookMatch (tên hiện dưới icon).

## 4. Build

    flutter build apk --release

Không cần --dart-define nữa: địa chỉ máy chủ nhập ngay trong app. KHÔNG truyền LOOKMATCH_API_KEY vào APK.
File: app\build\app\outputs\flutter-apk\app-release.apk (gửi qua Zalo/USB, cho phép cài từ nguồn không xác định).

## 5. Dùng trên điện thoại
- Mở app, ở màn đăng nhập bấm dòng "Máy chủ: ... · Đổi", dán link tunnel hiện tại (https://....trycloudflare.com), bấm "Kiểm tra và lưu".
- Link tunnel đổi (tắt máy, bật lại): chỉ cần dán link mới, KHÔNG build lại APK.
- Cần build lại APK khi: sửa giao diện/chức năng trong main.dart. Sửa mẫu/giá/số lượng thì không.

## 6. Kiểm tra
Khách: tìm bằng ảnh, xem sản phẩm, thêm giỏ, nhắn Zalo. Nhân viên: đăng nhập, đơn hàng. Chủ shop: Quản lý > Sản phẩm, thêm/sửa, kiểm tra Google Sheet đổi theo. Chụp ảnh làm minh chứng.

## Giao diện sản phẩm mới
Huy hiệu tồn kho ngay trên ảnh (Còn hàng / Sắp hết · số / Tạm hết), mẫu hết hàng mờ đi, kích thước dưới tên, giá đậm hơn, nút "Tìm bằng ảnh" ở trang Sản phẩm.

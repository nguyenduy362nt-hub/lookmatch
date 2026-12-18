import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// Windows/Chrome -> http://localhost:8000 ; máy ảo Android -> http://10.0.2.2:8000
// Tuần 8: LOOKMATCH_API_BASE=same -> dùng cùng origin với trang web (chạy thử qua đường hầm); mặc định máy local
const _apiBaseEnv = String.fromEnvironment('LOOKMATCH_API_BASE', defaultValue: 'http://127.0.0.1:8000');
// Không còn final: bản APK cho đổi địa chỉ máy chủ ngay trên điện thoại (màn hình đăng nhập > "Máy chủ"), lưu bằng shared_preferences
String apiBase = _apiBaseEnv == 'same' ? Uri.base.origin : _apiBaseEnv;
const _kServerPref = 'lm_server_url';

// Chuẩn hoá địa chỉ người dùng dán: thêm https:// nếu thiếu, bỏ đường dẫn thừa; http chỉ cho địa chỉ trong máy/mạng nội bộ. Sai thì trả null.
String? normalizeServerUrl(String raw) {
  var t = raw.trim();
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'https://$t';
  final u = Uri.tryParse(t);
  if (u == null || u.host.isEmpty || (u.scheme != 'https' && u.scheme != 'http')) return null;
  final local = u.host == 'localhost' ||
      RegExp(r'^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)').hasMatch(u.host);
  if (u.scheme == 'http' && !local) return null;
  return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
}

Future<void> setServerUrl(String? url) async {
  apiBase = url ?? (_apiBaseEnv == 'same' ? Uri.base.origin : _apiBaseEnv);
  _thumbs.clear();
  try {
    final prefs = await SharedPreferences.getInstance();
    if (url == null) {
      await prefs.remove(_kServerPref);
    } else {
      await prefs.setString(_kServerPref, url);
    }
  } catch (_) {}
  shopCfg.load();
}

Future<void> serverDialog(BuildContext context) async {
  final ctl = TextEditingController(text: apiBase);
  String? msg;
  bool good = false;
  bool busy = false;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Địa chỉ máy chủ'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Dán địa chỉ do chủ shop gửi, ví dụ https://ten-link.trycloudflare.com. Khi chủ shop đổi link, bạn chỉ cần dán lại ở đây.',
              style: TextStyle(color: kMuted, height: 1.4, fontSize: 13)),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Địa chỉ máy chủ', prefixIcon: Icon(Icons.dns_outlined)),
          ),
          if (msg != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(msg!, style: TextStyle(color: good ? const Color(0xFF22C55E) : const Color(0xFFF87171), fontSize: 13)),
            ),
        ]),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(c), child: const Text('Đóng')),
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    await setServerUrl(null);
                    ctl.text = apiBase;
                    set(() {
                      good = true;
                      msg = 'Đã về địa chỉ mặc định.';
                    });
                  },
            child: const Text('Mặc định'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    final u = normalizeServerUrl(ctl.text);
                    if (u == null) {
                      set(() {
                        good = false;
                        msg = 'Địa chỉ chưa đúng. Hãy dán link bắt đầu bằng https://';
                      });
                      return;
                    }
                    set(() {
                      busy = true;
                      msg = null;
                    });
                    try {
                      final res = await http.get(Uri.parse('$u/public/config')).timeout(const Duration(seconds: 8));
                      if (res.statusCode == 200) {
                        await setServerUrl(u);
                        if (c.mounted) Navigator.pop(c);
                        return;
                      }
                      set(() {
                        good = false;
                        msg = 'Máy chủ trả về lỗi ${res.statusCode}. Kiểm tra lại link.';
                      });
                    } catch (_) {
                      set(() {
                        good = false;
                        msg = 'Không kết nối được. Kiểm tra link, mạng, và máy chủ của shop đang bật.';
                      });
                    }
                    set(() => busy = false);
                  },
            child: Text(busy ? 'Đang kiểm tra...' : 'Kiểm tra và lưu'),
          ),
        ],
      ),
    ),
  );
  ctl.dispose();
}
// Khoá API (kiểu cũ, tuỳ chọn): flutter build web --dart-define=LOOKMATCH_API_KEY=<khoá>. KHÔNG ghi cứng khoá trong code.
// Từ tuần 9b app dùng ĐĂNG NHẬP 3 vai trò (khách / nhân viên / chủ shop); khi server bật LOOKMATCH_REQUIRE_LOGIN=true
// thì không cần đưa khoá API vào bản build nữa.
const apiKey = String.fromEnvironment('LOOKMATCH_API_KEY');
// Cách liên hệ dự phòng nếu server chưa có số Zalo: --dart-define=LOOKMATCH_SHOP_CONTACT="Zalo 09xx xxx xxx"
const shopContact = String.fromEnvironment('LOOKMATCH_SHOP_CONTACT');
// Số ngày server giữ ảnh khách (khớp LOOKMATCH_RETENTION_DAYS trên server), chỉ để hiện thông báo
const retentionDays = String.fromEnvironment('LOOKMATCH_RETENTION_DAYS', defaultValue: '30');

// Phiên đăng nhập lưu trong bộ nhớ (tải lại trang là phải đăng nhập lại; không lưu mật khẩu hay token ra đĩa)
class Session extends ChangeNotifier {
  String token = '', role = '', name = '', username = '', notice = '';
  bool get loggedIn => token.isNotEmpty;
  bool get isStaff => role == 'nhan_vien' || role == 'chu_shop';
  bool get isOwner => role == 'chu_shop';
  String get roleLabel => role == 'chu_shop' ? 'Chủ shop' : role == 'nhan_vien' ? 'Nhân viên' : 'Khách';

  void start(Map<String, dynamic> j) {
    token = (j['token'] ?? '').toString();
    role = (j['role'] ?? '').toString();
    name = (j['name'] ?? '').toString();
    username = (j['username'] ?? '').toString();
    notice = '';
    notifyListeners();
  }

  void logout([String why = '']) {
    cart.reset();
    token = '';
    role = '';
    name = '';
    username = '';
    notice = why;
    notifyListeners();
  }
}

final session = Session();
// Giao diện nhân viên (sao chép tin trả lời, báo đúng/sai...) chỉ hiện khi đã đăng nhập bằng tài khoản nhân viên/chủ shop.
// Quyền thật được máy chủ kiểm lại ở mỗi yêu cầu; ẩn nút trên giao diện không thay cho phân quyền.
bool get staffMode => session.isStaff;
final messengerKey = GlobalKey<ScaffoldMessengerState>();

Map<String, String> authHeaders([Map<String, String>? extra]) => {
      if (session.token.isNotEmpty) 'Authorization': 'Bearer ${session.token}',
      if (apiKey.isNotEmpty) 'X-API-Key': apiKey,
      ...?extra,
    };

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}

// Gọi API có đăng nhập; trả JSON (Map) khi thành công, ném ApiError (thông báo tiếng Việt) khi lỗi.
Future<Map<String, dynamic>> api(String method, String path, {Map<String, dynamic>? body}) async {
  final uri = Uri.parse('$apiBase$path');
  final headers = authHeaders(body != null ? {'Content-Type': 'application/json'} : null);
  http.Response res;
  try {
    res = method == 'GET'
        ? await http.get(uri, headers: headers)
        : await http.post(uri, headers: headers, body: body == null ? null : jsonEncode(body));
  } catch (e) {
    throw ApiError('Không kết nối được server: $e');
  }
  dynamic b;
  try {
    b = jsonDecode(utf8.decode(res.bodyBytes));
  } catch (_) {
    b = <String, dynamic>{};
  }
  if (res.statusCode == 401 && session.loggedIn) {
    session.logout('Phiên đăng nhập đã hết hạn hoặc bị thu hồi, hãy đăng nhập lại.');
  }
  if (res.statusCode >= 200 && res.statusCode < 300) {
    return b is Map<String, dynamic> ? b : <String, dynamic>{};
  }
  throw ApiError(friendlyError(res.statusCode, b is Map ? b['detail'] : null));
}

// Thông tin công khai của shop (số Zalo, tên shop) lấy từ server để chủ shop đổi được mà không cần build lại app
class ShopConfig extends ChangeNotifier {
  String zalo = '';
  String shopName = 'Shop Quý Hòa';

  Future<void> load() async {
    try {
      final res = await http.get(Uri.parse('$apiBase/public/config'));
      if (res.statusCode == 200) {
        final b = jsonDecode(utf8.decode(res.bodyBytes));
        set((b['zalo'] ?? '').toString(), (b['shop_name'] ?? '').toString());
      }
    } catch (_) {}
  }

  void set(String z, String n) {
    zalo = z;
    if (n.isNotEmpty) shopName = n;
    notifyListeners();
  }
}

final shopCfg = ShopConfig();

String get zaloNumber {
  if (shopCfg.zalo.isNotEmpty) return shopCfg.zalo;
  final d = shopContact.replaceAll(RegExp(r'[^0-9]'), '');
  return d.length >= 9 ? d : '';
}

// Mở Zalo: trên điện thoại cài Zalo thì liên kết zalo.me mở thẳng app Zalo; trên máy tính mở Zalo web
Future<void> openZalo() => openZaloNumber(zaloNumber);

Future<void> openZaloNumber(String n) async {
  if (n.isEmpty) return;
  var ok = false;
  try {
    ok = await launchUrl(Uri.parse('https://zalo.me/$n'), mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok) {
    messengerKey.currentState?.showSnackBar(SnackBar(content: Text('Không mở được Zalo. Bạn hãy nhắn số $n nhé.')));
  }
}

String friendlyError(int status, dynamic detail) {
  final d = detail is String ? detail : '';
  switch (status) {
    case 413:
      return 'Ảnh quá lớn, hãy chọn ảnh nhỏ hơn 8 MB.';
    case 415:
      return 'Chỉ nhận ảnh JPEG, PNG hoặc WebP.';
    case 429:
      return d.isNotEmpty ? d : 'Bạn thao tác quá nhanh, chờ ít giây rồi thử lại.';
    default:
      return d.isNotEmpty ? d : 'Có lỗi (mã $status), hãy thử lại.';
  }
}

// ---- Giao diện (W07: sửa theo góp ý người dùng: đơn điệu, cần rõ cách dùng, cần thực tế hơn) ----
// Bảng màu kiểu công nghệ: nền xanh đen, nhấn chàm - xanh lơ
const kBg = Color(0xFF0B1020);
const kCard = Color(0xFF141B34);
const kBorder = Color(0xFF26304F);
const kMuted = Color(0xFF9AA4C7);
const kAccent = Color(0xFF6366F1);
const kAccent2 = Color(0xFF22D3EE);
const kGlow = Color(0x596366F1);
const kGrad = LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF22D3EE)]);

String nameOf(dynamic r) {
  final t = (r['ten'] ?? '').toString();
  return t.isNotEmpty ? t : (r['product_id'] ?? '').toString();
}

double scoreOf(dynamic r) {
  final s = double.tryParse((r['score'] ?? '0').toString()) ?? 0.0;
  return s.clamp(0.0, 1.0).toDouble();
}

String percentOf(dynamic r) => '${(scoreOf(r) * 100).round()}%';
String priceOf(dynamic r) => (r['gia'] ?? '').toString();
String sizeOf(dynamic r) => (r['kich_thuoc'] ?? '').toString();

// Tình trạng hàng do chủ shop ghi trên Sheet (cột con_hang). Trống/không rõ thì KHÔNG nói còn hàng.
String stockOf(dynamic r) => (r['con_hang'] ?? 'khong_ro').toString();
// Số lượng tồn (chỉ có khi chủ shop điền cột so_luong); null = không rõ, KHÔNG tự đoán
int? stockQty(dynamic r) {
  final v = r['so_luong'];
  return v is int ? v : int.tryParse((v ?? '').toString());
}

String stockLabel(String s, [int? qty]) {
  switch (s) {
    case 'con':
      return qty == null ? 'Còn hàng' : 'Còn hàng: $qty sản phẩm';
    case 'sap_het':
      return qty == null ? 'Sắp hết hàng' : 'Sắp hết hàng: chỉ còn $qty sản phẩm';
    case 'het':
      return 'Tạm hết hàng';
    default:
      return 'Hỏi shop tình trạng hàng';
  }
}

Color stockColor(String s) {
  switch (s) {
    case 'con':
      return const Color(0xFF22C55E);
    case 'sap_het':
      return const Color(0xFFF59E0B);
    case 'het':
      return const Color(0xFFF87171);
    default:
      return kMuted;
  }
}

IconData stockIcon(String s) {
  switch (s) {
    case 'con':
      return Icons.check_circle;
    case 'sap_het':
      return Icons.warning_amber_rounded;
    case 'het':
      return Icons.cancel;
    default:
      return Icons.help_outline;
  }
}

Widget stockBadge(String s, [int? qty]) {
  final c = stockColor(s);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: c.withOpacity(0.14),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: c.withOpacity(0.6)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(stockIcon(s), size: 16, color: c),
      const SizedBox(width: 6),
      Flexible(child: Text(stockLabel(s, qty), style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 13))),
    ]),
  );
}

// Giá theo loại/cỡ do chủ shop ghi, ngăn bằng dấu "|": mỗi loại một dòng cho khách dễ đọc
Widget priceLines(String price, {double size = 16}) {
  final parts = price.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final p in parts)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(p, style: TextStyle(fontSize: size, color: kAccent2, fontWeight: FontWeight.w600)),
        ),
    ],
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(_kServerPref);
      if (saved != null && saved.isNotEmpty) apiBase = saved;
    } catch (_) {}
  }
  runApp(const LookMatchApp());
}

class LookMatchApp extends StatelessWidget {
  const LookMatchApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'LookMatch',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: messengerKey,
        // Bong bóng Zalo nổi trên mọi màn hình (kể cả màn đăng nhập)
        builder: (context, child) => Stack(children: [
          if (child != null) Positioned.fill(child: child),
          const Positioned.fill(child: ZaloBubble()),
        ]),
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorSchemeSeed: kAccent,
          scaffoldBackgroundColor: kBg,
          dialogTheme: DialogThemeData(
            backgroundColor: kCard,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: const BorderSide(color: kBorder)),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          ),
          bottomSheetTheme: const BottomSheetThemeData(backgroundColor: kCard, surfaceTintColor: Colors.transparent),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFF0F1630),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kBorder)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kBorder)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kAccent, width: 1.6)),
            labelStyle: const TextStyle(color: kMuted),
            helperStyle: const TextStyle(color: kMuted, fontSize: 11.5),
            prefixIconColor: kMuted,
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              side: const BorderSide(color: kBorder),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              textStyle: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          chipTheme: ChipThemeData(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            side: const BorderSide(color: kBorder),
          ),
          snackBarTheme: SnackBarThemeData(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFF1B2447),
            contentTextStyle: const TextStyle(color: Colors.white),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          navigationBarTheme: NavigationBarThemeData(
            backgroundColor: const Color(0xFF0E142B),
            surfaceTintColor: Colors.transparent,
            indicatorColor: kAccent.withOpacity(0.28),
            labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ),
        home: const AuthGate(),
      );
}

// Chữ có màu chuyển sắc
class GradientText extends StatelessWidget {
  final String text;
  final TextStyle style;
  const GradientText(this.text, {super.key, required this.style});
  @override
  Widget build(BuildContext context) => ShaderMask(
        shaderCallback: (b) => kGrad.createShader(Rect.fromLTWH(0, 0, b.width, b.height)),
        child: Text(text, textAlign: TextAlign.center, style: style.copyWith(color: Colors.white)),
      );
}

// Nút chính: nền chuyển sắc, có ánh sáng
class GradientButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool expand;
  const GradientButton({super.key, required this.label, required this.icon, required this.onPressed, this.expand = false});
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          gradient: kGrad,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: kGlow, blurRadius: 24, offset: Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, color: Colors.white),
                const SizedBox(width: 10),
                Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
              ]),
            ),
          ),
        ),
      );
}

// Tiêu đề hộp thoại: biểu tượng nền gradient + tên + dòng phụ
Widget dialogHeader(IconData icon, String title, {String? sub}) => Row(children: [
      Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: kMuted)),
        ]),
      ),
    ]);

// Chèn khoảng cách đều giữa các ô nhập
List<Widget> gapped(List<Widget> ws, [double g = 12]) => [
      for (var i = 0; i < ws.length; i++) ...[if (i > 0) SizedBox(height: g), ws[i]]
    ];

// Hộp ghi chú nhỏ có biểu tượng
Widget noteBox(IconData icon, String text, {Color color = kAccent2}) => Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5, height: 1.45, color: kMuted))),
      ]),
    );

// Giá theo nhóm: "Bộ 4 món: m8 185k, m6 175k | Ga lẻ: m8 130k" -> [(Bộ 4 món, [m8 185k, m6 175k]), (Ga lẻ, [m8 130k])]
List<MapEntry<String, List<String>>> priceGroups(String gia) {
  final out = <MapEntry<String, List<String>>>[];
  for (final part in gia.split('|')) {
    final t = part.trim();
    if (t.isEmpty) continue;
    final i = t.indexOf(':');
    if (i < 0) {
      out.add(MapEntry('', [t]));
    } else {
      out.add(MapEntry(
          t.substring(0, i).trim(), t.substring(i + 1).split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()));
    }
  }
  return out;
}

// Giá của một lựa chọn như "Bộ 4 món m8" (null nếu Sheet không ghi)
String? variantPrice(String gia, String loai) {
  final sp = loai.lastIndexOf(' ');
  if (sp < 0) return null;
  final group = loai.substring(0, sp), size = loai.substring(sp + 1);
  for (final g in priceGroups(gia)) {
    if (g.key != group) continue;
    for (final e in g.value) {
      if (e.startsWith('$size ')) return e.substring(size.length + 1).trim();
    }
  }
  return null;
}

Widget priceChip(String e) {
  final sp = e.indexOf(' ');
  final hasSize = sp > 0 && sp <= 3 && RegExp(r'^m\d$').hasMatch(e.substring(0, sp));
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: kAccent.withOpacity(0.14),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: kAccent.withOpacity(0.4)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (hasSize) ...[
        Text('1${e.substring(0, sp)}', style: const TextStyle(color: kMuted, fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(width: 8),
      ],
      Text(hasSize ? e.substring(sp + 1) : e, style: const TextStyle(color: kAccent2, fontWeight: FontWeight.w800, fontSize: 15)),
    ]),
  );
}

Widget priceCard(String gia) {
  final groups = priceGroups(gia);
  if (groups.isEmpty) return const SizedBox.shrink();
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: const Color(0xFF0F1630), borderRadius: BorderRadius.circular(18), border: Border.all(color: kBorder)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.sell_outlined, size: 16, color: kAccent2),
        SizedBox(width: 6),
        Text('Bảng giá', style: TextStyle(color: kMuted, fontWeight: FontWeight.w700, fontSize: 13)),
      ]),
      const SizedBox(height: 12),
      for (final g in groups)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (g.key.isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(g.key, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final e in g.value) priceChip(e)]),
          ]),
        ),
    ]),
  );
}

// Khung thẻ tối có viền mảnh
Widget panel({required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) => Container(
      padding: padding,
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: kBorder),
      ),
      child: child,
    );

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  List<dynamic> results = [];
  String replyText = '';
  String catalogSource = '';
  String searchId = '';
  String feedbackMsg = '';
  String? error;
  bool loading = false;
  Uint8List? queryBytes;

  String get pickLabel => staffMode ? 'Chọn ảnh khách' : 'Chọn ảnh mẫu';

  Future<void> pickAndSearch() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    setState(() {
      loading = true;
      error = null;
      results = [];
      replyText = '';
      searchId = '';
      feedbackMsg = '';
      queryBytes = bytes;
    });
    try {
      final req = http.MultipartRequest('POST', Uri.parse('$apiBase/search'))
        ..headers.addAll(authHeaders())
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: x.name));
      final res = await http.Response.fromStream(await req.send());
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode == 200) {
        results = body['results'];
        replyText = (body['reply_text'] ?? '').toString();
        searchId = (body['search_id'] ?? '').toString();
        catalogSource = (body['catalog'] ?? '').toString();
      } else {
        error = friendlyError(res.statusCode, body['detail']);
        if (res.statusCode == 401) session.logout('Phiên đăng nhập đã hết hạn, hãy đăng nhập lại.');
      }
    } catch (e) {
      error = 'Không kết nối được server: $e';
    }
    setState(() => loading = false);
  }

  // Tính năng #3: báo kết quả đúng/sai; mã đúng chọn từ danh sách top-10 (hoặc nhập tay)
  Future<void> sendFeedback(String verdict, {String? trueProduct}) async {
    try {
      final res = await http.post(Uri.parse('$apiBase/feedback'),
          headers: authHeaders({'Content-Type': 'application/json'}),
          body: jsonEncode({'search_id': searchId, 'verdict': verdict, 'true_product': trueProduct}));
      final b = jsonDecode(utf8.decode(res.bodyBytes));
      setState(() => feedbackMsg = res.statusCode == 200
          ? 'Đã ghi phản hồi, cảm ơn!'
          : 'Không ghi được: ${friendlyError(res.statusCode, b['detail'])}');
    } catch (e) {
      setState(() => feedbackMsg = 'Lỗi gửi phản hồi: $e');
    }
  }

  Future<void> askWrong() async {
    String? picked;
    final ctl = TextEditingController();
    picked = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mẫu đúng là mẫu nào?'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final r in results.skip(1).take(4))
              ListTile(
                  dense: true,
                  title: Text(nameOf(r)),
                  subtitle: Text('hạng ${r['rank']} · ${r['product_id']}'),
                  onTap: () => Navigator.pop(c, r['product_id'])),
            TextField(controller: ctl, decoration: const InputDecoration(labelText: 'Hoặc nhập mã mẫu đúng')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          TextButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Gửi')),
        ],
      ),
    );
    if (picked != null && picked.isNotEmpty) sendFeedback('sai', trueProduct: picked);
  }

  void copyReply() {
    Clipboard.setData(ClipboardData(text: replyText));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Đã sao chép, dán vào Zalo cho khách')));
  }

  // Thanh độ giống chuyển sắc, kèm phần trăm
  Widget scoreBar(dynamic r) => Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Stack(children: [
              Container(height: 8, color: kBorder),
              FractionallySizedBox(
                widthFactor: scoreOf(r),
                child: Container(height: 8, decoration: const BoxDecoration(gradient: kGrad)),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        Text(percentOf(r), style: const TextStyle(fontWeight: FontWeight.bold, color: kAccent2)),
      ]);

  Widget tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kBorder),
          color: const Color(0xFF111833),
        ),
        child: Text(text, style: const TextStyle(fontSize: 12, color: kMuted)),
      );

  Widget step(int n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: panel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: const BoxDecoration(gradient: kGrad, shape: BoxShape.circle),
              child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 14),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
          ]),
        ),
      );

  // Màn hình đầu: giới thiệu và hướng dẫn 3 bước
  Widget emptyState() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  gradient: kGrad,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: const [BoxShadow(color: kGlow, blurRadius: 40, offset: Offset(0, 12))],
                ),
                child: const Icon(Icons.image_search, size: 52, color: Colors.white),
              ),
              const SizedBox(height: 24),
              GradientText(staffMode ? 'Tìm mẫu giống ảnh khách gửi' : 'Tìm mẫu chăn ga bạn thích',
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, height: 1.15)),
              const SizedBox(height: 10),
              Text(
                  staffMode
                      ? 'Chọn ảnh khách, app gợi ý các mẫu trong shop giống nhất.'
                      : 'Chọn một ảnh mẫu bạn thích. App cho biết shop có mẫu giống không, còn hàng không và giá bao nhiêu.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: kMuted, fontSize: 16)),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                tag('Tìm theo hình ảnh'),
                if (staffMode) tag('CLIP ViT-B/32'),
                tag('Shop Quý Hòa'),
              ]),
              const SizedBox(height: 28),
              if (staffMode) ...[
                step(1, 'Bấm "Chọn ảnh khách" và chọn ảnh khách gửi qua Zalo.'),
                step(2, 'Xem mẫu giống nhất và độ giống (%) ở đầu danh sách.'),
                step(3, 'Bấm "Sao chép" để dán tin trả lời khách, rồi bấm Đúng hoặc Sai để báo kết quả.'),
              ] else ...[
                step(1, 'Bấm "Chọn ảnh mẫu" và chọn ảnh bạn thích (ảnh chụp hoặc ảnh lưu trong máy).'),
                step(2, 'Xem mẫu giống nhất: tên, tình trạng còn/hết hàng và giá.'),
                step(3, 'Bấm "Thêm vào giỏ", chọn loại và cỡ, rồi gửi yêu cầu đặt hàng ở mục Giỏ hàng.'),
              ],
              const SizedBox(height: 20),
              GradientButton(label: pickLabel, icon: Icons.image_search, onPressed: pickAndSearch),
              if (!staffMode)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text('Ảnh bạn chọn chỉ dùng để tìm mẫu và được lưu tạm tối đa $retentionDays ngày để cải thiện kết quả.',
                      textAlign: TextAlign.center, style: const TextStyle(color: kMuted, fontSize: 12)),
                ),
            ]),
          ),
        ),
      );

  Widget loadingState() => const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: kAccent2),
          SizedBox(height: 16),
          Text('Đang tìm mẫu giống...', style: TextStyle(color: kMuted)),
        ]),
      );

  Widget errorState() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 56, color: Color(0xFFF87171)),
            const SizedBox(height: 12),
            Text(error!, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            GradientButton(label: 'Chọn ảnh khác', icon: Icons.image_search, onPressed: pickAndSearch),
          ]),
        ),
      );

  // Mẫu giống nhất: thẻ lớn viền chuyển sắc, có giá và nút sao chép tin trả khách
  Widget topCard(dynamic r) {
    final price = priceOf(r);
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        gradient: kGrad,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: kGlow, blurRadius: 30, offset: Offset(0, 10))],
      ),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(20.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(20)),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.star, size: 16, color: Colors.white),
              SizedBox(width: 6),
              Text('Giống nhất', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            ]),
          ),
          const SizedBox(height: 12),
          Text(nameOf(r), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          stockBadge(stockOf(r), stockQty(r)),
          if (price.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 12), child: priceLines(price, size: 17)),
          if (!staffMode && stockOf(r) != 'het')
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.tonalIcon(
                  onPressed: () => addToCart(context, r),
                  icon: const Icon(Icons.add_shopping_cart, size: 18),
                  label: const Text('Thêm vào giỏ')),
            ),
          if (sizeOf(r).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Kích thước: ${sizeOf(r)}', style: const TextStyle(color: kMuted)),
            ),
          if (staffMode) ...[
            const SizedBox(height: 14),
            scoreBar(r),
          ],
          if (!staffMode) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F1630),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: kBorder),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Muốn đặt hoặc hỏi thêm?', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  zaloNumber.isNotEmpty
                      ? 'Nhắn Zalo shop $zaloNumber và báo tên mẫu "${nameOf(r)}" để được chốt đơn.'
                      : 'Nhắn shop và báo tên mẫu "${nameOf(r)}" để được chốt đơn.',
                  style: const TextStyle(color: kMuted, height: 1.4),
                ),
                if (zaloNumber.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0068FF), foregroundColor: Colors.white),
                      onPressed: openZalo,
                      icon: const Icon(Icons.chat_bubble_outline, size: 18),
                      label: const Text('Chat Zalo với shop'),
                    ),
                  ),
              ]),
            ),
          ],
          if (staffMode && replyText.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F1630),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: kBorder),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(replyText, style: const TextStyle(height: 1.4))),
                const SizedBox(width: 10),
                FilledButton.tonalIcon(
                    onPressed: copyReply, icon: const Icon(Icons.copy, size: 18), label: const Text('Sao chép')),
              ]),
            ),
          ],
        ]),
      ),
    );
  }

  // Khách chỉ có 2 lựa chọn đơn giản; không phải chọn mã mẫu đúng (việc đó chỉ nhân viên làm)
  Widget customerFeedbackCard() => panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mẫu này có đúng ý bạn không?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Góp ý của bạn giúp shop làm kết quả chính xác hơn.', style: TextStyle(fontSize: 13, color: kMuted)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => sendFeedback('dung'),
                icon: const Icon(Icons.check),
                label: const Text('Đúng mẫu mình cần')),
            OutlinedButton.icon(
                onPressed: () => sendFeedback('khong_co'),
                icon: const Icon(Icons.search_off),
                label: const Text('Không thấy mẫu của mình')),
          ]),
          if (feedbackMsg.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(feedbackMsg, style: const TextStyle(color: kAccent2))),
        ]),
      );

  Widget feedbackCard() => panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mẫu giống nhất có đúng không?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Phản hồi của bạn được ghi lại để cải thiện app.', style: TextStyle(fontSize: 13, color: kMuted)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => sendFeedback('dung'),
                icon: const Icon(Icons.check),
                label: const Text('Đúng')),
            OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFF87171), side: const BorderSide(color: Color(0xFFF87171))),
                onPressed: askWrong,
                icon: const Icon(Icons.close),
                label: const Text('Sai')),
            TextButton(onPressed: () => sendFeedback('khong_co'), child: const Text('Shop không có mẫu này')),
          ]),
          if (feedbackMsg.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(feedbackMsg, style: const TextStyle(color: kAccent2))),
        ]),
      );

  Widget otherCard(dynamic r) {
    final price = priceOf(r);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: panel(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1E2747),
              border: Border.all(color: kBorder),
            ),
            child: Text('${r['rank']}', style: const TextStyle(color: kAccent2, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nameOf(r), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              const SizedBox(height: 6),
              stockBadge(stockOf(r), stockQty(r)),
              if (price.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: priceLines(price, size: 13)),
              if (!staffMode && stockOf(r) != 'het')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextButton.icon(
                      onPressed: () => addToCart(context, r),
                      icon: const Icon(Icons.add_shopping_cart, size: 16),
                      label: const Text('Thêm vào giỏ')),
                ),
              if (staffMode) ...[
                const SizedBox(height: 8),
                scoreBar(r),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget resultList() => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
            if (queryBytes != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(16)),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(queryBytes!, width: 88, height: 88, fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(staffMode ? 'Ảnh khách vừa chọn' : 'Ảnh bạn vừa chọn',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text('Tìm thấy ${results.length} mẫu giống nhất', style: const TextStyle(color: kMuted)),
                      if (staffMode && catalogSource.isNotEmpty)
                        Text('Danh mục lấy từ: $catalogSource', style: const TextStyle(fontSize: 12, color: kMuted)),
                    ]),
                  ),
                ]),
              ),
            topCard(results.first),
            const SizedBox(height: 12),
            if (searchId.isNotEmpty) (staffMode ? feedbackCard() : customerFeedbackCard()),
            if (results.length > 1)
              const Padding(
                padding: EdgeInsets.only(top: 20, bottom: 10),
                child: Text('Các mẫu khác', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            for (final r in results.skip(1)) otherCard(r),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kBg,
        floatingActionButton: FloatingActionButton.extended(
            backgroundColor: kAccent,
            foregroundColor: Colors.white,
            onPressed: pickAndSearch,
            icon: const Icon(Icons.image_search),
            label: Text(pickLabel)),
        body: Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -1.1),
              radius: 1.3,
              colors: [Color(0xFF1B2250), kBg],
            ),
          ),
          child: loading
              ? loadingState()
              : error != null
                  ? errorState()
                  : results.isEmpty
                      ? emptyState()
                      : resultList(),
        ),
      );
}

// ====================================================================================================
// Tuần 9b – đăng nhập 3 vai trò, giao diện theo vai trò, bong bóng Zalo
// ====================================================================================================

// Bong bóng Zalo nổi, kéo thả được; chạm vào thì mở app Zalo (hoặc Zalo web) chat với shop
class ZaloBubble extends StatefulWidget {
  const ZaloBubble({super.key});
  @override
  State<ZaloBubble> createState() => _ZaloBubbleState();
}

class _ZaloBubbleState extends State<ZaloBubble> {
  static const double size = 52;
  Offset? pos;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: shopCfg,
        builder: (context, _) {
          if (zaloNumber.isEmpty) return const SizedBox.shrink();
          return LayoutBuilder(builder: (context, c) {
            final maxX = c.maxWidth > size ? c.maxWidth - size : 0.0;
            final maxY = c.maxHeight > size ? c.maxHeight - size : 0.0;
            final p = pos ?? Offset(c.maxWidth - size - 12, (c.maxHeight - size - 190).clamp(0.0, maxY).toDouble());
            final x = p.dx.clamp(0.0, maxX).toDouble();
            final y = p.dy.clamp(0.0, maxY).toDouble();
            return Stack(children: [
              Positioned(
                left: x,
                top: y,
                child: GestureDetector(
                  onTap: openZalo,
                  onPanUpdate: (d) => setState(() => pos = Offset(x + d.delta.dx, y + d.delta.dy)),
                  child: Semantics(
                    button: true,
                    label: 'Nhắn Zalo cho shop',
                    child: Container(
                      width: size,
                      height: size,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0068FF),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 5))],
                      ),
                      child: const Text('Zalo',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              decoration: TextDecoration.none)),
                    ),
                  ),
                ),
              ),
            ]);
          });
        },
      );
}

// Chưa đăng nhập -> màn đăng nhập; đã đăng nhập -> giao diện theo vai trò
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: session,
        builder: (context, _) =>
            session.loggedIn ? AppShell(key: ValueKey(session.role)) : const LoginPage(),
      );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  String mode = 'khach'; // khach | nhan_vien | chu_shop
  final userCtl = TextEditingController();
  final passCtl = TextEditingController();
  bool busy = false;
  bool showPass = false;
  String? error;

  @override
  void initState() {
    super.initState();
    shopCfg.load();
  }

  @override
  void dispose() {
    userCtl.dispose();
    passCtl.dispose();
    super.dispose();
  }

  Future<void> go() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (mode == 'khach') {
        session.start(await api('POST', '/auth/guest'));
      } else {
        final r = await api('POST', '/auth/login',
            body: {'username': userCtl.text.trim(), 'password': passCtl.text});
        if (r['role'] != mode) {
          error = mode == 'chu_shop'
              ? 'Tài khoản này không phải chủ shop. Hãy chọn mục Nhân viên.'
              : 'Tài khoản này là chủ shop. Hãy chọn mục Chủ shop.';
        } else {
          session.start(r);
        }
      }
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  Widget form() {
    if (mode == 'khach') {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Tra cứu mẫu chăn ga bằng ảnh', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        const SizedBox(height: 8),
        const Text(
            'Bạn không cần tài khoản. Chọn ảnh mẫu bạn thích, app cho biết shop có mẫu giống không, còn hàng không, giá bao nhiêu.',
            style: TextStyle(color: kMuted, height: 1.4)),
        const SizedBox(height: 18),
        GradientButton(label: 'Vào tra cứu ngay', icon: Icons.image_search, onPressed: go),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: userCtl,
        autofillHints: const [AutofillHints.username],
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Tên đăng nhập', prefixIcon: Icon(Icons.person_outline)),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: passCtl,
        obscureText: !showPass,
        autofillHints: const [AutofillHints.password],
        onSubmitted: (_) => go(),
        decoration: InputDecoration(
          labelText: 'Mật khẩu',
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            icon: Icon(showPass ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => showPass = !showPass),
          ),
        ),
      ),
      const SizedBox(height: 18),
      GradientButton(label: busy ? 'Đang đăng nhập...' : 'Đăng nhập', icon: Icons.login, onPressed: go),
      const SizedBox(height: 10),
      Text(
          mode == 'chu_shop'
              ? 'Tài khoản chủ shop do người quản trị đặt trong cấu hình máy chủ.'
              : 'Tài khoản nhân viên do chủ shop cấp. Quên mật khẩu thì nhờ chủ shop đặt lại.',
          style: const TextStyle(color: kMuted, fontSize: 12)),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kBg,
        body: Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(center: Alignment(0, -1.1), radius: 1.3, colors: [Color(0xFF1B2250), kBg]),
          ),
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      gradient: kGrad,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [BoxShadow(color: kGlow, blurRadius: 36, offset: Offset(0, 10))],
                    ),
                    child: const Icon(Icons.image_search, size: 46, color: Colors.white),
                  ),
                  const SizedBox(height: 18),
                  const GradientText('LookMatch', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  AnimatedBuilder(
                    animation: shopCfg,
                    builder: (context, _) => Text(shopCfg.shopName, style: const TextStyle(color: kMuted, fontSize: 15)),
                  ),
                  const SizedBox(height: 22),
                  if (session.notice.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(session.notice,
                          textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF59E0B))),
                    ),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'khach', label: Text('Khách'), icon: Icon(Icons.person_outline)),
                      ButtonSegment(value: 'nhan_vien', label: Text('Nhân viên'), icon: Icon(Icons.badge_outlined)),
                      ButtonSegment(value: 'chu_shop', label: Text('Chủ shop'), icon: Icon(Icons.storefront_outlined)),
                    ],
                    selected: {mode},
                    onSelectionChanged: (v) => setState(() {
                      mode = v.first;
                      error = null;
                    }),
                  ),
                  const SizedBox(height: 16),
                  panel(padding: const EdgeInsets.all(20), child: form()),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF87171))),
                    ),
                  if (!kIsWeb)
                    TextButton.icon(
                      onPressed: () async {
                        await serverDialog(context);
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.dns_outlined, size: 16, color: kMuted),
                      label: Text('Máy chủ: ${Uri.tryParse(apiBase)?.host ?? apiBase} · Đổi',
                          style: const TextStyle(color: kMuted, fontSize: 12)),
                    ),
                  const SizedBox(height: 14),
                  if (zaloNumber.isNotEmpty)
                    const Text('Cần hỏi gì, bấm bong bóng Zalo để nhắn shop.',
                        textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 12)),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _Dest {
  final String key;
  final String label;
  final IconData icon;
  final Widget page;
  final bool cartBadge;
  const _Dest(this.key, this.label, this.icon, this.page, {this.cartBadge = false});
}

// Các nơi khác (nút "Xem giỏ"...) yêu cầu chuyển tab bằng khoá
final ValueNotifier<String> tabRequest = ValueNotifier<String>('');
void requestTab(String key) {
  tabRequest.value = key;
  tabRequest.value = '';
}

Future<void> refreshCatalogUi(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final b = await api('POST', '/catalog/refresh');
    messenger.showSnackBar(SnackBar(content: Text('Đã làm mới danh mục: ${b['so_mau']} mẫu (nguồn: ${b['nguon']})')));
  } on ApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Không làm mới được: ${e.message}')));
  }
}

// Khung chính sau khi đăng nhập: khách chỉ có Tra cứu; nhân viên thêm Công việc; chủ shop thêm Tổng quan, Nhân viên, Cài đặt
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int index = 0;
  final Set<int> visited = {0};
  late final List<_Dest> dests;

  @override
  void initState() {
    super.initState();
    dests = [
      const _Dest('tracuu', 'Tra cứu', Icons.image_search, SearchPage()),
      const _Dest('sanpham', 'Sản phẩm', Icons.storefront_outlined, ProductsPage()),
      if (!session.isStaff) ...const [
        _Dest('gio', 'Giỏ hàng', Icons.shopping_cart_outlined, CartPage(), cartBadge: true),
        _Dest('donconcua', 'Đơn của tôi', Icons.receipt_long_outlined, MyOrdersPage()),
      ],
      if (session.isStaff) const _Dest('donhang', 'Đơn hàng', Icons.receipt_long_outlined, OrdersPage()),
      if (session.role == 'nhan_vien') const _Dest('congviec', 'Công việc', Icons.assignment_outlined, WorkPage()),
      if (session.isOwner) ...const [
        _Dest('doanhthu', 'Doanh thu', Icons.payments_outlined, RevenuePage()),
        _Dest('quanly', 'Quản lý', Icons.tune, ManagePage()),
      ],
    ];
    tabRequest.addListener(onTabRequest);
  }

  void onTabRequest() {
    final i = dests.indexWhere((d) => d.key == tabRequest.value);
    if (i >= 0 && mounted) {
      setState(() {
        index = i;
        visited.add(i);
      });
    }
  }

  @override
  void dispose() {
    tabRequest.removeListener(onTabRequest);
    super.dispose();
  }

  Color get roleColor => session.isOwner
      ? const Color(0xFFF59E0B)
      : session.isStaff
          ? kAccent2
          : kMuted;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kBg,
        appBar: AppBar(
          backgroundColor: kBg,
          surfaceTintColor: Colors.transparent,
          title: Row(mainAxisSize: MainAxisSize.min, children: [
            ShaderMask(
              shaderCallback: (b) => kGrad.createShader(Rect.fromLTWH(0, 0, b.width, b.height)),
              child: const Icon(Icons.image_search, color: Colors.white),
            ),
            const SizedBox(width: 10),
            const Text('LookMatch', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5)),
          ]),
          actions: [
            Container(
              margin: const EdgeInsets.symmetric(vertical: 14),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: roleColor.withOpacity(0.7)),
              ),
              child: Text(session.roleLabel, style: TextStyle(color: roleColor, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            if (session.isStaff)
              IconButton(
                  tooltip: 'Làm mới danh mục từ Google Sheets',
                  onPressed: () => refreshCatalogUi(context),
                  icon: const Icon(Icons.sync)),
            PopupMenuButton<String>(
              tooltip: 'Tài khoản',
              icon: const Icon(Icons.account_circle_outlined),
              onSelected: (v) {
                if (v == 'pass') changePasswordDialog(context);
                if (v == 'out') session.logout();
              },
              itemBuilder: (c) => [
                PopupMenuItem<String>(
                    enabled: false, child: Text(session.isStaff ? '${session.name} (@${session.username})' : 'Khách')),
                if (session.role == 'nhan_vien') const PopupMenuItem<String>(value: 'pass', child: Text('Đổi mật khẩu')),
                PopupMenuItem<String>(value: 'out', child: Text(session.isStaff ? 'Đăng xuất' : 'Thoát')),
              ],
            ),
          ],
        ),
        body: IndexedStack(index: index, children: [
          for (var i = 0; i < dests.length; i++) visited.contains(i) ? dests[i].page : const SizedBox.shrink(),
        ]),
        bottomNavigationBar: dests.length > 1
            ? NavigationBar(
                selectedIndex: index,
                onDestinationSelected: (i) => setState(() {
                  index = i;
                  visited.add(i);
                }),
                destinations: [
                  for (final d in dests)
                    NavigationDestination(
                      icon: d.cartBadge
                          ? AnimatedBuilder(
                              animation: cart,
                              builder: (context, _) => Badge(
                                  isLabelVisible: cart.count > 0, label: Text('${cart.count}'), child: Icon(d.icon)))
                          : Icon(d.icon),
                      label: d.label,
                    ),
                ],
              )
            : null,
      );
}

// ---- Tiện ích dùng chung cho các trang của nhân viên và chủ shop
int _n(dynamic v) => v is int ? v : (int.tryParse('${v ?? ''}') ?? 0);

// Tải dữ liệu từ API, hiện vòng quay/lỗi/thử lại, kéo xuống để làm mới
class AsyncData extends StatefulWidget {
  final Future<Map<String, dynamic>> Function() load;
  final Widget Function(BuildContext context, Map<String, dynamic> data, Future<void> Function() reload) builder;
  final Duration? refreshEvery; // tự tải lại âm thầm theo chu kỳ (dữ liệu cũ vẫn hiện, không nhấp nháy)
  const AsyncData({super.key, required this.load, required this.builder, this.refreshEvery});
  @override
  State<AsyncData> createState() => _AsyncDataState();
}

class _AsyncDataState extends State<AsyncData> {
  Map<String, dynamic>? data;
  String? err;
  bool loading = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    reload();
    final every = widget.refreshEvery;
    if (every != null) _timer = Timer.periodic(every, (_) => reload(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> reload({bool silent = false}) async {
    if (!silent && mounted) setState(() => loading = true);
    try {
      final d = await widget.load();
      if (!mounted) return;
      setState(() {
        data = d;
        err = null;
        loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted || (silent && data != null)) return;
      setState(() {
        err = e.message;
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (data == null) {
      if (loading) return const Center(child: CircularProgressIndicator(color: kAccent2));
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 48, color: Color(0xFFF87171)),
            const SizedBox(height: 10),
            Text(err ?? 'Lỗi không rõ', textAlign: TextAlign.center),
            const SizedBox(height: 14),
            FilledButton.tonal(onPressed: reload, child: const Text('Thử lại')),
          ]),
        ),
      );
    }
    return RefreshIndicator(onRefresh: reload, child: widget.builder(context, data!, reload));
  }
}

Widget pageBody(List<Widget> children) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: children),
      ),
    );

Widget statChip(String label, dynamic value, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Column(children: [
        Text('$value', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
        Text(label, style: const TextStyle(fontSize: 12, color: kMuted)),
      ]),
    );

Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(k, style: const TextStyle(color: kMuted))),
        Text(v, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
    );

// Ảnh cần đăng nhập mới xem được: tải bằng yêu cầu có token rồi hiện từ bộ nhớ
class AuthImage extends StatefulWidget {
  final String path;
  final double size;
  const AuthImage({super.key, required this.path, this.size = 84});
  @override
  State<AuthImage> createState() => _AuthImageState();
}

class _AuthImageState extends State<AuthImage> {
  Uint8List? bytes;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final res = await http.get(Uri.parse('$apiBase${widget.path}'), headers: authHeaders());
        if (!mounted) return;
        setState(() {
          if (res.statusCode == 200) {
            bytes = res.bodyBytes;
          } else {
            failed = true;
          }
        });
      } catch (_) {
        if (mounted) setState(() => failed = true);
      }
    }();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: widget.size,
          height: widget.size,
          color: kBorder,
          child: bytes != null
              ? Image.memory(bytes!, fit: BoxFit.cover)
              : Icon(failed ? Icons.broken_image_outlined : Icons.hourglass_empty, color: kMuted),
        ),
      );
}

// ---- Nhân viên (và chủ shop): công việc hằng ngày
class WorkPage extends StatelessWidget {
  const WorkPage({super.key});
  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(tabs: [Tab(text: 'Hàng cần chú ý'), Tab(text: 'Khách chưa tìm thấy')]),
          Expanded(child: TabBarView(children: [StockTab(), UnmatchedTab()])),
        ]),
      );
}

class StockTab extends StatelessWidget {
  const StockTab({super.key});
  @override
  Widget build(BuildContext context) => AsyncData(
        load: () => api('GET', '/staff/stock-alerts'),
        builder: (context, d, reload) {
          final alerts = (d['canh_bao'] as List?) ?? [];
          return pageBody([
            Wrap(spacing: 10, runSpacing: 10, children: [
              statChip('Còn hàng', _n(d['con']), const Color(0xFF22C55E)),
              statChip('Sắp hết', _n(d['sap_het']), const Color(0xFFF59E0B)),
              statChip('Hết hàng', _n(d['het']), const Color(0xFFF87171)),
              statChip('Chưa rõ', _n(d['khong_ro']), kMuted),
            ]),
            const SizedBox(height: 12),
            if (_n(d['thieu_so_luong']) > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    '${_n(d['thieu_so_luong'])} mẫu chưa ghi số lượng, khách sẽ không thấy số lượng của các mẫu này. Chủ shop nhập ở Quản lý > Sản phẩm.',
                    style: const TextStyle(color: Color(0xFFF59E0B), height: 1.4)),
              ),
            const Text(
                'Chủ shop sửa số lượng ngay trong Quản lý > Sản phẩm, có hiệu lực ngay. Nếu còn dùng Google Sheet, app đọc lại sau khoảng 20 giây.',
                style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                  onPressed: () async {
                    await refreshCatalogUi(context);
                    await reload();
                  },
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Làm mới từ Google Sheet (nếu có)')),
            ),
            const SizedBox(height: 14),
            if (alerts.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Không có mẫu nào sắp hết hoặc hết hàng.', textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
              ),
            for (final a in alerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: panel(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${a['ten']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    const SizedBox(height: 6),
                    stockBadge('${a['trang_thai']}', stockQty(a)),
                  ]),
                ),
              ),
          ]);
        },
      );
}

class UnmatchedTab extends StatelessWidget {
  const UnmatchedTab({super.key});
  @override
  Widget build(BuildContext context) => AsyncData(
        load: () => api('GET', '/staff/unmatched'),
        builder: (context, d, reload) {
          final q = (d['hang_doi'] as List?) ?? [];
          return pageBody([
            const Text(
                'Đây là các ảnh khách đã bấm "Không thấy mẫu của mình". Hãy xem ảnh, tìm mẫu phù hợp hoặc báo khách shop chưa có, rồi bấm "Đã xử lý".',
                style: TextStyle(color: kMuted, fontSize: 13, height: 1.4)),
            const SizedBox(height: 12),
            if (q.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Không có khách nào đang chờ.', textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
              ),
            for (final r in q)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: panel(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    AuthImage(path: '/staff/query-image/${r['search_id']}'),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['time']}'.replaceFirst('T', ' '), style: const TextStyle(fontSize: 12, color: kMuted)),
                        const SizedBox(height: 4),
                        Text('App gợi ý: ${r['top1_ten']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        FilledButton.tonal(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              await api('POST', '/staff/unmatched/${r['search_id']}/handled');
                              await reload();
                            } on ApiError catch (e) {
                              messenger.showSnackBar(SnackBar(content: Text(e.message)));
                            }
                          },
                          child: const Text('Đã xử lý'),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
          ]);
        },
      );
}

// ---- Chủ shop: tổng quan
class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  String pct(dynamic v) => v == null ? 'chưa có' : '${((v as num) * 100).round()}%';

  @override
  Widget build(BuildContext context) => AsyncData(
        load: () => api('GET', '/owner/stats'),
        builder: (context, d, reload) {
          final lt = (d['luot_tra'] as Map?) ?? {};
          final ph = (d['phan_hoi'] as Map?) ?? {};
          final tk = (d['ton_kho'] as Map?) ?? {};
          return pageBody([
            const Text('Lượt tra cứu', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              statChip('Hôm nay', _n(lt['hom_nay']), kAccent2),
              statChip('7 ngày', _n(lt['bay_ngay']), kAccent2),
              statChip('Tổng', _n(lt['tong']), kAccent2),
            ]),
            const SizedBox(height: 20),
            const Text('Góp ý của khách', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            panel(
              child: Column(children: [
                kv('Số lượt có góp ý', '${_n(ph['so_phan_hoi'])}'),
                kv('Bấm "Đúng mẫu mình cần"', '${_n(ph['dung'])}'),
                kv('Bấm "Không thấy mẫu của mình"', '${_n(ph['khong_co'])}'),
                kv('Nhân viên báo sai', '${_n(ph['sai'])}'),
                kv('Tỉ lệ khách bấm đúng', pct(ph['ti_le_dung'])),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                  'Đây là phản hồi tự nguyện của khách, chưa phải độ chính xác Recall@5 đo trên bộ ảnh kiểm tra.',
                  style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
            ),
            const SizedBox(height: 20),
            const Text('Tồn kho (theo Google Sheet)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              statChip('Còn hàng', _n(tk['con']), const Color(0xFF22C55E)),
              statChip('Sắp hết', _n(tk['sap_het']), const Color(0xFFF59E0B)),
              statChip('Hết hàng', _n(tk['het']), const Color(0xFFF87171)),
              statChip('Chưa rõ', _n(tk['khong_ro']), kMuted),
            ]),
            const SizedBox(height: 8),
            Text('Tổng ${_n(tk['tong_mau'])} mẫu, ${_n(tk['thieu_so_luong'])} mẫu chưa ghi số lượng. Nguồn danh mục: ${d['danh_muc_nguon']}.',
                style: const TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
            const SizedBox(height: 20),
            panel(child: kv('Số tài khoản nhân viên', '${_n(d['so_nhan_vien'])}')),
          ]);
        },
      );
}

// ---- Chủ shop: tài khoản nhân viên
class StaffPage extends StatefulWidget {
  const StaffPage({super.key});
  @override
  State<StaffPage> createState() => _StaffPageState();
}

class _StaffPageState extends State<StaffPage> {
  int version = 0; // đổi để AsyncData tải lại

  void bump() => setState(() => version++);

  void msg(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> addStaff() async {
    final nameCtl = TextEditingController();
    final userCtl = TextEditingController();
    final passCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Thêm nhân viên'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Họ tên (hiện trong app)')),
            TextField(
                controller: userCtl,
                decoration: const InputDecoration(
                    labelText: 'Tên đăng nhập', helperText: 'Chữ thường không dấu, số, dấu chấm hoặc gạch dưới (3-32 ký tự)')),
            TextField(
                controller: passCtl,
                decoration: const InputDecoration(labelText: 'Mật khẩu (ít nhất 8 ký tự)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tạo tài khoản')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api('POST', '/owner/staff',
          body: {'username': userCtl.text.trim(), 'password': passCtl.text, 'name': nameCtl.text.trim()});
      msg('Đã tạo tài khoản. Hãy đưa tên đăng nhập và mật khẩu cho nhân viên.');
      bump();
    } on ApiError catch (e) {
      msg(e.message);
    }
  }

  Future<void> resetPassword(String username) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Đặt lại mật khẩu cho @$username'),
        content: TextField(controller: ctl, decoration: const InputDecoration(labelText: 'Mật khẩu mới (ít nhất 8 ký tự)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đặt lại')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api('POST', '/owner/staff/$username/password', body: {'password': ctl.text});
      msg('Đã đặt lại mật khẩu. Nhân viên đang đăng nhập sẽ bị đăng xuất.');
    } on ApiError catch (e) {
      msg(e.message);
    }
  }

  Future<void> setActive(String username, bool active) async {
    try {
      await api('POST', '/owner/staff/$username/active', body: {'active': active});
      bump();
    } on ApiError catch (e) {
      msg(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AsyncData(
        key: ValueKey(version),
        load: () => api('GET', '/owner/staff'),
        builder: (context, d, reload) {
          final list = (d['nhan_vien'] as List?) ?? [];
          return pageBody([
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                  onPressed: addStaff, icon: const Icon(Icons.person_add_alt_1), label: const Text('Thêm nhân viên')),
            ),
            const SizedBox(height: 14),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Chưa có nhân viên nào. Bấm "Thêm nhân viên" để cấp tài khoản.',
                    textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
              ),
            for (final u in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: panel(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${u['name']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                        Text('@${u['username']} · ${u['active'] == true ? 'đang hoạt động' : 'đã khoá'}',
                            style: const TextStyle(color: kMuted, fontSize: 12)),
                      ]),
                    ),
                    IconButton(
                        tooltip: 'Đặt lại mật khẩu',
                        onPressed: () => resetPassword('${u['username']}'),
                        icon: const Icon(Icons.key)),
                    Switch(value: u['active'] == true, onChanged: (v) => setActive('${u['username']}', v)),
                  ]),
                ),
              ),
          ]);
        },
      );
}

// ---- Chủ shop: cài đặt (số Zalo của bong bóng, tên shop)
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController zaloCtl = TextEditingController(text: shopCfg.zalo);
  late final TextEditingController nameCtl = TextEditingController(text: shopCfg.shopName);
  bool busy = false;

  @override
  void dispose() {
    zaloCtl.dispose();
    nameCtl.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await api('POST', '/owner/settings', body: {'zalo': zaloCtl.text.trim(), 'shop_name': nameCtl.text.trim()});
      shopCfg.set('${r['zalo']}', '${r['shop_name']}');
      zaloCtl.text = '${r['zalo']}';
      messenger.showSnackBar(const SnackBar(content: Text('Đã lưu. Bong bóng Zalo dùng số mới ngay.')));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => pageBody([
        panel(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Liên hệ khách', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            TextField(
                controller: zaloCtl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: 'Số Zalo của shop', helperText: 'Khách và nhân viên bấm bong bóng Zalo sẽ nhắn đến số này')),
            const SizedBox(height: 12),
            TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Tên shop')),
            const SizedBox(height: 16),
            GradientButton(label: busy ? 'Đang lưu...' : 'Lưu cài đặt', icon: Icons.save_outlined, onPressed: save),
          ]),
        ),
        const SizedBox(height: 14),
        const Text(
            'Mật khẩu chủ shop đặt trong cấu hình máy chủ (LOOKMATCH_OWNER_PASSWORD). Quên mật khẩu thì sửa giá trị đó rồi khởi động lại máy chủ.',
            style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
      ]);
}

// ---- Nhân viên tự đổi mật khẩu
Future<void> changePasswordDialog(BuildContext context) async {
  final oldCtl = TextEditingController();
  final newCtl = TextEditingController();
  final messenger = ScaffoldMessenger.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Đổi mật khẩu'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: oldCtl, obscureText: true, decoration: const InputDecoration(labelText: 'Mật khẩu hiện tại')),
        TextField(
            controller: newCtl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Mật khẩu mới (ít nhất 8 ký tự)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đổi')),
      ],
    ),
  );
  if (ok != true) return;
  try {
    final r = await api('POST', '/auth/password', body: {'old_password': oldCtl.text, 'new_password': newCtl.text});
    session.start(r);
    messenger.showSnackBar(const SnackBar(content: Text('Đã đổi mật khẩu.')));
  } on ApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

// ====================================================================================================
// Tuần 9c – web bán hàng: sản phẩm, giỏ hàng, đơn hàng, doanh thu
// ====================================================================================================

String vnd(dynamic v) {
  final n = v is num ? v.round() : (int.tryParse('${v ?? ''}') ?? 0);
  final s = n.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${n < 0 ? '-' : ''}${b.toString()}đ';
}

String shortTime(dynamic t) {
  final s = '${t ?? ''}'.replaceFirst('T', ' ');
  return s.length >= 16 ? s.substring(0, 16) : s;
}

const orderStatusKeys = ['moi', 'da_xac_nhan', 'dang_giao', 'hoan_thanh', 'huy'];
const orderStatusShort = {
  'moi': 'Mới',
  'da_xac_nhan': 'Đã xác nhận',
  'dang_giao': 'Đang giao',
  'hoan_thanh': 'Hoàn thành',
  'huy': 'Đã huỷ',
};
const orderNext = {
  'moi': ['da_xac_nhan', 'huy'],
  'da_xac_nhan': ['dang_giao', 'hoan_thanh', 'huy'],
  'dang_giao': ['hoan_thanh', 'huy'],
};
const orderMoveLabel = {
  'da_xac_nhan': 'Xác nhận đơn',
  'dang_giao': 'Bắt đầu giao',
  'hoan_thanh': 'Hoàn thành',
  'huy': 'Huỷ đơn',
};

Color orderColor(String s) {
  switch (s) {
    case 'moi':
      return const Color(0xFFF59E0B);
    case 'da_xac_nhan':
      return kAccent2;
    case 'dang_giao':
      return const Color(0xFF60A5FA);
    case 'hoan_thanh':
      return const Color(0xFF22C55E);
    default:
      return const Color(0xFFF87171);
  }
}

Widget orderChip(String s) {
  final c = orderColor(s);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: c.withOpacity(0.14),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: c.withOpacity(0.6)),
    ),
    child: Text(orderStatusShort[s] ?? s, style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 12)),
  );
}

// ---- Giỏ hàng của khách (lưu trong bộ nhớ; thoát thì mất)
class CartLine {
  final String pid;
  final String ten;
  final String loai;
  int qty;
  int? max;
  CartLine(this.pid, this.ten, this.qty, this.max, {this.loai = ''});
  String get key => '$pid|$loai';
}

class Cart extends ChangeNotifier {
  final Map<String, CartLine> lines = {};
  String ten = '', sdt = '', diaChi = '';
  final List<List<String>> orders = []; // [mã đơn, số điện thoại] các đơn đã gửi trong phiên này

  int get count => lines.values.fold(0, (a, l) => a + l.qty);

  int totalOf(String pid) => lines.values.where((l) => l.pid == pid).fold(0, (a, l) => a + l.qty);

  // Trả về thông báo lỗi, hoặc null nếu thêm được. Số lượng tồn tính chung cho mọi loại của cùng một mẫu.
  String? add(String pid, String name, int? max, {String loai = ''}) {
    final key = '$pid|$loai';
    final cur = lines[key];
    final next = (cur?.qty ?? 0) + 1;
    if (next > 99) return 'Tối đa 99 sản phẩm mỗi mẫu.';
    if (max != null && totalOf(pid) + 1 > max) return 'Shop chỉ còn $max sản phẩm mẫu này.';
    if (cur == null) {
      lines[key] = CartLine(pid, name, 1, max, loai: loai);
    } else {
      cur.qty = next;
      cur.max = max;
    }
    notifyListeners();
    return null;
  }

  String? setQty(String key, int q) {
    final cur = lines[key];
    if (cur == null) return null;
    if (q <= 0) {
      lines.remove(key);
    } else if (q > 99) {
      return 'Tối đa 99 sản phẩm mỗi mẫu.';
    } else if (cur.max != null && totalOf(cur.pid) - cur.qty + q > cur.max!) {
      return 'Shop chỉ còn ${cur.max} sản phẩm mẫu này.';
    } else {
      cur.qty = q;
    }
    notifyListeners();
    return null;
  }

  void clear() {
    lines.clear();
    notifyListeners();
  }

  void remember(String id, String phone) {
    orders.removeWhere((o) => o[0] == id);
    orders.insert(0, [id, phone]);
  }

  void reset() {
    lines.clear();
    orders.clear();
    ten = '';
    sdt = '';
    diaChi = '';
  }
}

final cart = Cart();


// Thông báo ngắn tự tắt sau 3 giây (SnackBar có nút bấm mặc định không tự tắt trên web)
void shortToast(String text, {SnackBarAction? action}) {
  final m = messengerKey.currentState;
  if (m == null) return;
  m.hideCurrentSnackBar();
  final c = m.showSnackBar(SnackBar(content: Text(text), action: action));
  var closed = false;
  c.closed.whenComplete(() => closed = true);
  Future.delayed(const Duration(seconds: 3), () {
    if (!closed) c.close();
  });
}

// Loại và cỡ shop đang bán (giá theo loại và cỡ, không theo mã mẫu)
const List<String> kLoaiOptions = ['Bộ 4 món m8', 'Bộ 4 món m6', 'Bộ 4 món m4', 'Ga lẻ m8', 'Ga lẻ m6', 'Ga lẻ m4'];

String _pkey(dynamic i) => '${i['product_id']}|${i['loai'] ?? ''}';

String itemLabel(dynamic i) {
  final loai = '${i['loai'] ?? ''}'.trim();
  return loai.isEmpty ? '${i['ten']}' : '${i['ten']} ($loai)';
}

Future<void> addToCart(BuildContext context, dynamic p) async {
  var sel = kLoaiOptions.first;
  final gia = (p['gia'] ?? '').toString();
  Widget tile(String o, void Function(void Function()) setSt) {
    final on = sel == o;
    final size = o.substring(o.lastIndexOf(' ') + 1);
    final pr = variantPrice(gia, o);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setSt(() => sel = o),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: on ? kAccent.withOpacity(0.22) : const Color(0xFF0F1630),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: on ? kAccent : kBorder, width: on ? 1.8 : 1),
            ),
            child: Column(children: [
              Icon(on ? Icons.check_circle : Icons.radio_button_unchecked, size: 18, color: on ? kAccent2 : kMuted),
              const SizedBox(height: 6),
              Text('1$size', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              const SizedBox(height: 2),
              Text(pr ?? 'Hỏi shop', style: TextStyle(color: pr != null ? kAccent2 : kMuted, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
        ),
      ),
    );
  }

  final loai = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setSt) => AlertDialog(
        title: dialogHeader(Icons.tune, 'Chọn loại và cỡ', sub: nameOf(p)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final grp in const ['Bộ 4 món', 'Ga lẻ']) ...[
                Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(grp, style: const TextStyle(fontWeight: FontWeight.w700, color: kMuted))),
                Row(children: [for (final o in kLoaiOptions.where((o) => o.startsWith(grp))) tile(o, setSt)]),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton.icon(
              onPressed: () => Navigator.pop(c, sel), icon: const Icon(Icons.add_shopping_cart, size: 18), label: const Text('Thêm vào giỏ')),
        ],
      ),
    ),
  );
  if (loai == null) return;
  final err = cart.add('${p['product_id']}', nameOf(p), stockQty(p), loai: loai);
  shortToast(err ?? 'Đã thêm "${nameOf(p)}" ($loai) vào giỏ',
      action: err == null ? SnackBarAction(label: 'Xem giỏ', onPressed: () => requestTab('gio')) : null);
}

// ---- Ảnh sản phẩm (cần đăng nhập mới xem được; lưu đệm trong bộ nhớ)
final Map<String, Uint8List?> _thumbs = {};

class ProductImage extends StatefulWidget {
  final String pid;
  final bool has;
  final double size;
  const ProductImage({super.key, required this.pid, required this.has, required this.size});
  @override
  State<ProductImage> createState() => _ProductImageState();
}

class _ProductImageState extends State<ProductImage> {
  Uint8List? bytes;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.has) return;
    if (_thumbs.containsKey(widget.pid)) {
      bytes = _thumbs[widget.pid];
      failed = bytes == null;
      return;
    }
    load();
  }

  Future<void> load() async {
    try {
      final res = await http.get(Uri.parse('$apiBase/products/${widget.pid}/image'), headers: authHeaders());
      final b = res.statusCode == 200 ? res.bodyBytes : null;
      _thumbs[widget.pid] = b;
      if (mounted) {
        setState(() {
          bytes = b;
          failed = b == null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: widget.size,
          height: widget.size,
          color: const Color(0xFF1E2747),
          alignment: Alignment.center,
          child: bytes != null
              ? Image.memory(bytes!, width: widget.size, height: widget.size, fit: BoxFit.cover)
              : Icon(widget.has && !failed ? Icons.hourglass_empty : Icons.image_outlined,
                  color: kMuted, size: widget.size * 0.3),
        ),
      );
}

// ---- Danh sách sản phẩm (khách, nhân viên, chủ shop đều xem)
class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});
  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  final TextEditingController ctl = TextEditingController();
  String q = '';
  bool onlyIn = false;

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  Widget card(dynamic p, double w) {
    final price = (p['gia'] ?? '').toString().split('|').first.trim();
    final st = stockOf(p);
    final qty = stockQty(p);
    final tag = st == 'con'
        ? 'Còn hàng'
        : st == 'sap_het'
            ? (qty == null ? 'Sắp hết' : 'Sắp hết · $qty')
            : st == 'het'
                ? 'Tạm hết'
                : '';
    final sc = stockColor(st);
    return SizedBox(
      width: w,
      child: Opacity(
        opacity: st == 'het' ? 0.6 : 1,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => showProductSheet(context, p),
          child: panel(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Stack(children: [
                ProductImage(pid: '${p['product_id']}', has: p['co_anh'] == true, size: w - 22),
                if (tag.isNotEmpty)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: kBg.withOpacity(0.88),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: sc.withOpacity(0.7)),
                      ),
                      child: Text(tag, style: TextStyle(color: sc, fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Text(nameOf(p), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (sizeOf(p).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sizeOf(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted, fontSize: 12)),
                ),
              if (price.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(price,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kAccent2, fontWeight: FontWeight.w800, fontSize: 15)),
                ),
              if (tag.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Hỏi shop tình trạng hàng', style: TextStyle(color: kMuted, fontSize: 12)),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: ctl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (v) => setState(() => q = v.trim()),
                    decoration: InputDecoration(
                      hintText: 'Tìm theo tên mẫu',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      suffixIcon: q.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                ctl.clear();
                                setState(() => q = '');
                              }),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilterChip(
                    label: const Text('Còn hàng'),
                    selected: onlyIn,
                    onSelected: (v) => setState(() => onlyIn = v)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => requestTab('tracuu'),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Tìm bằng ảnh'),
                ),
              ),
            ),
            Expanded(
              child: AsyncData(
                key: ValueKey('$q|$onlyIn'),
                refreshEvery: const Duration(seconds: 20),
                load: () => api('GET', '/products?q=${Uri.encodeQueryComponent(q)}&chi_con_hang=$onlyIn'),
                builder: (context, d, reload) {
                  final list = (d['san_pham'] as List?) ?? [];
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text('${list.length} sản phẩm · tự cập nhật theo Google Sheet', style: const TextStyle(color: kMuted, fontSize: 12)),
                      ),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Không có sản phẩm nào phù hợp.', textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
                        ),
                      LayoutBuilder(builder: (context, cons) {
                        final cols = (cons.maxWidth / 190).floor().clamp(2, 4).toInt();
                        final w = (cons.maxWidth - (cols - 1) * 12) / cols;
                        return Wrap(spacing: 12, runSpacing: 12, children: [for (final p in list) card(p, w)]);
                      }),
                    ],
                  );
                },
              ),
            ),
          ]),
        ),
      );
}

void showProductSheet(BuildContext context, dynamic p) {
  final price = (p['gia'] ?? '').toString();
  final het = stockOf(p) == 'het';
  final iw = (MediaQuery.of(context).size.width - 80).clamp(180.0, 320.0).toDouble();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: kCard,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: const [BoxShadow(color: kGlow, blurRadius: 32, offset: Offset(0, 12))],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: ProductImage(pid: '${p['product_id']}', has: p['co_anh'] == true, size: iw),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(nameOf(p), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800, height: 1.2)),
              const SizedBox(height: 12),
              Align(alignment: Alignment.centerLeft, child: stockBadge(stockOf(p), stockQty(p))),
              if (price.isNotEmpty) ...[const SizedBox(height: 16), priceCard(price)],
              if (sizeOf(p).isNotEmpty) ...[
                const SizedBox(height: 14),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.straighten, size: 18, color: kMuted),
                  const SizedBox(width: 8),
                  Expanded(child: Text(sizeOf(p), style: const TextStyle(color: kMuted, height: 1.4))),
                ]),
              ],
              if (session.isStaff)
                Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text('Mã mẫu: ${p['product_id']}', style: const TextStyle(color: kMuted, fontSize: 12))),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!session.isStaff)
              het
                  ? const FilledButton(onPressed: null, child: Text('Tạm hết hàng'))
                  : GradientButton(
                      expand: true,
                      label: 'Thêm vào giỏ',
                      icon: Icons.add_shopping_cart,
                      onPressed: () {
                        Navigator.pop(c);
                        addToCart(context, p);
                      }),
            if (zaloNumber.isNotEmpty) ...[
              if (!session.isStaff) const SizedBox(height: 10),
              OutlinedButton.icon(onPressed: openZalo, icon: const Icon(Icons.chat_bubble_outline), label: const Text('Hỏi shop qua Zalo')),
            ],
          ]),
        ),
      ]),
    ),
  );
}

// ---- Giỏ hàng và gửi đơn đặt hàng (khách)
class CartPage extends StatefulWidget {
  const CartPage({super.key});
  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  late final TextEditingController tenCtl = TextEditingController(text: cart.ten);
  late final TextEditingController sdtCtl = TextEditingController(text: cart.sdt);
  late final TextEditingController diaChiCtl = TextEditingController(text: cart.diaChi);
  final TextEditingController noteCtl = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    tenCtl.dispose();
    sdtCtl.dispose();
    diaChiCtl.dispose();
    noteCtl.dispose();
    super.dispose();
  }

  void toast(String t) => shortToast(t);

  Future<void> send() async {
    if (busy || cart.lines.isEmpty) return;
    cart.ten = tenCtl.text.trim();
    cart.sdt = sdtCtl.text.trim();
    cart.diaChi = diaChiCtl.text.trim();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await api('POST', '/orders', body: {
        'ten': cart.ten,
        'sdt': cart.sdt,
        'dia_chi': cart.diaChi,
        'ghi_chu': noteCtl.text.trim(),
        'items': [for (final l in cart.lines.values) {'product_id': l.pid, 'loai': l.loai, 'so_luong': l.qty}],
      });
      final id = '${(r['don_hang'] as Map)['id']}';
      // Nội dung đơn để khách dán vào khung chat Zalo (zalo.me không cho điền sẵn tin nhắn)
      final msg = StringBuffer('Chào shop, mình vừa đặt đơn $id trên LookMatch:\n');
      for (final l in cart.lines.values) {
        msg.writeln('- ${l.ten}${l.loai.isNotEmpty ? ' (${l.loai})' : ''} x${l.qty}');
      }
      msg.writeln('Người nhận: ${cart.ten} - ${cart.sdt}');
      msg.writeln('Địa chỉ: ${cart.diaChi}');
      if (noteCtl.text.trim().isNotEmpty) msg.writeln('Ghi chú: ${noteCtl.text.trim()}');
      msg.write('Mình muốn trao đổi để xác nhận giá, phí giao hàng và cách thanh toán.');
      cart.remember(id, cart.sdt);
      cart.clear();
      noteCtl.clear();
      if (!mounted) return;
      final hasZalo = zaloNumber.isNotEmpty;
      if (hasZalo) {
        try {
          await Clipboard.setData(ClipboardData(text: msg.toString()));
        } catch (_) {}
        toast('Đã sao chép nội dung đơn. Dán vào khung chat Zalo rồi gửi cho shop.');
        openZalo();
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: dialogHeader(Icons.check_circle_outline, 'Đã gửi đơn đặt hàng', sub: 'Shop sẽ xác nhận với bạn'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: gapped([
              Container(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                decoration: BoxDecoration(color: const Color(0xFF0F1630), borderRadius: BorderRadius.circular(14), border: Border.all(color: kBorder)),
                child: Row(children: [
                  const Text('Mã đơn', style: TextStyle(color: kMuted)),
                  const Spacer(),
                  SelectableText(id, style: const TextStyle(color: kAccent2, fontWeight: FontWeight.w800, fontSize: 17)),
                  IconButton(
                      tooltip: 'Sao chép mã đơn',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: id));
                        toast('Đã sao chép mã đơn');
                      },
                      icon: const Icon(Icons.copy, size: 18)),
                ]),
              ),
              noteBox(
                  hasZalo ? Icons.chat_bubble_outline : Icons.phone_outlined,
                  hasZalo
                      ? 'App đã mở Zalo của shop. Nội dung đơn đã được sao chép: nhấn giữ ô nhắn tin, chọn Dán rồi gửi để trao đổi giá, phí giao hàng và cách thanh toán.'
                      : 'Shop sẽ xác nhận giá, phí giao hàng và liên hệ bạn qua số điện thoại.'),
              const Text('Xem trạng thái đơn ở mục "Đơn của tôi" bằng mã đơn và số điện thoại.',
                  style: TextStyle(color: kMuted, fontSize: 12.5, height: 1.4)),
            ])),
          ),
          actions: [
            if (hasZalo)
              TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: msg.toString()));
                    openZalo();
                  },
                  child: const Text('Mở Zalo lại')),
            FilledButton(
                onPressed: () {
                  Navigator.pop(c);
                  requestTab('donconcua');
                },
                child: const Text('Xem đơn của tôi')),
          ],
        ),
      );
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: cart,
        builder: (context, _) {
          if (cart.lines.isEmpty) {
            return pageBody([
              const SizedBox(height: 40),
              Center(
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(30), boxShadow: const [BoxShadow(color: kGlow, blurRadius: 30, offset: Offset(0, 10))]),
                  child: const Icon(Icons.shopping_bag_outlined, size: 48, color: Colors.white),
                ),
              ),
              const SizedBox(height: 12),
              const Text('Giỏ hàng đang trống', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('Chọn sản phẩm hoặc tra cứu bằng ảnh rồi bấm "Thêm vào giỏ".',
                  textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
              const SizedBox(height: 16),
              Center(
                  child: FilledButton.icon(
                      onPressed: () => requestTab('sanpham'),
                      icon: const Icon(Icons.storefront_outlined),
                      label: const Text('Xem sản phẩm'))),
            ]);
          }
          return pageBody([
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
              child: Row(children: [
                const Icon(Icons.shopping_bag_outlined, color: kAccent2),
                const SizedBox(width: 8),
                const Text('Giỏ hàng của bạn', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(color: kAccent.withOpacity(0.18), borderRadius: BorderRadius.circular(20)),
                  child: Text('${cart.count} sản phẩm', style: const TextStyle(color: kAccent2, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ),
              ]),
            ),
            for (final l in cart.lines.values.toList())
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: panel(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(14), child: ProductImage(pid: l.pid, has: true, size: 72)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.ten, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        if (l.loai.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: kAccent2.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: kAccent2.withOpacity(0.4)),
                              ),
                              child: Text(l.loai, style: const TextStyle(color: kAccent2, fontSize: 12.5, fontWeight: FontWeight.w700)),
                            ),
                          ),
                        if (l.max != null)
                          Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text('Còn ${l.max} sản phẩm', style: const TextStyle(color: kMuted, fontSize: 12))),
                      ]),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      decoration: BoxDecoration(color: const Color(0xFF0F1630), borderRadius: BorderRadius.circular(22), border: Border.all(color: kBorder)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              final err = cart.setQty(l.key, l.qty - 1);
                              if (err != null) toast(err);
                            },
                            icon: Icon(l.qty <= 1 ? Icons.delete_outline : Icons.remove, size: 20, color: l.qty <= 1 ? const Color(0xFFF87171) : null)),
                        SizedBox(width: 22, child: Text('${l.qty}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                        IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              final err = cart.setQty(l.key, l.qty + 1);
                              if (err != null) toast(err);
                            },
                            icon: const Icon(Icons.add, size: 20)),
                      ]),
                    ),
                  ]),
                ),
              ),
            const SizedBox(height: 6),
            panel(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: gapped([
                dialogHeader(Icons.local_shipping_outlined, 'Thông tin nhận hàng', sub: 'Shop dùng để liên hệ và giao hàng'),
                TextField(
                    controller: tenCtl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Họ tên', prefixIcon: Icon(Icons.person_outline))),
                TextField(
                    controller: sdtCtl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Số điện thoại', prefixIcon: Icon(Icons.phone_outlined))),
                TextField(
                    controller: diaChiCtl,
                    decoration: const InputDecoration(labelText: 'Địa chỉ nhận hàng', prefixIcon: Icon(Icons.location_on_outlined))),
                TextField(
                    controller: noteCtl,
                    decoration: const InputDecoration(labelText: 'Ghi chú (không bắt buộc)', prefixIcon: Icon(Icons.edit_note))),
                noteBox(
                    zaloNumber.isNotEmpty ? Icons.chat_bubble_outline : Icons.info_outline,
                    zaloNumber.isNotEmpty
                        ? 'Đây là yêu cầu đặt hàng, chưa thanh toán trên app. Sau khi gửi, app mở Zalo của shop để bạn trao đổi giá, phí giao hàng và cách thanh toán.'
                        : 'Đây là yêu cầu đặt hàng, chưa thanh toán trên app. Shop sẽ xác nhận giá và phí giao hàng rồi liên hệ bạn.'),
                if (error != null) Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF87171))),
                GradientButton(expand: true, label: busy ? 'Đang gửi...' : 'Gửi đơn đặt hàng', icon: Icons.send, onPressed: send),
              ], 14)),
            ),
          ]);
        },
      );
}

// ---- Khách tra đơn bằng mã đơn + số điện thoại
class MyOrdersPage extends StatefulWidget {
  const MyOrdersPage({super.key});
  @override
  State<MyOrdersPage> createState() => _MyOrdersPageState();
}

class _MyOrdersPageState extends State<MyOrdersPage> {
  final TextEditingController idCtl = TextEditingController();
  late final TextEditingController sdtCtl = TextEditingController(text: cart.sdt);
  Map<String, dynamic>? result;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (cart.orders.isNotEmpty) {
      idCtl.text = cart.orders.first[0];
      if (cart.orders.first[1].isNotEmpty) sdtCtl.text = cart.orders.first[1];
    }
  }

  @override
  void dispose() {
    idCtl.dispose();
    sdtCtl.dispose();
    super.dispose();
  }

  Future<void> lookup() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await api('POST', '/orders/track', body: {'id': idCtl.text.trim(), 'sdt': sdtCtl.text.trim()});
      result = r;
    } on ApiError catch (e) {
      result = null;
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  String hint(String s) {
    switch (s) {
      case 'moi':
        return 'Shop sẽ xác nhận đơn, báo giá và phí giao hàng qua số điện thoại hoặc Zalo.';
      case 'da_xac_nhan':
        return 'Shop đã xác nhận đơn và đang chuẩn bị hàng.';
      case 'dang_giao':
        return 'Đơn đang được giao đến bạn.';
      case 'hoan_thanh':
        return 'Đơn đã hoàn thành. Cảm ơn bạn đã mua hàng!';
      default:
        return 'Đơn đã huỷ. Nếu cần hỗ trợ, hãy nhắn Zalo cho shop.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = result;
    return pageBody([
      panel(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Tra cứu đơn hàng', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 10),
          if (cart.orders.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(spacing: 8, children: [
                for (final o in cart.orders)
                  ActionChip(
                      label: Text(o[0]),
                      onPressed: () {
                        idCtl.text = o[0];
                        if (o[1].isNotEmpty) sdtCtl.text = o[1];
                        lookup();
                      }),
              ]),
            ),
          TextField(controller: idCtl, decoration: const InputDecoration(labelText: 'Mã đơn (ví dụ DH261209-001)')),
          const SizedBox(height: 8),
          TextField(
              controller: sdtCtl,
              keyboardType: TextInputType.phone,
              onSubmitted: (_) => lookup(),
              decoration: const InputDecoration(labelText: 'Số điện thoại đã đặt hàng')),
          const SizedBox(height: 14),
          GradientButton(label: busy ? 'Đang tra...' : 'Tra cứu', icon: Icons.search, onPressed: lookup),
          if (error != null)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF87171)))),
        ]),
      ),
      if (r != null) ...[
        const SizedBox(height: 14),
        panel(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${r['id']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
              orderChip('${r['trang_thai']}'),
            ]),
            const SizedBox(height: 4),
            Text('Gửi lúc ${shortTime(r['tao_luc'])}', style: const TextStyle(color: kMuted, fontSize: 12)),
            const SizedBox(height: 10),
            Text(hint('${r['trang_thai']}'), style: const TextStyle(height: 1.4)),
            const Divider(height: 24),
            for (final it in (r['items'] as List? ?? []))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${itemLabel(it)}  ×${it['so_luong']}')),
                  Text(it['don_gia'] == null ? 'chờ báo giá' : vnd((it['don_gia'] as num) * (it['so_luong'] as num)),
                      style: const TextStyle(color: kAccent2, fontWeight: FontWeight.w600)),
                ]),
              ),
            if (r['tong_tien'] != null) ...[
              const SizedBox(height: 8),
              kv('Phí giao hàng', vnd(r['phi_ship'])),
              kv('Tổng cộng', vnd(r['tong_tien'])),
            ] else
              const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Shop chưa báo giá.', style: TextStyle(color: kMuted, fontSize: 12))),
            if (zaloNumber.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: OutlinedButton.icon(
                    onPressed: openZalo, icon: const Icon(Icons.chat_bubble_outline), label: const Text('Nhắn Zalo shop về đơn này')),
              ),
          ]),
        ),
      ],
    ]);
  }
}

// ---- Nhân viên và chủ shop: đơn hàng
class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  String status = '';
  int version = 0;

  Future<void> open(Map<String, dynamic> o) async {
    final changed = await showDialog<bool>(context: context, builder: (c) => OrderDetailDialog(order: o));
    if (changed == true && mounted) setState(() => version++);
  }

  Future<void> addCounter() async {
    final ok = await showDialog<bool>(context: context, builder: (c) => const CounterOrderDialog());
    if (ok == true && mounted) setState(() => version++);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
            backgroundColor: kAccent,
            foregroundColor: Colors.white,
            onPressed: addCounter,
            icon: const Icon(Icons.add),
            label: const Text('Ghi đơn tại quầy')),
        body: AsyncData(
          key: ValueKey('$status|$version'),
          load: () => api('GET', '/staff/orders?trang_thai=$status'),
          builder: (context, d, reload) {
            final list = (d['don_hang'] as List?) ?? [];
            final dem = (d['dem'] as Map?) ?? {};
            final total = dem.values.fold<int>(0, (a, v) => a + _n(v));
            return pageBody([
              Wrap(spacing: 8, runSpacing: 4, children: [
                ChoiceChip(
                    label: Text('Tất cả ($total)'), selected: status == '', onSelected: (_) => setState(() => status = '')),
                for (final s in orderStatusKeys)
                  ChoiceChip(
                      label: Text('${orderStatusShort[s]} (${_n(dem[s])})'),
                      selected: status == s,
                      onSelected: (_) => setState(() => status = s)),
              ]),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Chưa có đơn nào.', textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
                ),
              for (final o in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => open(Map<String, dynamic>.from(o as Map)),
                    child: panel(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('${o['id']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                          orderChip('${o['trang_thai']}'),
                        ]),
                        const SizedBox(height: 4),
                        Text(
                            '${o['nguon'] == 'quay' ? 'Bán tại quầy' : (o['khach']?['ten'] ?? '')} · ${shortTime(o['tao_luc'])}',
                            style: const TextStyle(color: kMuted, fontSize: 12)),
                        const SizedBox(height: 6),
                        Text('${(o['items'] as List).map((i) => '${itemLabel(i)} ×${i['so_luong']}').join(', ')}',
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 6),
                        Text(o['tong_tien'] == null ? 'Chưa báo giá' : vnd(o['tong_tien']),
                            style: TextStyle(
                                fontWeight: FontWeight.w700, color: o['tong_tien'] == null ? kMuted : kAccent2)),
                      ]),
                    ),
                  ),
                ),
            ]);
          },
        ),
      );
}

class OrderDetailDialog extends StatefulWidget {
  final Map<String, dynamic> order;
  const OrderDetailDialog({super.key, required this.order});
  @override
  State<OrderDetailDialog> createState() => _OrderDetailDialogState();
}

class _OrderDetailDialogState extends State<OrderDetailDialog> {
  late Map<String, dynamic> o = widget.order;
  final Map<String, TextEditingController> priceCtl = {};
  late final TextEditingController shipCtl;
  bool busy = false;
  bool changed = false;
  String? error;

  List<dynamic> get items => (o['items'] as List?) ?? [];
  bool get editable => o['trang_thai'] != 'hoan_thanh' && o['trang_thai'] != 'huy';

  @override
  void initState() {
    super.initState();
    for (final it in items) {
      priceCtl[_pkey(it)] = TextEditingController(text: it['don_gia'] == null ? '' : '${it['don_gia']}');
    }
    shipCtl = TextEditingController(text: '${o['phi_ship'] ?? 0}');
  }

  @override
  void dispose() {
    for (final c in priceCtl.values) {
      c.dispose();
    }
    shipCtl.dispose();
    super.dispose();
  }

  int? get localTotal {
    var t = int.tryParse(shipCtl.text.trim()) ?? 0;
    for (final it in items) {
      final p = int.tryParse(priceCtl[_pkey(it)]!.text.trim());
      if (p == null) return null;
      t += p * _n(it['so_luong']);
    }
    return t;
  }

  Future<bool> savePrices() async {
    final gia = <String, int>{};
    for (final it in items) {
      final p = int.tryParse(priceCtl[_pkey(it)]!.text.trim());
      if (p == null) {
        setState(() => error = 'Hãy nhập đơn giá cho tất cả các mẫu.');
        return false;
      }
      gia[_pkey(it)] = p;
    }
    try {
      final r = await api('POST', '/staff/orders/${o['id']}/price',
          body: {'gia': gia, 'phi_ship': int.tryParse(shipCtl.text.trim()) ?? 0});
      o = Map<String, dynamic>.from(r['don_hang'] as Map);
      changed = true;
      return true;
    } on ApiError catch (e) {
      setState(() => error = e.message);
      return false;
    }
  }

  Future<void> move(String to) async {
    setState(() {
      busy = true;
      error = null;
    });
    if (editable && to != 'huy') {
      if (!await savePrices()) {
        if (mounted) setState(() => busy = false);
        return;
      }
    }
    try {
      final r = await api('POST', '/staff/orders/${o['id']}/status', body: {'trang_thai': to});
      o = Map<String, dynamic>.from(r['don_hang'] as Map);
      changed = true;
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = (o['khach'] as Map?) ?? {};
    final next = orderNext['${o['trang_thai']}'] ?? const <String>[];
    final sdt = '${k['sdt'] ?? ''}';
    return AlertDialog(
      title: Row(children: [Expanded(child: Text('Đơn ${o['id']}')), orderChip('${o['trang_thai']}')]),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o['nguon'] == 'quay' ? 'Bán tại quầy' : 'Khách đặt qua app', style: const TextStyle(color: kMuted, fontSize: 12)),
            Text('Lúc ${shortTime(o['tao_luc'])}', style: const TextStyle(color: kMuted, fontSize: 12)),
            const SizedBox(height: 10),
            if ('${k['ten'] ?? ''}'.isNotEmpty) Text('Khách: ${k['ten']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (sdt.isNotEmpty)
              Row(children: [
                Expanded(child: Text('SĐT: $sdt')),
                TextButton.icon(
                    onPressed: () => openZaloNumber(sdt),
                    icon: const Icon(Icons.chat_bubble_outline, size: 16),
                    label: const Text('Nhắn Zalo khách')),
              ]),
            if ('${k['dia_chi'] ?? ''}'.isNotEmpty) Text('Địa chỉ: ${k['dia_chi']}'),
            if ('${k['ghi_chu'] ?? ''}'.isNotEmpty) Text('Ghi chú: ${k['ghi_chu']}'),
            const Divider(height: 24),
            const Text('Sản phẩm và đơn giá (đồng)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            for (final it in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text('${itemLabel(it)}  ×${it['so_luong']}')),
                  SizedBox(
                    width: 130,
                    child: TextField(
                      controller: priceCtl[_pkey(it)],
                      enabled: editable,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(isDense: true, labelText: 'Đơn giá'),
                    ),
                  ),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                const Expanded(child: Text('Phí giao hàng')),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: shipCtl,
                    enabled: editable,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(isDense: true, labelText: 'Phí ship'),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            kv('Tổng cộng', localTotal == null ? 'chưa đủ giá' : vnd(localTotal)),
            if (error != null)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: const TextStyle(color: Color(0xFFF87171)))),
            if (next.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final to in next)
                  to == 'huy'
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFF87171), side: const BorderSide(color: Color(0xFFF87171))),
                          onPressed: busy ? null : () => move(to),
                          child: Text(orderMoveLabel[to]!))
                      : FilledButton(onPressed: busy ? null : () => move(to), child: Text(orderMoveLabel[to]!)),
              ]),
              const SizedBox(height: 6),
              const Text('Bấm Xác nhận hoặc Hoàn thành sẽ tự lưu đơn giá đã nhập.', style: TextStyle(color: kMuted, fontSize: 12)),
            ],
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, changed), child: const Text('Đóng'))],
    );
  }
}

// ---- Ghi đơn bán tại quầy / qua Zalo (nhân viên, chủ shop)
class _CounterLine {
  final String pid;
  final String ten;
  final TextEditingController qty = TextEditingController(text: '1');
  final TextEditingController price = TextEditingController();
  _CounterLine(this.pid, this.ten);
}

class ProductPicker extends StatefulWidget {
  const ProductPicker({super.key});
  @override
  State<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<ProductPicker> {
  List<dynamic> all = [];
  String q = '';
  String? err;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final d = await api('GET', '/products');
        if (mounted) {
          setState(() {
            all = (d['san_pham'] as List?) ?? [];
            loading = false;
          });
        }
      } on ApiError catch (e) {
        if (mounted) {
          setState(() {
            err = e.message;
            loading = false;
          });
        }
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    final f = q.trim().toLowerCase();
    final list = all.where((p) => f.isEmpty || '${p['ten']}'.toLowerCase().contains(f) || '${p['product_id']}'.toLowerCase().contains(f)).toList();
    return AlertDialog(
      title: const Text('Chọn sản phẩm'),
      content: SizedBox(
        width: 380,
        height: 420,
        child: loading
            ? const Center(child: CircularProgressIndicator(color: kAccent2))
            : err != null
                ? Center(child: Text(err!))
                : Column(children: [
                    TextField(
                        onChanged: (v) => setState(() => q = v),
                        decoration: const InputDecoration(hintText: 'Tìm theo tên hoặc mã', prefixIcon: Icon(Icons.search), isDense: true)),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView(children: [
                        for (final p in list)
                          ListTile(
                            dense: true,
                            title: Text('${p['ten']}'),
                            subtitle: Text(stockLabel(stockOf(p), stockQty(p))),
                            onTap: () => Navigator.pop(context, p),
                          ),
                      ]),
                    ),
                  ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Huỷ'))],
    );
  }
}

class CounterOrderDialog extends StatefulWidget {
  const CounterOrderDialog({super.key});
  @override
  State<CounterOrderDialog> createState() => _CounterOrderDialogState();
}

class _CounterOrderDialogState extends State<CounterOrderDialog> {
  final TextEditingController tenCtl = TextEditingController();
  final TextEditingController sdtCtl = TextEditingController();
  final TextEditingController noteCtl = TextEditingController();
  final TextEditingController shipCtl = TextEditingController(text: '0');
  final List<_CounterLine> lines = [];
  bool busy = false;
  String? error;

  @override
  void dispose() {
    tenCtl.dispose();
    sdtCtl.dispose();
    noteCtl.dispose();
    shipCtl.dispose();
    for (final l in lines) {
      l.qty.dispose();
      l.price.dispose();
    }
    super.dispose();
  }

  Future<void> addLine() async {
    final p = await showDialog<dynamic>(context: context, builder: (c) => const ProductPicker());
    if (p == null) return;
    if (lines.any((l) => l.pid == '${p['product_id']}')) return;
    setState(() => lines.add(_CounterLine('${p['product_id']}', nameOf(p))));
  }

  Future<void> save() async {
    if (lines.isEmpty) {
      setState(() => error = 'Hãy thêm ít nhất một sản phẩm.');
      return;
    }
    final items = <Map<String, dynamic>>[];
    for (final l in lines) {
      final q = int.tryParse(l.qty.text.trim());
      final p = int.tryParse(l.price.text.trim());
      if (q == null || q < 1 || p == null) {
        setState(() => error = 'Nhập số lượng (từ 1) và đơn giá cho từng sản phẩm.');
        return;
      }
      items.add({'product_id': l.pid, 'so_luong': q, 'don_gia': p});
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await api('POST', '/staff/orders', body: {
        'ten': tenCtl.text.trim(),
        'sdt': sdtCtl.text.trim(),
        'ghi_chu': noteCtl.text.trim(),
        'phi_ship': int.tryParse(shipCtl.text.trim()) ?? 0,
        'items': items,
      });
      if (mounted) Navigator.pop(context, true);
      return;
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Ghi đơn bán tại quầy'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Dùng cho hàng đã bán trực tiếp hoặc chốt qua Zalo. Đơn được tính vào doanh thu ngay.',
                  style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
              const SizedBox(height: 10),
              TextField(controller: tenCtl, decoration: const InputDecoration(labelText: 'Tên khách (không bắt buộc)')),
              TextField(
                  controller: sdtCtl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'SĐT khách (không bắt buộc)')),
              const SizedBox(height: 10),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: Text(l.ten, style: const TextStyle(fontWeight: FontWeight.w600))),
                    SizedBox(
                      width: 56,
                      child: TextField(
                          controller: l.qty,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(isDense: true, labelText: 'SL')),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 110,
                      child: TextField(
                          controller: l.price,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(isDense: true, labelText: 'Đơn giá')),
                    ),
                    IconButton(onPressed: () => setState(() => lines.remove(l)), icon: const Icon(Icons.close, size: 18)),
                  ]),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: addLine, icon: const Icon(Icons.add), label: const Text('Thêm sản phẩm')),
              ),
              TextField(
                  controller: shipCtl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Phí giao hàng (nếu có)')),
              TextField(controller: noteCtl, decoration: const InputDecoration(labelText: 'Ghi chú')),
              if (error != null)
                Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: const TextStyle(color: Color(0xFFF87171)))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Huỷ')),
          FilledButton(onPressed: busy ? null : save, child: Text(busy ? 'Đang lưu...' : 'Ghi đơn')),
        ],
      );
}

// ---- Chủ shop: doanh thu
class RevenueBars extends StatelessWidget {
  final List<dynamic> rows;
  const RevenueBars({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    var maxV = 1;
    for (final r in rows) {
      final v = _n(r['doanh_thu']);
      if (v > maxV) maxV = v;
    }
    final gap = rows.length > 40 ? 0.3 : 1.5;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Cao nhất trong kỳ: ${vnd(maxV == 1 ? 0 : maxV)}', style: const TextStyle(color: kMuted, fontSize: 12)),
      const SizedBox(height: 6),
      SizedBox(
        height: 140,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final r in rows)
            Expanded(
              child: Tooltip(
                message: '${r['ngay']}: ${vnd(r['doanh_thu'])} (${_n(r['so_don'])} đơn)',
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: gap),
                  child: FractionallySizedBox(
                    heightFactor: _n(r['doanh_thu']) == 0 ? 0.02 : _n(r['doanh_thu']) / maxV,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: _n(r['doanh_thu']) == 0 ? null : kGrad,
                        color: _n(r['doanh_thu']) == 0 ? kBorder : null,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('${rows.isEmpty ? '' : rows.first['ngay']}', style: const TextStyle(color: kMuted, fontSize: 11)),
        Text('${rows.isEmpty ? '' : rows.last['ngay']}', style: const TextStyle(color: kMuted, fontSize: 11)),
      ]),
    ]);
  }
}

class RevenuePage extends StatefulWidget {
  const RevenuePage({super.key});
  @override
  State<RevenuePage> createState() => _RevenuePageState();
}

class _RevenuePageState extends State<RevenuePage> {
  int days = 30;

  @override
  Widget build(BuildContext context) => AsyncData(
        key: ValueKey(days),
        load: () => api('GET', '/owner/revenue?days=$days'),
        builder: (context, d, reload) {
          final rows = (d['theo_ngay'] as List?) ?? [];
          final top = (d['top_san_pham'] as List?) ?? [];
          final st = (d['theo_trang_thai'] as Map?) ?? {};
          return pageBody([
            Wrap(spacing: 8, children: [
              for (final n in const [7, 30, 90])
                ChoiceChip(label: Text('$n ngày'), selected: days == n, onSelected: (_) => setState(() => days = n)),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              statChip('Doanh thu $days ngày', vnd(d['tong']), const Color(0xFF22C55E)),
              statChip('Đơn hoàn thành', _n(d['so_don']), kAccent2),
              statChip('Trung bình/đơn', vnd(d['trung_binh']), kAccent2),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              statChip('Hôm nay', vnd(d['hom_nay']), kMuted),
              statChip('7 ngày', vnd(d['bay_ngay']), kMuted),
              statChip('Tháng này', vnd(d['thang_nay']), kMuted),
            ]),
            const SizedBox(height: 20),
            const Text('Doanh thu theo ngày', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            panel(child: RevenueBars(rows: rows)),
            const SizedBox(height: 20),
            const Text('Sản phẩm bán chạy', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (top.isEmpty)
              const Text('Chưa có đơn hoàn thành trong kỳ này.', style: TextStyle(color: kMuted))
            else
              panel(
                child: Column(children: [
                  for (var i = 0; i < top.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(children: [
                        SizedBox(width: 26, child: Text('${i + 1}', style: const TextStyle(color: kAccent2, fontWeight: FontWeight.bold))),
                        Expanded(child: Text('${top[i]['ten']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        Text('${_n(top[i]['so_luong'])} cái · ${vnd(top[i]['doanh_thu'])}',
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      ]),
                    ),
                ]),
              ),
            const SizedBox(height: 20),
            const Text('Đơn theo trạng thái (tất cả thời gian)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final s in orderStatusKeys) statChip(orderStatusShort[s]!, _n(st[s]), orderColor(s)),
            ]),
            const SizedBox(height: 14),
            const Text(
                'Doanh thu chỉ gồm các đơn hoàn thành được ghi trong app (đơn khách đặt qua app và đơn ghi tại quầy), tính theo ngày hoàn thành. Hàng bán mà chưa ghi vào app thì chưa được tính.',
                style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
          ]);
        },
      );
}

// ---- Chủ shop: quản lý (việc cần làm, thống kê, nhân viên, cài đặt)
// ---- Tuần 10: chủ shop sửa giá, số lượng, thêm mẫu ngay trên web (không phải qua Google Sheet)
class ProductsAdminTab extends StatefulWidget {
  const ProductsAdminTab({super.key});
  @override
  State<ProductsAdminTab> createState() => _ProductsAdminTabState();
}

class _ProductsAdminTabState extends State<ProductsAdminTab> {
  int bump = 0;
  String q = '';

  Future<bool> uploadImage(String pid) async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null) return false;
    try {
      final bytes = await x.readAsBytes();
      final req = http.MultipartRequest('POST', Uri.parse('$apiBase/owner/products/$pid/image'))
        ..headers.addAll(authHeaders())
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: x.name));
      final res = await http.Response.fromStream(await req.send());
      if (res.statusCode == 200) {
        _thumbs.remove(pid);
        shortToast('Đã thêm ảnh; mẫu này đã tra cứu được bằng ảnh.');
        return true;
      }
      final b = jsonDecode(utf8.decode(res.bodyBytes));
      shortToast(friendlyError(res.statusCode, b is Map ? b['detail'] : null));
    } catch (e) {
      shortToast('Không tải được ảnh: $e');
    }
    return false;
  }

  Future<void> editDialog(Map p) async {
    final pid = '${p['product_id']}';
    final ten = TextEditingController(text: '${p['ten']}');
    final gia = TextEditingController(text: '${p['gia']}');
    final ks = TextEditingController(text: '${p['kich_thuoc']}');
    final sl = TextEditingController(text: '${p['so_luong']}');
    bool an = p['an'] == true;
    final res = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: dialogHeader(Icons.edit_outlined, 'Sửa mẫu', sub: '${p['ten']}'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: gapped([
                const SizedBox(height: 2),
                TextField(controller: ten, decoration: const InputDecoration(labelText: 'Tên mẫu', prefixIcon: Icon(Icons.label_outline))),
                TextField(
                    controller: gia,
                    decoration: const InputDecoration(
                        labelText: 'Giá hiển thị', prefixIcon: Icon(Icons.sell_outlined), helperText: 'Ví dụ 450000 sẽ hiện 450.000đ')),
                TextField(controller: ks, decoration: const InputDecoration(labelText: 'Kích thước', prefixIcon: Icon(Icons.straighten))),
                Row(children: [
                  Expanded(
                      child: TextField(
                          controller: sl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'Số lượng', prefixIcon: Icon(Icons.inventory_2_outlined), helperText: 'Để trống nếu không theo dõi'))),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                      tooltip: 'Giảm 1',
                      onPressed: () => sl.text = '${(int.tryParse(sl.text) ?? 0) > 0 ? (int.tryParse(sl.text) ?? 0) - 1 : 0}',
                      icon: const Icon(Icons.remove)),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                      tooltip: 'Tăng 1',
                      onPressed: () => sl.text = '${(int.tryParse(sl.text) ?? 0) + 1}',
                      icon: const Icon(Icons.add)),
                ]),
                Container(
                  decoration: BoxDecoration(color: const Color(0xFF0F1630), borderRadius: BorderRadius.circular(14), border: Border.all(color: kBorder)),
                  child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                      title: const Text('Ngừng bán'),
                      subtitle: const Text('Ẩn mẫu này khỏi khách hàng', style: TextStyle(color: kMuted, fontSize: 12)),
                      value: an,
                      onChanged: (v) => setS(() => an = v)),
                ),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                      onPressed: () => Navigator.pop(c, 'image'),
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: Text(p['co_anh'] == true ? 'Thêm ảnh khác' : 'Thêm ảnh để tra cứu')),
                  if (p['da_sua_tren_web'] == true)
                    OutlinedButton.icon(
                        onPressed: () => Navigator.pop(c, 'reset'),
                        icon: const Icon(Icons.restore, size: 18),
                        label: const Text('Lấy lại từ Google Sheet')),
                  OutlinedButton.icon(
                      onPressed: () => Navigator.pop(c, 'delete'),
                      style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0x80F87171))),
                      icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFF87171)),
                      label: const Text('Xoá mẫu', style: TextStyle(color: Color(0xFFF87171)))),
                ]),
              ])),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
            FilledButton.icon(onPressed: () => Navigator.pop(c, 'save'), icon: const Icon(Icons.check, size: 18), label: const Text('Lưu')),
          ],
        ),
      ),
    );
    if (res == null) return;
    try {
      if (res == 'delete') {
        final sure = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Xoá mẫu này?'),
            content: Text('"${p['ten']}" sẽ biến mất khỏi web và khỏi Google Sheet. Đơn hàng cũ vẫn giữ nguyên. Nếu chỉ tạm hết hàng, hãy dùng "Ngừng bán".'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Không')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Xoá')),
            ],
          ),
        );
        if (sure != true) return;
        await api('POST', '/owner/products/$pid', body: {'xoa': true});
        shortToast('Đã xoá mẫu.');
      } else if (res == 'reset') {
        await api('POST', '/owner/products/$pid/reset');
        shortToast('Đã lấy lại số liệu từ Google Sheet.');
      } else if (res == 'image') {
        await uploadImage(pid);
      } else {
        await api('POST', '/owner/products/$pid',
            body: {'ten': ten.text, 'gia': gia.text, 'kich_thuoc': ks.text, 'so_luong': sl.text.trim(), 'an': an});
        shortToast('Đã lưu. Khách thấy ngay.');
      }
      setState(() => bump++);
    } on ApiError catch (e) {
      shortToast(e.message);
    }
  }

  Future<void> addDialog() async {
    final ten = TextEditingController();
    final gia = TextEditingController();
    final ks = TextEditingController();
    final sl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: dialogHeader(Icons.add_photo_alternate_outlined, 'Thêm mẫu mới', sub: 'Khách thấy ngay sau khi tạo'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: gapped([
              const SizedBox(height: 2),
              TextField(
                  controller: ten,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Tên mẫu', prefixIcon: Icon(Icons.label_outline))),
              TextField(
                  controller: gia,
                  decoration: const InputDecoration(
                      labelText: 'Giá hiển thị', prefixIcon: Icon(Icons.sell_outlined), helperText: 'Ví dụ 450000 sẽ hiện 450.000đ')),
              TextField(controller: ks, decoration: const InputDecoration(labelText: 'Kích thước', prefixIcon: Icon(Icons.straighten))),
              TextField(
                  controller: sl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Số lượng', prefixIcon: Icon(Icons.inventory_2_outlined))),
              noteBox(Icons.photo_camera_outlined, 'Sau khi tạo, app sẽ hỏi chọn ảnh để mẫu tra cứu được bằng ảnh.'),
            ])),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton.icon(
              onPressed: () => Navigator.pop(c, true), icon: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Tạo và chọn ảnh')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = await api('POST', '/owner/products',
          body: {'ten': ten.text, 'gia': gia.text, 'kich_thuoc': ks.text, 'so_luong': sl.text.trim()});
      shortToast('Đã tạo mẫu. Chọn ảnh để tra cứu được bằng ảnh.');
      await uploadImage('${r['product_id']}');
      setState(() => bump++);
    } on ApiError catch (e) {
      shortToast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AsyncData(
        key: ValueKey(bump),
        load: () => api('GET', '/owner/products'),
        builder: (context, d, reload) {
          final all = (d['san_pham'] as List?) ?? [];
          final needle = q.toLowerCase();
          final list = all.where((p) => needle.isEmpty || '${p['ten']} ${p['product_id']}'.toLowerCase().contains(needle)).toList();
          return pageBody([
            Row(children: [
              Expanded(
                  child: TextField(
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Tìm theo tên hoặc mã'),
                      onChanged: (v) => setState(() => q = v))),
              const SizedBox(width: 10),
              FilledButton.icon(onPressed: addDialog, icon: const Icon(Icons.add), label: const Text('Thêm mẫu')),
            ]),
            const SizedBox(height: 8),
            const Text(
                'Thêm, sửa, ngừng bán, xoá ở đây có hiệu lực ngay cho khách và được ghi sang Google Sheet (nếu đã cài). Ô đã sửa trên web được ưu tiên hơn Sheet.',
                style: TextStyle(color: kMuted, fontSize: 12, height: 1.4)),
            const SizedBox(height: 10),
            for (final p in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => editDialog(p as Map),
                  child: Opacity(
                    opacity: p['an'] == true ? 0.5 : 1,
                    child: panel(
                      padding: const EdgeInsets.all(12),
                      child: Row(children: [
                        ProductImage(pid: '${p['product_id']}', has: p['co_anh'] == true, size: 56),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${p['ten']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                          Text(
                              [
                                if ('${p['gia']}'.isNotEmpty) '${p['gia']}',
                                if ('${p['kich_thuoc']}'.isNotEmpty) '${p['kich_thuoc']}',
                                if (p['an'] == true) 'ngừng bán',
                                if (p['nguon'] == 'web') 'tạo trên web' else if (p['da_sua_tren_web'] == true) 'đã sửa trên web',
                              ].join(' · '),
                              style: const TextStyle(color: kMuted, fontSize: 12)),
                          const SizedBox(height: 6),
                          stockBadge('${p['con_hang']}', int.tryParse('${p['so_luong']}')),
                        ])),
                        const SizedBox(width: 6),
                        const Icon(Icons.edit_outlined, size: 18, color: kMuted),
                      ]),
                    ),
                  ),
                ),
              ),
            if (list.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Chưa có mẫu nào.', textAlign: TextAlign.center, style: TextStyle(color: kMuted))),
          ]);
        },
      );
}

class ManagePage extends StatelessWidget {
  const ManagePage({super.key});
  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 6,
        child: Column(children: [
          TabBar(isScrollable: true, tabs: [
            Tab(text: 'Sản phẩm'),
            Tab(text: 'Hàng cần chú ý'),
            Tab(text: 'Khách chưa tìm thấy'),
            Tab(text: 'Thống kê'),
            Tab(text: 'Nhân viên'),
            Tab(text: 'Cài đặt'),
          ]),
          Expanded(child: TabBarView(children: [ProductsAdminTab(), StockTab(), UnmatchedTab(), StatsPage(), StaffPage(), SettingsPage()])),
        ]),
      );
}

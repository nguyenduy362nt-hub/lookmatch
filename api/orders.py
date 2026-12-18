"""Tuần 9c – đơn hàng và doanh thu (thuần Python, test được không cần FastAPI).

Luồng: khách gửi YÊU CẦU đặt hàng (chưa có giá) -> nhân viên nhập giá từng mẫu + phí ship và xác nhận -> giao -> hoàn thành.
Nhân viên cũng ghi được đơn bán tại quầy/Zalo (có giá, hoàn thành ngay) để doanh thu đầy đủ.
Doanh thu = tổng tiền các đơn HOÀN THÀNH, tính theo ngày hoàn thành. Chỉ gồm đơn được ghi trong app.
Tồn kho vẫn do Google Sheet quyết định (app không ghi vào Sheet), nên đơn KHÔNG tự trừ tồn kho.
"""
import json
import os
import re
import tempfile
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path

STATUSES = ("moi", "da_xac_nhan", "dang_giao", "hoan_thanh", "huy")
STATUS_TEXT = {"moi": "Chờ shop xác nhận", "da_xac_nhan": "Shop đã xác nhận", "dang_giao": "Đang giao",
               "hoan_thanh": "Hoàn thành", "huy": "Đã huỷ"}
TRANSITIONS = {"moi": ("da_xac_nhan", "huy"), "da_xac_nhan": ("dang_giao", "hoan_thanh", "huy"),
               "dang_giao": ("hoan_thanh", "huy"), "hoan_thanh": (), "huy": ()}
MAX_ITEMS, MAX_QTY, MAX_PRICE = 20, 99, 1_000_000_000
_PHONE_RE = re.compile(r"^0\d{9,10}$")
_CTRL = re.compile(r"[\x00-\x1f\x7f]")
_ID_RE = re.compile(r"^DH\d{6}-\d{3,}$")


class OrderError(ValueError):
    """Dữ liệu/ thao tác đơn hàng không hợp lệ; .status là mã HTTP gợi ý."""

    def __init__(self, message, status=422):
        super().__init__(message)
        self.status = status


def clean_text(value, max_len, required=False, label="Trường này"):
    s = " ".join(_CTRL.sub(" ", str(value or "")).split())[:max_len]
    if required and not s:
        raise OrderError(f"{label} không được để trống")
    return s


def clean_phone(value):
    v = re.sub(r"[\s.\-]", "", str(value or ""))
    if v.startswith("+84"):
        v = "0" + v[3:]
    if not _PHONE_RE.match(v):
        raise OrderError("Số điện thoại phải bắt đầu bằng 0 và có 10-11 chữ số")
    return v


def clean_qty(value):
    try:
        q = int(value)
    except (TypeError, ValueError):
        raise OrderError("Số lượng phải là số nguyên")
    if not 1 <= q <= MAX_QTY:
        raise OrderError(f"Số lượng mỗi mẫu từ 1 đến {MAX_QTY}")
    return q


def clean_price(value, label="Giá"):
    try:
        p = int(value)
    except (TypeError, ValueError):
        raise OrderError(f"{label} phải là số nguyên (đồng)")
    if not 0 <= p <= MAX_PRICE:
        raise OrderError(f"{label} không hợp lệ")
    return p


def _total(order):
    prices = [it.get("don_gia") for it in order["items"]]
    if not prices or any(p is None for p in prices):
        return None
    return sum(it["don_gia"] * it["so_luong"] for it in order["items"]) + int(order.get("phi_ship") or 0)


def public_view(order, with_money=True):
    """Bản trả về cho khách khi tra đơn: không lộ ghi chú nội bộ hay lịch sử nhân viên."""
    out = {"id": order["id"], "trang_thai": order["trang_thai"], "trang_thai_text": STATUS_TEXT[order["trang_thai"]],
           "tao_luc": order["tao_luc"],
           "items": [{"product_id": i["product_id"], "ten": i["ten"], "loai": i.get("loai", ""), "so_luong": i["so_luong"],
                      **({"don_gia": i.get("don_gia")} if with_money else {})} for i in order["items"]]}
    if with_money:
        out["phi_ship"] = order.get("phi_ship") or 0
        out["tong_tien"] = order.get("tong_tien")
    return out


class OrderStore:
    """data/orders.json: {"seq": {"yymmdd": n}, "orders": {id: {...}}}. Ghi nguyên tử (file tạm rồi thay thế)."""

    _lock = threading.Lock()

    def __init__(self, path):
        self.path = Path(path)

    def _load(self):
        if not self.path.exists():
            return {"seq": {}, "orders": {}}
        try:
            d = json.loads(self.path.read_text(encoding="utf-8"))
            return {"seq": d.get("seq", {}), "orders": d.get("orders", {})}
        except (OSError, ValueError):
            return {"seq": {}, "orders": {}}

    def _save(self, d):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=str(self.path.parent), suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(d, f, ensure_ascii=False)
            os.replace(tmp, self.path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)

    # ---------------------------------------------------------------- tạo đơn
    def create(self, khach, items, nguon, nguoi_tao, catalog, trang_thai="moi", phi_ship=0, now=None):
        """khach = {ten, sdt, dia_chi, ghi_chu}; items = [{product_id, so_luong, don_gia?}].
        Kiểm: mẫu có trong danh mục; hàng hết thì từ chối; số lượng vượt tồn (khi Sheet có ghi số lượng) thì từ chối.
        Đơn tại quầy (trang_thai='hoan_thanh') bắt buộc có giá từng mẫu."""
        from api import sheets
        now = now or datetime.now()
        ten = clean_text(khach.get("ten"), 60, required=(nguon == "web"), label="Họ tên")
        sdt = clean_phone(khach.get("sdt")) if (nguon == "web" or khach.get("sdt")) else ""
        dia_chi = clean_text(khach.get("dia_chi"), 200, required=(nguon == "web"), label="Địa chỉ")
        ghi_chu = clean_text(khach.get("ghi_chu"), 300)
        if not items or len(items) > MAX_ITEMS:
            raise OrderError(f"Đơn phải có từ 1 đến {MAX_ITEMS} mẫu")
        gop, order_items = {}, []
        tong = {}                                    # tổng số lượng theo mẫu (mọi loại/cỡ) để kiểm tồn kho
        for it in items:
            pid = str(it.get("product_id") or "")
            if pid not in catalog:
                raise OrderError(f"Mẫu '{pid}' không có trong danh mục", 422)
            loai = clean_text(it.get("loai"), 40)
            key = (pid, loai)
            gop[key] = gop.get(key, 0) + clean_qty(it.get("so_luong"))
            tong[pid] = tong.get(pid, 0) + clean_qty(it.get("so_luong"))
            if gop[key] > MAX_QTY:
                raise OrderError(f"Số lượng mỗi mẫu từ 1 đến {MAX_QTY}")
        for (pid, loai), qty in gop.items():
            info = catalog[pid]
            st, ton = sheets.stock_info(info)
            if st == "het" and nguon == "web":      # đơn tại quầy là hàng đã bán thật: Sheet chưa cập nhật cũng vẫn ghi
                raise OrderError(f"Mẫu '{info.get('ten') or pid}' tạm hết hàng", 409)
            if ton is not None and tong[pid] > ton and nguon == "web":
                raise OrderError(f"Mẫu '{info.get('ten') or pid}' chỉ còn {ton} sản phẩm", 409)
            src = None if nguon == "web" else next(     # khách không tự đặt giá: bỏ qua don_gia nếu đơn từ web
                (i for i in items if str(i.get("product_id")) == pid and clean_text(i.get("loai"), 40) == loai
                 and i.get("don_gia") is not None), None)
            gia = clean_price(src["don_gia"], "Đơn giá") if src else None
            order_items.append({"product_id": pid, "ten": info.get("ten") or pid, "loai": loai, "so_luong": qty, "don_gia": gia})
        if trang_thai == "hoan_thanh" and any(i["don_gia"] is None for i in order_items):
            raise OrderError("Đơn tại quầy phải nhập đơn giá từng mẫu")
        with self._lock:
            d = self._load()
            key = now.strftime("%y%m%d")
            n = int(d["seq"].get(key, 0)) + 1
            d["seq"][key] = n
            oid = f"DH{key}-{n:03d}"
            order = {"id": oid, "tao_luc": now.isoformat(timespec="seconds"), "nguon": nguon, "nguoi_tao": nguoi_tao,
                     "trang_thai": trang_thai, "khach": {"ten": ten, "sdt": sdt, "dia_chi": dia_chi, "ghi_chu": ghi_chu},
                     "items": order_items, "phi_ship": clean_price(phi_ship, "Phí ship"), "ghi_chu_noi_bo": "",
                     "lich_su": [{"luc": now.isoformat(timespec="seconds"), "boi": nguoi_tao, "trang_thai": trang_thai}]}
            order["tong_tien"] = _total(order)
            d["orders"][oid] = order
            self._save(d)
        return order

    # ---------------------------------------------------------------- đọc
    def get(self, oid):
        o = self._load()["orders"].get(oid)
        if not o:
            raise OrderError("Không tìm thấy đơn này", 404)
        return o

    def list(self, status=None, limit=200):
        rows = sorted(self._load()["orders"].values(), key=lambda o: o["tao_luc"], reverse=True)
        if status:
            if status not in STATUSES:
                raise OrderError("Trạng thái không hợp lệ")
            rows = [o for o in rows if o["trang_thai"] == status]
        return rows[:limit]

    def track(self, oid, sdt):
        """Khách tra đơn: phải đúng cả mã đơn và số điện thoại. Sai thì cùng một thông báo (không lộ đơn có tồn tại)."""
        oid = (oid or "").strip().upper()
        try:
            phone = clean_phone(sdt)
        except OrderError:
            phone = ""
        o = self._load()["orders"].get(oid) if _ID_RE.match(oid) else None
        if not o or not phone or o["khach"]["sdt"] != phone:
            raise OrderError("Không tìm thấy đơn với mã và số điện thoại này", 404)
        return o

    # ---------------------------------------------------------------- nhân viên xử lý
    def set_prices(self, oid, prices, phi_ship, by, now=None):
        """prices = {product_id: đơn giá}. Phải đủ mọi mẫu trong đơn. Chỉ sửa được khi đơn chưa hoàn thành/huỷ."""
        with self._lock:
            d = self._load()
            o = d["orders"].get(oid)
            if not o:
                raise OrderError("Không tìm thấy đơn này", 404)
            if o["trang_thai"] in ("hoan_thanh", "huy"):
                raise OrderError("Đơn đã kết thúc, không sửa giá được", 409)
            for it in o["items"]:
                key = f'{it["product_id"]}|{it.get("loai", "")}'      # giá theo (mẫu, loại/cỡ); chấp nhận khoá chỉ có mã mẫu
                k = key if key in prices else it["product_id"]
                if k not in prices:
                    raise OrderError("Phải nhập giá cho tất cả các mẫu trong đơn")
                it["don_gia"] = clean_price(prices[k], "Đơn giá")
            o["phi_ship"] = clean_price(phi_ship or 0, "Phí ship")
            o["tong_tien"] = _total(o)
            o["lich_su"].append({"luc": (now or datetime.now()).isoformat(timespec="seconds"), "boi": by, "ghi": "nhập giá"})
            self._save(d)
            return o

    def set_status(self, oid, new, by, ghi_chu_noi_bo=None, now=None):
        if new not in STATUSES:
            raise OrderError("Trạng thái không hợp lệ")
        with self._lock:
            d = self._load()
            o = d["orders"].get(oid)
            if not o:
                raise OrderError("Không tìm thấy đơn này", 404)
            if new not in TRANSITIONS[o["trang_thai"]]:
                raise OrderError(f"Không chuyển được từ '{STATUS_TEXT[o['trang_thai']]}' sang '{STATUS_TEXT[new]}'", 409)
            if new in ("da_xac_nhan", "dang_giao", "hoan_thanh") and o.get("tong_tien") is None:
                raise OrderError("Hãy nhập giá từng mẫu trước khi xác nhận đơn", 409)
            o["trang_thai"] = new
            if ghi_chu_noi_bo is not None:
                o["ghi_chu_noi_bo"] = clean_text(ghi_chu_noi_bo, 300)
            o["lich_su"].append({"luc": (now or datetime.now()).isoformat(timespec="seconds"), "boi": by, "trang_thai": new})
            self._save(d)
            return o

    # ---------------------------------------------------------------- doanh thu (chủ shop)
    def revenue(self, days=30, now=None):
        now = now or datetime.now()
        days = max(1, min(int(days), 365))
        orders = list(self._load()["orders"].values())
        done = []
        for o in orders:
            if o["trang_thai"] != "hoan_thanh" or o.get("tong_tien") is None:
                continue
            luc = next((h["luc"] for h in reversed(o["lich_su"]) if h.get("trang_thai") == "hoan_thanh"), o["tao_luc"])
            done.append((datetime.fromisoformat(luc), o))
        today = now.date()
        start = today - timedelta(days=days - 1)

        def total(frm):
            return sum(o["tong_tien"] for t, o in done if frm <= t.date() <= today)

        by_day = {(start + timedelta(days=i)).isoformat(): [0, 0] for i in range(days)}
        sp = {}
        for t, o in done:
            k = t.date().isoformat()
            if k in by_day:
                by_day[k][0] += o["tong_tien"]
                by_day[k][1] += 1
                for it in o["items"]:
                    row = sp.setdefault(it["product_id"], {"product_id": it["product_id"], "ten": it["ten"],
                                                          "so_luong": 0, "doanh_thu": 0})
                    row["so_luong"] += it["so_luong"]
                    row["doanh_thu"] += (it.get("don_gia") or 0) * it["so_luong"]
        in_window = [(t, o) for t, o in done if start <= t.date() <= today]
        tong = sum(o["tong_tien"] for _, o in in_window)
        so_don = len(in_window)
        status_count = {s: sum(1 for o in orders if o["trang_thai"] == s) for s in STATUSES}
        return {"so_ngay": days, "tong": tong, "so_don": so_don, "trung_binh": round(tong / so_don) if so_don else 0,
                "hom_nay": total(today), "bay_ngay": total(today - timedelta(days=6)),
                "thang_nay": total(today.replace(day=1)),
                "theo_ngay": [{"ngay": k, "doanh_thu": v[0], "so_don": v[1]} for k, v in by_day.items()],
                "top_san_pham": sorted(sp.values(), key=lambda r: (-r["doanh_thu"], -r["so_luong"]))[:10],
                "theo_trang_thai": status_count}

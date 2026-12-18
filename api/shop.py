"""Tuần 9b – dữ liệu cho nhân viên và chủ shop: cài đặt shop, đếm lượt tra, cảnh báo tồn kho, hàng đợi
"khách không thấy mẫu", thống kê. Thuần Python (không cần FastAPI)."""
import json
import re
import tempfile
import time
from datetime import datetime, timedelta
from pathlib import Path

from api import feedback, sheets

_ZALO_RE = re.compile(r"^0\d{8,10}$")


# ---------------------------------------------------------------- cài đặt shop (chủ shop sửa trong app)
def load_settings(data_dir, default_zalo="", default_name="Shop Quý Hòa") -> dict:
    p = Path(data_dir) / "settings.json"
    cur = {}
    try:
        if p.exists():
            cur = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        cur = {}
    return {"zalo": cur.get("zalo", default_zalo), "shop_name": cur.get("shop_name", default_name)}


def normalize_zalo(value) -> str:
    """Chấp nhận '0937 338 966', '0937.338.966', '+84937338966'; trả '09...' hoặc '' nếu bỏ trống. Sai thì ValueError."""
    v = re.sub(r"[\s.\-]", "", str(value or ""))
    if v.startswith("+84"):
        v = "0" + v[3:]
    elif v.startswith("84") and len(v) >= 11:
        v = "0" + v[2:]
    if not v:
        return ""
    if not _ZALO_RE.match(v):
        raise ValueError("Số Zalo phải là số điện thoại Việt Nam (bắt đầu bằng 0, 9-11 chữ số)")
    return v


def save_settings(data_dir, zalo, shop_name):
    zalo = normalize_zalo(zalo)
    name = " ".join(str(shop_name or "").split())[:60] or "Shop Quý Hòa"
    d = Path(data_dir)
    d.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile("w", dir=d, suffix=".tmp", delete=False, encoding="utf-8")
    with tmp as f:
        json.dump({"zalo": zalo, "shop_name": name}, f, ensure_ascii=False)
    Path(tmp.name).replace(d / "settings.json")
    return {"zalo": zalo, "shop_name": name}


# ---------------------------------------------------------------- đếm lượt tra (chỉ ghi thời điểm, không ghi ảnh)
def record_search(data_dir, now=None):
    d = Path(data_dir)
    try:
        d.mkdir(parents=True, exist_ok=True)
        with (d / "usage.log").open("a", encoding="utf-8") as f:
            f.write((now or datetime.now()).isoformat(timespec="seconds") + "\n")
    except OSError:
        pass


def count_searches(data_dir, now=None) -> dict:
    now = now or datetime.now()
    p = Path(data_dir) / "usage.log"
    total = today = week = 0
    if p.exists():
        for line in p.read_text(encoding="utf-8").splitlines():
            try:
                t = datetime.fromisoformat(line.strip())
            except ValueError:
                continue
            total += 1
            if t.date() == now.date():
                today += 1
            if now - t <= timedelta(days=7):
                week += 1
    return {"tong": total, "hom_nay": today, "bay_ngay": week}


# ---------------------------------------------------------------- tồn kho
def stock_summary(catalog: dict, low: int = 5) -> dict:
    """Đếm theo trạng thái và liệt kê mẫu hết/sắp hết (hết trước, rồi ít trước). Mẫu chưa ghi số lượng đếm riêng."""
    con = sap = het = khong_ro = thieu_so = 0
    alerts = []
    for pid, info in (catalog or {}).items():
        st, qty = sheets.stock_info(info, low)
        if qty is None:
            thieu_so += 1
        if st == "con":
            con += 1
        elif st == "sap_het":
            sap += 1
        elif st == "het":
            het += 1
        else:
            khong_ro += 1
        if st in ("het", "sap_het"):
            alerts.append({"product_id": pid, "ten": info.get("ten") or pid, "trang_thai": st,
                           "so_luong": qty})
    alerts.sort(key=lambda a: (0 if a["trang_thai"] == "het" else 1, a["so_luong"] if a["so_luong"] is not None else 9999,
                               a["ten"].lower()))
    return {"tong_mau": len(catalog or {}), "con": con, "sap_het": sap, "het": het, "khong_ro": khong_ro,
            "thieu_so_luong": thieu_so, "canh_bao": alerts}


# ---------------------------------------------------------------- hàng đợi "khách không thấy mẫu"
def _handled(data_dir) -> set:
    p = Path(data_dir) / "handled.jsonl"
    if not p.exists():
        return set()
    out = set()
    for line in p.read_text(encoding="utf-8").splitlines():
        try:
            out.add(json.loads(line)["search_id"])
        except (ValueError, KeyError, TypeError):
            continue
    return out


def mark_handled(data_dir, search_id, by):
    feedback.load_query_meta(data_dir, search_id)     # kiểm tra id hợp lệ và có tồn tại (ném FeedbackError)
    row = {"time": datetime.now().isoformat(timespec="seconds"), "search_id": search_id, "by": by}
    with (Path(data_dir) / "handled.jsonl").open("a", encoding="utf-8") as f:
        f.write(json.dumps(row, ensure_ascii=False) + "\n")


def unmatched_queue(data_dir, catalog, limit=50) -> list:
    """Các lượt khách bấm 'Không thấy mẫu của mình' mà nhân viên chưa đánh dấu đã xử lý, mới nhất trước."""
    done = _handled(data_dir)
    seen, out = set(), []
    for r in reversed(feedback.load_feedback(data_dir)):
        sid = r.get("search_id")
        if r.get("verdict") != "khong_co" or sid in done or sid in seen:
            continue
        seen.add(sid)
        if not (Path(data_dir) / "queries" / f"{sid}.jpg").exists():      # ảnh đã bị xoá theo thời hạn lưu
            continue
        top1 = r.get("top1", "")
        out.append({"search_id": sid, "time": r.get("time", ""), "top1": top1,
                    "top1_ten": (catalog.get(top1, {}) or {}).get("ten") or top1})
        if len(out) >= limit:
            break
    return out


# ---------------------------------------------------------------- thống kê cho chủ shop
def feedback_stats(data_dir) -> dict:
    rows = feedback.load_feedback(data_dir)
    last = {}
    for r in rows:                           # mỗi lượt tính phản hồi cuối cùng
        last[r.get("search_id")] = r.get("verdict")
    dung = sum(1 for v in last.values() if v == "dung")
    sai = sum(1 for v in last.values() if v == "sai")
    khong = sum(1 for v in last.values() if v == "khong_co")
    n = dung + sai + khong
    return {"so_phan_hoi": n, "dung": dung, "sai": sai, "khong_co": khong,
            "ti_le_dung": round(dung / n, 4) if n else None}


def now_iso():
    return datetime.fromtimestamp(time.time()).isoformat(timespec="seconds")


# ---------------------------------------------------------------- sản phẩm (danh mục + ảnh)
_PID_RE = re.compile(r"^[A-Za-z0-9_\-]{1,80}$")
_IMG_EXT = (".jpg", ".jpeg", ".png", ".webp")
_STATUS_RANK = {"con": 0, "sap_het": 1, "khong_ro": 2, "het": 3}


def find_product_image(data_dir, pid):
    """Ảnh đầu tiên của mẫu trong data/catalog/<mã mẫu>/ (cùng thư mục ảnh dùng để dựng chỉ mục). None nếu không có."""
    if not _PID_RE.match(pid or ""):
        return None                                  # mã lạ (có ../ hay dấu cách) không bao giờ được ghép vào đường dẫn
    d = Path(data_dir) / "catalog" / pid
    if not d.is_dir():
        return None
    for f in sorted(d.iterdir()):
        if f.is_file() and f.suffix.lower() in _IMG_EXT:
            return f
    return None


def product_thumbnail(data_dir, pid, size=480):
    """Ảnh thu nhỏ JPEG lưu đệm trong data/thumbs/; tạo lại nếu ảnh gốc mới hơn. None nếu không có/không đọc được."""
    src = find_product_image(data_dir, pid)
    if src is None:
        return None
    out = Path(data_dir) / "thumbs" / f"{pid}.jpg"
    try:
        if not out.exists() or out.stat().st_mtime < src.stat().st_mtime:
            from PIL import Image
            out.parent.mkdir(parents=True, exist_ok=True)
            with Image.open(src) as im:
                im = im.convert("RGB")
                im.thumbnail((size, size))
                im.save(out, "JPEG", quality=85)
        return out
    except (OSError, ValueError):
        return None


def list_products(catalog, data_dir, q="", chi_con_hang=False, low=5) -> list:
    """Danh sách sản phẩm cho khách/nhân viên: còn hàng lên trước, rồi theo tên. q tìm theo tên hoặc mã (không phân biệt dấu)."""
    needle = sheets._bo_dau(q)
    out = []
    for pid, info in (catalog or {}).items():
        ten = info.get("ten") or pid
        if needle and needle not in sheets._bo_dau(ten) and needle not in sheets._bo_dau(pid):
            continue
        st, qty = sheets.stock_info(info, low)
        if chi_con_hang and st not in ("con", "sap_het"):
            continue
        out.append({"product_id": pid, "ten": ten, "gia": info.get("gia", ""), "kich_thuoc": info.get("kich_thuoc", ""),
                    "con_hang": st, "so_luong": qty if st in ("con", "sap_het") else None,
                    "co_anh": find_product_image(data_dir, pid) is not None})
    out.sort(key=lambda r: (_STATUS_RANK[r["con_hang"]], r["ten"].lower()))
    return out

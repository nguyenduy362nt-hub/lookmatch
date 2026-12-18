"""Chủ shop sửa danh mục ngay trên web (tuần 10).

Nguồn thật của danh mục là máy chủ: mọi sửa đổi lưu trong data/catalog_edits.json và được CHỒNG lên bản đọc từ
Google Sheet (nếu có cấu hình). Sheet chỉ còn là nguồn nhập ban đầu; ô nào chủ shop đã sửa trên web thì web thắng.
Mẫu mới thêm trên web (không có trong Sheet) cũng nằm trong file này. Thuần Python, không cần FastAPI.
"""
import json
import re
import tempfile
import threading
import unicodedata
from pathlib import Path

import numpy as np

FIELDS = ("ten", "gia", "kich_thuoc", "con_hang", "so_luong")
_LOCK = threading.Lock()
_PID_RE = re.compile(r"^[A-Za-z0-9_\-]{1,80}$")


class CatalogEditError(ValueError):
    pass


def _path(data_dir) -> Path:
    return Path(data_dir) / "catalog_edits.json"


def load_edits(data_dir) -> dict:
    p = _path(data_dir)
    try:
        if p.exists():
            d = json.loads(p.read_text(encoding="utf-8"))
            return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        pass
    return {}


def _save(data_dir, edits: dict):
    d = Path(data_dir)
    d.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile("w", dir=d, suffix=".tmp", delete=False, encoding="utf-8")
    with tmp as f:
        json.dump(edits, f, ensure_ascii=False, indent=1)
    Path(tmp.name).replace(_path(data_dir))


def clean_price(value) -> str:
    """'450000', '450.000', '450,000 đ' -> '450.000đ'. Chuỗi có chữ khác (vd 'từ 450.000đ') giữ nguyên, tối đa 30 ký tự."""
    s = " ".join(str(value or "").split())
    if not s:
        return ""
    digits = re.sub(r"[.,\s]|đ|₫|vnd|vnđ", "", s, flags=re.I)
    if digits.isdigit():
        n = int(digits)
        if n > 999_999_999:
            raise CatalogEditError("Giá quá lớn")
        return f"{n:,}".replace(",", ".") + "đ"
    if len(s) > 30:
        raise CatalogEditError("Giá tối đa 30 ký tự")
    return s


def clean_quantity(value) -> str:
    """Số nguyên 0..99999 hoặc để trống (chưa theo dõi số lượng)."""
    s = str(value if value is not None else "").strip()
    if s == "":
        return ""
    if not s.isdigit() or int(s) > 99999:
        raise CatalogEditError("Số lượng phải là số nguyên từ 0 đến 99.999")
    return str(int(s))


def clean_fields(raw: dict) -> dict:
    """Chỉ kiểm tra các khoá có trong raw; trả dict đã làm sạch."""
    out = {}
    if "ten" in raw:
        ten = " ".join(str(raw["ten"] or "").split())
        if not ten or len(ten) > 80:
            raise CatalogEditError("Tên mẫu phải có từ 1 đến 80 ký tự")
        out["ten"] = ten
    if "gia" in raw:
        out["gia"] = clean_price(raw["gia"])
    if "kich_thuoc" in raw:
        ks = " ".join(str(raw["kich_thuoc"] or "").split())
        if len(ks) > 60:
            raise CatalogEditError("Kích thước tối đa 60 ký tự")
        out["kich_thuoc"] = ks
    if "con_hang" in raw:
        ch = " ".join(str(raw["con_hang"] or "").split())[:20]
        out["con_hang"] = ch
    if "so_luong" in raw:
        out["so_luong"] = clean_quantity(raw["so_luong"])
    return out


def hidden_set(base: dict, edits: dict) -> set:
    """Mẫu không hiện với khách: chủ shop bấm ngừng bán/xoá trên web, hoặc cột ngung_ban trên Sheet ghi x (trừ khi web đã bán lại)."""
    out = set()
    for pid, e in (edits or {}).items():
        if e.get("an"):
            out.add(pid)
    for pid, info in (base or {}).items():
        if info.get("ngung_ban") == "1" and "an" not in (edits or {}).get(pid, {}):
            out.add(pid)
    return out


def full_view(base: dict, edits: dict) -> dict:
    """Mọi mẫu (kể cả đang ngừng bán, trừ mẫu đã xoá) với số liệu hiệu lực: dùng cho trang quản lý của chủ shop."""
    out = {pid: {k: v for k, v in info.items() if k != "ngung_ban"} for pid, info in (base or {}).items()}
    for pid, e in (edits or {}).items():
        if e.get("xoa"):
            out.pop(pid, None)
            continue
        cur = out.get(pid) or {c: "" for c in FIELDS}
        for k in FIELDS:
            if k in e:
                cur[k] = e[k]
        out[pid] = cur
    return out


def apply_edits(base: dict, edits: dict) -> dict:
    """Danh mục hiệu lực cho khách = Sheet + sửa trên web, bỏ mẫu ngừng bán hoặc đã xoá."""
    hid = hidden_set(base, edits)
    return {pid: {k: v for k, v in info.items() if k != "ngung_ban"}
            for pid, info in full_view(base, edits).items() if pid not in hid}


def hidden_ids(edits: dict) -> set:
    return hidden_set({}, edits)


def make_pid(ten: str, existing) -> str:
    t = unicodedata.normalize("NFD", ten.lower().replace("đ", "d"))
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    slug = re.sub(r"[^a-z0-9]+", "_", t).strip("_")[:50] or "mau"
    pid, n = slug, 2
    while pid in existing:
        pid = f"{slug}_{n}"
        n += 1
    return pid


def update_product(data_dir, pid, raw: dict, known_pids) -> dict:
    """Sửa một phần thông tin (và/hoặc ngừng bán, bán lại). Trả bản ghi sửa của mẫu."""
    if pid not in known_pids:
        raise CatalogEditError("Không có mẫu này")
    fields = clean_fields(raw)
    with _LOCK:
        edits = load_edits(data_dir)
        e = edits.get(pid, {})
        e.update(fields)
        if "an" in raw:
            e["an"] = bool(raw["an"])
        if raw.get("xoa"):
            e["xoa"] = True
            e["an"] = True
        edits[pid] = e
        _save(data_dir, edits)
    return e


def create_product(data_dir, raw: dict, known_pids) -> str:
    fields = clean_fields(raw)
    if "ten" not in fields:
        raise CatalogEditError("Cần nhập tên mẫu")
    fields.setdefault("gia", "")
    fields.setdefault("kich_thuoc", "")
    fields.setdefault("con_hang", "")
    fields.setdefault("so_luong", "")
    with _LOCK:
        edits = load_edits(data_dir)
        pid = make_pid(fields["ten"], set(known_pids) | set(edits))
        edits[pid] = {**fields, "moi": True}
        _save(data_dir, edits)
    return pid


def reset_product(data_dir, pid) -> bool:
    """Bỏ các sửa trên web của mẫu có trong Sheet (quay về dữ liệu Sheet). Mẫu tạo trên web thì không reset được."""
    with _LOCK:
        edits = load_edits(data_dir)
        e = edits.get(pid)
        if not e or e.get("moi"):
            return False
        del edits[pid]
        _save(data_dir, edits)
    return True


# ---------------------------------------------------------------- ảnh và chỉ mục
def add_to_index(data_dir, pid, vector):
    """Thêm một vector (ảnh mới của mẫu) vào chỉ mục tra cứu: data/index.npy + data/ids.json."""
    if not _PID_RE.match(pid or ""):
        raise CatalogEditError("Mã mẫu không hợp lệ")
    d = Path(data_dir)
    vec = np.asarray(vector, dtype="float32").reshape(1, -1)
    n = np.linalg.norm(vec)
    if n == 0:
        raise CatalogEditError("Vector ảnh không hợp lệ")
    vec = vec / n
    vp, ip = d / "index.npy", d / "ids.json"
    with _LOCK:
        if vp.exists() and ip.exists():
            old = np.load(vp)
            ids = json.loads(ip.read_text(encoding="utf-8"))
            if old.ndim != 2 or old.shape[1] != vec.shape[1] or len(ids) != len(old):
                raise CatalogEditError("Chỉ mục hiện có không khớp")
            new = np.vstack([old, vec])
            ids.append(pid)
        else:
            new, ids = vec, [pid]
        d.mkdir(parents=True, exist_ok=True)
        tmpv = d / "index.npy.tmp.npy"
        np.save(tmpv, new)
        Path(tmpv).replace(vp)
        tmpi = d / "ids.json.tmp"
        tmpi.write_text(json.dumps(ids, ensure_ascii=False), encoding="utf-8")
        tmpi.replace(ip)
    return len(ids)

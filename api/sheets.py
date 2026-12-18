"""Tích hợp Google Sheets (không cần khoá Google Cloud):
- Đọc danh mục sản phẩm từ Sheet đã "Publish to web" dạng CSV (chỉ đọc).
- Ghi nhật ký mỗi lượt tìm qua webhook Google Apps Script (có khoá bí mật).
Lỗi mạng/Sheets: dùng bản lưu cache; nhật ký không gửi được thì xếp hàng vào file để gửi lại.
"""
import csv
import io
import json
import re
import unicodedata
from pathlib import Path

import httpx

CATALOG_COLUMNS = ("ten", "gia", "kich_thuoc", "con_hang", "so_luong")   # con_hang: chủ shop ghi "còn" / "hết" / "sắp hết" trên Sheet


_NGUNG = {"x", "1", "co", "yes", "true", "ngung ban", "ngung", "het han"}


def parse_catalog_csv(text: str) -> dict:
    """CSV có cột ma_mau (bắt buộc), ten, gia, kich_thuoc -> {ma_mau: {...}}."""
    out = {}
    for row in csv.DictReader(io.StringIO(text)):
        ma = (row.get("ma_mau") or "").strip()
        if not ma:
            continue
        out[ma] = {c: (row.get(c) or "").strip() for c in CATALOG_COLUMNS}
        if "ngung_ban" in row:      # cột tuỳ chọn: ghi x / có / ngừng bán để ẩn mẫu khỏi khách
            out[ma]["ngung_ban"] = "1" if _bo_dau(row.get("ngung_ban")) in _NGUNG else ""
    return out


def fetch_catalog(url, cache_path: Path, get=httpx.get, timeout=5.0):
    """Trả (danh_muc, nguon) với nguon in {'sheets','cache','none'}."""
    cache_path = Path(cache_path)
    if url:
        try:
            resp = get(url, timeout=timeout, follow_redirects=True)
            resp.raise_for_status()
            catalog = parse_catalog_csv(resp.text)
            if not catalog:
                raise ValueError("Sheet rỗng hoặc thiếu cột ma_mau")
            cache_path.parent.mkdir(parents=True, exist_ok=True)
            cache_path.write_text(resp.text, encoding="utf-8")
            return catalog, "sheets"
        except Exception:
            pass
    if cache_path.exists():
        catalog = parse_catalog_csv(cache_path.read_text(encoding="utf-8"))
        if catalog:
            return catalog, "cache"
    return {}, "none"


def log_search(webhook, key, row: dict, pending_path: Path, post=httpx.post, timeout=5.0) -> str:
    """Gửi 1 dòng nhật ký. Trả 'disabled' | 'sent' | 'queued'."""
    if not webhook:
        return "disabled"
    try:
        resp = post(webhook, json={**row, "key": key}, timeout=timeout, follow_redirects=True)
        resp.raise_for_status()
        return "sent"
    except Exception:
        pending_path = Path(pending_path)
        pending_path.parent.mkdir(parents=True, exist_ok=True)
        with pending_path.open("a", encoding="utf-8") as f:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
        return "queued"


def enqueue(row: dict, pending_path: Path):
    """Xếp một dòng vào cuối hàng đợi gửi lại (giữ thứ tự, quan trọng với cập nhật danh mục: dòng sau là trạng thái mới hơn)."""
    pending_path = Path(pending_path)
    pending_path.parent.mkdir(parents=True, exist_ok=True)
    with pending_path.open("a", encoding="utf-8") as f:
        f.write(json.dumps(row, ensure_ascii=False) + "\n")


def flush_pending(webhook, key, pending_path: Path, post=httpx.post, timeout=5.0):
    """Gửi lại các dòng đang xếp hàng. Trả (da_gui, con_lai)."""
    pending_path = Path(pending_path)
    if not webhook or not pending_path.exists():
        return 0, 0
    lines = [l for l in pending_path.read_text(encoding="utf-8").splitlines() if l.strip()]
    kept, sent = [], 0
    for line in lines:
        try:
            resp = post(webhook, json={**json.loads(line), "key": key}, timeout=timeout, follow_redirects=True)
            resp.raise_for_status()
            sent += 1
        except Exception:
            kept.append(line)
    pending_path.write_text("".join(l + "\n" for l in kept), encoding="utf-8")
    return sent, len(kept)


def _bo_dau(text: str) -> str:
    text = unicodedata.normalize("NFD", (text or "").strip().lower().replace("đ", "d"))
    return " ".join("".join(c for c in text if unicodedata.category(c) != "Mn").split())


_CON = {"con", "con hang", "co san", "co hang"}
_SAP_HET = {"sap het", "con it", "it", "sap het hang"}
_HET = {"het", "het hang", "tam het", "tam het hang"}


def normalize_stock(value) -> str:
    """Chuẩn hoá ô con_hang trên Sheet -> 'con' | 'sap_het' | 'het' | 'khong_ro'.
    Giá trị lạ hoặc để trống luôn là 'khong_ro': app KHÔNG tự nói 'còn hàng' khi Sheet không nói vậy."""
    v = _bo_dau(value)
    if v in _CON:
        return "con"
    if v in _SAP_HET:
        return "sap_het"
    if v in _HET:
        return "het"
    return "khong_ro"


def parse_quantity(value):
    """Ô so_luong trên Sheet -> int >= 0, hoặc None nếu trống/không phải số nguyên (KHÔNG đoán)."""
    v = str(value or "").strip()
    if re.fullmatch(r"\d{1,3}([.,]\d{3})+", v):      # 1.200 hoặc 1,200 = một nghìn hai trăm
        v = re.sub(r"[.,]", "", v)
    return int(v) if v.isdigit() else None             # "3.5", "nhiều", "-2", "" -> None


def stock_info(info: dict, low: int = 5):
    """(trạng thái, số lượng). Có số lượng hợp lệ thì số lượng quyết định:
    0 -> het; 1..low -> sap_het; > low -> con. Không có số lượng thì dùng ô con_hang (số lượng = None)."""
    qty = parse_quantity(info.get("so_luong", ""))
    if qty is None:
        return normalize_stock(info.get("con_hang", "")), None
    if qty == 0:
        return "het", 0
    return ("sap_het" if qty <= low else "con"), qty


STOCK_TEXT = {"con": "hiện còn hàng", "sap_het": "sắp hết hàng", "het": "tạm hết hàng",
              "khong_ro": "shop sẽ xác nhận tình trạng hàng khi bạn nhắn"}


def reply_text(product_id: str, info: dict, low: int = 5) -> str:
    """Câu trả lời mẫu để nhân viên dán cho khách."""
    ten, gia = info.get("ten", ""), info.get("gia", "")
    if not ten:
        return ""
    stock, qty = stock_info(info, low)
    if stock in ("con", "sap_het") and qty is not None:
        tinh_trang = f", {STOCK_TEXT[stock]} (còn {qty} sản phẩm)"
    else:
        tinh_trang = f", {STOCK_TEXT[stock]}" if stock != "khong_ro" else ""
    return f"Dạ mẫu này là {ten}{tinh_trang}" + (f", giá {gia}" if gia else "") + f" (mã {product_id}) ạ."

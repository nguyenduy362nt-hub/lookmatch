"""Tuần 9 – /search trả tình trạng hàng và danh mục tự làm mới sau TTL (cần fastapi)."""
import io
import time

from fastapi.testclient import TestClient
from PIL import Image

import api.main as m
from api.search import Searcher


class FakeEmbedder:
    def embed(self, image):
        return [1, 0, 0, 0]


def _client(tmp_path, monkeypatch, catalog):
    monkeypatch.setattr(m, "DATA_DIR", tmp_path)
    monkeypatch.setattr(m, "LOG_WEBHOOK", "")
    m.app.state.embedder = FakeEmbedder()
    m.app.state.searcher = Searcher([[1, 0, 0, 0], [0, 1, 0, 0]], ["panda_kem", "hoa_xanh_navy"])
    m.app.state.catalog = catalog
    m.app.state.catalog_time = None
    return TestClient(m.app)


def _tim(c):
    buf = io.BytesIO()
    Image.new("RGB", (8, 8), "white").save(buf, "PNG")
    r = c.post("/search", files={"file": ("a.png", buf.getvalue(), "image/png")})
    assert r.status_code == 200
    return r.json()


def test_search_tra_tinh_trang_hang_chuan_hoa(tmp_path, monkeypatch):
    cat = {"panda_kem": {"ten": "Panda kem", "gia": "185k", "kich_thuoc": "1m8x2m", "con_hang": "Còn hàng"},
           "hoa_xanh_navy": {"ten": "Hoa xanh navy", "gia": "175k", "kich_thuoc": "", "con_hang": ""}}
    body = _tim(_client(tmp_path, monkeypatch, cat))
    a, b = body["results"]
    assert a["con_hang"] == "con" and a["kich_thuoc"] == "1m8x2m"
    assert b["con_hang"] == "khong_ro"
    assert "hiện còn hàng" in body["reply_text"]


def test_danh_muc_tu_lam_moi_khi_het_han_ttl(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch, {"panda_kem": {"ten": "cũ", "gia": "", "kich_thuoc": "", "con_hang": "hết"}})
    goi = []

    def gia_lap(url, cache_path):
        goi.append(1)
        return {"panda_kem": {"ten": "mới", "gia": "", "kich_thuoc": "", "con_hang": "còn"}}, "sheets"

    monkeypatch.setattr(m.sheets, "fetch_catalog", gia_lap)
    monkeypatch.setattr(m, "CATALOG_TTL", 300)
    assert _tim(c)["results"][0]["con_hang"] == "het" and not goi      # catalog gán tay, chưa hết hạn
    m.app.state.catalog_time = time.monotonic() - 301                   # giả lập đã quá 5 phút
    assert _tim(c)["results"][0]["con_hang"] == "con" and goi          # tự đọc lại Sheet
    assert _tim(c)["results"][0]["ten"] == "mới" and len(goi) == 1      # lần sau dùng bản mới, không đọc lại


def test_ttl_bang_0_la_tat_tu_lam_moi(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch, {"panda_kem": {"ten": "cũ", "gia": "", "kich_thuoc": "", "con_hang": ""}})
    goi = []
    monkeypatch.setattr(m.sheets, "fetch_catalog", lambda *a, **k: (goi.append(1), "x")[1:] and ({}, "none"))
    monkeypatch.setattr(m, "CATALOG_TTL", 0)
    m.app.state.catalog_time = time.monotonic() - 99999
    _tim(c)
    assert not goi

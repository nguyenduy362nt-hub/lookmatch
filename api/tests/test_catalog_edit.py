"""Tuần 10 – chủ shop sửa giá, số lượng, thêm mẫu ngay trên web (không phải qua Google Sheet)."""
import io
import json

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

import api.main as m
from api import catalog_store as cs
from api.tests.test_roles_api import CAT, _client, _guest, _login


# ---------------------------------------------------------------- lõi thuần Python
def test_gia_chuan_hoa_va_loi():
    assert cs.clean_price("450000") == "450.000đ"
    assert cs.clean_price("450,000 đ") == "450.000đ"
    assert cs.clean_price("từ 450.000đ") == "từ 450.000đ"
    assert cs.clean_price("") == ""
    with pytest.raises(cs.CatalogEditError):
        cs.clean_price("9" * 12)


def test_so_luong_chi_nhan_so_nguyen():
    assert cs.clean_quantity("7") == "7" and cs.clean_quantity("") == "" and cs.clean_quantity(0) == "0"
    for bad in ("-1", "3.5", "nhiều", "100000"):
        with pytest.raises(cs.CatalogEditError):
            cs.clean_quantity(bad)


def test_sua_tren_web_thang_sheet_va_reset(tmp_path):
    base = {"a": {"ten": "A", "gia": "100", "kich_thuoc": "", "con_hang": "", "so_luong": "9"}}
    cs.update_product(tmp_path, "a", {"gia": "250000", "so_luong": "3"}, {"a"})
    cat = cs.apply_edits(base, cs.load_edits(tmp_path))
    assert cat["a"]["gia"] == "250.000đ" and cat["a"]["so_luong"] == "3" and cat["a"]["ten"] == "A"
    assert cs.reset_product(tmp_path, "a") is True
    assert cs.apply_edits(base, cs.load_edits(tmp_path))["a"]["gia"] == "100"


def test_mau_moi_va_ngung_ban(tmp_path):
    pid = cs.create_product(tmp_path, {"ten": "Chăn lông cừu", "gia": "1200000", "so_luong": "4"}, {"a"})
    assert pid == "chan_long_cuu"
    assert cs.create_product(tmp_path, {"ten": "Chăn lông cừu"}, {"a"}) == "chan_long_cuu_2"
    cat = cs.apply_edits({}, cs.load_edits(tmp_path))
    assert cat[pid]["gia"] == "1.200.000đ"
    assert cs.reset_product(tmp_path, pid) is False          # mẫu tạo trên web không "quay về Sheet" được
    cs.update_product(tmp_path, pid, {"an": True}, {pid})
    assert pid not in cs.apply_edits({}, cs.load_edits(tmp_path))
    assert pid in cs.hidden_ids(cs.load_edits(tmp_path))


def test_them_vao_chi_muc(tmp_path):
    assert cs.add_to_index(tmp_path, "x", [3, 0, 0, 0]) == 1
    assert cs.add_to_index(tmp_path, "y", [0, 2, 0, 0]) == 2
    vec = np.load(tmp_path / "index.npy")
    assert vec.shape == (2, 4) and abs(np.linalg.norm(vec[0]) - 1) < 1e-6
    assert json.loads((tmp_path / "ids.json").read_text()) == ["x", "y"]
    with pytest.raises(cs.CatalogEditError):
        cs.add_to_index(tmp_path, "../x", [1, 0, 0, 0])
    with pytest.raises(cs.CatalogEditError):
        cs.add_to_index(tmp_path, "z", [1, 0, 0])               # sai số chiều


# ---------------------------------------------------------------- qua API
def _owner(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    return c, _login(c, "chushop", "matkhauchu1")[1]


def test_chi_chu_shop_moi_sua_duoc(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    staff = _login(c, "lan", "matkhaulan1")[1]
    for h in ({}, _guest(c), staff):
        assert c.get("/owner/products", headers=h).status_code in (401, 403)
        assert c.post("/owner/products/panda_kem", headers=h, json={"gia": "1"}).status_code in (401, 403)
    assert c.get("/owner/products", headers=owner).status_code == 200


def test_sua_gia_so_luong_khach_thay_ngay(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    r = c.post("/owner/products/panda_kem", headers=owner, json={"gia": "199000", "so_luong": 0})
    assert r.status_code == 200
    ds = c.get("/products", headers=_guest(c)).json()["san_pham"]
    p = next(x for x in ds if x["product_id"] == "panda_kem")
    assert p["gia"] == "199.000đ" and p["con_hang"] == "het"
    # Sheet đổi lại cũng không đè được ô chủ shop đã sửa trên web
    m.app.state.catalog = {**CAT, "panda_kem": {**CAT["panda_kem"], "gia": "1k", "so_luong": "50"}}
    p = next(x for x in c.get("/products", headers=_guest(c)).json()["san_pham"] if x["product_id"] == "panda_kem")
    assert p["gia"] == "199.000đ" and p["con_hang"] == "het"
    # reset: dùng lại số liệu Sheet
    assert c.post("/owner/products/panda_kem/reset", headers=owner).json()["ok"] is True
    p = next(x for x in c.get("/products", headers=_guest(c)).json()["san_pham"] if x["product_id"] == "panda_kem")
    assert p["gia"] == "1k" and p["con_hang"] == "con"


def test_du_lieu_sai_bi_tu_choi(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    assert c.post("/owner/products/panda_kem", headers=owner, json={"so_luong": "-3"}).status_code == 422
    assert c.post("/owner/products/panda_kem", headers=owner, json={"ten": "  "}).status_code == 422
    assert c.post("/owner/products/khong_co", headers=owner, json={"gia": "1"}).status_code == 422
    assert c.post("/owner/products", headers=owner, json={"gia": "5"}).status_code == 422


def test_them_mau_moi_co_anh_tra_cuu_ra(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    pid = c.post("/owner/products", headers=owner, json={"ten": "Ga cotton xanh", "gia": "320000", "so_luong": 6}).json()["product_id"]
    buf = io.BytesIO()
    Image.new("RGB", (16, 16), "blue").save(buf, "PNG")
    r = c.post(f"/owner/products/{pid}/image", headers=owner, files={"file": ("a.png", buf.getvalue(), "image/png")})
    assert r.status_code == 200
    assert (tmp_path / "catalog" / pid).is_dir() and any((tmp_path / "catalog" / pid).iterdir())
    assert pid in json.loads((tmp_path / "ids.json").read_text())
    ds = c.get("/products", headers=_guest(c)).json()["san_pham"]
    p = next(x for x in ds if x["product_id"] == pid)
    assert p["gia"] == "320.000đ" and p["so_luong"] == 6 and p["co_anh"] is True
    bad = c.post(f"/owner/products/{pid}/image", headers=owner, files={"file": ("a.png", b"khong phai anh", "image/png")})
    assert bad.status_code in (400, 415, 422)
    assert c.post("/owner/products/khong_co/image", headers=owner, files={"file": ("a.png", buf.getvalue(), "image/png")}).status_code == 404


def test_ngung_ban_mau_khong_hien_ra_trong_tra_cuu(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    c.post("/owner/products/panda_kem", headers=owner, json={"an": True})
    ids = [x["product_id"] for x in c.get("/products", headers=_guest(c)).json()["san_pham"]]
    assert "panda_kem" not in ids
    buf = io.BytesIO()
    Image.new("RGB", (8, 8), "white").save(buf, "PNG")
    res = c.post("/search", headers=_guest(c), files={"file": ("a.png", buf.getvalue(), "image/png")}).json()["results"]
    assert "panda_kem" not in [x["product_id"] for x in res]
    lst = c.get("/owner/products", headers=owner).json()["san_pham"]
    assert next(x for x in lst if x["product_id"] == "panda_kem")["an"] is True
    c.post("/owner/products/panda_kem", headers=owner, json={"an": False})              # bán lại
    assert "panda_kem" in [x["product_id"] for x in c.get("/products", headers=_guest(c)).json()["san_pham"]]


def test_web_tinh_khong_che_route_chu_shop():
    """Lỗi thật gặp khi chạy Docker: StaticFiles gắn ở '/' phải nằm SAU mọi route API, nếu không /owner/products trả 404.
    Kiểm tra theo thứ tự trong mã nguồn (không nạp lại module để khỏi làm hỏng app mà các test khác đang dùng)."""
    from pathlib import Path
    src = Path(m.__file__).read_text(encoding="utf-8")
    mount = src.index("app.mount(")
    assert mount > src.rindex("@app.")


# ---------------------------------------------------------------- ghi ngược sang Google Sheet
class _Resp:
    def raise_for_status(self):
        pass


def _bat_sheet(monkeypatch, fail=False):
    sent = []
    state = {"fail": fail}

    def fake_post(url, json=None, **k):
        if state["fail"]:
            raise RuntimeError("mat mang")
        sent.append(json)
        return _Resp()

    monkeypatch.setattr(m, "LOG_WEBHOOK", "http://sheet.test/exec")
    monkeypatch.setattr(m, "LOG_KEY", "khoa-thu")
    monkeypatch.setattr(m, "_sheet_post", fake_post)
    return sent, state


def test_sua_tren_web_ghi_sang_sheet(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    sent, _ = _bat_sheet(monkeypatch)
    c.post("/owner/products/panda_kem", headers=owner, json={"gia": "199000", "so_luong": 3})
    assert len(sent) == 1
    r = sent[0]
    assert r["loai"] == "san_pham" and r["ma_mau"] == "panda_kem" and r["gia"] == "199.000đ"
    assert r["so_luong"] == "3" and r["ngung_ban"] == "" and r["key"] == "khoa-thu"
    c.post("/owner/products/panda_kem", headers=owner, json={"an": True})
    assert sent[-1]["ngung_ban"] == "x"


def test_them_va_xoa_ghi_sang_sheet(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    sent, _ = _bat_sheet(monkeypatch)
    pid = c.post("/owner/products", headers=owner, json={"ten": "Mẫu thử", "gia": "5000", "so_luong": 2}).json()["product_id"]
    assert sent[-1]["loai"] == "san_pham" and sent[-1]["ma_mau"] == pid and sent[-1]["ten"] == "Mẫu thử"
    assert c.post(f"/owner/products/{pid}", headers=owner, json={"xoa": True}).status_code == 200
    assert sent[-1] == {"loai": "san_pham_xoa", "ma_mau": pid, "key": "khoa-thu"}
    ds = [x["product_id"] for x in c.get("/owner/products", headers=owner).json()["san_pham"]]
    assert pid not in ds                                                  # đã xoá: không còn trong trang quản lý
    assert pid not in [x["product_id"] for x in c.get("/products", headers=_guest(c)).json()["san_pham"]]


def test_mat_mang_xep_hang_doi_va_gui_lai_dung_thu_tu(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    sent, state = _bat_sheet(monkeypatch, fail=True)
    c.post("/owner/products/panda_kem", headers=owner, json={"gia": "100000"})
    c.post("/owner/products/panda_kem", headers=owner, json={"gia": "200000"})
    assert sent == [] and len((tmp_path / "log_pending.jsonl").read_text().splitlines()) == 2
    state["fail"] = False
    c.post("/owner/products/panda_kem", headers=owner, json={"gia": "300000"})
    assert [r["gia"] for r in sent] == ["100.000đ", "200.000đ", "300.000đ"]       # giá mới nhất đến cuối cùng
    assert (tmp_path / "log_pending.jsonl").read_text().strip() == ""


def test_khong_co_webhook_thi_khong_gui(tmp_path, monkeypatch):
    c, owner = _owner(tmp_path, monkeypatch)
    sent, _ = _bat_sheet(monkeypatch)
    monkeypatch.setattr(m, "LOG_WEBHOOK", "")
    assert c.post("/owner/products/panda_kem", headers=owner, json={"gia": "1"}).status_code == 200
    assert sent == []


def test_cot_ngung_ban_tren_sheet_an_mau(tmp_path, monkeypatch):
    from api import sheets
    base = sheets.parse_catalog_csv("ma_mau,ten,gia,kich_thuoc,con_hang,so_luong,ngung_ban\na,A,1,,,5,x\nb,B,2,,,5,\n")
    assert base["a"]["ngung_ban"] == "1" and base["b"]["ngung_ban"] == ""
    assert set(cs.apply_edits(base, {})) == {"b"}
    assert set(cs.apply_edits(base, {"a": {"an": False}})) == {"a", "b"}      # web bán lại thì thắng Sheet
    assert "ngung_ban" not in cs.apply_edits(base, {})["b"]
    base2 = sheets.parse_catalog_csv("ma_mau,ten,gia,kich_thuoc,con_hang,so_luong\nc,C,1,,,5\n")
    assert "ngung_ban" not in base2["c"]                                       # Sheet cũ không có cột này: không đổi gì


def test_sheet_row_con_hang_theo_so_luong(tmp_path, monkeypatch):
    """Ghi sang Sheet: ô con_hang phải được điền chữ theo so_luong (web chỉ lưu số)."""
    monkeypatch.setattr(m, "DATA_DIR", tmp_path)
    monkeypatch.setattr(m.app.state, "catalog", {"a": {"ten": "A", "gia": "1.000đ", "kich_thuoc": "1m8"}}, raising=False)
    for qty, want in (("0", "hết"), ("2", "sắp hết"), ("9", "còn")):
        cs.update_product(tmp_path, "a", {"so_luong": qty}, {"a"})
        assert m._sheet_row("a")["con_hang"] == want

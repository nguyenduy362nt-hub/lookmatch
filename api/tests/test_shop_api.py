"""Tuần 9c – sản phẩm, ảnh, đặt hàng, xử lý đơn, doanh thu qua API và phân quyền (cần fastapi)."""
from fastapi.testclient import TestClient
from PIL import Image

import api.main as m
from api import auth
from api.search import Searcher

CAT = {"panda_kem": {"ten": "Panda kem", "gia": "185k", "kich_thuoc": "1m8", "con_hang": "", "so_luong": "12"},
       "hoa_xanh": {"ten": "Hoa xanh", "gia": "", "kich_thuoc": "", "con_hang": "", "so_luong": "2"},
       "linen": {"ten": "Linen xám", "gia": "", "kich_thuoc": "", "con_hang": "hết", "so_luong": ""}}


class FakeEmbedder:
    def embed(self, image):
        return [1, 0, 0]


def _client(tmp_path, monkeypatch):
    monkeypatch.setattr(m, "DATA_DIR", tmp_path)
    monkeypatch.setattr(m, "LOG_WEBHOOK", "")
    monkeypatch.setattr(m, "REQUIRE_LOGIN", True)
    monkeypatch.setattr(m, "LIMITER", m.security.RateLimiter(1000, 60))
    monkeypatch.setattr(m, "ORDER_LIMITER", m.security.RateLimiter(10, 3600))
    monkeypatch.setattr(m, "TRACK_THROTTLE", auth.LoginThrottle(max_fails=8, window=600, lock=600))
    monkeypatch.setattr(m, "LOGIN_THROTTLE", auth.LoginThrottle())
    m._SECRETS.clear()
    m.app.state.embedder = FakeEmbedder()
    m.app.state.searcher = Searcher([[1, 0, 0], [0, 1, 0], [0, 0, 1]], list(CAT))
    m.app.state.catalog = CAT
    m.app.state.catalog_time = None
    st = m._store()
    st.ensure_owner("chushop", "matkhauchu1")
    st.create_staff("lan", "matkhaulan1", "Chị Lan")
    d = tmp_path / "catalog" / "panda_kem"
    d.mkdir(parents=True)
    Image.new("RGB", (900, 600), "red").save(d / "anh1.jpg")
    return TestClient(m.app)


def _h(c, user=None, pw=None):
    if user is None:
        t = c.post("/auth/guest").json()["token"]
    else:
        t = c.post("/auth/login", json={"username": user, "password": pw}).json()["token"]
    return {"Authorization": "Bearer " + t}


DON = {"ten": "Lan", "sdt": "0901234567", "dia_chi": "12 Nguyễn Huệ", "ghi_chu": "giao giờ hành chính",
       "items": [{"product_id": "panda_kem", "so_luong": 2}]}


def test_danh_sach_san_pham_co_so_luong_anh_loc_va_tim_khong_dau(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    d = c.get("/products", headers=g).json()["san_pham"]
    assert [p["product_id"] for p in d] == ["panda_kem", "hoa_xanh", "linen"]               # còn hàng lên trước, hết cuối
    assert d[0]["so_luong"] == 12 and d[0]["co_anh"] is True and d[1]["co_anh"] is False and d[2]["so_luong"] is None
    assert [p["product_id"] for p in c.get("/products?chi_con_hang=true", headers=g).json()["san_pham"]] == ["panda_kem", "hoa_xanh"]
    assert [p["product_id"] for p in c.get("/products?q=LINEN%20xam", headers=g).json()["san_pham"]] == ["linen"]
    assert c.get("/products").status_code == 401


def test_anh_san_pham_thu_nho_va_khong_cho_di_ra_ngoai_thu_muc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    r = c.get("/products/panda_kem/image", headers=g)
    assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg"
    assert max(Image.open(__import__("io").BytesIO(r.content)).size) <= 480
    assert c.get("/products/hoa_xanh/image", headers=g).status_code == 404
    assert c.get("/products/..%2F..%2Fusers/image", headers=g).status_code in (404, 422)
    assert c.get("/products/panda_kem/image").status_code == 401


def test_khach_dat_hang_va_tra_don_bang_ma_va_sdt(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    r = c.post("/orders", headers=g, json=DON)
    assert r.status_code == 200
    o = r.json()["don_hang"]
    assert o["trang_thai"] == "moi" and o["tong_tien"] is None and o["id"].startswith("DH")
    t = c.post("/orders/track", headers=g, json={"id": o["id"], "sdt": "0901 234 567"})
    assert t.status_code == 200 and t.json()["trang_thai_text"] == "Chờ shop xác nhận"
    assert "khach" not in t.json() and "lich_su" not in t.json()
    assert c.post("/orders/track", headers=g, json={"id": o["id"], "sdt": "0999999999"}).status_code == 404


def test_dat_hang_bi_tu_choi_khi_sai_thong_tin_het_hang_vuot_ton(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    for sua, ma in (({"sdt": "123"}, 422), ({"ten": ""}, 422), ({"items": []}, 422),
                    ({"items": [{"product_id": "linen", "so_luong": 1}]}, 409),
                    ({"items": [{"product_id": "hoa_xanh", "so_luong": 3}]}, 409),
                    ({"items": [{"product_id": "khong_co", "so_luong": 1}]}, 422),
                    ({"items": [{"product_id": "panda_kem", "so_luong": 0}]}, 422)):
        assert c.post("/orders", headers=g, json={**DON, **sua}).status_code == ma
    assert c.post("/orders", json=DON).status_code == 401                                   # phải vào app (kể cả khách) mới đặt được


def test_khach_khong_tu_dat_gia_qua_api(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    body = {**DON, "items": [{"product_id": "panda_kem", "so_luong": 1, "don_gia": 1}]}
    o = c.post("/orders", headers=g, json=body).json()["don_hang"]
    assert o["items"][0]["don_gia"] is None and o["tong_tien"] is None


def test_gioi_han_10_don_moi_gio_va_khoa_tra_don_sai(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    for _ in range(10):
        assert c.post("/orders", headers=g, json=DON).status_code == 200
    assert c.post("/orders", headers=g, json=DON).status_code == 429
    for _ in range(8):
        assert c.post("/orders/track", headers=g, json={"id": "DH000000-001", "sdt": "0901234567"}).status_code == 404
    assert c.post("/orders/track", headers=g, json={"id": "DH000000-001", "sdt": "0901234567"}).status_code == 429


def test_khach_khong_vao_duoc_don_hang_va_doanh_thu(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _h(c)
    assert c.get("/staff/orders", headers=g).status_code == 403
    assert c.post("/staff/orders", headers=g, json={"items": [{"product_id": "panda_kem", "so_luong": 1, "don_gia": 1}]}).status_code == 403
    assert c.get("/owner/revenue", headers=g).status_code == 403
    nv = _h(c, "lan", "matkhaulan1")
    assert c.get("/owner/revenue", headers=nv).status_code == 403                              # nhân viên không xem doanh thu


def test_nhan_vien_xu_ly_don_tu_moi_den_hoan_thanh_roi_chu_shop_thay_doanh_thu(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    oid = c.post("/orders", headers=_h(c), json=DON).json()["don_hang"]["id"]
    nv, owner = _h(c, "lan", "matkhaulan1"), _h(c, "chushop", "matkhauchu1")
    ds = c.get("/staff/orders", headers=nv).json()
    assert ds["dem"]["moi"] == 1 and ds["don_hang"][0]["khach"]["sdt"] == "0901234567"
    assert c.post(f"/staff/orders/{oid}/status", headers=nv, json={"trang_thai": "da_xac_nhan"}).status_code == 409   # chưa nhập giá
    assert c.post(f"/staff/orders/{oid}/price", headers=nv, json={"gia": {}, "phi_ship": 0}).status_code == 422
    r = c.post(f"/staff/orders/{oid}/price", headers=nv, json={"gia": {"panda_kem": 185000}, "phi_ship": 30000})
    assert r.status_code == 200 and r.json()["don_hang"]["tong_tien"] == 400000
    for s in ("da_xac_nhan", "dang_giao", "hoan_thanh"):
        assert c.post(f"/staff/orders/{oid}/status", headers=nv, json={"trang_thai": s}).status_code == 200
    assert c.post(f"/staff/orders/{oid}/status", headers=nv, json={"trang_thai": "huy"}).status_code == 409
    t = c.post("/orders/track", headers=_h(c), json={"id": oid, "sdt": "0901234567"}).json()
    assert t["trang_thai"] == "hoan_thanh" and t["tong_tien"] == 400000
    rv = c.get("/owner/revenue?days=7", headers=owner).json()
    assert rv["tong"] == 400000 and rv["so_don"] == 1 and rv["hom_nay"] == 400000
    assert rv["top_san_pham"][0]["product_id"] == "panda_kem" and rv["top_san_pham"][0]["doanh_thu"] == 370000


def test_don_tai_quay_tinh_vao_doanh_thu_ke_ca_khi_sheet_ghi_het_hang(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    nv, owner = _h(c, "lan", "matkhaulan1"), _h(c, "chushop", "matkhauchu1")
    r = c.post("/staff/orders", headers=nv, json={"items": [{"product_id": "linen", "so_luong": 1, "don_gia": 250000}]})
    assert r.status_code == 200 and r.json()["don_hang"]["nguon"] == "quay"
    assert c.post("/staff/orders", headers=nv, json={"items": [{"product_id": "panda_kem", "so_luong": 1}]}).status_code == 422   # thiếu đơn giá
    assert c.get("/owner/revenue", headers=owner).json()["tong"] == 250000


def test_nhan_vien_bi_khoa_thi_khong_xu_ly_don_nua(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    nv, owner = _h(c, "lan", "matkhaulan1"), _h(c, "chushop", "matkhauchu1")
    c.post(f"/owner/staff/lan/active", headers=owner, json={"active": False})
    assert c.get("/staff/orders", headers=nv).status_code == 401

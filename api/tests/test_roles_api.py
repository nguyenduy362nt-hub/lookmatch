"""Tuần 9b – phân quyền 3 vai trò qua API và các chức năng riêng của nhân viên/chủ shop (cần fastapi)."""
import io
import json

from fastapi.testclient import TestClient
from PIL import Image

import api.main as m
from api import auth, feedback
from api.search import Searcher

CAT = {"panda_kem": {"ten": "Panda kem", "gia": "185k", "kich_thuoc": "", "con_hang": "", "so_luong": "12"},
       "hoa_xanh_navy": {"ten": "Hoa xanh navy", "gia": "", "kich_thuoc": "", "con_hang": "", "so_luong": "2"},
       "linen_xam": {"ten": "Linen xám", "gia": "", "kich_thuoc": "", "con_hang": "hết", "so_luong": ""},
       "tron_trang": {"ten": "Trơn trắng", "gia": "", "kich_thuoc": "", "con_hang": "", "so_luong": ""}}


class FakeEmbedder:
    def embed(self, image):
        return [1, 0, 0, 0]


def _client(tmp_path, monkeypatch, require_login=True):
    monkeypatch.setattr(m, "DATA_DIR", tmp_path)
    monkeypatch.setattr(m, "LOG_WEBHOOK", "")
    monkeypatch.setattr(m, "REQUIRE_LOGIN", require_login)
    monkeypatch.setattr(m, "LIMITER", m.security.RateLimiter(1000, 60))
    monkeypatch.setattr(m, "LOGIN_THROTTLE", auth.LoginThrottle())
    monkeypatch.setattr(m, "NAME_THROTTLE", auth.LoginThrottle(max_fails=20, window=900, lock=300))
    m._SECRETS.clear()
    m.app.state.embedder = FakeEmbedder()
    m.app.state.searcher = Searcher([[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]], list(CAT))
    m.app.state.catalog = CAT
    m.app.state.catalog_time = None
    st = m._store()
    st.ensure_owner("chushop", "matkhauchu1")
    st.create_staff("lan", "matkhaulan1", "Chị Lan")
    return TestClient(m.app)


def _login(c, user, pw):
    r = c.post("/auth/login", json={"username": user, "password": pw})
    return r, ({"Authorization": "Bearer " + r.json()["token"]} if r.status_code == 200 else {})


def _guest(c):
    return {"Authorization": "Bearer " + c.post("/auth/guest").json()["token"]}


def _tim(c, headers):
    buf = io.BytesIO()
    Image.new("RGB", (8, 8), "white").save(buf, "PNG")
    return c.post("/search", headers=headers, files={"file": ("a.png", buf.getvalue(), "image/png")})


def test_khach_vao_khong_can_mat_khau_va_tra_cuu_duoc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    r = c.post("/auth/guest")
    assert r.status_code == 200 and r.json()["role"] == "khach"
    res = _tim(c, _guest(c))
    assert res.status_code == 200
    top = res.json()["results"][0]
    assert top["con_hang"] == "con" and top["so_luong"] == 12


def test_khi_bat_dang_nhap_khong_co_token_thi_bi_chan(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    assert _tim(c, {}).status_code == 401
    assert _tim(c, {"X-API-Key": "bat-ky"}).status_code == 401                 # khoá API kiểu cũ không còn mở cửa
    assert _tim(c, {"Authorization": "Bearer rac.rac"}).status_code == 401
    assert c.post("/catalog/refresh").status_code == 401


def test_che_do_cu_khong_bat_dang_nhap_van_chay_nhu_truoc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch, require_login=False)
    assert _tim(c, {}).status_code == 200


def test_dang_nhap_dung_sai_va_khoa_tam(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    r, _ = _login(c, "lan", "matkhaulan1")
    assert r.status_code == 200 and r.json()["role"] == "nhan_vien" and r.json()["name"] == "Chị Lan"
    assert "matkhaulan1" not in r.text
    r, _ = _login(c, "lan", "sai")
    assert r.status_code == 401 and r.json()["detail"] == "Sai tên đăng nhập hoặc mật khẩu"
    r2, _ = _login(c, "khong.ton.tai", "sai")
    assert r2.json()["detail"] == r.json()["detail"]                          # không lộ tên có tồn tại hay không
    for _ in range(5):
        _login(c, "lan", "sai")
    r, _ = _login(c, "lan", "matkhaulan1")
    assert r.status_code == 429 and "Retry-After" in r.headers                 # đã khoá, kể cả khi nhập đúng


def test_khach_khong_vao_duoc_chuc_nang_nhan_vien_va_chu_shop(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _guest(c)
    for path in ("/staff/stock-alerts", "/staff/unmatched", "/owner/staff", "/owner/stats"):
        assert c.get(path, headers=g).status_code == 403
    assert c.post("/catalog/refresh", headers=g).status_code == 403
    assert c.post("/owner/staff", headers=g, json={"username": "abc", "password": "matkhau123"}).status_code == 403


def test_nhan_vien_vao_viec_cua_minh_nhung_khong_vao_cua_chu_shop(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    _, h = _login(c, "lan", "matkhaulan1")
    assert c.get("/staff/stock-alerts", headers=h).status_code == 200
    assert c.post("/catalog/refresh", headers=h).status_code == 200
    for path in ("/owner/staff", "/owner/stats"):
        assert c.get(path, headers=h).status_code == 403
    assert c.post("/owner/settings", headers=h, json={"zalo": "0900000000"}).status_code == 403
    assert c.post("/owner/staff/lan/password", headers=h, json={"password": "matkhaukhac1"}).status_code == 403


def test_chu_shop_quan_ly_nhan_vien_khoa_la_token_cu_het_hieu_luc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    _, owner = _login(c, "chushop", "matkhauchu1")
    _, nv = _login(c, "lan", "matkhaulan1")
    assert c.post("/owner/staff", headers=owner, json={"username": "minh", "password": "matkhauminh", "name": "Minh"}).status_code == 200
    ds = c.get("/owner/staff", headers=owner).json()["nhan_vien"]
    assert {u["username"] for u in ds} == {"lan", "minh"} and all("hash" not in u for u in ds)
    assert c.post("/owner/staff/lan/active", headers=owner, json={"active": False}).status_code == 200
    assert c.get("/staff/stock-alerts", headers=nv).status_code == 401         # token cũ của nhân viên bị khoá
    assert _login(c, "lan", "matkhaulan1")[0].status_code == 401
    assert c.post("/owner/staff/minh/password", headers=owner, json={"password": "matkhaumoi99"}).status_code == 200
    assert _login(c, "minh", "matkhaumoi99")[0].status_code == 200
    assert c.post("/owner/staff/khong.co/active", headers=owner, json={"active": False}).status_code == 404


def test_nhan_vien_tu_doi_mat_khau_token_cu_het_hieu_luc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    _, h = _login(c, "lan", "matkhaulan1")
    assert c.post("/auth/password", headers=h, json={"old_password": "sai", "new_password": "matkhaumoi99"}).status_code == 403
    r = c.post("/auth/password", headers=h, json={"old_password": "matkhaulan1", "new_password": "matkhaumoi99"})
    assert r.status_code == 200
    assert c.get("/staff/stock-alerts", headers=h).status_code == 401
    assert c.get("/staff/stock-alerts", headers={"Authorization": "Bearer " + r.json()["token"]}).status_code == 200
    _, owner = _login(c, "chushop", "matkhauchu1")
    assert c.post("/auth/password", headers=owner, json={"old_password": "matkhauchu1", "new_password": "matkhaumoi99"}).status_code == 403


def test_khach_khong_duoc_bao_sai_chi_nhan_vien_moi_duoc(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _guest(c)
    sid = _tim(c, g).json()["search_id"]
    body = {"search_id": sid, "verdict": "sai", "true_product": "hoa_xanh_navy"}
    assert c.post("/feedback", headers=g, json=body).status_code == 403
    assert c.post("/feedback", headers=g, json={"search_id": sid, "verdict": "dung"}).status_code == 200
    _, nv = _login(c, "lan", "matkhaulan1")
    assert c.post("/feedback", headers=nv, json=body).status_code == 200


def test_canh_bao_ton_kho_liet_ke_het_va_sap_het_kem_so_luong(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    _, nv = _login(c, "lan", "matkhaulan1")
    d = c.get("/staff/stock-alerts", headers=nv).json()
    assert [(a["product_id"], a["trang_thai"], a["so_luong"]) for a in d["canh_bao"]] == [
        ("linen_xam", "het", None), ("hoa_xanh_navy", "sap_het", 2)]
    assert d["con"] == 1 and d["khong_ro"] == 1 and d["thieu_so_luong"] == 2 and d["tong_mau"] == 4


def test_hang_doi_khach_khong_thay_mau_xem_anh_va_danh_dau_da_xu_ly(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _guest(c)
    sid = _tim(c, g).json()["search_id"]
    c.post("/feedback", headers=g, json={"search_id": sid, "verdict": "khong_co"})
    _, nv = _login(c, "lan", "matkhaulan1")
    q = c.get("/staff/unmatched", headers=nv).json()["hang_doi"]
    assert [x["search_id"] for x in q] == [sid] and q[0]["top1_ten"] == "Panda kem"
    img = c.get(f"/staff/query-image/{sid}", headers=nv)
    assert img.status_code == 200 and img.headers["content-type"] == "image/jpeg"
    assert c.get(f"/staff/query-image/{sid}", headers=g).status_code == 403                 # khách không xem được ảnh người khác
    assert c.get("/staff/query-image/..%2F..%2Fusers", headers=nv).status_code in (400, 404, 422)
    assert c.get("/staff/query-image/zzzzzzzzzzzz", headers=nv).status_code == 400
    assert c.post(f"/staff/unmatched/{sid}/handled", headers=nv).status_code == 200
    assert c.get("/staff/unmatched", headers=nv).json()["hang_doi"] == []


def test_thong_ke_chu_shop(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    g = _guest(c)
    for v in ("dung", "dung", "khong_co"):
        sid = _tim(c, g).json()["search_id"]
        c.post("/feedback", headers=g, json={"search_id": sid, "verdict": v})
    _, owner = _login(c, "chushop", "matkhauchu1")
    d = c.get("/owner/stats", headers=owner).json()
    assert d["luot_tra"]["tong"] == 3 and d["luot_tra"]["hom_nay"] == 3
    assert d["phan_hoi"]["dung"] == 2 and d["phan_hoi"]["khong_co"] == 1 and d["phan_hoi"]["ti_le_dung"] == round(2 / 3, 4)
    assert d["ton_kho"]["het"] == 1 and d["ton_kho"]["sap_het"] == 1 and d["so_nhan_vien"] == 1


def test_cai_dat_zalo_cong_khai_chu_shop_sua_duoc_va_kiem_tra_dinh_dang(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    monkeypatch.setattr(m, "SHOP_ZALO", "0911111111")
    assert c.get("/public/config").json()["zalo"] == "0911111111"              # không cần đăng nhập
    _, owner = _login(c, "chushop", "matkhauchu1")
    r = c.post("/owner/settings", headers=owner, json={"zalo": "0937 338 966", "shop_name": "Quý Hòa"})
    assert r.status_code == 200 and r.json()["zalo"] == "0937338966"
    assert c.get("/public/config").json() == {"zalo": "0937338966", "shop_name": "Quý Hòa", "require_login": True}
    assert c.post("/owner/settings", headers=owner, json={"zalo": "javascript:alert(1)"}).status_code == 422
    assert c.post("/owner/settings", headers=owner, json={"zalo": "+84937338966"}).json()["zalo"] == "0937338966"


def test_khong_lo_ma_bam_hay_mat_khau_trong_phan_hoi(tmp_path, monkeypatch):
    c = _client(tmp_path, monkeypatch)
    _, owner = _login(c, "chushop", "matkhauchu1")
    for path in ("/owner/staff", "/owner/stats", "/auth/me"):
        t = c.get(path, headers=owner).text
        assert "pbkdf2" not in t and "matkhau" not in t
    assert "pbkdf2" in (tmp_path / "users.json").read_text() and "matkhaulan1" not in (tmp_path / "users.json").read_text()

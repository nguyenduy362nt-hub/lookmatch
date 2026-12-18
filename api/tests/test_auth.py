"""Tuần 9b – mật khẩu, token, chống đoán mật khẩu, kho tài khoản (không cần FastAPI)."""
import pytest

from api import auth


def test_hash_password_khong_luu_mat_khau_goc_va_moi_lan_khac_muoi():
    a, b = auth.hash_password("matkhau123"), auth.hash_password("matkhau123")
    assert "matkhau123" not in a and a != b
    assert auth.verify_password("matkhau123", a) and not auth.verify_password("matkhau124", a)
    assert not auth.verify_password("x", "rac") and not auth.verify_password("x", "")


def test_token_hop_le_het_han_va_bi_sua():
    t = auth.make_token("k" * 32, "lan", "nhan_vien", 100, tv=2, now=1000)
    d = auth.read_token("k" * 32, t, now=1050)
    assert d["u"] == "lan" and d["r"] == "nhan_vien" and d["tv"] == 2
    with pytest.raises(auth.AuthError) as e:
        auth.read_token("k" * 32, t, now=1101)
    assert e.value.status == 401
    with pytest.raises(auth.AuthError):
        auth.read_token("khac" * 8, t, now=1050)                       # sai khoá ký
    payload, sig = t.split(".")
    leo_thang = auth.make_token("k" * 32, "lan", "chu_shop", 100, now=1000).split(".")[0]
    with pytest.raises(auth.AuthError):
        auth.read_token("k" * 32, leo_thang + "." + sig, now=1050)     # tự đổi vai trò nhưng giữ chữ ký cũ
    for rac in ("", "abc", "a.b", "a.b.c", None):
        with pytest.raises(auth.AuthError):
            auth.read_token("k" * 32, rac, now=1050)


def test_throttle_khoa_sau_5_lan_sai_va_mo_lai_sau_thoi_gian():
    now = [0.0]
    th = auth.LoginThrottle(max_fails=5, window=300, lock=300, clock=lambda: now[0])
    for _ in range(4):
        th.check("a|ip"); th.fail("a|ip")
    th.check("a|ip")
    th.fail("a|ip")
    with pytest.raises(auth.AuthError) as e:
        th.check("a|ip")
    assert e.value.status == 429 and "Retry-After" in e.value.headers
    th.check("b|ip")                                                    # khoá khác không bị ảnh hưởng
    now[0] = 301
    th.check("a|ip")                                                    # hết thời gian khoá


def test_throttle_dang_nhap_dung_xoa_bo_dem():
    th = auth.LoginThrottle(max_fails=3)
    th.fail("k"); th.fail("k"); th.ok("k"); th.fail("k"); th.fail("k")
    th.check("k")


def test_store_tao_nhan_vien_dang_nhap_khoa_doi_mat_khau(tmp_path):
    st = auth.UserStore(tmp_path / "users.json")
    st.create_staff("Lan.NV", "matkhau123", "  Chị   Lan ")
    u = st.authenticate("lan.nv", "matkhau123")
    assert u and u["role"] == "nhan_vien" and u["name"] == "Chị Lan" and u["tv"] == 0
    assert st.authenticate("lan.nv", "sai") is None and st.authenticate("khong.co", "matkhau123") is None
    assert "hash" not in st.public_list()[0] and "matkhau123" not in (tmp_path / "users.json").read_text()
    st.set_active("lan.nv", False)
    assert st.authenticate("lan.nv", "matkhau123") is None
    st.set_active("lan.nv", True)
    tv = st.set_password("lan.nv", "matkhaumoi1")
    assert tv > 1 and st.authenticate("lan.nv", "matkhau123") is None and st.authenticate("lan.nv", "matkhaumoi1")


def test_store_kiem_tra_dau_vao(tmp_path):
    st = auth.UserStore(tmp_path / "u.json")
    for ten, mk in (("ab", "matkhau123"), ("Có Dấu", "matkhau123"), ("a/b", "matkhau123"), ("lan", "ngan")):
        with pytest.raises(auth.AuthError) as e:
            st.create_staff(ten, mk, "x")
        assert e.value.status == 422
    st.create_staff("lan", "matkhau123", "x")
    with pytest.raises(auth.AuthError) as e:
        st.create_staff("lan", "matkhau123", "x")
    assert e.value.status == 409


def test_chu_shop_dong_bo_theo_env(tmp_path):
    st = auth.UserStore(tmp_path / "u.json")
    assert st.ensure_owner("chushop", "ngan") == "skipped" and st.ensure_owner("chushop", "") == "skipped"
    assert st.ensure_owner("chushop", "matkhauchu1") == "created"
    assert st.ensure_owner("chushop", "matkhauchu1") == "unchanged"
    assert st.authenticate("chushop", "matkhauchu1")["role"] == "chu_shop"
    tv0 = st.get("chushop")["tv"]
    assert st.ensure_owner("chushop", "matkhauchu2") == "updated"       # quên mật khẩu: sửa .env rồi chạy lại
    assert st.authenticate("chushop", "matkhauchu1") is None and st.get("chushop")["tv"] == tv0 + 1
    assert st.ensure_owner("ba.chu", "matkhauchu3") == "created" and st.get("chushop") is None   # chỉ một chủ shop


def test_khong_cho_nhan_vien_bi_dat_lai_nhu_chu_shop_va_nguoc_lai(tmp_path):
    st = auth.UserStore(tmp_path / "u.json")
    st.ensure_owner("chushop", "matkhauchu1")
    with pytest.raises(auth.AuthError):
        st.set_active("chushop", False)                                  # không khoá được chủ shop
    with pytest.raises(auth.AuthError):
        st.set_password("chushop", "matkhaukhac1")                       # đặt lại mật khẩu qua API chỉ áp cho nhân viên


def test_khoa_ky_token_luu_lai(tmp_path):
    p = tmp_path / "k.key"
    a = auth.load_or_create_secret("", p)
    assert len(a) >= 32 and auth.load_or_create_secret("", p) == a
    assert auth.load_or_create_secret("x" * 20, p) == "x" * 20

"""Tuần 9c – đơn hàng, chuyển trạng thái, doanh thu (không cần FastAPI)."""
from datetime import datetime, timedelta

import pytest

from api import orders

CAT = {"panda": {"ten": "Panda kem", "gia": "185k", "con_hang": "", "so_luong": "10"},
       "hoa": {"ten": "Hoa xanh", "gia": "", "con_hang": "", "so_luong": "3"},
       "het": {"ten": "Linen", "gia": "", "con_hang": "hết", "so_luong": ""},
       "khong_so": {"ten": "Trơn", "gia": "", "con_hang": "còn", "so_luong": ""}}
KHACH = {"ten": "Lan", "sdt": "0901 234 567", "dia_chi": "12 Nguyễn Huệ", "ghi_chu": ""}


def _store(tmp_path):
    return orders.OrderStore(tmp_path / "orders.json")


def _web(st, items=None, now=None):
    return st.create(KHACH, items if items is not None else [{"product_id": "panda", "so_luong": 2}], "web", "khach", CAT, now=now)


def test_khach_tao_don_ma_don_tang_dan_va_chua_co_gia(tmp_path):
    st = _store(tmp_path)
    a, b = _web(st, now=datetime(2026, 12, 9, 10, 0)), _web(st, now=datetime(2026, 12, 9, 11, 0))
    assert (a["id"], b["id"]) == ("DH261209-001", "DH261209-002")
    assert a["trang_thai"] == "moi" and a["tong_tien"] is None and a["khach"]["sdt"] == "0901234567"
    assert _web(st, now=datetime(2026, 12, 10))["id"] == "DH261210-001"


def test_khach_khong_tu_dat_gia_va_gop_mau_trung(tmp_path):
    st = _store(tmp_path)
    o = _web(st, [{"product_id": "panda", "so_luong": 1, "don_gia": 1}, {"product_id": "panda", "so_luong": 2}])
    assert len(o["items"]) == 1 and o["items"][0]["so_luong"] == 3 and o["items"][0]["don_gia"] is None


@pytest.mark.parametrize("khach_sua,loi", [({"ten": ""}, "Họ tên"), ({"sdt": "123"}, "Số điện thoại"),
                                           ({"dia_chi": " "}, "Địa chỉ")])
def test_don_web_thieu_thong_tin_bi_tu_choi(tmp_path, khach_sua, loi):
    with pytest.raises(orders.OrderError) as e:
        _store(tmp_path).create({**KHACH, **khach_sua}, [{"product_id": "panda", "so_luong": 1}], "web", "khach", CAT)
    assert loi in str(e.value) and e.value.status == 422


def test_mau_la_het_hang_vuot_ton_va_so_luong_sai(tmp_path):
    st = _store(tmp_path)
    for items, status in (([{"product_id": "khong.co", "so_luong": 1}], 422), ([{"product_id": "het", "so_luong": 1}], 409),
                          ([{"product_id": "hoa", "so_luong": 4}], 409), ([{"product_id": "panda", "so_luong": 0}], 422),
                          ([{"product_id": "panda", "so_luong": 100}], 422), ([], 422), ([{"product_id": "panda", "so_luong": "x"}], 422)):
        with pytest.raises(orders.OrderError) as e:
            _web(st, items)
        assert e.value.status == status
    assert _web(st, [{"product_id": "khong_so", "so_luong": 50}])["id"]       # Sheet không ghi số lượng thì không chặn theo tồn


def test_van_ban_duoc_lam_sach(tmp_path):
    o = _store(tmp_path).create({**KHACH, "ten": "  Lan\x00\n  Nguyễn  ", "ghi_chu": "x" * 999}, [{"product_id": "panda", "so_luong": 1}],
                                "web", "khach", CAT)
    assert o["khach"]["ten"] == "Lan Nguyễn" and len(o["khach"]["ghi_chu"]) == 300


def test_luong_xu_ly_nhap_gia_xac_nhan_giao_hoan_thanh(tmp_path):
    st = _store(tmp_path)
    o = _web(st)
    with pytest.raises(orders.OrderError) as e:
        st.set_status(o["id"], "da_xac_nhan", "lan")
    assert e.value.status == 409 and "nhập giá" in str(e.value)
    with pytest.raises(orders.OrderError):
        st.set_prices(o["id"], {}, 0, "lan")                                      # thiếu giá của mẫu
    o = st.set_prices(o["id"], {"panda": 185000}, 30000, "lan")
    assert o["tong_tien"] == 2 * 185000 + 30000
    for s in ("da_xac_nhan", "dang_giao", "hoan_thanh"):
        o = st.set_status(o["id"], s, "lan")
    assert o["trang_thai"] == "hoan_thanh" and [h.get("trang_thai") for h in o["lich_su"] if "trang_thai" in h][-1] == "hoan_thanh"
    for s in ("moi", "huy", "dang_giao"):
        with pytest.raises(orders.OrderError) as e:
            st.set_status(o["id"], s, "lan")
        assert e.value.status == 409
    with pytest.raises(orders.OrderError):
        st.set_prices(o["id"], {"panda": 1}, 0, "lan")                            # đơn xong thì không sửa giá


def test_huy_don_moi_khong_can_gia(tmp_path):
    st = _store(tmp_path)
    assert st.set_status(_web(st)["id"], "huy", "lan")["trang_thai"] == "huy"


def test_don_tai_quay_bat_buoc_co_gia_va_hoan_thanh_ngay(tmp_path):
    st = _store(tmp_path)
    with pytest.raises(orders.OrderError):
        st.create({"ten": ""}, [{"product_id": "panda", "so_luong": 1}], "quay", "lan", CAT, trang_thai="hoan_thanh")
    o = st.create({"ten": ""}, [{"product_id": "panda", "so_luong": 2, "don_gia": 180000}], "quay", "lan", CAT, trang_thai="hoan_thanh")
    assert o["tong_tien"] == 360000 and o["khach"]["sdt"] == "" and o["nguon"] == "quay"


def test_khach_tra_don_phai_dung_ca_ma_va_so_dien_thoai(tmp_path):
    st = _store(tmp_path)
    o = _web(st)
    assert st.track(o["id"].lower(), "0901234567")["id"] == o["id"]
    for oid, sdt in ((o["id"], "0999999999"), ("DH000000-001", "0901234567"), ("../../x", "0901234567"), (o["id"], "")):
        with pytest.raises(orders.OrderError) as e:
            st.track(oid, sdt)
        assert e.value.status == 404 and "mã và số điện thoại" in str(e.value)
    v = orders.public_view(o)
    assert "ghi_chu_noi_bo" not in v and "lich_su" not in v and "khach" not in v


def test_doanh_thu_chi_tinh_don_hoan_thanh_theo_ngay_hoan_thanh(tmp_path):
    st = _store(tmp_path)
    now = datetime(2026, 12, 9, 15, 0)

    def xong(items, when, prices):
        o = st.create(KHACH, items, "web", "khach", CAT, now=when)
        st.set_prices(o["id"], prices, 0, "lan", now=when)
        for s in ("da_xac_nhan", "hoan_thanh"):
            st.set_status(o["id"], s, "lan", now=when)
        return o

    xong([{"product_id": "panda", "so_luong": 2}], datetime(2026, 12, 9, 9, 0), {"panda": 100000})        # 200k hôm nay
    xong([{"product_id": "panda", "so_luong": 1}, {"product_id": "hoa", "so_luong": 1}],
         datetime(2026, 12, 5, 9, 0), {"panda": 100000, "hoa": 50000})                                     # 150k, 4 ngày trước
    xong([{"product_id": "panda", "so_luong": 1}], datetime(2026, 11, 1, 9, 0), {"panda": 999000})       # ngoài cửa sổ 30 ngày
    _web(st, now=now)                                                                                      # đơn mới, chưa tính
    huy = _web(st, now=now)
    st.set_status(huy["id"], "huy", "lan")
    r = st.revenue(30, now)
    assert r["tong"] == 350000 and r["so_don"] == 2 and r["trung_binh"] == 175000
    assert r["hom_nay"] == 200000 and r["bay_ngay"] == 350000 and r["thang_nay"] == 350000
    assert len(r["theo_ngay"]) == 30 and r["theo_ngay"][-1] == {"ngay": "2026-12-09", "doanh_thu": 200000, "so_don": 1}
    assert r["top_san_pham"][0]["product_id"] == "panda" and r["top_san_pham"][0]["so_luong"] == 3
    assert r["top_san_pham"][0]["doanh_thu"] == 300000
    assert r["theo_trang_thai"]["moi"] == 1 and r["theo_trang_thai"]["huy"] == 1 and r["theo_trang_thai"]["hoan_thanh"] == 3
    assert st.revenue(1, now)["tong"] == 200000


def test_doanh_thu_rong_khong_loi(tmp_path):
    r = _store(tmp_path).revenue(7, datetime(2026, 12, 9))
    assert r["tong"] == 0 and r["so_don"] == 0 and r["trung_binh"] == 0 and len(r["theo_ngay"]) == 7


def test_don_hang_luu_loai_va_gia_theo_loai(tmp_path):
    """Cùng một mẫu, hai loại/cỡ khác nhau: giữ riêng từng dòng, tồn kho tính chung, giá theo từng dòng."""
    from api import orders
    st = orders.OrderStore(tmp_path / "orders.json")
    catalog = {"a": {"ten": "A", "so_luong": "5", "con_hang": "con"}}
    khach = {"ten": "Lan", "sdt": "0901234567", "dia_chi": "HCM", "ghi_chu": ""}
    items = [{"product_id": "a", "loai": "Bộ 4 món m8", "so_luong": 2}, {"product_id": "a", "loai": "Ga lẻ m6", "so_luong": 1}]
    o = st.create(khach, items, "web", "khach", catalog)
    assert [(i["loai"], i["so_luong"]) for i in o["items"]] == [("Bộ 4 món m8", 2), ("Ga lẻ m6", 1)]
    o = st.set_prices(o["id"], {"a|Bộ 4 món m8": 185000, "a|Ga lẻ m6": 120000}, 0, "nv")
    assert o["tong_tien"] == 185000 * 2 + 120000
    # tồn kho tính tổng mọi loại: 3 + 3 > 5
    import pytest
    with pytest.raises(orders.OrderError):
        st.create(khach, [{"product_id": "a", "loai": "x", "so_luong": 3}, {"product_id": "a", "loai": "y", "so_luong": 3}], "web", "khach", catalog)

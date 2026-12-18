"""Tuần 9 – chế độ khách tự tra: tình trạng hàng từ Sheet, câu trả lời, xoá ảnh khách quá hạn (thuần Python)."""
import json
import os
import time

from PIL import Image

from api import feedback, sheets


def test_parse_catalog_co_cot_con_hang():
    csv_text = "ma_mau,ten,gia,kich_thuoc,con_hang\npanda_kem,Panda kem,185k,1m8x2m,còn\nhoa_xanh,Hoa xanh,,,\n"
    cat = sheets.parse_catalog_csv(csv_text)
    assert cat["panda_kem"]["con_hang"] == "còn"
    assert cat["hoa_xanh"]["con_hang"] == ""


def test_parse_catalog_sheet_cu_khong_co_cot_con_hang_van_chay():
    cat = sheets.parse_catalog_csv("ma_mau,ten,gia,kich_thuoc\npanda_kem,Panda kem,185k,1m8x2m\n")
    assert cat["panda_kem"]["con_hang"] == ""


def test_normalize_stock_hieu_cac_cach_viet():
    for v in ("còn", "Còn hàng", "CON", " còn hàng "):
        assert sheets.normalize_stock(v) == "con"
    for v in ("hết", "Hết hàng", "HET", "tạm hết"):
        assert sheets.normalize_stock(v) == "het"
    for v in ("sắp hết", "Còn ít", "sap het"):
        assert sheets.normalize_stock(v) == "sap_het"


def test_normalize_stock_trong_hoac_la_thi_khong_ro_khong_bao_gio_la_con():
    for v in ("", None, "   ", "đang về", "có thể còn", "10", "yes"):
        assert sheets.normalize_stock(v) == "khong_ro"


def test_reply_text_co_tinh_trang_hang_khi_sheet_noi_ro():
    info = {"ten": "Panda kem", "gia": "185k", "con_hang": "hết"}
    assert "tạm hết hàng" in sheets.reply_text("panda_kem", info)
    info["con_hang"] = "còn"
    assert "hiện còn hàng" in sheets.reply_text("panda_kem", info)


def test_reply_text_khong_noi_con_hang_khi_chua_biet():
    r = sheets.reply_text("panda_kem", {"ten": "Panda kem", "gia": "185k", "con_hang": ""})
    assert "còn hàng" not in r and "hết hàng" not in r and "185k" in r


def _luu(tmp_path, sid, tuoi_ngay):
    feedback.save_query(tmp_path, sid, Image.new("RGB", (8, 8), "white"), [("a", 0.9)])
    t = time.time() - tuoi_ngay * 86400
    for ext in ("jpg", "json"):
        os.utime(tmp_path / "queries" / f"{sid}.{ext}", (t, t))


def test_purge_old_xoa_anh_qua_han_va_giu_anh_moi(tmp_path):
    _luu(tmp_path, "aaaaaaaaaaaa", 40)
    _luu(tmp_path, "bbbbbbbbbbbb", 5)
    assert feedback.purge_old(tmp_path, 30) == 1
    assert not (tmp_path / "queries" / "aaaaaaaaaaaa.jpg").exists()
    assert not (tmp_path / "queries" / "aaaaaaaaaaaa.json").exists()
    assert (tmp_path / "queries" / "bbbbbbbbbbbb.jpg").exists()


def test_purge_old_giu_luot_da_co_phan_hoi(tmp_path):
    _luu(tmp_path, "cccccccccccc", 90)
    (tmp_path / "feedback.jsonl").write_text(
        json.dumps({"search_id": "cccccccccccc", "verdict": "sai"}) + "\n", encoding="utf-8")
    assert feedback.purge_old(tmp_path, 30) == 0
    assert (tmp_path / "queries" / "cccccccccccc.jpg").exists()


def test_purge_old_days_bang_0_la_tat(tmp_path):
    _luu(tmp_path, "dddddddddddd", 400)
    assert feedback.purge_old(tmp_path, 0) == 0
    assert (tmp_path / "queries" / "dddddddddddd.jpg").exists()


def test_purge_old_khong_loi_khi_chua_co_thu_muc(tmp_path):
    assert feedback.purge_old(tmp_path, 30) == 0


def test_so_luong_quyet_dinh_trang_thai_va_hien_so():
    assert sheets.stock_info({"so_luong": "12"}) == ("con", 12)
    assert sheets.stock_info({"so_luong": "3"}) == ("sap_het", 3)
    assert sheets.stock_info({"so_luong": "5"}) == ("sap_het", 5)
    assert sheets.stock_info({"so_luong": "0", "con_hang": "còn"}) == ("het", 0)
    assert sheets.stock_info({"so_luong": "1.200"}) == ("con", 1200)


def test_khong_co_so_luong_hop_le_thi_dung_con_hang_va_khong_bia_so():
    for v in ("", "nhiều", "-2", "3.5", "abc"):
        st, q = sheets.stock_info({"so_luong": v, "con_hang": "còn"})
        assert (st, q) == ("con", None)
    assert sheets.stock_info({"so_luong": "", "con_hang": ""}) == ("khong_ro", None)


def test_reply_text_ghi_so_luong_khi_co():
    t = sheets.reply_text("p", {"ten": "Panda", "gia": "185k", "so_luong": "3"})
    assert "sắp hết hàng (còn 3 sản phẩm)" in t
    assert "còn" not in sheets.reply_text("p", {"ten": "Panda", "so_luong": ""}).replace("Panda", "")

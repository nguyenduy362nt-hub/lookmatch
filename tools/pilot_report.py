"""Tổng hợp số liệu chạy thử từ 2 file CSV tải về từ Google Sheet (tab nhat_ky, phan_hoi).
Dùng:  python tools/pilot_report.py nhat_ky.csv phan_hoi.csv --tu 2026-12-03 [--den 2026-12-06]
Chỉ in số tổng hợp; KHÔNG in tên file ảnh khách. Số liệu tính từ log thật, không ước lượng.
"""
import argparse, csv, statistics
from collections import Counter
from datetime import datetime


def doc(path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def thoi(s):
    return datetime.fromisoformat(s.strip().replace("Z", "")[:19])


def loc(rows, tu, den):
    out = []
    for r in rows:
        try:
            t = thoi(r["thoi_gian"])
        except Exception:
            continue
        if (tu is None or t.date() >= tu) and (den is None or t.date() <= den):
            out.append((t, r))
    return out


def pct(v, p):
    v = sorted(v)
    return v[min(len(v) - 1, int(round(p / 100 * (len(v) - 1))))] if v else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("nhat_ky"); ap.add_argument("phan_hoi")
    ap.add_argument("--tu"); ap.add_argument("--den")
    a = ap.parse_args()
    tu = datetime.fromisoformat(a.tu).date() if a.tu else None
    den = datetime.fromisoformat(a.den).date() if a.den else None
    nk = loc(doc(a.nhat_ky), tu, den)
    ph = loc(doc(a.phan_hoi), tu, den)
    print(f"== Lượt tra cứu: {len(nk)}")
    if nk:
        ngay = Counter(t.date().isoformat() for t, _ in nk)
        print("Theo ngày:", dict(sorted(ngay.items())))
        print(f"Số ngày có dùng: {len(ngay)}; TB {len(nk)/len(ngay):.1f} lượt/ngày dùng")
        ms = [float(r["ms"]) for _, r in nk if r.get("ms", "").strip()]
        if ms:
            print(f"Thời gian xử lý phía máy chủ (ms): p50={statistics.median(ms):.0f} p95={pct(ms,95):.0f} max={max(ms):.0f}")
        print("Nguồn danh mục:", dict(Counter(r.get("nguon_danh_muc", "") for _, r in nk)))
    print(f"== Phản hồi của nhân viên: {len(ph)}")
    if ph:
        c = Counter(r["ket_luan"] for _, r in ph)
        print("Đúng/Sai/Không có:", dict(c))
        dung, sai = c.get("dung", 0), c.get("sai", 0)
        if dung + sai:
            print(f"Top-1 đúng theo nhân viên: {dung}/{dung+sai} = {100*dung/(dung+sai):.1f}%")
        top5 = sum(1 for _, r in ph if r["ket_luan"] == "dung" or (r.get("hang_ma_dung", "").strip() not in ("", "None") and int(float(r["hang_ma_dung"])) <= 5))
        tong = sum(1 for _, r in ph if r["ket_luan"] in ("dung", "sai"))
        if tong:
            print(f"Mẫu đúng nằm trong top-5: {top5}/{tong} = {100*top5/tong:.1f}%")
    if nk:
        print(f"Tỉ lệ lượt có phản hồi: {len(ph)}/{len(nk)} = {100*len(ph)/len(nk):.0f}% (phản hồi ít thì số Đúng/Sai chỉ mang tính tham khảo)")


if __name__ == "__main__":
    main()

import json
import os
import threading
import time
from contextlib import asynccontextmanager
from datetime import datetime
from pathlib import Path

import httpx
import numpy as np
from fastapi import BackgroundTasks, Depends, FastAPI, File, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from api import auth, catalog_store, feedback, orders, security, sheets, shop
from api.search import Searcher

DATA_DIR = Path(os.environ.get("LOOKMATCH_DATA", "data"))
TOP_K = 10
# Cấu hình tích hợp lấy từ biến môi trường, KHÔNG ghi cứng trong code/repo
CATALOG_URL = os.environ.get("LOOKMATCH_CATALOG_CSV_URL", "")
LOG_WEBHOOK = os.environ.get("LOOKMATCH_LOG_WEBHOOK", "")
LOG_KEY = os.environ.get("LOOKMATCH_LOG_KEY", "")
# Tuần 9 (khách tự tra): danh mục tự làm mới sau TTL giây để tình trạng hàng trên Sheet đến tay khách mà không cần nhân viên bấm làm mới
LOW_STOCK = int(os.environ.get("LOOKMATCH_LOW_STOCK", "5"))   # số lượng <= ngưỡng này thì báo "sắp hết"
CATALOG_TTL = int(os.environ.get("LOOKMATCH_CATALOG_TTL", "20"))   # giây; web tự tải lại mỗi 20 giây nên giữ ngắn
# Ảnh khách lưu để cải thiện kết quả được xoá sau N ngày (0 = không xoá); lượt đã có phản hồi được giữ làm dữ liệu eval
RETENTION_DAYS = int(os.environ.get("LOOKMATCH_RETENTION_DAYS", "30"))
# Tuần 9b: đăng nhập 3 vai trò. REQUIRE_LOGIN=true -> /search, /feedback, /catalog/refresh cần token (khoá API không còn dùng).
REQUIRE_LOGIN = (os.environ.get("LOOKMATCH_REQUIRE_LOGIN") or "").strip().lower() in ("1", "true", "yes")
OWNER_USER = os.environ.get("LOOKMATCH_OWNER_USER", "chushop")
OWNER_PASSWORD = os.environ.get("LOOKMATCH_OWNER_PASSWORD", "")      # đặt trong .env, KHÔNG ghi vào code
AUTH_SECRET = os.environ.get("LOOKMATCH_AUTH_SECRET", "")           # để trống: tự sinh và lưu trong data/auth_secret.key
SHOP_ZALO = os.environ.get("LOOKMATCH_SHOP_ZALO", "")               # số Zalo mặc định; chủ shop sửa được trong app
SHOP_NAME = os.environ.get("LOOKMATCH_SHOP_NAME", "Shop Quý Hòa")
GUEST_TTL = 24 * 3600
STAFF_TTL = 12 * 3600
LOGIN_THROTTLE = auth.LoginThrottle()                                         # theo (tên + IP): 5 lần sai / 5 phút
ORDER_LIMITER = security.RateLimiter(10, 3600)                                # tối đa 10 đơn web / giờ / IP
TRACK_THROTTLE = auth.LoginThrottle(max_fails=8, window=600, lock=600)       # tra đơn sai quá 8 lần / 10 phút thì khoá tạm theo IP
NAME_THROTTLE = auth.LoginThrottle(max_fails=20, window=900, lock=300)        # theo tên, chống đổi IP để đoán
# Tuần 7: bảo mật – khoá API, CORS, giới hạn tần suất đều đọc từ biến môi trường (xem api/security.py)
SETTINGS = security.Settings.from_env(os.environ)
LIMITER = security.RateLimiter(SETTINGS.rate_limit, SETTINGS.rate_window)


@asynccontextmanager
async def lifespan(app):
    """Nạp sẵn chỉ mục, mô hình, danh mục khi server khởi động; gửi lại nhật ký đang chờ."""
    if app.state.searcher is None and (DATA_DIR / "index.npy").exists():
        _get_searcher()
        _get_embedder()
    _get_catalog()
    try:
        _store().ensure_owner(OWNER_USER, OWNER_PASSWORD)
    except OSError:
        pass
    try:
        feedback.purge_old(DATA_DIR, RETENTION_DAYS)
    except OSError:
        pass
    sheets.flush_pending(LOG_WEBHOOK, LOG_KEY, DATA_DIR / "log_pending.jsonl")
    yield


app = FastAPI(title="LookMatch API", version="0.10.0", lifespan=lifespan)
# CORS: mặc định "*" (phát triển). Khi triển khai đặt LOOKMATCH_CORS_ORIGINS=http://tên-miền-app,...
app.add_middleware(CORSMiddleware, allow_origins=list(SETTINGS.cors_origins),
                   allow_methods=["GET", "POST"], allow_headers=["*"])


@app.middleware("http")
async def security_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Frame-Options"] = "DENY"
    return response


def _client_ip(request: Request) -> str:
    if SETTINGS.trust_proxy:                       # chỉ bật khi đứng sau reverse proxy tin cậy
        fwd = request.headers.get("x-forwarded-for", "")
        if fwd:
            return fwd.split(",")[0].strip()
    return request.client.host if request.client else "unknown"


def _rate(request: Request):
    ok, retry = LIMITER.check(_client_ip(request))
    if not ok:
        raise HTTPException(429, f"Quá nhiều yêu cầu, thử lại sau {retry} giây",
                            headers={"Retry-After": str(retry)})


def _store() -> "auth.UserStore":
    return auth.UserStore(DATA_DIR / "users.json")


_SECRETS = {}


def _secret() -> str:
    path = DATA_DIR / "auth_secret.key"
    if str(path) not in _SECRETS:
        _SECRETS[str(path)] = auth.load_or_create_secret(AUTH_SECRET, path)
    return _SECRETS[str(path)]


def _user_from_request(request: Request, roles=None) -> dict:
    """Đọc Authorization: Bearer <token>; kiểm tài khoản còn hoạt động, đúng vai trò và token chưa bị vô hiệu."""
    h = request.headers.get("authorization", "")
    if not h.lower().startswith("bearer "):
        raise HTTPException(401, "Bạn cần đăng nhập")
    try:
        data = auth.read_token(_secret(), h[7:].strip())
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e))
    if data["r"] == auth.ROLE_KHACH:
        user = {"username": "khach", "name": "Khách", "role": auth.ROLE_KHACH}
    else:
        u = _store().get(data["u"])
        if not u or not u.get("active", True) or u["role"] != data["r"] or int(u.get("tv", 0)) != data.get("tv"):
            raise HTTPException(401, "Phiên đăng nhập không còn hiệu lực, hãy đăng nhập lại")
        user = {"username": u["username"], "name": u.get("name", u["username"]), "role": u["role"]}
    if roles and user["role"] not in roles:
        raise HTTPException(403, "Bạn không có quyền dùng chức năng này")
    request.state.user = user
    return user


def guard(request: Request):
    """Chạy trước /search và /feedback: giới hạn tần suất rồi kiểm đăng nhập (REQUIRE_LOGIN) hoặc khoá API (kiểu cũ)."""
    _rate(request)
    request.state.user = None
    if REQUIRE_LOGIN:
        _user_from_request(request)
    elif not security.check_api_key(request.headers.get("x-api-key"), SETTINGS.api_key):
        raise HTTPException(401, "Thiếu hoặc sai khoá API")


def staff_guard(request: Request):
    """Chức năng của nhân viên/chủ shop mà bản cũ đã có (làm mới danh mục): kiểu cũ dùng khoá API."""
    _rate(request)
    if REQUIRE_LOGIN:
        _user_from_request(request, auth.STAFF_ROLES)
    elif not security.check_api_key(request.headers.get("x-api-key"), SETTINGS.api_key):
        raise HTTPException(401, "Thiếu hoặc sai khoá API")


def staff_only(request: Request) -> dict:
    """Chức năng mới của nhân viên và chủ shop: luôn cần token đúng vai trò."""
    _rate(request)
    return _user_from_request(request, auth.STAFF_ROLES)


def owner_only(request: Request) -> dict:
    _rate(request)
    return _user_from_request(request, (auth.ROLE_CHU_SHOP,))


app.state.searcher = None   # Searcher; test có thể gán trực tiếp
app.state.embedder = None   # đối tượng có .embed(PIL.Image)
app.state.catalog = None    # dict {ma_mau: {ten, gia, kich_thuoc}}; test có thể gán trực tiếp
app.state.catalog_source = "none"
app.state.catalog_time = None   # thời điểm nạp danh mục (monotonic); None khi test gán catalog trực tiếp


WEB_DIR = os.environ.get("LOOKMATCH_WEB_DIR", "")   # tuần 8: thư mục build Flutter web (cùng origin với API)


if not WEB_DIR:
    @app.get("/")
    def root():
        return {"name": "LookMatch API", "version": app.version}


@app.get("/health")
def health():
    return {"status": "ok"}


def _get_searcher():
    if app.state.searcher is None:
        vec, ids = DATA_DIR / "index.npy", DATA_DIR / "ids.json"
        if not (vec.exists() and ids.exists()):
            raise HTTPException(503, "Chưa có chỉ mục. Chạy: python eval/build_index.py")
        app.state.searcher = Searcher(np.load(vec), json.loads(ids.read_text(encoding="utf-8")))
    return app.state.searcher


def _get_embedder():
    if app.state.embedder is None:
        from api.embedder import ClipEmbedder
        app.state.embedder = ClipEmbedder()
    return app.state.embedder


def _get_catalog():
    """Danh mục hiệu lực = Google Sheet (nếu có) chồng thêm các sửa của chủ shop trên web (catalog_store)."""
    t = app.state.catalog_time
    het_han = CATALOG_TTL > 0 and t is not None and time.monotonic() - t > CATALOG_TTL
    if app.state.catalog is None or het_han:
        app.state.catalog, app.state.catalog_source = sheets.fetch_catalog(
            CATALOG_URL, DATA_DIR / "catalog_cache.csv")
        app.state.catalog_time = time.monotonic()
    return catalog_store.apply_edits(app.state.catalog, catalog_store.load_edits(DATA_DIR))


def _base_ids() -> set:
    _get_catalog()
    return set((app.state.catalog or {}).keys())


@app.post("/catalog/refresh", dependencies=[Depends(staff_guard)])
def catalog_refresh():
    """Nhân viên sửa giá trên Sheet xong bấm làm mới, không cần khởi động lại server."""
    app.state.catalog = None
    catalog = _get_catalog()
    return {"so_mau": len(catalog), "nguon": app.state.catalog_source}


@app.post("/search", dependencies=[Depends(guard)])
async def search(background: BackgroundTasks, file: UploadFile = File(...)):
    t0 = time.perf_counter()
    data = await file.read()
    try:
        image = security.open_safe_image(data)
    except security.SecurityError as e:
        raise HTTPException(e.status, str(e))
    searcher = _get_searcher()
    vector = _get_embedder().embed(image)
    n_ids = len(getattr(searcher, "ids", []) or []) or TOP_K + 10
    catalog = _get_catalog()
    hidden = catalog_store.hidden_set(app.state.catalog, catalog_store.load_edits(DATA_DIR))
    uniq, seen = [], set()
    for f in searcher.search(vector, min(TOP_K + 10, n_ids)):      # mẫu có nhiều ảnh chỉ tính một lần; mẫu ngừng bán bị bỏ
        if f[0] in hidden or f[0] in seen:
            continue
        seen.add(f[0])
        uniq.append(f)
    found = uniq[:TOP_K]
    results = []
    for i, (pid, s) in enumerate(found):
        info = catalog.get(pid, {})
        stock, qty = sheets.stock_info(info, LOW_STOCK)
        results.append({"rank": i + 1, "product_id": pid, "score": round(s, 4),
                        "ten": info.get("ten", ""), "gia": info.get("gia", ""),
                        "kich_thuoc": info.get("kich_thuoc", ""),
                        "con_hang": stock, "so_luong": qty if stock in ("con", "sap_het") else None})
    top1_info = catalog.get(found[0][0], {}) if found else {}
    ms = int((time.perf_counter() - t0) * 1000)
    # Tính năng #3: lưu ảnh + top-K để nhân viên phản hồi đúng/sai sau đó
    search_id = feedback.new_search_id()
    try:
        feedback.save_query(DATA_DIR, search_id, image, found)
    except OSError:
        search_id = ""   # đĩa đầy/không ghi được: vẫn trả kết quả tìm, chỉ mất khả năng phản hồi
    # Ghi nhật ký sau khi đã trả kết quả để Sheets chậm/lỗi không làm app chờ
    background.add_task(
        sheets.log_search, LOG_WEBHOOK, LOG_KEY,
        {"time": datetime.now().isoformat(timespec="seconds"), "file": security.safe_cell(file.filename),
         "top1": found[0][0] if found else "", "score": round(found[0][1], 4) if found else 0,
         "ms": ms, "catalog": app.state.catalog_source},
        DATA_DIR / "log_pending.jsonl")
    shop.record_search(DATA_DIR)
    return {"search_id": search_id, "results": results,
            "reply_text": sheets.reply_text(found[0][0], top1_info) if found else "",
            "catalog": app.state.catalog_source}


class FeedbackIn(BaseModel):
    search_id: str = Field(max_length=32)
    verdict: str = Field(max_length=16)                        # "dung" | "sai" | "khong_co"
    true_product: str | None = Field(default=None, max_length=80)   # bắt buộc khi verdict = "sai"


@app.post("/feedback", dependencies=[Depends(guard)])
def post_feedback(body: FeedbackIn, background: BackgroundTasks, request: Request):
    """Nhân viên báo kết quả đúng/sai. Ca sai được giữ lại làm dữ liệu eval (eval/harvest_failures.py)."""
    user = getattr(request.state, "user", None)
    if user and user["role"] == auth.ROLE_KHACH and body.verdict == "sai":
        raise HTTPException(403, "Khách chỉ góp ý 'đúng' hoặc 'không thấy mẫu'; báo mẫu đúng là việc của nhân viên")
    try:
        valid = set(_get_searcher().ids)
        row = feedback.record_feedback(DATA_DIR, body.search_id, body.verdict, body.true_product, valid)
    except feedback.FeedbackError as e:
        raise HTTPException(e.status, str(e))
    background.add_task(
        sheets.log_search, LOG_WEBHOOK, LOG_KEY, {**row, "loai": "phan_hoi"},
        DATA_DIR / "log_pending.jsonl")
    return {"ok": True, "da_ghi": row}


# ====================================================================== Tuần 9b: đăng nhập và chức năng theo vai trò
class LoginIn(BaseModel):
    username: str = Field(max_length=40)
    password: str = Field(max_length=200)


class StaffIn(BaseModel):
    username: str = Field(max_length=40)
    password: str = Field(max_length=200)
    name: str = Field(default="", max_length=80)


class PasswordIn(BaseModel):
    password: str = Field(max_length=200)


class ChangePasswordIn(BaseModel):
    old_password: str = Field(max_length=200)
    new_password: str = Field(max_length=200)


class ActiveIn(BaseModel):
    active: bool


class SettingsIn(BaseModel):
    zalo: str = Field(default="", max_length=30)
    shop_name: str = Field(default="", max_length=80)


def _session(token: str, user: dict, ttl: int) -> dict:
    return {"token": token, "role": user["role"], "name": user["name"], "username": user["username"],
            "expires_in": ttl}


@app.get("/public/config")
def public_config(request: Request):
    """Thông tin công khai để app hiện bong bóng Zalo và tên shop trước khi đăng nhập."""
    _rate(request)
    st = shop.load_settings(DATA_DIR, SHOP_ZALO, SHOP_NAME)
    return {"zalo": st["zalo"], "shop_name": st["shop_name"], "require_login": REQUIRE_LOGIN}


@app.post("/auth/guest")
def auth_guest(request: Request):
    """Khách vào tra cứu không cần mật khẩu: token vai trò 'khach' chỉ dùng được /search và góp ý."""
    _rate(request)
    user = {"username": "khach", "name": "Khách", "role": auth.ROLE_KHACH}
    return _session(auth.make_token(_secret(), "khach", auth.ROLE_KHACH, GUEST_TTL), user, GUEST_TTL)


@app.post("/auth/login")
def auth_login(body: LoginIn, request: Request):
    _rate(request)
    name = body.username.strip().lower()
    key = f"{name}|{_client_ip(request)}"
    try:
        LOGIN_THROTTLE.check(key)
        NAME_THROTTLE.check(name)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e), headers=e.headers)
    u = _store().authenticate(name, body.password)
    if not u:
        LOGIN_THROTTLE.fail(key)
        NAME_THROTTLE.fail(name)
        raise HTTPException(401, "Sai tên đăng nhập hoặc mật khẩu")
    LOGIN_THROTTLE.ok(key)
    NAME_THROTTLE.ok(name)
    token = auth.make_token(_secret(), u["username"], u["role"], STAFF_TTL, int(u.get("tv", 0)))
    return _session(token, {"username": u["username"], "name": u.get("name", name), "role": u["role"]}, STAFF_TTL)


@app.get("/auth/me")
def auth_me(request: Request):
    _rate(request)
    return _user_from_request(request)


@app.post("/auth/password")
def auth_change_password(body: ChangePasswordIn, request: Request):
    """Nhân viên tự đổi mật khẩu. Chủ shop đổi mật khẩu bằng LOOKMATCH_OWNER_PASSWORD trong .env."""
    _rate(request)
    user = _user_from_request(request, (auth.ROLE_NHAN_VIEN,))
    if not _store().authenticate(user["username"], body.old_password):
        raise HTTPException(403, "Mật khẩu hiện tại không đúng")
    try:
        tv = _store().set_password(user["username"], body.new_password)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e))
    token = auth.make_token(_secret(), user["username"], user["role"], STAFF_TTL, tv)
    return _session(token, user, STAFF_TTL)


# ---- chủ shop: tài khoản nhân viên, cài đặt, thống kê
@app.get("/owner/staff")
def owner_staff_list(user: dict = Depends(owner_only)):
    return {"nhan_vien": _store().public_list(auth.ROLE_NHAN_VIEN)}


@app.post("/owner/staff")
def owner_staff_create(body: StaffIn, user: dict = Depends(owner_only)):
    try:
        name = _store().create_staff(body.username, body.password, body.name)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e))
    return {"ok": True, "username": name}


@app.post("/owner/staff/{username}/active")
def owner_staff_active(username: str, body: ActiveIn, user: dict = Depends(owner_only)):
    try:
        _store().set_active(username, body.active)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e))
    return {"ok": True}


@app.post("/owner/staff/{username}/password")
def owner_staff_reset(username: str, body: PasswordIn, user: dict = Depends(owner_only)):
    try:
        _store().set_password(username, body.password)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e))
    return {"ok": True}


@app.post("/owner/settings")
def owner_settings(body: SettingsIn, user: dict = Depends(owner_only)):
    try:
        st = shop.save_settings(DATA_DIR, body.zalo, body.shop_name)
    except ValueError as e:
        raise HTTPException(422, str(e))
    except OSError:
        raise HTTPException(500, "Không lưu được cài đặt")
    return {"ok": True, **st}


@app.get("/owner/stats")
def owner_stats(user: dict = Depends(owner_only)):
    catalog = _get_catalog()
    return {"luot_tra": shop.count_searches(DATA_DIR), "phan_hoi": shop.feedback_stats(DATA_DIR),
            "ton_kho": {k: v for k, v in shop.stock_summary(catalog, LOW_STOCK).items() if k != "canh_bao"},
            "so_nhan_vien": len(_store().public_list(auth.ROLE_NHAN_VIEN)),
            "danh_muc_nguon": app.state.catalog_source}


# ---- nhân viên và chủ shop: việc cần làm
@app.get("/staff/stock-alerts")
def staff_stock_alerts(user: dict = Depends(staff_only)):
    return shop.stock_summary(_get_catalog(), LOW_STOCK)


@app.get("/staff/unmatched")
def staff_unmatched(user: dict = Depends(staff_only)):
    return {"hang_doi": shop.unmatched_queue(DATA_DIR, _get_catalog())}


@app.get("/staff/query-image/{search_id}")
def staff_query_image(search_id: str, user: dict = Depends(staff_only)):
    try:
        feedback.load_query_meta(DATA_DIR, search_id)       # kiểm tra id (chặn ../) và tồn tại
    except feedback.FeedbackError as e:
        raise HTTPException(e.status, str(e))
    return FileResponse(DATA_DIR / "queries" / f"{search_id}.jpg", media_type="image/jpeg")


@app.post("/staff/unmatched/{search_id}/handled")
def staff_unmatched_handled(search_id: str, user: dict = Depends(staff_only)):
    try:
        shop.mark_handled(DATA_DIR, search_id, user["username"])
    except feedback.FeedbackError as e:
        raise HTTPException(e.status, str(e))
    return {"ok": True}


# ====================================================================== Tuần 9c: sản phẩm, đơn hàng, doanh thu
def viewer(request: Request) -> dict:
    """Mọi vai trò đã vào app (kể cả khách) đều xem được sản phẩm."""
    _rate(request)
    return _user_from_request(request)


def _orders() -> "orders.OrderStore":
    return orders.OrderStore(DATA_DIR / "orders.json")


def _order_http(e: "orders.OrderError"):
    return HTTPException(e.status, str(e))


class WebItemIn(BaseModel):
    product_id: str = Field(max_length=80)
    loai: str = Field(default="", max_length=40)      # loại và cỡ khách chọn, ví dụ "Bộ 4 món m8"
    so_luong: int = Field(ge=1, le=99)


class CounterItemIn(WebItemIn):
    don_gia: int = Field(ge=0, le=1_000_000_000)


class OrderIn(BaseModel):
    ten: str = Field(max_length=80)
    sdt: str = Field(max_length=20)
    dia_chi: str = Field(max_length=300)
    ghi_chu: str = Field(default="", max_length=400)
    items: list[WebItemIn] = Field(min_length=1, max_length=20)


class CounterOrderIn(BaseModel):
    ten: str = Field(default="", max_length=80)
    sdt: str = Field(default="", max_length=20)
    ghi_chu: str = Field(default="", max_length=400)
    phi_ship: int = Field(default=0, ge=0, le=1_000_000_000)
    items: list[CounterItemIn] = Field(min_length=1, max_length=20)


class TrackIn(BaseModel):
    id: str = Field(max_length=30)
    sdt: str = Field(max_length=20)


class PriceIn(BaseModel):
    gia: dict[str, int]
    phi_ship: int = Field(default=0, ge=0, le=1_000_000_000)


class StatusIn(BaseModel):
    trang_thai: str = Field(max_length=20)
    ghi_chu_noi_bo: str | None = Field(default=None, max_length=400)


@app.get("/products")
def products_list(q: str = "", chi_con_hang: bool = False, user: dict = Depends(viewer)):
    return {"san_pham": shop.list_products(_get_catalog(), DATA_DIR, q[:60], chi_con_hang, LOW_STOCK),
            "catalog": app.state.catalog_source}


@app.get("/products/{product_id}/image")
def product_image(product_id: str, user: dict = Depends(viewer)):
    path = shop.product_thumbnail(DATA_DIR, product_id)
    if path is None:
        raise HTTPException(404, "Mẫu này chưa có ảnh")
    return FileResponse(path, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=3600"})


@app.post("/orders")
def orders_create(body: OrderIn, request: Request, user: dict = Depends(viewer)):
    """Khách gửi yêu cầu đặt hàng. Giá do nhân viên nhập khi xác nhận, khách không tự đặt giá."""
    ok, retry = ORDER_LIMITER.check(_client_ip(request))
    if not ok:
        raise HTTPException(429, f"Bạn gửi quá nhiều đơn, thử lại sau {retry} giây", headers={"Retry-After": str(retry)})
    try:
        o = _orders().create({"ten": body.ten, "sdt": body.sdt, "dia_chi": body.dia_chi, "ghi_chu": body.ghi_chu},
                             [i.model_dump() for i in body.items], "web", user["username"], _get_catalog())
    except orders.OrderError as e:
        raise _order_http(e)
    return {"ok": True, "don_hang": orders.public_view(o)}


@app.post("/orders/track")
def orders_track(body: TrackIn, request: Request, user: dict = Depends(viewer)):
    key = _client_ip(request)
    try:
        TRACK_THROTTLE.check(key)
    except auth.AuthError as e:
        raise HTTPException(e.status, str(e), headers=e.headers)
    try:
        o = _orders().track(body.id, body.sdt)
    except orders.OrderError as e:
        TRACK_THROTTLE.fail(key)
        raise _order_http(e)
    TRACK_THROTTLE.ok(key)
    return orders.public_view(o)


@app.get("/staff/orders")
def staff_orders(trang_thai: str = "", user: dict = Depends(staff_only)):
    try:
        rows = _orders().list(trang_thai or None)
    except orders.OrderError as e:
        raise _order_http(e)
    allrows = _orders().list(None, limit=100000)
    return {"don_hang": rows, "dem": {s: sum(1 for o in allrows if o["trang_thai"] == s) for s in orders.STATUSES},
            "trang_thai_text": orders.STATUS_TEXT}


@app.post("/staff/orders")
def staff_orders_create(body: CounterOrderIn, user: dict = Depends(staff_only)):
    """Ghi đơn bán tại quầy / qua Zalo: có đơn giá, hoàn thành ngay, để doanh thu đầy đủ."""
    try:
        o = _orders().create({"ten": body.ten, "sdt": body.sdt, "dia_chi": "", "ghi_chu": body.ghi_chu},
                             [i.model_dump() for i in body.items], "quay", user["username"], _get_catalog(),
                             trang_thai="hoan_thanh", phi_ship=body.phi_ship)
    except orders.OrderError as e:
        raise _order_http(e)
    return {"ok": True, "don_hang": o}


@app.post("/staff/orders/{order_id}/price")
def staff_orders_price(order_id: str, body: PriceIn, user: dict = Depends(staff_only)):
    try:
        return {"ok": True, "don_hang": _orders().set_prices(order_id, body.gia, body.phi_ship, user["username"])}
    except orders.OrderError as e:
        raise _order_http(e)


@app.post("/staff/orders/{order_id}/status")
def staff_orders_status(order_id: str, body: StatusIn, user: dict = Depends(staff_only)):
    try:
        return {"ok": True, "don_hang": _orders().set_status(order_id, body.trang_thai, user["username"], body.ghi_chu_noi_bo)}
    except orders.OrderError as e:
        raise _order_http(e)


@app.get("/owner/revenue")
def owner_revenue(days: int = 30, user: dict = Depends(owner_only)):
    return _orders().revenue(days)


# ---------------------------------------------------------------- chủ shop sửa danh mục ngay trên web (tuần 10)
class ProductEditIn(BaseModel):
    ten: str | None = None
    gia: str | None = None
    kich_thuoc: str | None = None
    con_hang: str | None = None
    so_luong: str | int | None = None
    an: bool | None = None
    xoa: bool | None = None


_SYNC_LOCK = threading.Lock()


def _sheet_post(*a, **k):
    return httpx.post(*a, **k)


def _sync_sheet(row: dict):
    """Ghi thay đổi danh mục của chủ shop sang Google Sheet (qua Apps Script). Xếp hàng rồi gửi theo đúng thứ tự;
    lỗi mạng thì giữ trong hàng đợi và gửi lại ở lần sau. Không có webhook thì bỏ qua (Sheet là tuỳ chọn)."""
    if not LOG_WEBHOOK:
        return
    path = DATA_DIR / "log_pending.jsonl"
    with _SYNC_LOCK:
        sheets.enqueue(row, path)
        sheets.flush_pending(LOG_WEBHOOK, LOG_KEY, path, post=_sheet_post)


def _sheet_row(pid: str, deleted: bool = False) -> dict:
    if deleted:
        return {"loai": "san_pham_xoa", "ma_mau": pid}
    edits = catalog_store.load_edits(DATA_DIR)
    info = catalog_store.full_view(app.state.catalog, edits).get(pid, {})
    stock, qty = sheets.stock_info(info, LOW_STOCK)
    ch = {"con": "còn", "sap_het": "sắp hết", "het": "hết"}.get(stock, info.get("con_hang", "")) if qty is not None else info.get("con_hang", "")
    return {"loai": "san_pham", "ma_mau": pid, "ten": info.get("ten", ""), "gia": info.get("gia", ""),
            "kich_thuoc": info.get("kich_thuoc", ""), "con_hang": ch,
            "so_luong": info.get("so_luong", ""),
            "ngung_ban": "x" if pid in catalog_store.hidden_set(app.state.catalog, edits) else ""}


def _edit_http(e: "catalog_store.CatalogEditError"):
    return HTTPException(422, str(e))


@app.get("/owner/products")
def owner_products(user: dict = Depends(owner_only)):
    base = _base_ids()
    edits = catalog_store.load_edits(DATA_DIR)
    cat = catalog_store.full_view(app.state.catalog, edits)
    hid = catalog_store.hidden_set(app.state.catalog, edits)
    out = []
    for pid, info in cat.items():
        e = edits.get(pid, {})
        st, qty = sheets.stock_info(info, LOW_STOCK)
        out.append({"product_id": pid, "ten": info.get("ten") or pid, "gia": info.get("gia", ""),
                    "kich_thuoc": info.get("kich_thuoc", ""), "so_luong": info.get("so_luong", ""),
                    "con_hang": st, "an": pid in hid, "co_anh": shop.find_product_image(DATA_DIR, pid) is not None,
                    "nguon": "web" if e.get("moi") else ("sheet+web" if pid in base and e else "sheet"),
                    "da_sua_tren_web": bool(e) and not e.get("moi")})
    out.sort(key=lambda r: (r["an"], r["ten"].lower()))
    return {"san_pham": out, "nguon_sheet": app.state.catalog_source}


@app.post("/owner/products")
def owner_products_create(body: ProductEditIn, background: BackgroundTasks, user: dict = Depends(owner_only)):
    try:
        pid = catalog_store.create_product(DATA_DIR, body.model_dump(exclude_none=True, exclude={"an", "xoa"}), _base_ids())
    except catalog_store.CatalogEditError as e:
        raise _edit_http(e)
    except OSError:
        raise HTTPException(500, "Không lưu được")
    background.add_task(_sync_sheet, _sheet_row(pid))
    return {"ok": True, "product_id": pid}


@app.post("/owner/products/{product_id}")
def owner_products_update(product_id: str, body: ProductEditIn, background: BackgroundTasks, user: dict = Depends(owner_only)):
    raw = body.model_dump(exclude_none=True)
    if "so_luong" in raw:
        raw["so_luong"] = str(raw["so_luong"])
    known = set(_get_catalog()) | set(catalog_store.load_edits(DATA_DIR))
    try:
        catalog_store.update_product(DATA_DIR, product_id, raw, known)
    except catalog_store.CatalogEditError as e:
        raise _edit_http(e)
    except OSError:
        raise HTTPException(500, "Không lưu được")
    background.add_task(_sync_sheet, _sheet_row(product_id, deleted=bool(raw.get("xoa"))))
    return {"ok": True}


@app.post("/owner/products/{product_id}/reset")
def owner_products_reset(product_id: str, user: dict = Depends(owner_only)):
    return {"ok": catalog_store.reset_product(DATA_DIR, product_id)}


@app.post("/owner/products/{product_id}/image")
async def owner_products_image(product_id: str, file: UploadFile = File(...), user: dict = Depends(owner_only)):
    known = set(_get_catalog()) | set(catalog_store.load_edits(DATA_DIR))
    if product_id not in known or not shop._PID_RE.match(product_id):
        raise HTTPException(404, "Không có mẫu này")
    data = await file.read()
    try:
        image = security.open_safe_image(data)
    except security.SecurityError as e:
        raise HTTPException(e.status, str(e))
    try:
        vector = _get_embedder().embed(image)
        folder = DATA_DIR / "catalog" / product_id
        folder.mkdir(parents=True, exist_ok=True)
        name = f"web_{int(time.time())}.jpg"
        image.convert("RGB").save(folder / name, "JPEG", quality=90)       # lưu lại bằng JPEG mới: bỏ EXIF/metadata của ảnh gốc
        total = catalog_store.add_to_index(DATA_DIR, product_id, vector)
    except catalog_store.CatalogEditError as e:
        raise _edit_http(e)
    except OSError:
        raise HTTPException(500, "Không lưu được ảnh")
    app.state.searcher = None            # nạp lại chỉ mục ở lượt tra tiếp theo
    return {"ok": True, "so_vector": total}


# Tuần 8: phục vụ bản build Flutter web để chạy thử qua 1 URL (đặt cuối để không che các route API)
if WEB_DIR and Path(WEB_DIR).is_dir():
    from fastapi.staticfiles import StaticFiles
    app.mount("/", StaticFiles(directory=WEB_DIR, html=True), name="web")

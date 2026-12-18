"""Tuần 9b – đăng nhập 3 vai trò: khách, nhân viên, chủ shop (thuần Python, test được không cần FastAPI).

- Mật khẩu băm PBKDF2-HMAC-SHA256 (200.000 vòng) kèm muối riêng; KHÔNG lưu mật khẩu gốc.
- Token ký HMAC-SHA256 (tự viết, chỉ dùng thư viện chuẩn): {u: tên, r: vai trò, exp: hết hạn, tv: phiên bản token}.
  Đổi/đặt lại mật khẩu hoặc khoá tài khoản thì token cũ vô hiệu ngay (tv tăng, active=false).
- Chống đoán mật khẩu: sai 5 lần trong 5 phút thì khoá tạm theo (tên đăng nhập + IP).
- Chủ shop được tạo/đồng bộ từ biến môi trường (LOOKMATCH_OWNER_USER / LOOKMATCH_OWNER_PASSWORD), mật khẩu không nằm trong code.
- Khách vào không cần mật khẩu (token vai trò 'khach', chỉ tra cứu và góp ý); đây là xác thực "khách vãng lai", không phải danh tính.
"""
import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import tempfile
import threading
import time
from pathlib import Path

ROLE_KHACH, ROLE_NHAN_VIEN, ROLE_CHU_SHOP = "khach", "nhan_vien", "chu_shop"
ROLES = (ROLE_KHACH, ROLE_NHAN_VIEN, ROLE_CHU_SHOP)
STAFF_ROLES = (ROLE_NHAN_VIEN, ROLE_CHU_SHOP)

ITERATIONS = 200_000
MIN_PASSWORD = 8
MAX_PASSWORD = 128
_USERNAME_RE = re.compile(r"^[a-z0-9_.]{3,32}$")


class AuthError(ValueError):
    """Lỗi xác thực/phân quyền; .status là mã HTTP gợi ý."""

    def __init__(self, message, status=401, headers=None):
        super().__init__(message)
        self.status = status
        self.headers = headers or {}


# ---------------------------------------------------------------- mật khẩu
def hash_password(password: str, salt: bytes | None = None, iterations: int = ITERATIONS) -> str:
    salt = salt if salt is not None else secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return f"pbkdf2${iterations}${salt.hex()}${dk.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        scheme, iters, salt_hex, hash_hex = stored.split("$")
        if scheme != "pbkdf2":
            return False
        dk = hashlib.pbkdf2_hmac("sha256", (password or "").encode("utf-8"), bytes.fromhex(salt_hex), int(iters))
        return hmac.compare_digest(dk.hex(), hash_hex)
    except (ValueError, AttributeError):
        return False


_DUMMY_HASH = hash_password("khong-ai-dung-mat-khau-nay", salt=b"0" * 16)


def check_password_rules(password: str):
    if not isinstance(password, str) or len(password) < MIN_PASSWORD:
        raise AuthError(f"Mật khẩu phải có ít nhất {MIN_PASSWORD} ký tự", 422)
    if len(password) > MAX_PASSWORD:
        raise AuthError(f"Mật khẩu tối đa {MAX_PASSWORD} ký tự", 422)


def check_username_rules(username: str):
    if not _USERNAME_RE.match(username or ""):
        raise AuthError("Tên đăng nhập 3-32 ký tự, chỉ gồm chữ thường không dấu, số, dấu chấm hoặc gạch dưới", 422)


# ---------------------------------------------------------------- token
def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")


def _unb64(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def make_token(secret: str, username: str, role: str, ttl: int, tv: int = 0, now: float | None = None) -> str:
    now = time.time() if now is None else now
    payload = _b64(json.dumps({"u": username, "r": role, "exp": int(now + ttl), "tv": tv},
                              separators=(",", ":")).encode("utf-8"))
    sig = _b64(hmac.new(secret.encode("utf-8"), payload.encode("ascii"), hashlib.sha256).digest())
    return f"{payload}.{sig}"


def read_token(secret: str, token: str, now: float | None = None) -> dict:
    """Trả payload hợp lệ hoặc ném AuthError(401). Kiểm chữ ký trước rồi mới đọc nội dung."""
    now = time.time() if now is None else now
    try:
        payload, sig = (token or "").split(".")
        good = _b64(hmac.new(secret.encode("utf-8"), payload.encode("ascii"), hashlib.sha256).digest())
        if not hmac.compare_digest(sig, good):
            raise AuthError("Phiên đăng nhập không hợp lệ")
        data = json.loads(_unb64(payload))
        if data.get("r") not in ROLES or not isinstance(data.get("exp"), int):
            raise AuthError("Phiên đăng nhập không hợp lệ")
    except AuthError:
        raise
    except (ValueError, TypeError, UnicodeError):
        raise AuthError("Phiên đăng nhập không hợp lệ")
    if data["exp"] < now:
        raise AuthError("Phiên đăng nhập đã hết hạn, hãy đăng nhập lại")
    return data


# ---------------------------------------------------------------- chống đoán mật khẩu
class LoginThrottle:
    """Sai quá max_fails lần trong window giây thì khoá khoá_s giây (theo khoá = tên + IP). Đúng thì xoá bộ đếm."""

    def __init__(self, max_fails=5, window=300, lock=300, clock=time.monotonic, max_keys=10_000):
        self.max_fails, self.window, self.lock, self.clock, self.max_keys = max_fails, window, lock, clock, max_keys
        self._fails = {}      # key -> [thời điểm sai...]
        self._locked = {}     # key -> thời điểm mở khoá

    def check(self, key):
        now = self.clock()
        until = self._locked.get(key)
        if until is not None:
            if now < until:
                raise AuthError(f"Sai quá nhiều lần, thử lại sau {int(until - now) + 1} giây", 429,
                                {"Retry-After": str(int(until - now) + 1)})
            del self._locked[key]
            self._fails.pop(key, None)

    def fail(self, key):
        now = self.clock()
        if len(self._fails) >= self.max_keys:
            self._fails.clear()
            self._locked.clear()
        hits = [t for t in self._fails.get(key, []) if now - t < self.window] + [now]
        self._fails[key] = hits
        if len(hits) >= self.max_fails:
            self._locked[key] = now + self.lock

    def ok(self, key):
        self._fails.pop(key, None)
        self._locked.pop(key, None)


# ---------------------------------------------------------------- kho tài khoản (file JSON)
class UserStore:
    """data/users.json: {tên: {name, role, hash, active, tv, created}}. Ghi nguyên tử (file tạm rồi thay thế)."""

    _lock = threading.Lock()

    def __init__(self, path):
        self.path = Path(path)

    def _load(self) -> dict:
        if not self.path.exists():
            return {}
        try:
            return json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}

    def _save(self, users: dict):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=str(self.path.parent), suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(users, f, ensure_ascii=False, indent=1)
            os.replace(tmp, self.path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)

    def get(self, username):
        u = self._load().get((username or "").strip().lower())
        return {"username": username.strip().lower(), **u} if u else None

    def public_list(self, role=None):
        out = []
        for name, u in sorted(self._load().items()):
            if role and u["role"] != role:
                continue
            out.append({"username": name, "name": u.get("name", name), "role": u["role"],
                        "active": bool(u.get("active", True)), "created": u.get("created", "")})
        return out

    def ensure_owner(self, username, password):
        """Đồng bộ chủ shop theo biến môi trường: chưa có thì tạo; mật khẩu .env đổi thì cập nhật và vô hiệu token cũ.
        Chỉ có đúng MỘT tài khoản chủ shop (tên theo .env). Trả 'created' | 'updated' | 'unchanged' | 'skipped'."""
        username = (username or "").strip().lower()
        if not username or not password or len(password) < MIN_PASSWORD or not _USERNAME_RE.match(username):
            return "skipped"
        with self._lock:
            users = self._load()
            for n in [n for n, u in users.items() if u["role"] == ROLE_CHU_SHOP and n != username]:
                del users[n]                                    # đổi tên chủ shop trong .env: bỏ tài khoản cũ
            cur = users.get(username)
            if cur and cur["role"] == ROLE_CHU_SHOP:
                if verify_password(password, cur["hash"]) and cur.get("active", True):
                    self._save(users)
                    return "unchanged"
                cur.update(hash=hash_password(password), active=True, tv=int(cur.get("tv", 0)) + 1)
                self._save(users)
                return "updated"
            if cur:                                             # trùng tên với một nhân viên: chủ shop ghi đè
                pass
            users[username] = {"name": "Chủ shop", "role": ROLE_CHU_SHOP, "hash": hash_password(password),
                               "active": True, "tv": 0, "created": time.strftime("%Y-%m-%dT%H:%M:%S")}
            self._save(users)
            return "created"

    def create_staff(self, username, password, name):
        username = (username or "").strip().lower()
        check_username_rules(username)
        check_password_rules(password)
        name = " ".join(str(name or "").split())[:60] or username
        with self._lock:
            users = self._load()
            if username in users:
                raise AuthError("Tên đăng nhập đã tồn tại", 409)
            users[username] = {"name": name, "role": ROLE_NHAN_VIEN, "hash": hash_password(password),
                               "active": True, "tv": 0, "created": time.strftime("%Y-%m-%dT%H:%M:%S")}
            self._save(users)
        return username

    def authenticate(self, username, password):
        """Trả dict tài khoản nếu đúng và đang hoạt động; luôn tốn thời gian băm để không lộ tên có tồn tại hay không."""
        u = self.get(username)
        stored = u["hash"] if u else _DUMMY_HASH
        good = verify_password(password or "", stored)
        if not u or not good or not u.get("active", True):
            return None
        return u

    def set_active(self, username, active: bool):
        with self._lock:
            users = self._load()
            u = users.get((username or "").strip().lower())
            if not u or u["role"] != ROLE_NHAN_VIEN:
                raise AuthError("Không tìm thấy nhân viên này", 404)
            u["active"] = bool(active)
            u["tv"] = int(u.get("tv", 0)) + 1
            self._save(users)

    def set_password(self, username, password, role_required=ROLE_NHAN_VIEN):
        check_password_rules(password)
        with self._lock:
            users = self._load()
            u = users.get((username or "").strip().lower())
            if not u or (role_required and u["role"] != role_required):
                raise AuthError("Không tìm thấy tài khoản", 404)
            u["hash"] = hash_password(password)
            u["tv"] = int(u.get("tv", 0)) + 1
            self._save(users)
        return int(u["tv"])


def load_or_create_secret(env_value, path) -> str:
    """Khoá ký token: ưu tiên biến môi trường; không có thì sinh ngẫu nhiên và lưu để khởi động lại không đăng xuất mọi người."""
    if env_value and len(env_value) >= 16:
        return env_value
    p = Path(path)
    try:
        if p.exists():
            s = p.read_text(encoding="utf-8").strip()
            if len(s) >= 32:
                return s
        p.parent.mkdir(parents=True, exist_ok=True)
        s = secrets.token_hex(32)
        p.write_text(s, encoding="utf-8")
        try:
            p.chmod(0o600)
        except OSError:
            pass
        return s
    except OSError:
        return secrets.token_hex(32)     # không ghi được đĩa: khoá tạm trong RAM

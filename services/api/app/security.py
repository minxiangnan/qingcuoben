"""密码、令牌、权限依赖。"""
import hashlib
import hmac
import time
from collections import defaultdict, deque
from datetime import timedelta

import bcrypt
import jwt
from fastapi import Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.ext.asyncio import AsyncSession

from .config import get_settings
from .db import get_session, now
from .models import ROLE_ADMIN, AuditLog, Child, User

_bearer = HTTPBearer(auto_error=False)


def hash_password(raw: str) -> str:
    return bcrypt.hashpw(raw.encode(), bcrypt.gensalt(rounds=12)).decode()


def verify_password(raw: str, hashed: str) -> bool:
    try:
        return bcrypt.checkpw(raw.encode(), hashed.encode())
    except ValueError:
        return False


def create_token(user: User) -> str:
    s = get_settings()
    payload = {
        "sub": str(user.id),
        "role": user.role,
        "ver": user.token_version,
        "exp": int((now() + timedelta(days=s.jwt_expire_days)).timestamp()),
    }
    return jwt.encode(payload, s.jwt_secret, algorithm="HS256")


async def user_from_token(token: str, session: AsyncSession) -> User | None:
    try:
        data = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
    except jwt.PyJWTError:
        return None
    user = await session.get(User, int(data["sub"]))
    if not user or not user.is_active or user.token_version != data.get("ver", 0):
        return None
    return user


async def current_user(
    cred: HTTPAuthorizationCredentials | None = Depends(_bearer),
    session: AsyncSession = Depends(get_session),
) -> User:
    if not cred:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "请先登录")
    user = await user_from_token(cred.credentials, session)
    if not user:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "登录已失效,请重新登录")
    return user


async def admin_user(user: User = Depends(current_user)) -> User:
    if user.role != ROLE_ADMIN:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "需要管理员权限")
    return user


async def load_child(child_id: int, user: User, session: AsyncSession) -> Child:
    """取孩子并校验归属:家长只能访问本家庭,管理员可访问全部。"""
    child = await session.get(Child, child_id)
    if not child:
        raise HTTPException(404, "孩子不存在")
    if user.role != ROLE_ADMIN and child.family_id != user.family_id:
        raise HTTPException(403, "无权访问")
    return child


# ---- 文件签名 URL(图片走 API 代理,平板/网页无需直连对象存储) ----
def sign_key(key: str, exp: int) -> str:
    msg = f"{key}:{exp}".encode()
    return hmac.new(get_settings().file_sign_secret.encode(), msg, hashlib.sha256).hexdigest()[:32]


def file_url(key: str) -> str:
    if not key:
        return ""
    ttl = get_settings().file_url_ttl_seconds
    # 按天对齐过期时间,让同一张图的 URL 在一天内稳定,端侧缓存可以命中
    exp = (int(time.time()) // 86400 + 1) * 86400 + ttl
    return f"/api/files/{key}?e={exp}&s={sign_key(key, exp)}"


def verify_file_sig(key: str, exp: int, sig: str) -> bool:
    return exp > time.time() and hmac.compare_digest(sign_key(key, exp), sig)


# ---- 简单登录限流(单进程内存;多实例时换 Redis) ----
_attempts: dict[str, deque] = defaultdict(deque)


def check_login_rate(key: str, limit: int = 10, window: int = 300) -> None:
    q = _attempts[key]
    t = time.time()
    while q and q[0] < t - window:
        q.popleft()
    if len(q) >= limit:
        raise HTTPException(429, "尝试次数太多,请 5 分钟后再试")
    q.append(t)


def client_ip(request: Request) -> str:
    fwd = request.headers.get("x-forwarded-for")
    return (fwd.split(",")[0].strip() if fwd else (request.client.host if request.client else ""))


async def audit(session: AsyncSession, user: User | None, action: str, target: str = "", detail: str = "", ip: str = ""):
    session.add(
        AuditLog(
            user_id=user.id if user else None,
            username=user.username if user else "",
            action=action,
            target=target,
            detail=detail[:2000],
            ip=ip,
        )
    )

"""登录、注册、家庭与孩子档案、家长 PIN。"""
import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..db import get_session, now
from ..jobs import wake
from ..logic import child_out, queue_clarify, user_out
from ..models import GRADES, M_REMOVED, ROLE_ADMIN, ROLE_PARENT, Child, Family, Mistake, Question, User
from ..security import (
    audit,
    check_login_rate,
    client_ip,
    create_token,
    current_user,
    hash_password,
    verify_password,
)

router = APIRouter(prefix="/api", tags=["auth"])

USERNAME_RE = re.compile(r"^[A-Za-z0-9_.@\-]{3,32}$")


class LoginIn(BaseModel):
    username: str
    password: str


class RegisterIn(BaseModel):
    username: str
    password: str = Field(min_length=6, max_length=64)
    displayName: str = Field(default="家长", max_length=16)
    childName: str = Field(min_length=1, max_length=16)
    grade: str = "三年级"


async def session_payload(session: AsyncSession, user: User) -> dict:
    family = await session.get(Family, user.family_id) if user.family_id else None
    children = []
    if family:
        children = (
            (await session.execute(select(Child).where(Child.family_id == family.id, Child.is_active.is_(True)).order_by(Child.id)))
            .scalars()
            .all()
        )
    return {
        "user": user_out(user),
        "family": family_out(family) if family else None,
        "children": [child_out(c) for c in children],
        "grades": GRADES,
    }


def family_out(f: Family) -> dict:
    return {"id": f.id, "name": f.name, "hasPin": bool(f.parent_pin_hash), "printWithAnswers": f.print_with_answers}


def validate_username(u: str) -> str:
    u = u.strip()
    if not USERNAME_RE.match(u):
        raise HTTPException(422, "账号需为 3~32 位字母、数字或 _ . @ -")
    return u


@router.post("/auth/login")
async def login(body: LoginIn, request: Request, session: AsyncSession = Depends(get_session)):
    username = body.username.strip()
    if not username:
        raise HTTPException(422, "请输入账号")
    if len(body.password) < 6:
        raise HTTPException(422, "密码至少 6 位")
    check_login_rate(f"{client_ip(request)}:{username}")
    user = (await session.execute(select(User).where(User.username == username))).scalar_one_or_none()
    if not user or not verify_password(body.password, user.password_hash):
        raise HTTPException(401, "账号或密码不对")
    if not user.is_active:
        raise HTTPException(403, "账号已停用,请联系管理员")
    user.last_login_at = now()
    await audit(session, user, "login", ip=client_ip(request))
    await session.commit()
    return {"token": create_token(user), **(await session_payload(session, user))}


@router.post("/auth/register")
async def register(body: RegisterIn, request: Request, session: AsyncSession = Depends(get_session)):
    username = validate_username(body.username)
    check_login_rate(f"reg:{client_ip(request)}", limit=20, window=3600)
    if body.grade not in GRADES:
        raise HTTPException(422, "年级不正确")
    exists = (await session.execute(select(func.count()).select_from(User).where(User.username == username))).scalar()
    if exists:
        raise HTTPException(409, "这个账号已经被注册了")
    fam = Family(name=f"{body.childName.strip()}的家")
    session.add(fam)
    await session.flush()
    user = User(
        username=username,
        password_hash=hash_password(body.password),
        role=ROLE_PARENT,
        display_name=body.displayName.strip() or "家长",
        family_id=fam.id,
        last_login_at=now(),
    )
    session.add(user)
    session.add(Child(family_id=fam.id, name=body.childName.strip(), grade=body.grade))
    await session.flush()
    await audit(session, user, "register", target=f"family:{fam.id}", ip=client_ip(request))
    await session.commit()
    return {"token": create_token(user), **(await session_payload(session, user))}


@router.get("/auth/me")
async def me(user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    return await session_payload(session, user)


class PasswordIn(BaseModel):
    oldPassword: str
    newPassword: str = Field(min_length=6, max_length=64)


@router.post("/auth/password")
async def change_password(body: PasswordIn, request: Request, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    if not verify_password(body.oldPassword, user.password_hash):
        raise HTTPException(400, "原密码不对")
    user.password_hash = hash_password(body.newPassword)
    user.token_version += 1
    await audit(session, user, "change_password", ip=client_ip(request))
    await session.commit()
    return {"token": create_token(user)}


# ---------------- 家庭 ----------------
def _family_id(user: User) -> int:
    if not user.family_id:
        raise HTTPException(400, "当前账号没有关联家庭")
    return user.family_id


@router.get("/family")
async def get_family(user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    fam = await session.get(Family, _family_id(user))
    members = (await session.execute(select(User).where(User.family_id == fam.id).order_by(User.id))).scalars().all()
    children = (await session.execute(select(Child).where(Child.family_id == fam.id).order_by(Child.id))).scalars().all()
    return {"family": family_out(fam), "members": [user_out(m) for m in members], "children": [child_out(c) for c in children]}


class FamilyPatch(BaseModel):
    name: str | None = Field(default=None, max_length=32)
    printWithAnswers: bool | None = None


@router.patch("/family")
async def patch_family(body: FamilyPatch, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    fam = await session.get(Family, _family_id(user))
    if body.name is not None:
        fam.name = body.name.strip()
    if body.printWithAnswers is not None:
        fam.print_with_answers = body.printWithAnswers
    await session.commit()
    return family_out(fam)


class PinIn(BaseModel):
    password: str
    pin: str = Field(default="", max_length=8)


@router.put("/family/pin")
async def set_pin(body: PinIn, request: Request, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """设置/清除家长 PIN(需验证家长密码)。pin 为空表示清除。"""
    if not verify_password(body.password, user.password_hash):
        raise HTTPException(400, "家长密码不对")
    if body.pin and not re.fullmatch(r"\d{4,6}", body.pin):
        raise HTTPException(422, "PIN 为 4~6 位数字")
    fam = await session.get(Family, _family_id(user))
    fam.parent_pin_hash = hash_password(body.pin) if body.pin else None
    await audit(session, user, "set_pin" if body.pin else "clear_pin", ip=client_ip(request))
    await session.commit()
    return family_out(fam)


class VerifyPinIn(BaseModel):
    pin: str


@router.post("/family/verify-pin")
async def verify_pin(body: VerifyPinIn, request: Request, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    check_login_rate(f"pin:{user.id}", limit=8, window=300)
    fam = await session.get(Family, _family_id(user))
    if not fam.parent_pin_hash:
        return {"ok": True}
    if not verify_password(body.pin, fam.parent_pin_hash):
        raise HTTPException(400, "PIN 不对")
    return {"ok": True}


class MemberIn(BaseModel):
    username: str
    password: str = Field(min_length=6, max_length=64)
    displayName: str = Field(default="家长", max_length=16)


@router.post("/family/members")
async def add_member(body: MemberIn, request: Request, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    fid = _family_id(user)
    username = validate_username(body.username)
    if (await session.execute(select(User).where(User.username == username))).scalar_one_or_none():
        raise HTTPException(409, "这个账号已经被注册了")
    m = User(username=username, password_hash=hash_password(body.password), role=ROLE_PARENT, display_name=body.displayName, family_id=fid)
    session.add(m)
    await session.flush()
    await audit(session, user, "add_member", target=f"user:{m.id}", ip=client_ip(request))
    await session.commit()
    return user_out(m)


# ---------------- 孩子档案 ----------------
class ChildIn(BaseModel):
    name: str = Field(min_length=1, max_length=16)
    grade: str = "三年级"


class ChildPatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=16)
    grade: str | None = None
    isActive: bool | None = None


@router.post("/children")
async def add_child(body: ChildIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    if body.grade not in GRADES:
        raise HTTPException(422, "年级不正确")
    c = Child(family_id=_family_id(user), name=body.name.strip(), grade=body.grade)
    session.add(c)
    await session.commit()
    return child_out(c)


class PrefsIn(BaseModel):
    camZoom: float | None = Field(default=None, ge=1, le=10)
    camMode: Literal["full", "frame"] | None = None
    autoZoom: bool | None = None  # 批改详情里点题目时,照片自动放大到这道题
    aiFigure: bool | None = None  # 题图 AI 清晰版:生图模型把错题里的题图画清楚(核对和原图一致才用)


@router.patch("/children/{child_id}/prefs")
async def patch_prefs(child_id: int, body: PrefsIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """端上的使用偏好存在服务端,换设备、重装都还在。只改传了的项。"""
    c = await session.get(Child, child_id)
    if not c or (user.role != ROLE_ADMIN and c.family_id != user.family_id):
        raise HTTPException(404, "孩子不存在")
    c.prefs = {**(c.prefs or {}), **body.model_dump(exclude_none=True)}
    queued = 0
    if body.aiFigure:  # 刚打开:错题集里已有的题图也补做清晰版
        rows = (
            await session.execute(
                select(Question).join(Mistake, Mistake.question_id == Question.id).where(Mistake.child_id == c.id, Mistake.state != M_REMOVED, Question.figure_key != "")
            )
        ).scalars().all()
        for q in rows:
            queued += await queue_clarify(session, q, c)
    await session.commit()
    if queued:
        wake()
    return child_out(c)


@router.patch("/children/{child_id}")
async def patch_child(child_id: int, body: ChildPatch, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    c = await session.get(Child, child_id)
    if not c or (user.role != ROLE_ADMIN and c.family_id != user.family_id):
        raise HTTPException(404, "孩子不存在")
    if body.name is not None:
        c.name = body.name.strip()
    if body.grade is not None:
        if body.grade not in GRADES:
            raise HTTPException(422, "年级不正确")
        c.grade = body.grade
    if body.isActive is not None:
        c.is_active = body.isActive
    await session.commit()
    return child_out(c)

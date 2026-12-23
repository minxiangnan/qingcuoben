"""平台管理后台接口(仅管理员)。"""
from datetime import date, timedelta

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import AnyHttpUrl, BaseModel, Field, SecretStr
from sqlalchemy import Date, cast, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from .. import llm_settings, schoolcal, storage
from ..db import get_session, now
from ..jobs import wake
from ..logic import child_out, homework_out, mistake_out, originals_for, paper_out, release_superseded, user_out
from ..models import (
    GRADES,
    M_MASTERED,
    M_PRACTICING,
    M_TODO,
    ROLE_ADMIN,
    ROLE_PARENT,
    STAGE_FAIL,
    AiCall,
    AuditLog,
    Child,
    Family,
    Homework,
    Job,
    Mistake,
    Paper,
    Question,
    Todo,
    User,
)
from ..realtime import hub
from ..security import admin_user, audit, client_ip, hash_password
from .auth import family_out, validate_username

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(admin_user)])


def page_args(page: int, size: int) -> tuple[int, int]:
    page = max(1, page)
    size = max(1, min(100, size))
    return (page - 1) * size, size


async def paged(session: AsyncSession, stmt, page: int, size: int):
    total = (await session.execute(select(func.count()).select_from(stmt.order_by(None).subquery()))).scalar()
    off, lim = page_args(page, size)
    rows = (await session.execute(stmt.offset(off).limit(lim))).all()
    return rows, total


# ---------------- 总览 ----------------
@router.get("/overview")
async def overview(session: AsyncSession = Depends(get_session)):
    today = now().date()
    since = today - timedelta(days=13)

    async def scalar(stmt):
        return (await session.execute(stmt)).scalar() or 0

    q_rows = (
        await session.execute(
            select(Question.status, func.count())
            .join(Homework, Homework.id == Question.homework_id)
            .where(Homework.day == today, Homework.kind == "homework")
            .group_by(Question.status)
        )
    ).all()
    qc = dict(q_rows)
    trend_hw = dict(
        (await session.execute(select(Homework.day, func.count()).where(Homework.day >= since).group_by(Homework.day))).all()
    )
    trend_q = {
        (d, s): n
        for d, s, n in (
            await session.execute(
                select(Homework.day, Question.status, func.count())
                .join(Homework, Homework.id == Question.homework_id)
                .where(Homework.day >= since)
                .group_by(Homework.day, Question.status)
            )
        ).all()
    }
    trend_ai = dict(
        (
            await session.execute(
                select(cast(AiCall.created_at, Date), func.count()).where(AiCall.created_at >= since).group_by(cast(AiCall.created_at, Date))
            )
        ).all()
    )
    trend = []
    for i in range(14):
        d = since + timedelta(days=i)
        ok, bad = trend_q.get((d, "ok"), 0), trend_q.get((d, "bad"), 0)
        trend.append(
            {
                "day": d,
                "pages": trend_hw.get(d, 0),
                "questions": ok + bad,
                "accuracy": round(ok * 100 / (ok + bad)) if ok + bad else None,
                "aiCalls": trend_ai.get(d, 0),
            }
        )
    ai_today = (
        await session.execute(
            select(
                func.count(),
                func.sum(func.if_(AiCall.ok, 0, 1)),
                func.avg(AiCall.latency_ms),
                func.sum(AiCall.prompt_tokens),
                func.sum(AiCall.completion_tokens),
            ).where(AiCall.created_at >= today)
        )
    ).one()
    overridden = await scalar(
        select(func.count()).select_from(Question).join(Homework, Homework.id == Question.homework_id).where(Homework.day >= since, Question.overridden.is_(True))
    )
    total_q = sum(v for (d, s), v in trend_q.items() if s in ("ok", "bad"))
    return {
        "families": await scalar(select(func.count()).select_from(Family)),
        "parents": await scalar(select(func.count()).select_from(User).where(User.role == ROLE_PARENT)),
        "admins": await scalar(select(func.count()).select_from(User).where(User.role == ROLE_ADMIN)),
        "children": await scalar(select(func.count()).select_from(Child)),
        "activeToday": await scalar(select(func.count(func.distinct(Homework.child_id))).where(Homework.day == today)),
        "pagesToday": await scalar(select(func.count()).select_from(Homework).where(Homework.day == today)),
        "failedToday": await scalar(select(func.count()).select_from(Homework).where(Homework.day == today, Homework.stage == STAGE_FAIL)),
        "questionsToday": {k: qc.get(k, 0) for k in ("ok", "bad", "doubt", "skip")},
        "mistakes": {
            s: await scalar(select(func.count()).select_from(Mistake).where(Mistake.state == s)) for s in (M_TODO, M_PRACTICING, M_MASTERED)
        },
        "papers": await scalar(select(func.count()).select_from(Paper)),
        "jobs": dict((await session.execute(select(Job.status, func.count()).group_by(Job.status))).all()),
        "aiToday": {
            "calls": ai_today[0] or 0,
            "failed": int(ai_today[1] or 0),
            "avgLatencyMs": int(ai_today[2] or 0),
            "promptTokens": int(ai_today[3] or 0),
            "completionTokens": int(ai_today[4] or 0),
        },
        "overrideRate14d": round(overridden * 100 / total_q, 1) if total_q else None,
        "trend": trend,
        "wsConnections": hub.count(),
        "storageOk": await storage.ping(),
        "holidayDataUntil": schoolcal.data_until(),
    }


# ---------------- 账号 ----------------
@router.get("/users")
async def users(q: str = "", role: str = "", page: int = 1, size: int = 20, session: AsyncSession = Depends(get_session)):
    stmt = select(User, Family).outerjoin(Family, Family.id == User.family_id)
    if q:
        like = f"%{q}%"
        stmt = stmt.where(or_(User.username.like(like), User.display_name.like(like), User.phone.like(like), Family.name.like(like)))
    if role:
        stmt = stmt.where(User.role == role)
    rows, total = await paged(session, stmt.order_by(User.id.desc()), page, size)
    return {
        "items": [{**user_out(u), "familyName": f.name if f else ""} for u, f in rows],
        "total": total,
        "page": page,
        "size": size,
    }


class UserCreate(BaseModel):
    username: str
    password: str = Field(min_length=6, max_length=64)
    role: str = ROLE_PARENT
    displayName: str = Field(default="家长", max_length=16)
    phone: str = Field(default="", max_length=32)
    familyId: int | None = None  # 家长:加入已有家庭;为空则新建家庭
    childName: str = Field(default="", max_length=16)
    grade: str = "三年级"


@router.post("/users")
async def create_user(body: UserCreate, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    username = validate_username(body.username)
    if (await session.execute(select(User).where(User.username == username))).scalar_one_or_none():
        raise HTTPException(409, "账号已存在")
    if body.role not in (ROLE_ADMIN, ROLE_PARENT):
        raise HTTPException(422, "角色不正确")
    family_id = None
    if body.role == ROLE_PARENT:
        if body.familyId:
            if not await session.get(Family, body.familyId):
                raise HTTPException(404, "家庭不存在")
            family_id = body.familyId
        else:
            if not body.childName.strip():
                raise HTTPException(422, "新建家庭需要填写孩子昵称")
            if body.grade not in GRADES:
                raise HTTPException(422, "年级不正确")
            fam = Family(name=f"{body.childName.strip()}的家")
            session.add(fam)
            await session.flush()
            session.add(Child(family_id=fam.id, name=body.childName.strip(), grade=body.grade))
            family_id = fam.id
    u = User(
        username=username,
        password_hash=hash_password(body.password),
        role=body.role,
        display_name=body.displayName,
        phone=body.phone,
        family_id=family_id,
    )
    session.add(u)
    await session.flush()
    await audit(session, admin, "admin_create_user", f"user:{u.id}", f"role={u.role}", client_ip(request))
    await session.commit()
    return user_out(u)


class UserPatch(BaseModel):
    displayName: str | None = Field(default=None, max_length=16)
    phone: str | None = Field(default=None, max_length=32)
    isActive: bool | None = None
    role: str | None = None


@router.patch("/users/{uid}")
async def patch_user(uid: int, body: UserPatch, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    u = await session.get(User, uid)
    if not u:
        raise HTTPException(404, "账号不存在")
    if uid == admin.id and (body.isActive is False or (body.role and body.role != ROLE_ADMIN)):
        raise HTTPException(422, "不能停用或降级自己")
    changes = body.model_dump(exclude_none=True)
    if body.displayName is not None:
        u.display_name = body.displayName
    if body.phone is not None:
        u.phone = body.phone
    if body.isActive is not None:
        u.is_active = body.isActive
        if not body.isActive:
            u.token_version += 1  # 立即踢下线
    if body.role is not None:
        if body.role not in (ROLE_ADMIN, ROLE_PARENT):
            raise HTTPException(422, "角色不正确")
        u.role = body.role
        u.token_version += 1
    await audit(session, admin, "admin_update_user", f"user:{uid}", str(changes), client_ip(request))
    await session.commit()
    return user_out(u)


class ResetPwd(BaseModel):
    password: str = Field(min_length=6, max_length=64)


@router.post("/users/{uid}/reset-password")
async def reset_password(uid: int, body: ResetPwd, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    u = await session.get(User, uid)
    if not u:
        raise HTTPException(404, "账号不存在")
    u.password_hash = hash_password(body.password)
    u.token_version += 1
    await audit(session, admin, "admin_reset_password", f"user:{uid}", "", client_ip(request))
    await session.commit()
    return {"ok": True}


# ---------------- 家庭与孩子 ----------------
@router.get("/families")
async def families(q: str = "", page: int = 1, size: int = 20, session: AsyncSession = Depends(get_session)):
    stmt = select(Family)
    if q:
        like = f"%{q}%"
        sub_u = select(User.family_id).where(or_(User.username.like(like), User.display_name.like(like)))
        sub_c = select(Child.family_id).where(Child.name.like(like))
        stmt = stmt.where(or_(Family.name.like(like), Family.id.in_(sub_u), Family.id.in_(sub_c)))
    rows, total = await paged(session, stmt.order_by(Family.id.desc()), page, size)
    fams = [r[0] for r in rows]
    ids = [f.id for f in fams]
    members = (await session.execute(select(User).where(User.family_id.in_(ids)))).scalars().all() if ids else []
    kids = (await session.execute(select(Child).where(Child.family_id.in_(ids)))).scalars().all() if ids else []
    kid_ids = [k.id for k in kids]
    hw_cnt = dict((await session.execute(select(Homework.child_id, func.count()).where(Homework.child_id.in_(kid_ids)).group_by(Homework.child_id))).all()) if kid_ids else {}
    last = dict((await session.execute(select(Homework.child_id, func.max(Homework.created_at)).where(Homework.child_id.in_(kid_ids)).group_by(Homework.child_id))).all()) if kid_ids else {}
    out = []
    for f in fams:
        out.append(
            {
                **family_out(f),
                "note": f.note,
                "createdAt": f.created_at,
                "members": [user_out(u) for u in members if u.family_id == f.id],
                "children": [{**child_out(c), "pages": hw_cnt.get(c.id, 0), "lastActiveAt": last.get(c.id)} for c in kids if c.family_id == f.id],
            }
        )
    return {"items": out, "total": total, "page": page, "size": size}


class FamilyAdminPatch(BaseModel):
    name: str | None = Field(default=None, max_length=32)
    note: str | None = Field(default=None, max_length=255)
    clearPin: bool = False


@router.patch("/families/{fid}")
async def patch_family(fid: int, body: FamilyAdminPatch, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    f = await session.get(Family, fid)
    if not f:
        raise HTTPException(404, "家庭不存在")
    if body.name is not None:
        f.name = body.name
    if body.note is not None:
        f.note = body.note
    if body.clearPin:
        f.parent_pin_hash = None
    await audit(session, admin, "admin_update_family", f"family:{fid}", body.model_dump_json(), client_ip(request))
    await session.commit()
    return family_out(f)


class AdminChildIn(BaseModel):
    name: str = Field(min_length=1, max_length=16)
    grade: str = "三年级"


@router.post("/families/{fid}/children")
async def add_child(fid: int, body: AdminChildIn, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    if not await session.get(Family, fid):
        raise HTTPException(404, "家庭不存在")
    if body.grade not in GRADES:
        raise HTTPException(422, "年级不正确")
    c = Child(family_id=fid, name=body.name.strip(), grade=body.grade)
    session.add(c)
    await session.flush()
    await audit(session, admin, "admin_add_child", f"child:{c.id}", "", client_ip(request))
    await session.commit()
    return child_out(c)


@router.get("/children")
async def children(q: str = "", page: int = 1, size: int = 50, session: AsyncSession = Depends(get_session)):
    stmt = select(Child, Family).join(Family, Family.id == Child.family_id)
    if q:
        stmt = stmt.where(or_(Child.name.like(f"%{q}%"), Family.name.like(f"%{q}%")))
    rows, total = await paged(session, stmt.order_by(Child.id.desc()), page, size)
    return {"items": [{**child_out(c), "familyName": f.name} for c, f in rows], "total": total, "page": page, "size": size}


@router.get("/children/{cid}/summary")
async def child_summary(cid: int, session: AsyncSession = Depends(get_session)):
    c = await session.get(Child, cid)
    if not c:
        raise HTTPException(404, "孩子不存在")
    f = await session.get(Family, c.family_id)
    qs = dict(
        (
            await session.execute(
                select(Question.status, func.count()).join(Homework, Homework.id == Question.homework_id).where(Homework.child_id == cid).group_by(Question.status)
            )
        ).all()
    )
    ms = dict((await session.execute(select(Mistake.state, func.count()).where(Mistake.child_id == cid).group_by(Mistake.state))).all())
    by_subject = (
        await session.execute(select(Mistake.subject, func.count()).where(Mistake.child_id == cid, Mistake.state == M_TODO).group_by(Mistake.subject))
    ).all()
    by_cause = (
        await session.execute(select(Mistake.cause_type, func.count()).where(Mistake.child_id == cid, Mistake.state != "removed").group_by(Mistake.cause_type))
    ).all()
    todo_days = (await session.execute(select(func.count(func.distinct(Todo.day))).where(Todo.child_id == cid))).scalar()
    ok, bad = qs.get("ok", 0), qs.get("bad", 0)
    return {
        "child": child_out(c),
        "family": family_out(f),
        "pages": (await session.execute(select(func.count()).select_from(Homework).where(Homework.child_id == cid))).scalar(),
        "questions": qs,
        "accuracy": round(ok * 100 / (ok + bad)) if ok + bad else None,
        "mistakes": ms,
        "todoBySubject": [{"subject": s, "count": n} for s, n in by_subject],
        "byCause": [{"causeType": s or "未分类", "count": n} for s, n in by_cause],
        "papers": (await session.execute(select(func.count()).select_from(Paper).where(Paper.child_id == cid))).scalar(),
        "todoDays": todo_days,
    }


# ---------------- 业务数据 ----------------
@router.get("/homeworks")
async def homeworks(
    childId: int | None = None,
    day: date | None = None,
    stage: str = "",
    kind: str = "",
    page: int = 1,
    size: int = 20,
    session: AsyncSession = Depends(get_session),
):
    stmt = select(Homework, Child).join(Child, Child.id == Homework.child_id).options(selectinload(Homework.questions))
    if childId:
        stmt = stmt.where(Homework.child_id == childId)
    if day:
        stmt = stmt.where(Homework.day == day)
    if stage:
        stmt = stmt.where(Homework.stage == stage)
    if kind:
        stmt = stmt.where(Homework.kind == kind)
    rows, total = await paged(session, stmt.order_by(Homework.id.desc()), page, size)
    return {
        "items": [{**homework_out(h, True), "childName": c.name, "familyId": c.family_id} for h, c in rows],
        "total": total,
        "page": page,
        "size": size,
    }


@router.delete("/homeworks/{hw_id}")
async def delete_homework(hw_id: int, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    hw = (await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.id == hw_id))).scalar_one_or_none()
    if not hw:
        raise HTTPException(404, "记录不存在")
    qids = [q.id for q in hw.questions]
    keys = [k for k in (hw.original_key, hw.image_key, hw.thumb_key) if k] + [k for q in hw.questions for k in (q.crop_key, q.figure_key, q.figure_ai_key) if k]
    if qids:
        for m in (await session.execute(select(Mistake).where(Mistake.question_id.in_(qids)))).scalars().all():
            await session.delete(m)
    await session.delete(hw)
    await release_superseded(session, hw_id)
    await audit(session, admin, "admin_delete_homework", f"homework:{hw_id}", "", client_ip(request))
    await session.commit()
    await storage.delete_keys(keys)  # 图片文件也删掉
    return {"ok": True}


@router.get("/mistakes")
async def mistakes(childId: int | None = None, state: str = "", subject: str = "", page: int = 1, size: int = 20, session: AsyncSession = Depends(get_session)):
    stmt = (
        select(Mistake, Question, Homework, Child)
        .join(Question, Question.id == Mistake.question_id)
        .join(Homework, Homework.id == Question.homework_id)
        .join(Child, Child.id == Mistake.child_id)
    )
    if childId:
        stmt = stmt.where(Mistake.child_id == childId)
    if state:
        stmt = stmt.where(Mistake.state == state)
    if subject:
        stmt = stmt.where(Mistake.subject == subject)
    rows, total = await paged(session, stmt.order_by(Mistake.id.desc()), page, size)
    return {"items": [{**mistake_out(m, q, h), "childName": c.name} for m, q, h, c in rows], "total": total, "page": page, "size": size}


@router.get("/papers")
async def papers(childId: int | None = None, status: str = "", page: int = 1, size: int = 20, session: AsyncSession = Depends(get_session)):
    stmt = select(Paper, Child).join(Child, Child.id == Paper.child_id)
    if childId:
        stmt = stmt.where(Paper.child_id == childId)
    if status:
        stmt = stmt.where(Paper.status == status)
    rows, total = await paged(session, stmt.order_by(Paper.created_at.desc()), page, size)
    origs = await originals_for(session, [p for p, _ in rows])
    return {"items": [{**paper_out(p, origs), "childName": c.name} for p, c in rows], "total": total, "page": page, "size": size}


# ---------------- 运维 ----------------
@router.get("/jobs")
async def jobs(status: str = "", kind: str = "", page: int = 1, size: int = 30, session: AsyncSession = Depends(get_session)):
    stmt = select(Job)
    if status:
        stmt = stmt.where(Job.status == status)
    if kind:
        stmt = stmt.where(Job.kind == kind)
    rows, total = await paged(session, stmt.order_by(Job.id.desc()), page, size)
    return {
        "items": [
            {
                "id": j.id,
                "kind": j.kind,
                "ref": j.ref,
                "status": j.status,
                "attempts": j.attempts,
                "error": j.error,
                "createdAt": j.created_at,
                "runAfter": j.run_after,
                "finishedAt": j.finished_at,
            }
            for (j,) in rows
        ],
        "total": total,
        "page": page,
        "size": size,
    }


@router.post("/jobs/{jid}/retry")
async def retry_job(jid: int, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    j = await session.get(Job, jid)
    if not j:
        raise HTTPException(404, "任务不存在")
    if j.status != "failed":
        raise HTTPException(422, "只能重试失败的任务")
    j.status, j.attempts, j.run_after, j.error = "queued", 0, now(), ""
    if j.kind == "grade_homework":
        hw = await session.get(Homework, int(j.ref))
        if hw:
            hw.stage, hw.error, hw.unreadable = "grade", "", False
    await audit(session, admin, "admin_retry_job", f"job:{jid}", j.kind, client_ip(request))
    await session.commit()
    wake()
    return {"ok": True}


@router.get("/ai-calls")
async def ai_calls(kind: str = "", ok: bool | None = None, page: int = 1, size: int = 30, session: AsyncSession = Depends(get_session)):
    stmt = select(AiCall)
    if kind:
        stmt = stmt.where(AiCall.kind == kind)
    if ok is not None:
        stmt = stmt.where(AiCall.ok.is_(ok))
    rows, total = await paged(session, stmt.order_by(AiCall.id.desc()), page, size)
    return {
        "items": [
            {
                "id": a.id,
                "kind": a.kind,
                "ref": a.ref,
                "model": a.model,
                "ok": a.ok,
                "latencyMs": a.latency_ms,
                "promptTokens": a.prompt_tokens,
                "completionTokens": a.completion_tokens,
                "error": a.error,
                "createdAt": a.created_at,
            }
            for (a,) in rows
        ],
        "total": total,
        "page": page,
        "size": size,
    }


@router.get("/audit-logs")
async def audit_logs(q: str = "", page: int = 1, size: int = 30, session: AsyncSession = Depends(get_session)):
    stmt = select(AuditLog)
    if q:
        stmt = stmt.where(or_(AuditLog.username.like(f"%{q}%"), AuditLog.action.like(f"%{q}%"), AuditLog.target.like(f"%{q}%")))
    rows, total = await paged(session, stmt.order_by(AuditLog.id.desc()), page, size)
    return {
        "items": [
            {"id": a.id, "username": a.username, "action": a.action, "target": a.target, "detail": a.detail, "ip": a.ip, "createdAt": a.created_at}
            for (a,) in rows
        ],
        "total": total,
        "page": page,
        "size": size,
    }



class LlmIn(BaseModel):
    model: str = Field(min_length=1, max_length=128)
    effort: str
    baseUrl: AnyHttpUrl | None = None
    apiKey: SecretStr | None = None
    fallback: str | None = Field(default=None, max_length=128)
    imageModel: str | None = Field(default=None, max_length=128)


@router.get("/llm")
async def get_llm():
    return (await llm_settings.get_llm()).public()


@router.put("/llm")
async def put_llm(body: LlmIn, request: Request, admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)):
    if body.effort not in llm_settings.EFFORTS or not body.model.strip():
        raise HTTPException(422, "请填写模型名称并选择推理强度")
    url = body.baseUrl
    if url and (url.username or url.password or url.query or url.fragment):
        raise HTTPException(422, "接口地址仅包含协议、主机、端口和路径，密钥请单独填写")
    old = await llm_settings.get_llm()
    base = str(url).rstrip("/") if url else old.base_url
    if not base:
        raise HTTPException(422, "请填写接口地址")
    # 切换供应商时禁止把之前的密钥发给新地址。显式传空字符串可清除密钥。
    key = old.api_key if base == old.base_url else ""
    if body.apiKey is not None:
        key = body.apiKey.get_secret_value().strip()
    if key and (not key.isascii() or not key.isprintable() or " " in key):
        raise HTTPException(422, "密钥格式不正确")
    config = llm_settings.ModelConfig(
        base_url=base,
        model=body.model.strip(),
        fallback=old.fallback if body.fallback is None else body.fallback.strip(),
        image_model=old.image_model if body.imageModel is None else body.imageModel.strip(),
        effort=body.effort,
        api_key=key,
    )
    await llm_settings.set_llm(session, config)
    await audit(session, admin, "llm.update", "llm", "已更新模型配置", client_ip(request))
    await session.commit()
    return config.public()

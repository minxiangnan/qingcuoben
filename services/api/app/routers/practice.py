"""错题集与练习卷。"""
import random
import string
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from .. import ai, storage
from ..db import get_session, now
from ..jobs import enqueue, wake
from ..logic import add_log, mistake_out, originals_for, paper_out, start_practice
from ..models import (
    M_MASTERED,
    M_PRACTICING,
    M_REMOVED,
    M_TODO,
    P_COMPOSE,
    P_DRAFT,
    P_PRINTED,
    Homework,
    Job,
    Mistake,
    Paper,
    Question,
    User,
)
from ..realtime import notify_family
from ..security import current_user, load_child

router = APIRouter(prefix="/api", tags=["practice"])


# ---------------- 错题集 ----------------
@router.get("/children/{child_id}/mistakes")
async def list_mistakes(
    child_id: int,
    subject: str = "",
    state: str = "todo",
    causeType: str = "",
    range: str = "all",  # noqa: A002  today / 7d / 30d / all
    user: User = Depends(current_user),
    session: AsyncSession = Depends(get_session),
):
    await load_child(child_id, user, session)
    stmt = (
        select(Mistake, Question, Homework)
        .join(Question, Question.id == Mistake.question_id)
        .join(Homework, Homework.id == Question.homework_id)
        .where(Mistake.child_id == child_id)
    )
    if state and state != "all":
        stmt = stmt.where(Mistake.state == state)
    else:
        stmt = stmt.where(Mistake.state != M_REMOVED)
    if subject:
        stmt = stmt.where(Mistake.subject == subject)
    if causeType:
        stmt = stmt.where(Mistake.cause_type == causeType)
    today = now().date()
    if range == "today":
        stmt = stmt.where(Mistake.day == today)
    elif range == "7d":
        stmt = stmt.where(Mistake.day >= today - timedelta(days=6))
    elif range == "30d":
        stmt = stmt.where(Mistake.day >= today - timedelta(days=29))
    rows = (await session.execute(stmt.order_by(Mistake.day.desc(), Mistake.id.desc()))).all()
    # 各状态计数(用于筛选胶囊上的数字与空状态判断)
    all_rows = (await session.execute(select(Mistake.state).where(Mistake.child_id == child_id))).scalars().all()
    tally = {s: all_rows.count(s) for s in (M_TODO, M_PRACTICING, M_MASTERED)}
    stems = await origin_stems(session, [m for m, _, _ in rows])
    return {"items": [mistake_out(m, q, hw, stems.get(m.origin_mistake_id, "")) for m, q, hw in rows], "tally": tally}


async def origin_stems(session: AsyncSession, ms: list[Mistake]) -> dict[int, str]:
    """变式题错题:它是哪道原错题的变式,取原题题目一起显示。"""
    ids = {m.origin_mistake_id for m in ms if m.origin_mistake_id}
    if not ids:
        return {}
    rows = (await session.execute(select(Mistake.id, Question.stem).join(Question, Question.id == Mistake.question_id).where(Mistake.id.in_(ids)))).all()
    return {i: s for i, s in rows}


async def _load_mistake(session: AsyncSession, mid: int, user: User):
    row = (
        await session.execute(
            select(Mistake, Question, Homework)
            .join(Question, Question.id == Mistake.question_id)
            .join(Homework, Homework.id == Question.homework_id)
            .where(Mistake.id == mid)
        )
    ).first()
    if not row:
        raise HTTPException(404, "错题不存在")
    child = await load_child(row[0].child_id, user, session)
    return (*row, child)


@router.get("/mistakes/{mid}")
async def get_mistake(mid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    m, q, hw, _ = await _load_mistake(session, mid, user)
    return mistake_out(m, q, hw, (await origin_stems(session, [m])).get(m.origin_mistake_id, ""))


@router.post("/mistakes/{mid}/remove")
async def remove_mistake(mid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    m, q, hw, child = await _load_mistake(session, mid, user)
    m.state = M_REMOVED
    add_log(m, "从错题集移除")
    await session.commit()
    await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})
    return mistake_out(m, q, hw)


@router.post("/mistakes/{mid}/reset")
async def reset_mistake(mid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    m, q, hw, child = await _load_mistake(session, mid, user)
    m.state, m.mastered_at = M_TODO, None
    add_log(m, "重置为待攻克")
    await session.commit()
    await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})
    return mistake_out(m, q, hw)


# ---------------- 练习卷 ----------------
def _batch_code() -> str:
    d = now()
    return f"P-{d:%m%d}-{random.choice(string.ascii_uppercase)}{random.randint(0, 9)}"


async def _load_paper(session: AsyncSession, pid: str, user: User):
    p = await session.get(Paper, pid.strip().upper())
    if not p:
        raise HTTPException(404, "练习卷不存在")
    child = await load_child(p.child_id, user, session)
    return p, child


async def _paper_payload(session: AsyncSession, p: Paper) -> dict:
    return paper_out(p, await originals_for(session, [p]))


@router.get("/children/{child_id}/papers")
async def list_papers(child_id: int, status: str = "", user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    await load_child(child_id, user, session)
    # 还没点“确定”的卷子不进列表
    stmt = select(Paper).where(Paper.child_id == child_id, Paper.status != P_COMPOSE)
    if status:
        stmt = stmt.where(Paper.status == status)
    rows = (await session.execute(stmt.order_by(Paper.created_at.desc()))).scalars().all()
    origs = await originals_for(session, list(rows))
    return {"items": [paper_out(p, origs) for p in rows]}


class ComposeIn(BaseModel):
    mistakeIds: list[int] = Field(min_length=1)
    mode: str = "variant"  # variant / orig
    perCount: int = Field(default=2, ge=1, le=3)


@router.post("/children/{child_id}/papers")
async def compose(child_id: int, body: ComposeIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    child = await load_child(child_id, user, session)
    rows = (
        await session.execute(
            select(Mistake, Question).join(Question, Question.id == Mistake.question_id).where(Mistake.id.in_(body.mistakeIds), Mistake.child_id == child_id)
        )
    ).all()
    if not rows:
        raise HTTPException(422, "至少勾选 1 道错题")
    order = {mid: i for i, mid in enumerate(body.mistakeIds)}
    rows = sorted(rows, key=lambda r: order.get(r[0].id, 0))
    subjects = [q.subject for _, q in rows]
    subject = max(set(subjects), key=subjects.count)
    kps = [q.knowledge_point for _, q in rows if q.knowledge_point]
    title = (kps[0] if len(set(kps)) == 1 and kps else f"{subject}错题") + " 专项"
    for _ in range(10):
        code = _batch_code()
        if not await session.get(Paper, code):
            break
    mode = "orig" if body.mode == "orig" else "variant"
    p = Paper(
        id=code,
        child_id=child_id,
        subject=subject,
        title=title[:120],
        day=now().date(),
        status=P_COMPOSE,  # 孩子看过、点了“确定”才变成待打印
        mode=mode,
        per_count=body.perCount,
        with_answers=False,
        picks=[{"mistakeId": m.id, "includeOriginal": True, "variants": [], "pool": []} for m, _ in rows],
        gen_status="generating" if mode == "variant" else "ready",
        gen_total=len(rows),
        gen_done=0 if mode == "variant" else len(rows),
    )
    session.add(p)
    # 以前出了却没点“确定”的卷子(退出了、App 被关了)一天后清掉
    await session.execute(delete(Paper).where(Paper.child_id == child_id, Paper.status == P_COMPOSE, Paper.created_at < now() - timedelta(days=1)))
    if mode == "variant":
        enqueue(session, "gen_paper", p.id)
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "paper", "id": p.id})
    return await _paper_payload(session, p)


@router.get("/papers/{pid}")
async def get_paper(pid: str, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    p, _ = await _load_paper(session, pid, user)
    return await _paper_payload(session, p)


class SwapIn(BaseModel):
    pick: int
    vi: int


@router.post("/papers/{pid}/swap")
async def swap(pid: str, body: SwapIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """换一题:优先从备选池取,池空了再现场出一道。"""
    p, child = await _load_paper(session, pid, user)
    if p.status != P_COMPOSE:
        raise HTTPException(422, "卷子已经确定了,不能再改")
    picks = [dict(x) for x in p.picks]
    try:
        pk = picks[body.pick]
        old = pk["variants"][body.vi]
    except (IndexError, KeyError) as e:
        raise HTTPException(422, "题目位置不正确") from e
    pool = list(pk.get("pool") or [])
    if not pool:
        m = await session.get(Mistake, pk["mistakeId"])
        q = await session.get(Question, m.question_id)
        avoid = [v["text"] for v in pk["variants"]]
        fig = (await storage.get_bytes(q.figure_key))[0] if q.figure_key else None
        pool = await ai.gen_variants(
            f"paper:{p.id}", child.grade, q.subject, q.stem, q.answer or q.right, q.knowledge_point, q.cause_type, q.cause, 3, avoid, fig
        )
        if not pool:
            raise HTTPException(502, "暂时没出好新题,请稍后再试")
    new = pool.pop(0)
    variants = list(pk["variants"])
    variants[body.vi] = new
    pk["variants"], pk["pool"] = variants, pool + [old]
    picks[body.pick] = pk
    p.picks = picks
    await session.commit()
    return await _paper_payload(session, p)


class DropIn(BaseModel):
    pick: int
    vi: int | None = None  # None 表示剔除原题


@router.post("/papers/{pid}/drop")
async def drop(pid: str, body: DropIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    p, _ = await _load_paper(session, pid, user)
    if p.status != P_COMPOSE:
        raise HTTPException(422, "卷子已经确定了,不能再改")
    picks = [dict(x) for x in p.picks]
    total = sum((1 if pk.get("includeOriginal") else 0) + len(pk.get("variants") or []) for pk in picks)
    if total <= 1:
        raise HTTPException(422, "至少保留 1 道题")
    try:
        pk = picks[body.pick]
    except IndexError as e:
        raise HTTPException(422, "题目位置不正确") from e
    if body.vi is None:
        pk["includeOriginal"] = False
    else:
        vs = list(pk.get("variants") or [])
        if body.vi >= len(vs):
            raise HTTPException(422, "题目位置不正确")
        vs.pop(body.vi)
        pk["variants"] = vs
    picks[body.pick] = pk
    p.picks = [x for x in picks if x.get("includeOriginal") or x.get("variants")]
    await session.commit()
    return await _paper_payload(session, p)


class PrintedIn(BaseModel):
    withAnswers: bool = False


@router.post("/papers/{pid}/printed")
async def mark_printed(pid: str, body: PrintedIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """打印或导出了 PDF(只记一下要不要附答案)。现在点了“确定”卷子就是待回传,不再靠打印改状态;
    还没升级的旧版 App 打印后会调这里,它那边的“待打印”卷子在这里变成待回传。"""
    p, child = await _load_paper(session, pid, user)
    if p.gen_status != "ready":
        raise HTTPException(422, "题目还没出好")
    if p.status == P_COMPOSE:
        raise HTTPException(422, "先点“确定”出这张卷子")
    p.with_answers = body.withAnswers
    if p.status == P_DRAFT:
        await start_practice(session, p)
    await session.commit()
    await notify_family(child.family_id, {"type": "paper", "id": p.id, "status": p.status})
    return await _paper_payload(session, p)


@router.post("/papers/{pid}/confirm")
async def confirm_paper(pid: str, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """孩子看过题目、点了“确定”:卷子才算出好,进列表、待回传(打不打印没法知道,出了卷子就能拍照回传批改),
    里面的错题 → 巩固练习中。"""
    p, child = await _load_paper(session, pid, user)
    if p.gen_status != "ready":
        raise HTTPException(422, "题目还没出好")
    if p.status in (P_COMPOSE, P_DRAFT):
        await start_practice(session, p)
        await session.commit()
        await notify_family(child.family_id, {"type": "paper", "id": p.id, "status": p.status})
    return await _paper_payload(session, p)


@router.delete("/papers/{pid}")
async def delete_paper(pid: str, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """删掉一张练习卷(端上删之前会再问一次)。
    待回传的:卷子里的错题回到“待攻克”(别的待回传卷子里也有它的除外),传了一半的回传照片一起删;
    已回传的:错题掌握情况和做错进了错题集的变式题都保留,只删卷子和用不到的回传照片。"""
    p, child = await _load_paper(session, pid, user)
    if p.grading:
        raise HTTPException(409, "正在批改回传的照片,等批改完再删")
    if p.status == P_PRINTED:
        others = (
            await session.execute(select(Paper).where(Paper.child_id == p.child_id, Paper.status == P_PRINTED, Paper.id != p.id))
        ).scalars().all()
        busy = {pk["mistakeId"] for o in others for pk in (o.picks or [])}
        for pk in p.picks or []:
            m = await session.get(Mistake, pk["mistakeId"])
            if m and m.state == M_PRACTICING and m.id not in busy:
                m.state = M_TODO
                add_log(m, f"巩固卷 {p.id} 删掉了,回到待攻克")
    keys: list[str] = []
    hws = (await session.execute(select(Homework).where(Homework.paper_id == p.id))).scalars().all()
    if hws:
        used = set(
            (await session.execute(select(Question.homework_id).where(Question.homework_id.in_([h.id for h in hws])))).scalars()
        )
        for h in hws:
            if h.id in used:  # 做错的变式题(已进错题集)还要用这页照片
                h.paper_id = None
            else:
                keys += [k for k in (h.original_key, h.image_key, h.thumb_key) if k]
                await session.delete(h)
        await session.flush()
    # 还在排队的出题/批改任务作废。先查任务号再按主键改:按 kind/ref 直接 UPDATE 会扫全表加锁,和 Worker 抢任务互相死锁
    jids = list((await session.execute(select(Job.id).where(Job.kind.in_(["gen_paper", "grade_paper_return"]), Job.ref == p.id, Job.status == "queued"))).scalars())
    if jids:
        await session.execute(update(Job).where(Job.id.in_(jids), Job.status == "queued").values(status="done"))
    await session.delete(p)
    await session.commit()
    await storage.delete_keys(keys)
    await notify_family(child.family_id, {"type": "paper", "id": pid, "deleted": True})
    await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})
    return {"ok": True}


@router.post("/papers/{pid}/regenerate")
async def regenerate(pid: str, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    p, _ = await _load_paper(session, pid, user)
    if p.gen_status != "failed":
        return await _paper_payload(session, p)
    p.gen_status = "generating"
    enqueue(session, "gen_paper", p.id)
    await session.commit()
    wake()
    return await _paper_payload(session, p)


class ReturnIn(BaseModel):
    batchId: str


@router.post("/papers/{pid}/return")
async def submit_return(pid: str, body: ReturnIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """回传照片已经以 kind=paper 上传,这里开始批改并销项。"""
    p, child = await _load_paper(session, pid, user)
    if p.status == P_COMPOSE:
        raise HTTPException(422, "先点“确定”出这张卷子")
    n = (
        await session.execute(select(Homework.id).where(Homework.paper_id == p.id, Homework.batch_id == body.batchId))
    ).scalars().all()
    if not n:
        raise HTTPException(422, "还没有上传回传照片")
    p.grading = True
    enqueue(session, "grade_paper_return", p.id, {"batchId": body.batchId})
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "paper", "id": p.id, "grading": True})
    return await _paper_payload(session, p)

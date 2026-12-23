"""拍照检查:上传、批改记录、批改结果、改判、当天统计、图片代理。"""
import uuid
from datetime import date

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from fastapi.responses import Response
from pydantic import BaseModel
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from .. import storage
from ..db import get_session, now
from ..jobs import enqueue, wake
from ..logic import ensure_mistake, homework_out, mark_question_ok, release_superseded
from ..models import M_TODO, Q_BAD, Q_OK, STAGE_DONE, STAGE_FAIL, STAGE_GRADE, Child, Homework, Job, Mistake, Paper, Question, User
from ..realtime import notify_family
from ..security import audit, current_user, load_child, verify_file_sig

router = APIRouter(prefix="/api", tags=["homeworks"])

MAX_UPLOAD = 20 * 1024 * 1024
BATCH_WAIT = 90  # 连拍的一批,等其余页上传的最长秒数


async def _mistake_map(session: AsyncSession, qids: list[int]) -> dict[int, Mistake]:
    if not qids:
        return {}
    rows = (await session.execute(select(Mistake).where(Mistake.question_id.in_(qids)))).scalars().all()
    return {m.question_id: m for m in rows}


async def _load_hw(session: AsyncSession, hw_id: int, user: User) -> tuple[Homework, Child]:
    hw = (await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.id == hw_id))).scalar_one_or_none()
    if not hw:
        raise HTTPException(404, "记录不存在")
    child = await load_child(hw.child_id, user, session)
    return hw, child


async def hw_detail(session: AsyncSession, hw: Homework) -> dict:
    return homework_out(hw, True, await _mistake_map(session, [q.id for q in hw.questions]))


@router.post("/children/{child_id}/homeworks")
async def upload(
    child_id: int,
    file: UploadFile = File(...),
    clientId: str = Form(...),
    batchId: str = Form(""),
    kind: str = Form("homework"),
    paperId: str = Form(""),
    pageNo: int = Form(1),
    pageCount: int = Form(1),
    replaces: int = Form(0),
    user: User = Depends(current_user),
    session: AsyncSession = Depends(get_session),
):
    child = await load_child(child_id, user, session)
    clientId = clientId[:64]
    existing = (
        await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.child_id == child_id, Homework.client_id == clientId))
    ).scalar_one_or_none()
    if existing:  # 端侧重试上传:幂等返回
        return await hw_detail(session, existing)
    if kind not in ("homework", "paper"):
        raise HTTPException(422, "kind 不正确")
    if kind == "paper":
        p = await session.get(Paper, paperId)
        if not p or p.child_id != child_id:
            raise HTTPException(422, "没有绑定练习卷,不能提交")
    # “没看清”的页重拍:新照片顶替它,接着用它的批次和页码(前后页还能连着看)
    old_fail = None
    if replaces and kind == "homework":
        old_fail = (await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.id == replaces))).scalar_one_or_none()
        if old_fail is None or old_fail.child_id != child_id or old_fail.kind != "homework" or old_fail.stage != STAGE_FAIL or old_fail.questions:
            old_fail = None
        else:
            batchId, pageNo, pageCount = old_fail.batch_id, old_fail.page_no, 1
    data = await file.read()
    if not data:
        raise HTTPException(422, "空文件")
    if len(data) > MAX_UPLOAD:
        raise HTTPException(413, "图片太大了")
    today = now().date()
    key = f"hw/{child_id}/{today:%Y%m%d}/{uuid.uuid4().hex}.jpg"
    await storage.put_bytes(key, data, file.content_type or "image/jpeg")
    hw = Homework(
        child_id=child_id,
        day=today,
        kind=kind,
        paper_id=paperId or None,
        batch_id=batchId[:64],
        client_id=clientId,
        page_no=pageNo,
        original_key=key,
        stage=STAGE_GRADE,
    )
    session.add(hw)
    old_keys: list[str] = []
    if old_fail is not None:
        old_keys = [old_fail.original_key, old_fail.image_key, old_fail.thumb_key]
        await session.execute(update(Job).where(Job.kind == "grade_homework", Job.ref == str(old_fail.id), Job.status == "queued").values(status="done"))
        await session.delete(old_fail)
    await session.flush()
    if kind == "homework":
        # 连拍的一批要等所有页都传上来再批改,这样每页都能带着上一页、下一页一起看(题目跨页)。
        # 后面的页一直没传上来时,最多等 BATCH_WAIT 秒,有几页算几页。
        batch_ids = [hw.id]
        if hw.batch_id and pageCount > 1:
            batch_ids = list(
                (await session.execute(select(Homework.id).where(Homework.child_id == child_id, Homework.batch_id == hw.batch_id, Homework.kind == "homework"))).scalars()
            )
        complete = len(batch_ids) >= pageCount
        enqueue(session, "grade_homework", str(hw.id), {"pageCount": pageCount}, delay=0 if complete else BATCH_WAIT)
        if complete and len(batch_ids) > 1:
            # 先查出任务号再按主键改:按 kind/ref 直接 UPDATE 会扫全表加锁,和 Worker 抢任务互相死锁
            waiting = list(
                (
                    await session.execute(
                        select(Job.id).where(Job.kind == "grade_homework", Job.status == "queued", Job.ref.in_([str(i) for i in batch_ids if i != hw.id]))
                    )
                ).scalars()
            )
            if waiting:
                await session.execute(update(Job).where(Job.id.in_(waiting), Job.status == "queued").values(run_after=now()))
    await session.commit()
    wake()
    if old_keys:
        await storage.delete_keys(old_keys)
    await session.refresh(hw, ["questions"])
    await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})
    return homework_out(hw, True, {})


@router.get("/children/{child_id}/homeworks")
async def list_homeworks(
    child_id: int,
    day: date | None = None,
    kind: str = "homework",
    user: User = Depends(current_user),
    session: AsyncSession = Depends(get_session),
):
    await load_child(child_id, user, session)
    day = day or now().date()
    rows = (
        (
            await session.execute(
                select(Homework)
                .options(selectinload(Homework.questions))
                # 订正后重拍替代掉的旧页不再列出来
                .where(Homework.child_id == child_id, Homework.day == day, Homework.kind == kind, Homework.superseded_by.is_(None))
                .order_by(Homework.id)
            )
        )
        .scalars()
        .all()
    )
    mm = await _mistake_map(session, [q.id for h in rows for q in h.questions])
    return {"day": day, "items": [homework_out(h, True, mm) for h in rows]}


@router.get("/homeworks/{hw_id}")
async def get_homework(hw_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    hw, _ = await _load_hw(session, hw_id, user)
    return await hw_detail(session, hw)


@router.post("/homeworks/{hw_id}/retry")
async def retry(hw_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    hw, child = await _load_hw(session, hw_id, user)
    if hw.kind != "homework":
        raise HTTPException(422, "练习卷回传请在练习卷页重试")
    if hw.stage != STAGE_FAIL:
        return await hw_detail(session, hw)
    hw.stage, hw.error, hw.unreadable = STAGE_GRADE, "", False
    enqueue(session, "grade_homework", str(hw.id))  # 同一批的其他页都在了,批改时会自己带上相邻页
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})
    return await hw_detail(session, hw)


@router.delete("/homeworks/{hw_id}")
async def delete_homework(hw_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """删掉拍错/不要的一页:题目、由它产生的错题、图片一起删。"""
    hw, child = await _load_hw(session, hw_id, user)
    if hw.kind != "homework":
        raise HTTPException(422, "练习卷回传的照片不能删除")
    if hw.stage == STAGE_GRADE:
        raise HTTPException(409, "正在批改,等批改完再删")
    qids = [q.id for q in hw.questions]
    mistakes = (await session.execute(select(Mistake).where(Mistake.question_id.in_(qids)))).scalars().all() if qids else []
    mids = {m.id for m in mistakes}
    if mids:
        papers = (await session.execute(select(Paper).where(Paper.child_id == hw.child_id))).scalars().all()
        if any(pk.get("mistakeId") in mids for p in papers for pk in (p.picks or [])):
            raise HTTPException(409, "这一页的错题已经出进练习卷了,不能删除")
    keys = [hw.original_key, hw.image_key, hw.thumb_key, *[k for q in hw.questions for k in (q.crop_key, q.figure_key, q.figure_ai_key) if k]]
    for m in mistakes:
        await session.delete(m)
    await session.flush()
    for q in list(hw.questions):
        await session.delete(q)
    await session.flush()
    await session.delete(hw)
    # 删掉的是订正后重拍的那页:被它替代的旧页重新显示出来
    await release_superseded(session, hw_id)
    await audit(session, user, "homework.delete", f"homework:{hw_id}", f"题目 {len(qids)} 道,错题 {len(mids)} 道")
    await session.commit()
    await storage.delete_keys(keys)
    await notify_family(child.family_id, {"type": "homework", "id": hw_id, "stage": "deleted", "batchId": hw.batch_id})
    await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})
    return {"ok": True}


class JudgeIn(BaseModel):
    verdict: str  # ok / bad


@router.post("/questions/{qid}/judge")
async def judge(qid: int, body: JudgeIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """改判与存疑确认:错→对 立即移出错题集;对/存疑→错 立即入库,错因与解析异步补全。"""
    q = await session.get(Question, qid)
    if not q:
        raise HTTPException(404, "题目不存在")
    hw, child = await _load_hw(session, q.homework_id, user)
    if body.verdict not in (Q_OK, Q_BAD):
        raise HTTPException(422, "verdict 只能是 ok 或 bad")
    if body.verdict == Q_OK:
        q.status = Q_OK
        q.overridden = q.ai_status != Q_OK
        await mark_question_ok(session, q)
    else:
        q.status = Q_BAD
        q.overridden = q.ai_status != Q_BAD
        q.fixed = False
        if not q.cause_type:  # 讲解补全时模型会再选一次
            q.cause_type = "字词/单词拼写错" if q.subject in ("语文", "英语") else "计算粗心"
        await ensure_mistake(session, q, hw)
        if not q.cause or not q.steps:
            q.explain_pending = True
            await session.flush()
            enqueue(session, "explain_question", str(q.id))
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage})
    await session.refresh(hw, ["questions"])
    return await hw_detail(session, hw)


@router.get("/children/{child_id}/stats")
async def stats(child_id: int, day: date | None = None, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    await load_child(child_id, user, session)
    day = day or now().date()
    rows = (
        await session.execute(
            select(Question.status, func.count())
            .join(Homework, Homework.id == Question.homework_id)
            .where(
                Homework.child_id == child_id,
                Homework.day == day,
                Homework.kind == "homework",
                Homework.stage == STAGE_DONE,
                Homework.superseded_by.is_(None),
            )
            .group_by(Question.status)
        )
    ).all()
    c = dict(rows)
    fixed = (
        await session.execute(
            select(func.count())
            .select_from(Question)
            .join(Homework, Homework.id == Question.homework_id)
            .where(
                Homework.child_id == child_id,
                Homework.day == day,
                Homework.kind == "homework",
                Homework.superseded_by.is_(None),
                Question.fixed.is_(True),
                Question.status == Q_OK,
            )
        )
    ).scalar()
    ok, bad = c.get("ok", 0), c.get("bad", 0)
    todo = (
        await session.execute(select(func.count()).select_from(Mistake).where(Mistake.child_id == child_id, Mistake.day == day, Mistake.state == M_TODO))
    ).scalar()
    pages = (
        await session.execute(
            select(func.count())
            .select_from(Homework)
            .where(Homework.child_id == child_id, Homework.day == day, Homework.kind == "homework", Homework.superseded_by.is_(None))
        )
    ).scalar()
    return {
        "day": day,
        "graded": ok + bad,
        "ok": ok,
        "bad": bad,
        "doubt": c.get("doubt", 0),
        "skip": c.get("skip", 0),
        "fixed": fixed,
        "accuracy": round(ok * 100 / (ok + bad)) if ok + bad else None,
        "todoMistakes": todo,
        "pages": pages,
    }


@router.get("/files/{key:path}")
async def get_file(key: str, e: int = Query(...), s: str = Query(...)):
    if not verify_file_sig(key, e, s):
        raise HTTPException(403, "链接已失效")
    try:
        data, ctype = await storage.get_bytes(key)
    except Exception as ex:  # noqa: BLE001
        raise HTTPException(404, "文件不存在") from ex
    return Response(data, media_type=ctype, headers={"Cache-Control": "private, max-age=604800, immutable"})

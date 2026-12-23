"""拍错题:在错题集里直接拍一道错题 → 孩子在照片上框出这道题 → AI 整理成题目(题干、题图、孩子的答案、正确答案、讲解),
在照片右边预览 → 孩子看过没问题再录入错题集。

照片存成 kind=mistake 的批改记录:不出现在每天的作业列表和统计里。框出来、识别过的每道题是它下面的一道题目;
录入以前是草稿(没有错题记录),重新框、重新识别会换掉草稿。"""
import asyncio
import re
import uuid
from datetime import timedelta

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from .. import ai, imaging, storage
from ..db import get_session, now
from ..jobs import enqueue, wake
from ..logic import ensure_mistake, homework_out, mistake_out, question_out
from ..models import M_REMOVED, Q_BAD, STAGE_DONE, SUBJECTS, Child, Homework, Mistake, Question, User
from ..realtime import notify_family
from ..security import current_user, load_child
from ..tasks import _cause_type, _rect, figure_key

router = APIRouter(prefix="/api", tags=["mistake-photos"])

KIND = "mistake"
TITLE = "拍照录入"
MAX_UPLOAD = 20 * 1024 * 1024
PAD = 0.02  # 框四周多留一点边给模型看,孩子框得紧也不会切掉字


async def _photo(session: AsyncSession, hw_id: int, user: User) -> tuple[Homework, Child]:
    hw = (await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.id == hw_id))).scalar_one_or_none()
    if not hw or hw.kind != KIND:
        raise HTTPException(404, "照片不存在")
    return hw, await load_child(hw.child_id, user, session)


def _keys(q: Question) -> list[str]:
    return [k for k in (q.crop_key, q.figure_key, q.figure_ai_key) if k]


async def _drafts(session: AsyncSession, hw: Homework) -> list[Question]:
    """还没录入错题集的题(草稿)"""
    qids = [q.id for q in hw.questions]
    if not qids:
        return []
    taken = set((await session.execute(select(Mistake.question_id).where(Mistake.question_id.in_(qids)))).scalars())
    return [q for q in hw.questions if q.id not in taken]


async def _cleanup_old(session: AsyncSession, child_id: int) -> list[str]:
    """一天以前拍的、一道都没录入的照片(拍了没用上)连同图片删掉。返回要删的文件。"""
    old = (
        await session.execute(
            select(Homework)
            .options(selectinload(Homework.questions))
            .where(Homework.child_id == child_id, Homework.kind == KIND, Homework.created_at < now() - timedelta(days=1))
        )
    ).scalars().all()
    keys: list[str] = []
    for hw in old:
        if len(await _drafts(session, hw)) != len(hw.questions):
            continue  # 有录入的错题,照片要留着
        keys += [k for k in (hw.original_key, hw.image_key, hw.thumb_key) if k] + [k for q in hw.questions for k in _keys(q)]
        await session.delete(hw)
    return keys


@router.post("/children/{child_id}/mistake-photos")
async def upload_photo(
    child_id: int,
    file: UploadFile = File(...),
    clientId: str = Form(...),
    user: User = Depends(current_user),
    session: AsyncSession = Depends(get_session),
):
    """上传整张照片:摆正、缩小,存页图和缩略图(不裁边,整张都要),返回照片给孩子框题。"""
    await load_child(child_id, user, session)
    clientId = clientId[:64]
    existing = (
        await session.execute(select(Homework).options(selectinload(Homework.questions)).where(Homework.child_id == child_id, Homework.client_id == clientId))
    ).scalar_one_or_none()
    if existing:  # 端侧重试上传:幂等返回
        return homework_out(existing, True, {})
    data = await file.read()
    if not data:
        raise HTTPException(422, "空文件")
    if len(data) > MAX_UPLOAD:
        raise HTTPException(413, "图片太大了")
    try:
        page = await asyncio.to_thread(lambda: imaging.limit_size(imaging.page_hires(data, crop=False)))
    except Exception:  # noqa: BLE001
        raise HTTPException(422, "这张照片打不开,换一张试试") from None
    today = now().date()
    key = f"hw/{child_id}/{today:%Y%m%d}/{uuid.uuid4().hex}.jpg"
    base = key.rsplit(".", 1)[0]
    hw = Homework(
        child_id=child_id,
        day=today,
        kind=KIND,
        client_id=clientId,
        original_key=key,
        image_key=f"{base}_page.jpg",
        thumb_key=f"{base}_thumb.jpg",
        width=page.width,
        height=page.height,
        stage=STAGE_DONE,
        recognized_title=TITLE,
        graded_at=now(),
    )
    await storage.put_bytes(key, data, file.content_type or "image/jpeg")
    await storage.put_bytes(hw.image_key, imaging.to_jpeg(page))
    await storage.put_bytes(hw.thumb_key, imaging.thumbnail(page))
    session.add(hw)
    old_keys = await _cleanup_old(session, child_id)
    await session.commit()
    if old_keys:
        await storage.delete_keys(old_keys)
    await session.refresh(hw, ["questions"])
    return homework_out(hw, True, {})


class RecognizeIn(BaseModel):
    rect: list[float] = Field(min_length=4, max_length=4)  # [x, y, w, h],0~1,相对照片


@router.post("/mistake-photos/{hw_id}/recognize")
async def recognize(hw_id: int, body: RecognizeIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """AI 识别孩子框出来的这道题,存成草稿给孩子预览(换掉这张照片上还没录入的草稿)。模型要写二三十秒。"""
    hw, child = await _photo(session, hw_id, user)
    x, y, w, h = [max(0.0, min(1.0, v)) for v in body.rect]
    w, h = min(w, 1 - x), min(h, 1 - y)
    if w < 0.03 or h < 0.02:
        raise HTTPException(422, "框太小了,把整道题框进去")
    data, _ = await storage.get_bytes(hw.original_key)
    hires = await asyncio.to_thread(imaging.hires_of, hw.kind, data)
    W, H = hires.size
    # 给模型看的区域:框四周多留一点边,从高清原图上截
    left, top = max(0.0, x - PAD), max(0.0, y - PAD)
    right, bottom = min(1.0, x + w + PAD), min(1.0, y + h + PAD)
    region = hires.crop((int(left * W), int(top * H), int(right * W), int(bottom * H)))
    await session.commit()  # 等模型的这半分钟不占着数据库连接
    res = await ai.recognize_question(f"mp:{hw.id}", await asyncio.to_thread(imaging.with_grid, region), child.grade)
    if res.get("unreadable") or not str(res.get("stem") or "").strip():
        raise HTTPException(422, str(res.get("reason") or "没认出题目,把整道题框进去再试一次")[:120])

    # 换掉这张照片上还没录入的草稿。题号不复用:图片地址跟着变,端上不会显示缓存的旧图
    await session.refresh(hw, ["questions"])
    idx = max([q.idx for q in hw.questions] + [-1]) + 1
    old_keys: list[str] = []
    for d in await _drafts(session, hw):
        old_keys += _keys(d)
        hw.questions.remove(d)  # 从照片上拿掉就删(delete-orphan)
    await session.flush()

    subject = res.get("subject") if res.get("subject") in SUBJECTS else "其他"
    # 开头抄进来的题号单独放(和批改出来的错题一样,题号另外显示):“5. 看图回答”→ 题号 5、题目“看图回答”
    stem = str(res.get("stem") or "").strip()
    lm = re.match(r"^[(（]?(\d+)[)）]?\s*[.．、:：]\s*", stem)
    label = lm.group(1) if lm and lm.end() < len(stem) else ""
    if label:
        stem = stem[lm.end():]
    steps = [str(s) for s in (res.get("steps") or []) if str(s).strip()]
    q = Question(
        homework_id=hw.id,
        idx=idx,
        label=label,
        rect_x=x,
        rect_y=y,
        rect_w=w,
        rect_h=h,
        status=Q_BAD,
        ai_status=Q_BAD,
        subject=subject,
        stem=stem,
        mine=str(res.get("mine") or "").strip() or "未作答",
        right=str(res.get("right") or ""),
        cause=str(res.get("cause") or ""),
        steps=steps,
        answer=str(res.get("answer") or res.get("right") or ""),
        knowledge_point=str(res.get("knowledgePoint") or "")[:120],
        cause_type=_cause_type(res.get("causeType"), Q_BAD),
    )
    # “我写的原图”:照片上框出来的这一块
    page = imaging.limit_size(hires)
    crop = imaging.crop_rect(page, x, y, w, h)
    if crop:
        q.crop_key = f"{hw.original_key.rsplit('.', 1)[0]}_q{idx}.jpg"
        await storage.put_bytes(q.crop_key, crop)
    # 题图:框是相对给模型看的那块区域的,换算成整张照片的坐标,再从高清原图上截
    fx, fy, fw, fh = _rect(res.get("figure"))
    if fw > 0.02 and fh > 0.02:
        sw, sh = right - left, bottom - top
        rect = [left + fx * sw, top + fy * sh, fw * sw, fh * sh]
        fig = imaging.figure_jpeg(hires, *rect)
        if fig:
            q.figure_key = figure_key(hw, idx)
            q.figure_rect = rect
            await storage.put_bytes(q.figure_key, fig)
    session.add(q)
    await session.commit()
    await storage.delete_keys([k for k in old_keys if k not in (q.crop_key, q.figure_key)])
    # AI 看孩子写的答案其实是对的(可能已经订正过):预览里告诉孩子,录不录他自己定
    return {**question_out(q), "answerCorrect": res.get("correct") is True}


class AddIn(BaseModel):
    subject: str = ""  # 孩子在预览里改了学科


@router.post("/mistake-photos/questions/{qid}/add")
async def add_to_mistakes(qid: int, body: AddIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """预览没问题,录入错题集。错题集里已经有同一道题(还没掌握的)就不重复录入。"""
    q = await session.get(Question, qid)
    hw = await session.get(Homework, q.homework_id) if q else None
    if not q or not hw or hw.kind != KIND:
        raise HTTPException(404, "题目不存在")
    child = await load_child(hw.child_id, user, session)
    if body.subject in SUBJECTS:
        q.subject = body.subject
    m = await ensure_mistake(session, q, hw)
    duplicate = m.question_id != q.id
    if not duplicate:
        m.source = "photo"
        m.subject = q.subject
        if not q.cause or not q.steps:  # 讲解没写全,后台补
            q.explain_pending = True
            enqueue(session, "explain_question", str(q.id))
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})
    if duplicate:
        mq = await session.get(Question, m.question_id)
        return {"duplicate": True, "mistake": mistake_out(m, mq, await session.get(Homework, mq.homework_id))}
    return {"duplicate": False, "mistake": mistake_out(m, q, hw)}


@router.get("/mistake-photos/{hw_id}")
async def get_photo(hw_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    hw, _ = await _photo(session, hw_id, user)
    qids = [q.id for q in hw.questions]
    ms = (await session.execute(select(Mistake).where(Mistake.question_id.in_(qids)))).scalars().all() if qids else []
    return homework_out(hw, True, {m.question_id: m for m in ms if m.state != M_REMOVED})

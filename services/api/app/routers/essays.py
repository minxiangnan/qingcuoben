"""作文:写之前列提纲,写完拍照批改(错别字、要改的句子、亮点、总评、示范修改),错别字本。"""
import re
import uuid
from collections import defaultdict

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import storage
from ..db import get_session, now
from ..jobs import enqueue, wake
from ..models import Child, Essay, User
from ..realtime import notify_family
from ..security import current_user, file_url, load_child

router = APIRouter(prefix="/api", tags=["essays"])

MAX_UPLOAD = 20 * 1024 * 1024
MAX_PAGES = 8


def norm_title(t: str) -> str:
    """比较两篇是不是同一个题目:去掉书名号、标点和空白。"""
    return re.sub(r"[\s《》<>“”\"'‘’()（）:：,，.。!！?？、·-]", "", t or "")


def essay_brief(e: Essay) -> dict:
    r = e.result or {}
    first = e.pages[0] if e.pages else None
    return {
        "id": e.id,
        "day": e.day,
        "title": e.title or r.get("title") or "",
        "requirement": e.requirement,
        "outlineStatus": e.outline_status,
        "stage": e.stage,
        "batchId": e.batch_id,
        "pageCount": len(e.pages),
        "thumbUrl": file_url(first["thumb"]) if first else "",
        "level": r.get("level", ""),
        "stars": r.get("stars", 0),
        "typoCount": len(r.get("typos") or []),
        "error": e.error,
        "createdAt": e.created_at,
        "gradedAt": e.graded_at,
    }


def essay_out(e: Essay) -> dict:
    return {
        **essay_brief(e),
        "outline": e.outline,
        "pages": [{"no": p["no"], "url": file_url(p["key"]), "thumbUrl": file_url(p["thumb"]), "width": p.get("w", 0), "height": p.get("h", 0)} for p in e.pages],
        "text": e.text,
        "result": e.result,
    }


async def _load(session: AsyncSession, eid: int, user: User) -> tuple[Essay, Child]:
    e = await session.get(Essay, eid)
    if not e:
        raise HTTPException(404, "作文不存在")
    child = await load_child(e.child_id, user, session)
    return e, child


@router.get("/children/{child_id}/essays")
async def list_essays(child_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    await load_child(child_id, user, session)
    rows = (await session.execute(select(Essay).where(Essay.child_id == child_id).order_by(Essay.id.desc()).limit(200))).scalars().all()
    return {"items": [essay_brief(e) for e in rows]}


class OutlineIn(BaseModel):
    title: str = Field(min_length=1, max_length=128)
    requirement: str = Field(default="", max_length=255)


@router.post("/children/{child_id}/essays/outline")
async def create_outline(child_id: int, body: OutlineIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """写之前:给题目,列提纲(后台生成,好了推送)。"""
    child = await load_child(child_id, user, session)
    e = Essay(child_id=child_id, day=now().date(), title=body.title.strip(), requirement=body.requirement.strip(), outline_status="running", stage="plan", pages=[])
    session.add(e)
    await session.flush()
    enqueue(session, "essay_outline", str(e.id))
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "essay", "id": e.id})
    return essay_out(e)


@router.post("/essays/{eid}/outline/retry")
async def retry_outline(eid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    e, child = await _load(session, eid, user)
    if e.outline_status == "running":
        return essay_out(e)
    e.outline_status = "running"
    enqueue(session, "essay_outline", str(e.id))
    await session.commit()
    wake()
    return essay_out(e)


@router.post("/children/{child_id}/essays/pages")
async def upload_page(
    child_id: int,
    file: UploadFile = File(...),
    clientId: str = Form(...),
    batchId: str = Form(...),
    pageNo: int = Form(1),
    pageCount: int = Form(1),
    essayId: int = Form(0),
    title: str = Form(""),
    user: User = Depends(current_user),
    session: AsyncSession = Depends(get_session),
):
    """写完拍照:一页一页传,整篇到齐后开始批改。essayId 是先列了提纲的那篇;不传就新建一篇。"""
    child = await load_child(child_id, user, session)
    batchId, clientId = batchId[:64], clientId[:64]
    pageCount = max(1, min(MAX_PAGES, pageCount))
    e = (await session.execute(select(Essay).where(Essay.child_id == child_id, Essay.batch_id == batchId))).scalar_one_or_none()
    if e is None and essayId:
        e = await session.get(Essay, essayId)
        if e is None or e.child_id != child_id:
            raise HTTPException(422, "作文不存在")
        if e.pages:  # 这篇已经交过了:改好再交是新的一篇,题目和提纲沿用
            e = Essay(child_id=child_id, day=now().date(), title=e.title, requirement=e.requirement, outline_status=e.outline_status, outline=e.outline, pages=[])
            session.add(e)
    if e is None:
        e = Essay(child_id=child_id, day=now().date(), title=title.strip()[:128], pages=[])
        session.add(e)
    if any(p.get("clientId") == clientId for p in e.pages):  # 重试上传:幂等
        return essay_out(e)
    data = await file.read()
    if not data:
        raise HTTPException(422, "空文件")
    if len(data) > MAX_UPLOAD:
        raise HTTPException(413, "图片太大了")
    key = f"essay/{child_id}/{now():%Y%m%d}/{uuid.uuid4().hex}.jpg"
    await storage.put_bytes(key, data, file.content_type or "image/jpeg")
    e.batch_id = batchId
    e.page_count = pageCount
    e.pages = sorted([*e.pages, {"no": pageNo, "clientId": clientId, "original": key, "key": key, "thumb": key}], key=lambda p: p["no"])
    e.stage = "up"
    e.error = ""
    if len(e.pages) >= pageCount:
        e.stage = "grade"
        await session.flush()
        enqueue(session, "essay_grade", str(e.id))
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "essay", "id": e.id, "stage": e.stage})
    return essay_out(e)


@router.get("/essays/{eid}")
async def get_essay(eid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    e, _ = await _load(session, eid, user)
    return essay_out(e)


@router.post("/essays/{eid}/regrade")
async def regrade(eid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """批改没成功时重试。"""
    e, child = await _load(session, eid, user)
    if not e.pages:
        raise HTTPException(422, "还没有拍作文")
    if e.stage == "grade":
        return essay_out(e)
    e.stage, e.error = "grade", ""
    enqueue(session, "essay_grade", str(e.id))
    await session.commit()
    wake()
    await notify_family(child.family_id, {"type": "essay", "id": e.id, "stage": e.stage})
    return essay_out(e)


@router.delete("/essays/{eid}")
async def delete_essay(eid: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    e, child = await _load(session, eid, user)
    if e.stage == "grade":
        raise HTTPException(409, "正在批改,等批改完再删")
    keys = {k for p in e.pages for k in (p.get("original"), p.get("key"), p.get("thumb")) if k}
    await session.delete(e)
    await session.commit()
    await storage.delete_keys(list(keys))
    await notify_family(child.family_id, {"type": "essay", "id": eid, "stage": "deleted"})
    return {"ok": True}


@router.get("/children/{child_id}/essay-typos")
async def typo_book(child_id: int, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """错别字本:所有批改过的作文里写错的字,按写错次数排。"""
    await load_child(child_id, user, session)
    rows = (await session.execute(select(Essay).where(Essay.child_id == child_id, Essay.stage == "done").order_by(Essay.id))).scalars().all()
    book: dict[tuple[str, str], dict] = {}
    seen = defaultdict(set)
    for e in rows:
        for t in (e.result or {}).get("typos") or []:
            wrong, right = str(t.get("wrong") or "").strip(), str(t.get("right") or "").strip()
            if not wrong or not right or wrong == right:
                continue
            k = (wrong, right)
            b = book.setdefault(k, {"wrong": wrong, "right": right, "words": [], "count": 0, "lastDay": e.day, "essays": []})
            b["count"] += 1
            b["lastDay"] = e.day
            w = str(t.get("word") or "").strip()
            if w and w not in b["words"]:
                b["words"].append(w)
            if e.id not in seen[k]:
                seen[k].add(e.id)
                b["essays"].append({"id": e.id, "title": e.title or (e.result or {}).get("title") or ""})
    items = sorted(book.values(), key=lambda b: (-b["count"], str(b["lastDay"])), reverse=False)
    return {"items": items, "total": sum(b["count"] for b in items)}

"""今日作业:家长布置(群消息识别 → 编辑 → 发布),孩子勾选完成。

每份清单有布置日和交作业日:默认交作业日是下一个上学日(按上学日历,周五布置的周一交、放假前布置的开学交)。
在交作业日之前的每一天,孩子的“今日作业”里都显示这份清单。
"""
import re
from datetime import date, timedelta

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import schoolcal
from ..db import get_session, now
from ..logic import todo_out
from ..models import SUBJECTS, Child, SchoolDay, Todo, TodoMeta, User
from ..realtime import notify_family
from ..security import current_user, load_child

router = APIRouter(prefix="/api", tags=["todos"])

SUBJECT_ALIASES = {"道德与法治": "道法", "品德": "道法", "思品": "道法"}
SUBJECT_LINE = re.compile(r"^(数学|语文|英语|科学|道法|道德与法治|品德|思品|其他)\s*(?:[::]\s*(.*))?$")
LEADING_NO = re.compile(r"^(?:[\d一二三四五六七八九十]+[、.．)）]|[(（][\d一二三四五六七八九十]+[)）]|[①-⑩])\s*")


def parse_group_message(text: str) -> list[dict]:
    """按 HANDOFF 5.6 的规则识别群消息。"""
    items: list[dict] = []
    cur: str | None = None

    def push(sub: str, raw: str):
        for part in re.split(r"[;;]", raw):
            t = LEADING_NO.sub("", part.strip()).strip()
            if t:
                items.append({"subject": sub, "text": t[:255]})

    for line in (ln.strip() for ln in text.splitlines()):
        if not line:
            continue
        m = SUBJECT_LINE.match(line)
        if m:
            cur = SUBJECT_ALIASES.get(m.group(1), m.group(1))
            if m.group(2):
                push(cur, m.group(2))
        elif cur and not re.match(r"^[【\[]", line):
            push(cur, line)
    return items


class ParseIn(BaseModel):
    text: str = Field(max_length=10000)


@router.post("/todos/parse")
async def parse(body: ParseIn, user: User = Depends(current_user)):
    items = parse_group_message(body.text)
    if not items:
        return {"items": [], "message": "没有识别到作业,请先写学科,再每行写一项"}
    subs = len({i["subject"] for i in items})
    return {"items": items, "message": f"识别到 {subs} 个学科,共 {len(items)} 项,还没发布"}


def _meta_out(m: TodoMeta) -> dict:
    return {"publishedBy": m.published_by, "publishedAt": m.published_at, "sourceText": m.source_text}


async def _list(session: AsyncSession, child: Child, day: date) -> dict:
    """day 这天孩子要做的作业:这天布置的,加上之前布置、还没到交作业日的(如周五布置的周末作业)。

    items/meta 是 day 当天布置的那份(家长编辑用);lists 是孩子这天要做的全部清单,快到期的在前。
    """
    start = day - timedelta(days=schoolcal.MAX_SPAN)
    ov = await schoolcal.overrides(session, child.family_id, start, day + timedelta(days=schoolcal.MAX_SPAN))
    metas = (await session.execute(select(TodoMeta).where(TodoMeta.child_id == child.id, TodoMeta.day >= start, TodoMeta.day <= day))).scalars().all()
    active = []
    for m in metas:
        due = m.due_day or schoolcal.next_school_day(m.day, ov)
        if m.day == day or due > day:
            active.append((m, due))
    rows = []
    if active:
        rows = (await session.execute(select(Todo).where(Todo.child_id == child.id, Todo.day.in_([m.day for m, _ in active])).order_by(Todo.sort, Todo.id))).scalars().all()
    lists = []
    for m, due in sorted(active, key=lambda p: (p[1], p[0].day)):
        items = [todo_out(t) for t in rows if t.day == m.day]
        if items:
            lists.append({"assignedDay": m.day, "dueDay": due, "dueAuto": m.due_day is None, "title": schoolcal.span_title(m.day, due, ov), "isToday": m.day == day, "items": items, "meta": _meta_out(m)})
    mine = next(((m, due) for m, due in active if m.day == day), None)
    info = schoolcal.day_info(day, ov)
    return {
        "day": day,
        "school": info["school"],
        "dayNote": info["reason"],
        "defaultDue": schoolcal.next_school_day(day, ov),
        "dueDay": mine[1] if mine else None,
        "dueAuto": mine[0].due_day is None if mine else True,
        "items": [todo_out(t) for t in rows if t.day == day],
        "meta": _meta_out(mine[0]) if mine else None,
        "lists": lists,
    }


@router.get("/children/{child_id}/todos")
async def list_todos(child_id: int, day: date | None = None, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    child = await load_child(child_id, user, session)
    return await _list(session, child, day or now().date())


class TodoItemIn(BaseModel):
    subject: str
    text: str = Field(max_length=255)


class PublishIn(BaseModel):
    items: list[TodoItemIn]
    sourceText: str = Field(default="", max_length=10000)
    dueDay: date | None = None  # 家长指定哪天交;不传 = 自动(下一个上学日,上学日历改了会跟着变)


@router.put("/children/{child_id}/todos")
async def publish(child_id: int, body: PublishIn, day: date | None = None, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    child = await load_child(child_id, user, session)
    day = day or now().date()
    old = (await session.execute(select(Todo).where(Todo.child_id == child_id, Todo.day == day))).scalars().all()
    done_map = {(t.subject, t.text): t for t in old if t.done}
    await session.execute(delete(Todo).where(Todo.child_id == child_id, Todo.day == day))
    order = {s: i for i, s in enumerate(SUBJECTS)}
    clean = [(i, it) for i, it in enumerate(body.items) if it.text.strip()]
    for sort, (_, it) in enumerate(sorted(clean, key=lambda p: (order.get(p[1].subject, 99), p[0]))):
        if it.subject not in SUBJECTS:
            raise HTTPException(422, f"学科不正确:{it.subject}")
        prev = done_map.get((it.subject, it.text.strip()))
        session.add(Todo(child_id=child_id, day=day, subject=it.subject, text=it.text.strip(), done=bool(prev), done_at=prev.done_at if prev else None, sort=sort))
    meta = await session.get(TodoMeta, (child_id, day))
    if not clean:
        # 清单清空了:连发布记录一起删掉,孩子端就当这天没有布置
        if meta is not None:
            await session.delete(meta)
        await session.commit()
        await notify_family(child.family_id, {"type": "todos", "childId": child_id, "day": str(day)})
        return await _list(session, child, day)
    if meta is None:
        meta = TodoMeta(child_id=child_id, day=day)
        session.add(meta)
    meta.due_day = None
    if body.dueDay is not None:
        if not day < body.dueDay <= day + timedelta(days=schoolcal.MAX_SPAN):
            raise HTTPException(422, f"交作业的日期要在布置日之后、{schoolcal.MAX_SPAN} 天以内")
        ov = await schoolcal.overrides(session, child.family_id, day, day + timedelta(days=schoolcal.MAX_SPAN))
        if body.dueDay != schoolcal.next_school_day(day, ov):
            meta.due_day = body.dueDay
    meta.published_by = user.display_name
    meta.published_at = now()
    meta.source_text = body.sourceText
    await session.commit()
    await notify_family(child.family_id, {"type": "todos", "childId": child_id, "day": str(day)})
    return await _list(session, child, day)


class TodoPatch(BaseModel):
    done: bool


@router.patch("/todos/{todo_id}")
async def toggle(todo_id: int, body: TodoPatch, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    t = await session.get(Todo, todo_id)
    if not t:
        raise HTTPException(404, "作业不存在")
    child = await load_child(t.child_id, user, session)
    t.done = body.done
    t.done_at = now() if body.done else None
    await session.commit()
    await notify_family(child.family_id, {"type": "todos", "childId": t.child_id, "day": str(t.day)})
    return todo_out(t)


# ---------- 上学日历 ----------


def _family_id(user: User) -> int:
    if not user.family_id:
        raise HTTPException(400, "管理员账号没有家庭,请用家长账号设置上学日历")
    return user.family_id


@router.get("/family/calendar")
async def get_calendar(month: str, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """某个月每天上不上学。month 形如 2026-12。"""
    try:
        first = date.fromisoformat(month + "-01")
    except ValueError:
        raise HTTPException(422, "月份格式应为 2026-12")
    nxt = (first.replace(day=28) + timedelta(days=4)).replace(day=1)
    ov = await schoolcal.overrides(session, _family_id(user), first, nxt - timedelta(days=1))
    days = []
    d = first
    while d < nxt:
        days.append(schoolcal.day_info(d, ov))
        d += timedelta(days=1)
    return {"month": month, "days": days, "hasOfficial": schoolcal.has_official(first)}


class CalendarIn(BaseModel):
    day: date
    school: bool | None = None  # None = 恢复成国家安排


@router.put("/family/calendar")
async def set_calendar(body: CalendarIn, user: User = Depends(current_user), session: AsyncSession = Depends(get_session)):
    """改某一天上不上学;和国家安排一样时就不存(恢复默认)。"""
    fid = _family_id(user)
    row = await session.get(SchoolDay, (fid, body.day))
    if body.school is None or body.school == schoolcal.official(body.day)[0]:
        if row:
            await session.delete(row)
    elif row:
        row.school = body.school
    else:
        session.add(SchoolDay(family_id=fid, day=body.day, school=body.school))
    await session.commit()
    # 交作业的日期按上学日历算,孩子端要跟着刷新
    await notify_family(fid, {"type": "todos"})
    ov = await schoolcal.overrides(session, fid, body.day, body.day)
    return schoolcal.day_info(body.day, ov)

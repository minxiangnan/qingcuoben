"""领域逻辑与序列化(接口返回统一 camelCase)。"""
import re
from datetime import date, timedelta
from difflib import SequenceMatcher

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from .db import now
from .jobs import enqueue
from .models import (
    M_PRACTICING,
    M_REMOVED,
    M_TODO,
    P_PRINTED,
    Q_BAD,
    Q_DOUBT,
    Q_OK,
    Q_SKIP,
    STAGE_DONE,
    Child,
    Homework,
    Mistake,
    Paper,
    Question,
    Todo,
    User,
)
from .security import file_url


def day_label(d: date) -> str:
    return f"{d.month}月{d.day}日"


def user_out(u: User) -> dict:
    return {
        "id": u.id,
        "username": u.username,
        "role": u.role,
        "displayName": u.display_name,
        "phone": u.phone,
        "familyId": u.family_id,
        "isActive": u.is_active,
        "lastLoginAt": u.last_login_at,
        "createdAt": u.created_at,
    }


def child_out(c: Child) -> dict:
    return {"id": c.id, "familyId": c.family_id, "name": c.name, "grade": c.grade, "isActive": c.is_active, "prefs": c.prefs or {}}


def todo_out(t: Todo) -> dict:
    return {"id": t.id, "subject": t.subject, "text": t.text, "done": t.done, "sort": t.sort}


def question_out(q: Question, mistake: Mistake | None = None) -> dict:
    return {
        "id": q.id,
        "homeworkId": q.homework_id,
        "index": q.idx,
        "label": q.label,
        "rect": {"x": q.rect_x, "y": q.rect_y, "w": q.rect_w, "h": q.rect_h},
        "status": q.status,
        "aiStatus": q.ai_status,
        "subject": q.subject,
        "stem": q.stem,
        "mine": q.mine,
        "right": q.right,
        "cause": q.cause,
        "steps": q.steps or [],
        "answer": q.answer,
        "knowledgePoint": q.knowledge_point,
        "causeType": q.cause_type,
        "doubtReason": q.doubt_reason,
        "skipNote": q.skip_note,
        "cropUrl": file_url(q.crop_key),
        "figureUrl": file_url(q.figure_key),
        "figureAiUrl": file_url(q.figure_ai_key) if q.figure_ai_status == "done" else "",
        "figureAiStatus": q.figure_ai_status,
        "overridden": q.overridden,
        "explainPending": q.explain_pending,
        "crossPage": q.cross_page,
        "fixed": q.fixed,
        "mistakeId": mistake.id if mistake and mistake.state != M_REMOVED else None,
        "mistakeState": mistake.state if mistake else None,
    }


def counts(qs: list[Question]) -> dict:
    c = {Q_OK: 0, Q_BAD: 0, Q_DOUBT: 0, Q_SKIP: 0, "fixed": 0}
    for q in qs:
        c[q.status] = c.get(q.status, 0) + 1
        if q.fixed and q.status == Q_OK:
            c["fixed"] += 1
    return c


def homework_out(hw: Homework, with_questions: bool = True, mistakes: dict[int, Mistake] | None = None) -> dict:
    qs = list(hw.questions) if with_questions else []
    out = {
        "id": hw.id,
        "childId": hw.child_id,
        "day": hw.day,
        "kind": hw.kind,
        "paperId": hw.paper_id,
        "batchId": hw.batch_id,
        "clientId": hw.client_id,
        "pageNo": hw.page_no,
        "imageUrl": file_url(hw.image_key or hw.original_key),
        "thumbUrl": file_url(hw.thumb_key or hw.image_key or hw.original_key),
        "width": hw.width,
        "height": hw.height,
        "stage": hw.stage,
        "error": hw.error,
        "unreadable": hw.unreadable,
        "subject": hw.recognized_subject,
        "title": hw.recognized_title,
        "createdAt": hw.created_at,
        "gradedAt": hw.graded_at,
        "supersededBy": hw.superseded_by,
        "counts": counts(qs),
    }
    if with_questions:
        mistakes = mistakes or {}
        out["questions"] = [question_out(q, mistakes.get(q.id)) for q in qs]
    return out


def mistake_out(m: Mistake, q: Question, hw: Homework | None, origin_stem: str = "") -> dict:
    return {
        "source": m.source or "homework",  # photo = 拍照框题录入的;variant = 巩固卷里做错的变式题
        "originMistakeId": m.origin_mistake_id,
        "originStem": origin_stem,
        "paperId": m.paper_id,
        "id": m.id,
        "childId": m.child_id,
        "questionId": m.question_id,
        "homeworkId": q.homework_id,
        "state": m.state,
        "subject": m.subject,
        "causeType": m.cause_type,
        "day": m.day,
        "dayLabel": day_label(m.day),
        "log": m.log or [],
        "masteredAt": m.mastered_at,
        "createdAt": m.created_at,
        "question": question_out(q, m),
        "pageImageUrl": file_url(hw.image_key) if hw else "",
        "homeworkTitle": hw.recognized_title if hw else "",
    }


def paper_items(p: Paper, originals: dict[int, Question]) -> list[dict]:
    """把练习卷摊平成带题号的题目列表(原题 + 变式题)。"""
    items: list[dict] = []
    no = 1
    for pi, pick in enumerate(p.picks or []):
        mid = pick["mistakeId"]
        q = originals.get(mid)
        # 题图:原题有图就印原题的图;变式题沿用原题的图(出题时标了 figure)也印。AI 清晰版画好了一起给,端上按设置选
        fig = {"figureUrl": file_url(q.figure_key), "figureAiUrl": file_url(q.figure_ai_key) if q.figure_ai_status == "done" else ""} if q and q.figure_key else {}
        if pick.get("includeOriginal") and q:
            items.append(
                {"no": no, "mistakeId": mid, "pick": pi, "kind": "orig", "vi": None, "text": q.stem, "answer": q.answer or q.right, **fig}
            )
            no += 1
        for vi, v in enumerate(pick.get("variants") or []):
            items.append(
                {"no": no, "mistakeId": mid, "pick": pi, "kind": "variant", "vi": vi, "text": v["text"], "answer": v["answer"], **(fig if v.get("figure") else {})}
            )
            no += 1
    return items


def paper_out(p: Paper, originals: dict[int, Question]) -> dict:
    picks = []
    for pick in p.picks or []:
        q = originals.get(pick["mistakeId"])
        picks.append(
            {
                "mistakeId": pick["mistakeId"],
                "includeOriginal": pick.get("includeOriginal", True),
                "original": {
                    "text": q.stem if q else "",
                    "answer": (q.answer or q.right) if q else "",
                    "knowledgePoint": q.knowledge_point if q else "",
                    "causeType": q.cause_type if q else "",
                },
                "variants": pick.get("variants") or [],
                "poolLeft": len(pick.get("pool") or []),
            }
        )
    return {
        "id": p.id,
        "childId": p.child_id,
        "subject": p.subject,
        "title": p.title,
        "day": p.day,
        "dayLabel": day_label(p.day),
        "status": p.status,
        "mode": p.mode,
        "perCount": p.per_count,
        "withAnswers": p.with_answers,
        "genStatus": p.gen_status,
        "genDone": p.gen_done,
        "genTotal": p.gen_total,
        "grading": p.grading,
        "picks": picks,
        "items": paper_items(p, originals),
        "result": p.result,
        "printedAt": p.printed_at,
        "returnedAt": p.returned_at,
        "createdAt": p.created_at,
    }


async def originals_for(session: AsyncSession, papers: list[Paper]) -> dict[int, Question]:
    ids = {pk["mistakeId"] for p in papers for pk in (p.picks or [])}
    if not ids:
        return {}
    rows = (await session.execute(select(Mistake, Question).join(Question, Mistake.question_id == Question.id).where(Mistake.id.in_(ids)))).all()
    return {m.id: q for m, q in rows}


async def start_practice(session: AsyncSession, p: Paper) -> None:
    """卷子出好(点了“确定”):卷子 → 待回传,里面的错题 → 巩固练习中。打不打印没法知道,出了卷子就能回传批改。"""
    p.status, p.printed_at = P_PRINTED, now()
    for pk in p.picks or []:
        m = await session.get(Mistake, pk["mistakeId"])
        if m and m.state in (M_TODO, M_PRACTICING):
            m.state = M_PRACTICING
            add_log(m, f"出了巩固卷 {p.id},做完拍照回传")


def add_log(m: Mistake, text: str):
    m.log = [*(m.log or []), {"d": day_label(now().date()), "t": text}]


_NORM = re.compile(r"[^0-9A-Za-z\u4e00-\u9fff]+")
_PREFIX = re.compile(r"^(填空|口算|判断|选择|计算|用竖式计算|竖式计算|应用题|解决问题)")


def norm_stem(stem: str) -> str:
    return _PREFIX.sub("", _NORM.sub("", stem or ""))


def same_question(a: str, b: str) -> bool:
    a, b = norm_stem(a), norm_stem(b)
    if len(a) < 4 or len(b) < 4:
        return False
    return a == b or a in b or b in a or SequenceMatcher(None, a, b).ratio() >= 0.86


async def find_duplicate(session: AsyncSession, q: Question, hw: Homework) -> Mistake | None:
    """孩子订正后重拍同一页、同一道题还是错的:沿用原来的错题,不重复入库。"""
    rows = (
        await session.execute(
            select(Mistake, Question)
            .join(Question, Question.id == Mistake.question_id)
            .where(Mistake.child_id == hw.child_id, Mistake.state.in_((M_TODO, M_PRACTICING)), Mistake.question_id != q.id)
            .order_by(Mistake.id.desc())
            .limit(200)
        )
    ).all()
    for m, old in rows:
        if same_question(old.stem, q.stem):
            return m
    return None


async def queue_clarify(session: AsyncSession, q: Question, child: Child | None) -> bool:
    """设置里打开了“题图 AI 清晰版”、这道题有题图、还没做过,就排进后台任务(生图要两三分钟,不耽误批改)。"""
    if not q.figure_key or not child or not (child.prefs or {}).get("aiFigure") or q.figure_ai_status in ("wait", "done", "rejected"):
        return False
    q.figure_ai_status = "wait"
    enqueue(session, "clarify_figure", str(q.id))
    return True


async def ensure_mistake(session: AsyncSession, q: Question, hw: Homework) -> Mistake:
    m = (await session.execute(select(Mistake).where(Mistake.question_id == q.id))).scalar_one_or_none()
    if m is None:
        dup = await find_duplicate(session, q, hw)
        if dup is not None:
            if not (dup.log and dup.log[-1].get("t", "").startswith("重新拍照检查")):
                add_log(dup, "重新拍照检查,这道题还是没做对")
            return dup
    if m is None:
        m = Mistake(
            question_id=q.id,
            child_id=hw.child_id,
            day=hw.day,
            subject=q.subject or hw.recognized_subject,
            cause_type=q.cause_type,
            state=M_TODO,
            log=[],
        )
        session.add(m)
    elif m.state == M_REMOVED:
        m.state = M_TODO
        add_log(m, "重新加入错题集")
    m.cause_type = q.cause_type
    await queue_clarify(session, q, await session.get(Child, hw.child_id))
    return m


async def mark_question_ok(session: AsyncSession, q: Question):
    m = (await session.execute(select(Mistake).where(Mistake.question_id == q.id))).scalar_one_or_none()
    if m and m.state != M_REMOVED:
        m.state = M_REMOVED
        add_log(m, "改判为正确,已移出错题集")


ACTIVE_MISTAKE_STATES = (M_TODO, M_PRACTICING)


_KEY_DROP = re.compile(r"[\s=＝_＿()（）\[\]【】,，.。:：;；!！?？、\"“”'‘’]+")


_OPS = str.maketrans({"−": "-", "–": "-", "—": "-", "－": "-", "x": "×", "X": "×", "*": "×", "＊": "×", "/": "÷", "＋": "+"})


def _stem_key(stem: str) -> str:
    """认同一道题用:去掉空白、括号、等号等,保留数字和运算符(口算题短,不能把 + - × ÷ 也去掉)。"""
    return _KEY_DROP.sub("", (stem or "").translate(_OPS)).lower()


def _same_item(a: Question, b: Question) -> bool:
    ka, kb = _stem_key(a.stem), _stem_key(b.stem)
    if len(ka) >= 2 and ka == kb:
        return True
    return same_question(a.stem, b.stem)


def _pair_up(old_qs: list[Question], new_qs: list[Question]) -> list[tuple[Question, Question]]:
    """旧页每道题在新页里找同一道题,一题只配一次。"""
    pairs, used = [], set()
    for o in old_qs:
        for n in new_qs:
            if n.id not in used and _same_item(o, n):
                pairs.append((o, n))
                used.add(n.id)
                break
    return pairs


async def release_superseded(session: AsyncSession, hw_id: int) -> None:
    """撤掉“被 hw_id 这页替代”的标记。先查出是哪几页再按主键改:superseded_by 没有索引,
    直接 UPDATE ... WHERE superseded_by=? 会锁整张表,几页同时批完就会死锁。"""
    ids = (await session.execute(select(Homework.id).where(Homework.superseded_by == hw_id))).scalars().all()
    if ids:
        await session.execute(update(Homework).where(Homework.id.in_(ids)).values(superseded_by=None))


RECHECK_DAYS = 14  # 订正后重拍往前找多少天:周六写周日改、长假里隔几天再改都能对上


async def link_recheck(session: AsyncSession, hw: Homework, new_qs: list[Question]) -> Homework | None:
    """孩子订正完又拍了同一页:找到之前拍的那页(往前 RECHECK_DAYS 天内),上次错、这次对的题标成“改对了”,错题里记一笔。

    同一天拍的:新页替代旧页,当天列表里只留新拍的。隔天拍的(如周六写、周日改):不替代,
    前一天的记录照常保留在那天。不是同一页(题目对不上一大半)就不动。返回对上的旧页。
    """
    # 这页重新批改时,先撤掉它上次的替代关系
    await release_superseded(session, hw.id)
    if not new_qs:
        return None
    stmt = select(Homework).where(
        Homework.child_id == hw.child_id,
        Homework.day >= hw.day - timedelta(days=RECHECK_DAYS),
        Homework.day <= hw.day,
        Homework.kind == "homework",
        Homework.stage == STAGE_DONE,
        Homework.superseded_by.is_(None),
        Homework.id < hw.id,
        Homework.recognized_subject == hw.recognized_subject,
    )
    if hw.batch_id:  # 同一批连拍的是不同的页
        stmt = stmt.where(Homework.batch_id != hw.batch_id)
    cands = (await session.execute(stmt.order_by(Homework.id.desc()))).scalars().all()
    best, best_pairs = None, []
    for c in cands:
        old_qs = list((await session.execute(select(Question).where(Question.homework_id == c.id))).scalars())
        if not old_qs:
            continue
        pairs = _pair_up(old_qs, new_qs)
        # 旧页的题大部分在新页里都找得到,新页也大部分是旧页的题,才算同一页
        if len(pairs) >= max(1, 0.6 * len(old_qs)) and len(pairs) >= 0.5 * len(new_qs) and len(pairs) > len(best_pairs):
            best, best_pairs = c, pairs
    if best is None:
        return None
    if best.day == hw.day:
        best.superseded_by = hw.id
    for old, new in best_pairs:
        if old.status != Q_BAD or new.status != Q_OK:
            continue
        new.fixed = True
        m = (await session.execute(select(Mistake).where(Mistake.question_id == old.id))).scalar_one_or_none()
        if m is None:  # 旧题当时是并到更早的同一道错题上的
            m = await find_duplicate(session, new, hw)
        logged = m is not None and m.log and m.log[-1].get("t", "").startswith("订正后重新拍照")
        if m is not None and m.state in ACTIVE_MISTAKE_STATES and not logged:
            add_log(m, "订正后重新拍照检查,这道题改对了")
    return best

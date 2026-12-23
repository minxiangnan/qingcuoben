"""后台任务:作业批改、错因补全、练习卷出题、练习卷回传批改。"""
import logging
import re

from sqlalchemy import delete, select

from . import ai, imaging, storage
from .config import get_settings
from .db import SessionLocal, now
from .jobs import NoRetry, enqueue, handler, on_fail, remember, wake
from .logic import add_log, ensure_mistake, link_recheck, paper_items, queue_clarify
from .models import (
    CAUSE_TYPES,
    M_MASTERED,
    M_PRACTICING,
    M_TODO,
    P_RETURNED,
    Q_BAD,
    Q_DOUBT,
    Q_OK,
    Q_SKIP,
    STAGE_DONE,
    STAGE_FAIL,
    SUBJECTS,
    Child,
    Essay,
    Homework,
    Job,
    Mistake,
    Paper,
    Question,
)
from .realtime import notify_family

log = logging.getLogger(__name__)


def _clip(v: float) -> float:
    return max(0.0, min(1.0, v))


def _strip_label(stem: str, label: str) -> str:
    """题目开头抄进来的题号去掉(题号另外显示):“9. 用右边……”→“用右边……”;题号是“二、2”“2（1）”时,开头的“2.”也去掉。"""
    stem = stem.strip()
    m = re.match(r"^[(（]?(\d+)[)）]?\s*[.．、:：]\s*", stem)
    if m and m.group(1) in re.findall(r"\d+", label or ""):
        stem = stem[m.end():]
    return stem


def _rect(raw) -> tuple[float, float, float, float]:
    try:
        x1, y1, x2, y2 = [float(v) for v in raw][:4]
    except (TypeError, ValueError):
        return 0, 0, 0, 0
    if max(x1, y1, x2, y2) > 1.5:  # 百分比 → 0~1
        x1, y1, x2, y2 = x1 / 100, y1 / 100, x2 / 100, y2 / 100
    x1, x2 = sorted((_clip(x1), _clip(x2)))
    y1, y2 = sorted((_clip(y1), _clip(y2)))
    return x1, y1, x2 - x1, y2 - y1


def _cause_type(raw, st: str) -> str:
    """模型可能用全角斜杠或只写前半段,做一次宽松匹配。"""
    if st == Q_OK or st == Q_SKIP:
        return ""
    t = str(raw or "").replace("\uff0f", "/").replace(" ", "")
    for c in CAUSE_TYPES:
        if t == c or (t and (t in c or c in t or c[:2] == t[:2])):
            return c
    return CAUSE_TYPES[2]


def figure_key(hw: Homework, idx: int) -> str:
    """题图的存储位置。从高清原图上原样截的用 _figo;换了截法就换个名字,端上不会还显示缓存的旧图。"""
    return f"{hw.original_key.rsplit('.', 1)[0]}_q{idx}_figo.jpg"


async def _prepare_image(hw: Homework):
    """读原图 → 摆正、裁边矫正、限尺寸 → 存处理后图和缩略图。返回 PIL 图。"""
    data, _ = await storage.get_bytes(hw.original_key)
    img = imaging.limit_size(imaging.page_hires(data))
    base = hw.original_key.rsplit(".", 1)[0]
    hw.image_key = f"{base}_page.jpg"
    hw.thumb_key = f"{base}_thumb.jpg"
    hw.width, hw.height = img.size
    await storage.put_bytes(hw.image_key, imaging.to_jpeg(img))
    await storage.put_bytes(hw.thumb_key, imaging.thumbnail(img))
    return img


async def _neighbor_jpeg(hw: Homework | None) -> bytes | None:
    """相邻页给模型参考用的图。读不出来就当没有,不影响本页批改。"""
    if hw is None:
        return None
    try:
        data, _ = await storage.get_bytes(hw.image_key or hw.original_key)
        return imaging.for_model(imaging.load_upright(data), 1400)
    except Exception:  # noqa: BLE001
        log.warning("读取相邻页 %s 失败", hw.id)
        return None


async def _family_of(session, child_id: int) -> int | None:
    c = await session.get(Child, child_id)
    return c.family_id if c else None


@handler("grade_homework")
async def grade_homework(job: Job):
    hw_id = int(job.ref)
    async with SessionLocal() as session:
        hw = await session.get(Homework, hw_id)
        if not hw:
            raise NoRetry("照片记录不存在")
        child = await session.get(Child, hw.child_id)
        img = await _prepare_image(hw)
        ok, why = imaging.quality_check(img)
        if not ok:
            hw.stage, hw.unreadable, hw.error = STAGE_FAIL, True, why
            await session.commit()
            await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})
            return
        await session.commit()

        # 连拍的一批:把上一页、下一页也给模型看,题目跨页才能看全
        prev_jpeg = next_jpeg = None
        total = 1
        if hw.batch_id:
            pages = (
                (await session.execute(select(Homework).where(Homework.child_id == hw.child_id, Homework.batch_id == hw.batch_id, Homework.kind == hw.kind)))
                .scalars()
                .all()
            )
            total = max(len(pages), int((job.payload or {}).get("pageCount") or 1))
            by_no = {p.page_no: p for p in pages if p.id != hw.id}
            prev_jpeg = await _neighbor_jpeg(by_no.get(hw.page_no - 1))
            next_jpeg = await _neighbor_jpeg(by_no.get(hw.page_no + 1))

        result = (job.payload or {}).get("result")  # 上次模型已经批完、写库时失败了
        if result is None:
            result = await ai.grade_page(
                f"hw:{hw.id}", imaging.with_grid(img), child.grade, page_no=hw.page_no, page_total=total, prev_jpeg=prev_jpeg, next_jpeg=next_jpeg
            )
            await remember(job, result=result)
        cross_ok = bool(prev_jpeg or next_jpeg)

        if result.get("unreadable"):
            hw.stage, hw.unreadable = STAGE_FAIL, True
            hw.error = (result.get("unreadableReason") or "这一页看不清,请重拍")[:250]
            await session.commit()
            await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})
            return

        subject = result.get("subject") if result.get("subject") in SUBJECTS else "其他"
        hw.recognized_subject = subject
        hw.recognized_title = str(result.get("title") or "")[:120]
        await session.execute(delete(Question).where(Question.homework_id == hw.id))
        await session.flush()

        need_explain: list[Question] = []
        bad_qs: list[Question] = []
        all_qs: list[Question] = []
        hires = None  # 高清整页,有题图时才读
        for i, raw in enumerate(result.get("questions") or []):
            st = raw.get("status")
            if st not in (Q_OK, Q_BAD, Q_DOUBT, Q_SKIP):
                st = Q_DOUBT
            x, y, w, h = _rect(raw.get("rect"))
            ct = _cause_type(raw.get("causeType"), st)
            steps = [str(s) for s in (raw.get("steps") or []) if str(s).strip()]
            q = Question(
                homework_id=hw.id,
                idx=i,
                label=str(raw.get("label") or i + 1)[:16],
                rect_x=x,
                rect_y=y,
                rect_w=w,
                rect_h=h,
                status=st,
                ai_status=st,
                subject=subject,
                stem=_strip_label(str(raw.get("stem") or ""), str(raw.get("label") or "")),
                mine=str(raw.get("mine") or ""),
                right=str(raw.get("right") or ""),
                cause=str(raw.get("cause") or ""),
                steps=steps,
                answer=str(raw.get("answer") or raw.get("right") or ""),
                knowledge_point=str(raw.get("knowledgePoint") or "")[:120],
                cause_type=ct,
                doubt_reason=str(raw.get("doubtReason") or "")[:250],
                skip_note=str(raw.get("skipNote") or "")[:250],
                cross_page=cross_ok and raw.get("crossPage") is True,
            )
            if w > 0.01 and h > 0.005:
                crop = imaging.crop_rect(img, x, y, w, h)
                if crop:
                    q.crop_key = f"{hw.original_key.rsplit('.', 1)[0]}_q{i}.jpg"
                    await storage.put_bytes(q.crop_key, crop)
            # 题目里的图单独截出来(从高清原图上截,再变清楚),和整理后的题目一起显示
            fx, fy, fw, fh = _rect(raw.get("figure"))
            if fw > 0.02 and fh > 0.02:
                if hires is None:
                    hires = imaging.page_hires((await storage.get_bytes(hw.original_key))[0])
                fig = imaging.figure_jpeg(hires, fx, fy, fw, fh)
                if fig:
                    q.figure_key = figure_key(hw, i)
                    q.figure_rect = [fx, fy, fw, fh]
                    await storage.put_bytes(q.figure_key, fig)
            session.add(q)
            all_qs.append(q)
            if st == Q_BAD:
                bad_qs.append(q)
                if not q.cause or not q.steps:
                    q.explain_pending = True
                    need_explain.append(q)
        await session.flush()
        for q in bad_qs:
            await ensure_mistake(session, q, hw)
        # 订正后又拍了同一页(当天或前几天拍过):改对的题标出来,同一天的旧页被替代
        await link_recheck(session, hw, all_qs)
        for q in need_explain:
            enqueue(session, "explain_question", str(q.id))
        hw.stage, hw.error, hw.graded_at = STAGE_DONE, "", now()
        await session.commit()
        wake()
        await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})


@on_fail("grade_homework")
async def grade_homework_failed(job: Job):
    async with SessionLocal() as session:
        hw = await session.get(Homework, int(job.ref))
        if hw and hw.stage != STAGE_DONE:
            hw.stage = STAGE_FAIL
            if not hw.error:
                hw.error = "批改没成功,点一下重试"
            await session.commit()
            await notify_family(await _family_of(session, hw.child_id), {"type": "homework", "id": hw.id, "stage": hw.stage, "batchId": hw.batch_id})


# ---------- 作文 ----------


@handler("essay_outline")
async def essay_outline(job: Job):
    """写之前:按年级列提纲。"""
    async with SessionLocal() as session:
        e = await session.get(Essay, int(job.ref))
        if not e:
            return
        child = await session.get(Child, e.child_id)
        try:
            out = await ai.essay_outline(f"essay:{e.id}", child.grade, e.title, e.requirement)
        except ai.AiError:
            if job.attempts >= get_settings().job_max_attempts:
                e.outline_status = "fail"
                await session.commit()
                await notify_family(child.family_id, {"type": "essay", "id": e.id})
            raise
        e.outline = out
        e.outline_status = "done"
        await session.commit()
        await notify_family(child.family_id, {"type": "essay", "id": e.id})


def _essay_rect(raw) -> list[float] | None:
    x, y, w, h = _rect(raw)
    return [round(x, 4), round(y, 4), round(w, 4), round(h, 4)] if w > 0.003 and h > 0.003 else None


@handler("essay_grade")
async def essay_grade(job: Job):
    """写完了:整篇作文一起批改(错别字、要改的句子、亮点、总评、示范修改),和同题目的上一篇比一比。"""
    async with SessionLocal() as session:
        e = await session.get(Essay, int(job.ref))
        if not e or not e.pages:
            return
        child = await session.get(Child, e.child_id)
        grids, pages = [], []
        for p in e.pages:
            data, _ = await storage.get_bytes(p["original"])
            img = imaging.limit_size(imaging.auto_crop_document(imaging.limit_size(imaging.load_upright(data), 3200)))
            base = p["original"].rsplit(".", 1)[0]
            key, thumb = f"{base}_page.jpg", f"{base}_thumb.jpg"
            await storage.put_bytes(key, imaging.to_jpeg(img))
            await storage.put_bytes(thumb, imaging.thumbnail(img))
            pages.append({**p, "key": key, "thumb": thumb, "w": img.size[0], "h": img.size[1]})
            grids.append(imaging.with_grid(img))
        e.pages = pages
        try:
            r = await ai.grade_essay(f"essay:{e.id}", child.grade, grids, e.title)
        except ai.AiError:
            if job.attempts >= get_settings().job_max_attempts:
                e.stage, e.error = "fail", "批改没成功,点一下重试"
                await session.commit()
                await notify_family(child.family_id, {"type": "essay", "id": e.id, "stage": e.stage})
            raise
        if r.get("unreadable"):
            e.stage, e.error = "fail", str(r.get("unreadableReason") or "照片看不清,请重新拍")[:250]
            await session.commit()
            await notify_family(child.family_id, {"type": "essay", "id": e.id, "stage": e.stage})
            return
        typos = []
        for t in r.get("typos") or []:
            wrong, right = str(t.get("wrong") or "").strip(), str(t.get("right") or "").strip()
            if not wrong or not right or wrong == right:
                continue
            page = int(t.get("page") or 1) if str(t.get("page") or "1").isdigit() else 1
            typos.append({"wrong": wrong[:8], "right": right[:8], "word": str(t.get("word") or "")[:20], "sentence": str(t.get("sentence") or "")[:200],
                          "page": max(1, min(len(pages), page)), "rect": _essay_rect(t.get("rect"))})
        level = r.get("level") if r.get("level") in ("优", "良", "中", "加油") else "良"
        try:
            stars = max(1, min(5, int(r.get("stars") or 3)))
        except (TypeError, ValueError):
            stars = 3
        result = {
            "title": str(r.get("title") or e.title or "")[:128],
            "level": level,
            "stars": stars,
            "wordCount": int(r.get("wordCount") or 0) if str(r.get("wordCount") or "0").isdigit() else 0,
            "onTopic": r.get("onTopic") is not False,
            "summary": str(r.get("summary") or ""),
            "typos": typos,
            "sentences": [s for s in (r.get("sentences") or []) if isinstance(s, dict) and s.get("original")][:6],
            "highlights": [h for h in (r.get("highlights") or []) if isinstance(h, dict) and h.get("text")][:4],
            "suggestions": [str(x) for x in (r.get("suggestions") or []) if str(x).strip()][:3],
            "polished": r.get("polished") if isinstance(r.get("polished"), dict) else None,
        }
        if not e.title:
            e.title = result["title"]
        # 同一个题目之前交过:比一比这次有没有进步
        from .routers.essays import norm_title

        prev = None
        for old in (await session.execute(select(Essay).where(Essay.child_id == e.child_id, Essay.stage == "done", Essay.id < e.id).order_by(Essay.id.desc()))).scalars():
            if norm_title(old.title) and norm_title(old.title) == norm_title(e.title):
                prev = old
                break
        if prev is not None:
            pr = prev.result or {}
            result["prev"] = {"id": prev.id, "level": pr.get("level", ""), "stars": pr.get("stars", 0), "typoCount": len(pr.get("typos") or []), "day": str(prev.day)}
        e.text = str(r.get("text") or "")
        e.result = result
        e.stage, e.error, e.graded_at = "done", "", now()
        await session.commit()
        await notify_family(child.family_id, {"type": "essay", "id": e.id, "stage": e.stage, "batchId": e.batch_id})


@handler("clarify_figure")
async def clarify_figure(job: Job):
    """题图 AI 清晰版:批改模型先把题图描述清楚 → 生图模型照着原图和描述画清楚 → 批改模型核对印刷内容和原图一致才用;
    画错了再画一次,还不对就继续用原图(标成 rejected,不再反复画)。"""
    async with SessionLocal() as session:
        q = await session.get(Question, int(job.ref))
        if not q or not q.figure_key:
            return
        hw = await session.get(Homework, q.homework_id)
        child = await session.get(Child, hw.child_id) if hw else None
        if not child or not (child.prefs or {}).get("aiFigure"):  # 排队期间开关被关了
            if q.figure_ai_status == "wait":
                q.figure_ai_status = ""
                await session.commit()
            return
        original, _ = await storage.get_bytes(q.figure_key)
        desc = await ai.describe_figure(f"q:{q.id}", original)
        clear = None
        problems: list = []
        for _ in range(2):
            png = await ai.clarify_figure(f"q:{q.id}", original, desc)
            cand = imaging.to_jpeg(imaging.limit_size(imaging.trim_white(imaging.load_upright(png)), 1600), 92)
            check = await ai.check_figure(f"q:{q.id}", original, cand)
            if check.get("same") is True:
                clear = cand
                break
            problems = check.get("problems") or ["和原图对不上"]
        if clear is None:
            log.info("题图清晰版和原图对不上,继续用原图 q%s:%s", q.id, problems)
            q.figure_ai_status = "rejected"
        else:
            key = q.figure_key.rsplit(".", 1)[0] + "_ai.jpg"
            await storage.put_bytes(key, clear)
            q.figure_ai_key, q.figure_ai_status = key, "done"
        await session.commit()
        await notify_family(child.family_id, {"type": "mistakes", "childId": child.id})


@on_fail("clarify_figure")
async def clarify_figure_failed(job: Job):
    async with SessionLocal() as session:
        q = await session.get(Question, int(job.ref))
        if q and q.figure_ai_status == "wait":
            q.figure_ai_status = "fail"  # 下次再打开开关、或这道题再进错题集时会重做
            await session.commit()


@handler("reclean_question")
async def reclean_question(job: Job):
    """已有题目重新整理:截出这道题所在的整条区域(上下多留一些,防止原来框得太紧漏字),
    让模型完整抄录题目、标出题图,再把题图截出来保存。"""
    async with SessionLocal() as session:
        q = await session.get(Question, int(job.ref))
        if not q:
            return
        hw = await session.get(Homework, q.homework_id)
        if not hw or not hw.image_key:
            return
        data, _ = await storage.get_bytes(hw.image_key)
        page = imaging.load_upright(data)
        W, H = page.size
        top = max(0.0, q.rect_y - 0.06)
        bottom = min(1.0, q.rect_y + q.rect_h + 0.06)
        if bottom - top < 0.05:
            return
        region = page.crop((0, int(top * H), W, int(bottom * H)))
        res = await ai.reclean_question(f"q:{q.id}", imaging.with_grid(region), q.label, q.stem)
        stem = _strip_label(str(res.get("stem") or ""), q.label)
        # 新抄的明显更短就不换(多半是没认出这道题),免得越整理越少
        if stem and len(stem) >= 0.6 * len(q.stem or ""):
            q.stem = stem
        fx, fy, fw, fh = _rect(res.get("figure"))
        if fw > 0.02 and fh > 0.02:
            # 框是相对截出来的那条区域的,换算成整页坐标,再从高清原图上截
            span = bottom - top
            hires = imaging.hires_of(hw.kind, (await storage.get_bytes(hw.original_key))[0]) if hw.original_key else page
            fig = imaging.figure_jpeg(hires, fx, top + fy * span, fw, fh * span)
            if fig:
                old = [k for k in (q.figure_key, q.figure_ai_key) if k]
                q.figure_key = figure_key(hw, q.idx)
                q.figure_rect = [fx, top + fy * span, fw, fh * span]
                await storage.put_bytes(q.figure_key, fig)
                await storage.delete_keys([k for k in old if k != q.figure_key])
                q.figure_ai_key, q.figure_ai_status = "", ""  # 题图换了,清晰版作废,按设置重做
                await queue_clarify(session, q, await session.get(Child, hw.child_id))
        await session.commit()
        await notify_family(await _family_of(session, hw.child_id), {"type": "mistakes", "childId": hw.child_id})


@handler("explain_question")
async def explain_question(job: Job):
    async with SessionLocal() as session:
        q = await session.get(Question, int(job.ref))
        if not q:
            return
        hw = await session.get(Homework, q.homework_id)
        child = await session.get(Child, hw.child_id)
        crop = None
        if q.crop_key:
            crop, _ = await storage.get_bytes(q.crop_key)
        data = await ai.explain(f"q:{q.id}", child.grade, q.subject, q.stem, q.mine, crop)
        q.right = q.right or str(data.get("right") or "")
        q.cause = str(data.get("cause") or q.cause)
        q.steps = [str(s) for s in (data.get("steps") or q.steps or [])]
        q.answer = str(data.get("answer") or q.answer or q.right)
        q.knowledge_point = q.knowledge_point or str(data.get("knowledgePoint") or "")[:120]
        if data.get("causeType") in CAUSE_TYPES:
            q.cause_type = data["causeType"]
        q.explain_pending = False
        m = (await session.execute(select(Mistake).where(Mistake.question_id == q.id))).scalar_one_or_none()
        if m:
            m.cause_type = q.cause_type
        await session.commit()
        await notify_family(child.family_id, {"type": "homework", "id": hw.id, "stage": hw.stage})


@on_fail("explain_question")
async def explain_failed(job: Job):
    async with SessionLocal() as session:
        q = await session.get(Question, int(job.ref))
        if q:
            q.explain_pending = False
            await session.commit()


@handler("gen_paper")
async def gen_paper(job: Job):
    async with SessionLocal() as session:
        p = await session.get(Paper, job.ref)
        if not p:
            return
        child = await session.get(Child, p.child_id)
        picks = [dict(pk) for pk in (p.picks or [])]
        p.gen_total = len(picks)
        p.gen_done = sum(1 for pk in picks if pk.get("variants") or p.mode == "orig")
        await session.commit()
        for i, pk in enumerate(picks):
            if p.mode == "orig" or pk.get("variants"):
                continue
            m = await session.get(Mistake, pk["mistakeId"])
            q = await session.get(Question, m.question_id) if m else None
            if not q:
                continue
            n = int(pk.get("count") or p.per_count)
            fig = (await storage.get_bytes(q.figure_key))[0] if q.figure_key else None
            vs = await ai.gen_variants(
                f"paper:{p.id}", child.grade, q.subject, q.stem, q.answer or q.right, q.knowledge_point, q.cause_type, q.cause, n + 2, [], fig
            )
            if not vs:
                raise RuntimeError("出题失败:模型没有返回题目")
            if not (await session.execute(select(Paper.id).where(Paper.id == p.id))).scalar():
                return  # 出题的时候孩子退出、卷子删掉了
            pk["variants"], pk["pool"] = vs[:n], vs[n:]
            picks[i] = pk
            p.picks = [dict(x) for x in picks]
            p.gen_done = i + 1
            await session.commit()
            await notify_family(child.family_id, {"type": "paper", "id": p.id, "genDone": p.gen_done, "genTotal": p.gen_total})
        p.gen_done = p.gen_total
        p.gen_status = "ready"
        await session.commit()
        await notify_family(child.family_id, {"type": "paper", "id": p.id, "genStatus": "ready"})


@on_fail("gen_paper")
async def gen_paper_failed(job: Job):
    async with SessionLocal() as session:
        p = await session.get(Paper, job.ref)
        if p:
            p.gen_status = "failed"
            await session.commit()
            await notify_family(await _family_of(session, p.child_id), {"type": "paper", "id": p.id, "genStatus": "failed"})


@handler("grade_paper_return")
async def grade_paper_return(job: Job):
    async with SessionLocal() as session:
        p = await session.get(Paper, job.ref)
        if not p:
            return
        child = await session.get(Child, p.child_id)
        hws = (
            (await session.execute(select(Homework).where(Homework.paper_id == p.id, Homework.batch_id == job.payload.get("batchId", "")).order_by(Homework.page_no)))
            .scalars()
            .all()
        )
        mids = [pk["mistakeId"] for pk in p.picks or []]
        rows = (await session.execute(select(Mistake, Question).join(Question, Mistake.question_id == Question.id).where(Mistake.id.in_(mids)))).all()
        originals = {m.id: q for m, q in rows}
        mistakes = {m.id: m for m, _ in rows}
        items = paper_items(p, originals)

        # 回传的几页一次交给模型:题干在前一页、答案在后一页的题才能对上。页数很多时分段,相邻两段重叠一页。
        jpegs = []
        for hw in hws:
            jpegs.append(imaging.for_model(await _prepare_image(hw)))
            await session.commit()
        judged: dict[int, dict] = {}
        step = 4
        for start in range(0, max(len(jpegs), 1), step):
            chunk = jpegs[max(0, start - 1) : start + step]
            if not chunk:
                break
            data = await ai.grade_paper_pages(f"paper:{p.id}", chunk, items, child.grade)
            for it in data.get("items") or []:
                try:
                    no = int(it.get("no"))
                except (TypeError, ValueError):
                    continue
                old = judged.get(no)
                # 已经有明确结论的题,不让后一段的“看不清/没做”盖掉
                if old is not None and (it.get("ok") is None or (old["ok"] is not None and not str(it.get("mine") or "").strip())):
                    continue
                judged[no] = {"mine": str(it.get("mine") or ""), "ok": it.get("ok"), "cause": str(it.get("cause") or "")}
        for hw in hws:
            hw.stage, hw.graded_at = STAGE_DONE, now()
            hw.recognized_subject, hw.recognized_title = p.subject, f"{p.title} · 回传第 {hw.page_no} 页"
        await session.commit()

        out_items, failed, passed = [], [], []
        by_mistake: dict[int, list[dict]] = {}
        for it in items:
            j = judged.get(it["no"], {"mine": "", "ok": None, "cause": ""})
            row = {**it, **j, "ok": bool(j.get("ok")) if j.get("ok") is not None else None}
            out_items.append(row)
            by_mistake.setdefault(it["mistakeId"], []).append(row)
        for mid, rows_ in by_mistake.items():
            m = mistakes.get(mid)
            if not m:
                continue
            all_ok = all(r["ok"] is True for r in rows_)
            n_ok = sum(1 for r in rows_ if r["ok"] is True)
            if all_ok:
                passed.append(mid)
                m.state, m.mastered_at = M_MASTERED, now()
                add_log(m, f"巩固卷 {p.id} 回传:关联 {len(rows_)} 题全对,已掌握")
            else:
                failed.append(mid)
                if m.state in (M_PRACTICING, M_TODO):
                    m.state = M_TODO
                causes = [r["cause"] for r in rows_ if r["ok"] is not True and r.get("cause")]
                orig_wrong = any(r["kind"] != "variant" and r["ok"] is False for r in rows_)
                var_wrong = [r for r in rows_ if r["kind"] == "variant" and r["ok"] is False]
                add_log(
                    m,
                    f"巩固卷 {p.id} 回传:{n_ok}/{len(rows_)} 题做对"
                    + (",原题又做错了" if orig_wrong else "")
                    + (f",变式题错了 {len(var_wrong)} 道(已加入错题集,标着“变式题”)" if var_wrong else "")
                    + (f",{causes[0]}" if causes else ""),
                )
                # 做错的变式题单独进错题集,标明是变式题、来自哪张卷子、是哪道原错题的变式
                await _add_variant_mistakes(session, p, hws, m, originals.get(mid), var_wrong)
        p.result = {"items": out_items, "failedMistakeIds": failed, "passedMistakeIds": passed}
        p.status, p.returned_at, p.grading = P_RETURNED, now(), False
        await session.commit()
        await notify_family(child.family_id, {"type": "paper", "id": p.id, "status": p.status, "returned": True})


async def _add_variant_mistakes(session, p: Paper, hws: list[Homework], origin: Mistake, oq: Question | None, wrong: list[dict]) -> None:
    if not wrong or not hws:
        return
    have = set(
        (
            await session.execute(select(Question.stem).join(Mistake, Mistake.question_id == Question.id).where(Mistake.paper_id == p.id, Mistake.origin_mistake_id == origin.id))
        ).scalars()
    )
    for r in wrong:
        text = str(r.get("text") or "")
        if not text or text in have:  # 重新批改同一次回传:不重复加
            continue
        q = Question(
            homework_id=hws[0].id,
            idx=1000 + int(r.get("no") or 0),
            label=str(r.get("no") or ""),
            status=Q_BAD,
            ai_status=Q_BAD,
            subject=(oq.subject if oq else "") or p.subject,
            stem=text,
            mine=str(r.get("mine") or ""),
            right=str(r.get("answer") or ""),
            answer=str(r.get("answer") or ""),
            cause=str(r.get("cause") or ""),
            steps=[],
            knowledge_point=(oq.knowledge_point if oq else "")[:120],
            cause_type=origin.cause_type or (oq.cause_type if oq else "") or CAUSE_TYPES[2],
            explain_pending=True,
        )
        session.add(q)
        await session.flush()
        vm = Mistake(
            question_id=q.id,
            child_id=origin.child_id,
            day=now().date(),
            subject=q.subject,
            cause_type=q.cause_type,
            state=M_TODO,
            source="variant",
            origin_mistake_id=origin.id,
            paper_id=p.id,
            log=[],
        )
        add_log(vm, f"巩固卷 {p.id} 里的变式题做错了,已加入错题集")
        session.add(vm)
        enqueue(session, "explain_question", str(q.id))  # 补上错因和分步讲解
        have.add(text)


@on_fail("grade_paper_return")
async def grade_paper_return_failed(job: Job):
    async with SessionLocal() as session:
        p = await session.get(Paper, job.ref)
        if p:
            p.grading = False
            hws = (await session.execute(select(Homework).where(Homework.paper_id == p.id, Homework.batch_id == job.payload.get("batchId", "")))).scalars().all()
            for hw in hws:
                if hw.stage != STAGE_DONE:
                    hw.stage, hw.error = STAGE_FAIL, "回传批改没成功,请稍后重试"
            await session.commit()
            await notify_family(await _family_of(session, p.child_id), {"type": "paper", "id": p.id, "gradingFailed": True})

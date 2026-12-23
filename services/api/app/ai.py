"""大模型调用:OpenAI 兼容 Chat Completions。每次调用都记入 ai_calls 便于后台监控。"""
import asyncio
import base64
import io
import json
import logging
import random
import re
import time

import httpx
from PIL import Image

from .config import get_settings
from .db import SessionLocal
from . import llm_settings
from .llm_settings import ModelConfig, get_llm
from .models import CAUSE_TYPES, SUBJECTS, AiCall

log = logging.getLogger(__name__)

BUSY_WAITS = (3, 6, 12, 20, 30)  # 遇到 429 时每次重发前等的秒数
STALL_SECONDS = 120  # 流式回答中途超过这么久一点数据都没来,就当卡住了


class AiError(RuntimeError):
    pass


class _Busy(AiError):
    pass


async def _send(client: httpx.AsyncClient, body: dict) -> tuple[str, dict]:
    """发请求并读完回答,返回 (content, usage)。
    用流式:模型接口前面的网关会掐断 125 秒还没开始回数据的请求(524),而一页题多的作业
    (口算页七八十道题)模型要写两三分钟;流式边写边回,就不会被掐断。"""
    stream_body = {**body, "stream": True, "stream_options": {"include_usage": True}}
    async with client.stream("POST", "/chat/completions", json=stream_body) as r:
        if r.status_code >= 400:
            await r.aread()
            err = f"模型接口 HTTP {r.status_code}"
            raise _Busy(err) if r.status_code == 429 else AiError(err)
        if "text/event-stream" not in r.headers.get("content-type", ""):  # 接口不支持流式,直接回了整段
            await r.aread()
            data = r.json()
            return data["choices"][0]["message"]["content"] or "", data.get("usage") or {}
        parts: list[str] = []
        usage: dict = {}
        async for line in r.aiter_lines():
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if payload == "[DONE]":
                break
            d = json.loads(payload)
            if d.get("error"):
                raise AiError("模型接口返回了流式错误")
            usage = d.get("usage") or usage
            for ch in d.get("choices") or []:
                parts.append((ch.get("delta") or {}).get("content") or "")
        return "".join(parts), usage


def _img_part(jpeg: bytes) -> dict:
    return {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + base64.b64encode(jpeg).decode()}}


def _parse_json(text: str) -> dict:
    text = text.strip()
    m = re.search(r"```(?:json)?\s*(.*?)```", text, re.S)
    if m:
        text = m.group(1)
    start = text.find("{")
    end = text.rfind("}")
    if start < 0 or end < 0:
        raise AiError("模型没有返回 JSON")
    return json.loads(text[start : end + 1])


async def chat_json(kind: str, ref: str, system: str, content: list | str, max_tokens: int = 6000) -> dict:
    """调用当前选定的模型。它失败时(超时、接口报错、返回的不是 JSON)马上换另一个模型再试一次,
    两个都不行才算失败(之后还有任务队列的重试)。"""
    llm = await get_llm()
    if not llm.model or not llm.endpoint(llm.model)[0]:
        raise AiError("请先在管理后台的运维页面配置视觉模型")
    try:
        return await _call(kind, ref, llm, llm.model, system, content, max_tokens)
    except AiError as first:
        backup = next((m for m in llm.models() if m != llm.model), None)
        if backup is None or llm_settings.override.get() is not None:
            raise
        log.warning("%s 调用 %s 失败,改用 %s:%s", kind, llm.model, backup, first)
        return await _call(kind, ref, llm, backup, system, content, max_tokens)


async def _call(kind: str, ref: str, config: ModelConfig, model: str, system: str, content: list | str, max_tokens: int) -> dict:
    base, key = config.endpoint(model)
    effort = config.effort
    body = {
        "model": model,
        **({"reasoning_effort": effort} if effort != "default" else {}),
        "messages": [{"role": "system", "content": system}, {"role": "user", "content": content}],
        "response_format": {"type": "json_object"},
        ("max_tokens" if effort == "default" else "max_completion_tokens"): max_tokens,
    }
    t0 = time.monotonic()
    usage: dict = {}
    err = ""
    try:
        # 网关有并发上限,同时批改的页多了会回 429:这不是模型出错,等一会儿再发就行
        for wait in (*BUSY_WAITS, None):
            try:
                headers = {"Authorization": f"Bearer {key}"} if key else {}
                async with httpx.AsyncClient(base_url=base, headers=headers, timeout=httpx.Timeout(STALL_SECONDS, connect=15)) as client:
                    text, usage = await asyncio.wait_for(_send(client, body), get_settings().llm_timeout_seconds)
                break
            except _Busy:
                if wait is None:
                    raise
                await asyncio.sleep(wait + random.random() * 2)
        return _parse_json(text)
    except TimeoutError as e:
        err = f"AiError: 模型 {get_settings().llm_timeout_seconds} 秒还没写完"
        raise AiError(err) from e
    except (httpx.HTTPError, json.JSONDecodeError, KeyError, IndexError, TypeError, AiError) as e:
        err = f"{type(e).__name__}: {e}"[:1000]
        raise AiError(err) from e
    finally:
        try:
            async with SessionLocal() as session:
                session.add(
                    AiCall(
                        kind=kind,
                        ref=ref,
                        model=f"{model} · {effort}",
                        ok=not err,
                        latency_ms=int((time.monotonic() - t0) * 1000),
                        prompt_tokens=int(usage.get("prompt_tokens") or 0),
                        completion_tokens=int(usage.get("completion_tokens") or 0),
                        error=err,
                    )
                )
                await session.commit()
        except Exception:  # noqa: BLE001
            log.exception("记录 ai_calls 失败")

TONE = (
    "说话对象是{grade}的孩子:用短句、白话、正向的语气,不用贬损措辞。"
    "例如“做对啦,真棒!”“思路已经很接近了”。数学式子用 × ÷ − 等符号。"
)

GRADE_SYSTEM = """你是一位耐心细致的小学/初中作业批改老师,正在批改孩子自己拍的一页作业照片。
图片上叠加了洋红色的坐标网格:横纵方向都从 0 到 100(百分比),每 10 有一条带数字的实线,每 5 有一条淡线。请借助网格精确给出每道题在图中的位置。

要求:
1. 逐题识别。每道“大题”下若有多个小题且答案各自独立,按小题拆分;同一题的多个空可以合并为一题。
2. 判断每题:ok(做对)/ bad(做错)/ doubt(字迹涂改、看不清、不敢乱判)/ skip(作文、日记、看图写话等开放题,不判对错)。没作答的题判 bad,mine 写“未作答”。
3. rect 用网格百分比给出 [x1, y1, x2, y2](左上、右下),要完整框住该题的题干和孩子的作答区域,不要和相邻题重叠。
4. 错题(bad)和存疑题(doubt)必须给出:stem 整理后的题目(要求见第 9 条);mine 孩子写的答案;right 正确的完整写法;cause 一句话错因;steps 2~4 步分步解析;answer 标准答案;knowledgePoint 知识点(简短);causeType 只能从 {cause_types} 里选一个。
5. 每道题都要给 stem(包括 skip 题,写出题目要求);有图的题给 figure(见第 10 条)。做对的题只需再给 mine、right、knowledgePoint;skip 题给 skipNote(一句话说明为什么不判,可以带一句鼓励);doubt 题给 doubtReason。mine 只写孩子的答案本身,不要加描述。
6. 各种题型都要认真处理:
   - 选择、判断、填空、口算、竖式、脱式、解方程、应用题:按标准答案严格判;应用题只要最后结果(数值和单位)正确就判 ok,没写算式、没写“答”都不算错;结果数值对但单位写错或漏了单位,判 bad 并在错因里说明。
   - 连线、圈一圈、画图、作图、量一量:能看清就判,看不清或无法确定判 doubt。
   - 语文:看拼音写词语、组词、近反义词、默写、古诗填空、改病句、标点、排序,有错别字就判 bad,right 里写出正确的字。手写的字要一个字一个字对着看笔画,不要按词语的意思“脑补”成正确的字:形近字写混了就是错别字(如 已/己/巳、师/帅、未/末、人/入、土/士、今/令、大/太、日/曰、戊/戌),少一笔多一笔、出不出头都算;造句、仿写、阅读理解的主观题,明显不对判 bad,言之成理判 ok,拿不准判 doubt;作文、日记、看图写话判 skip。
   - 英语:单词拼写、大小写、单复数、时态、连词成句、选词填空、翻译按标准判;拼写差一个字母也算 bad;英语作文判 skip。
   - 科学、道法等:客观题照常判,开放性问答拿不准判 doubt。
   - 一页里既有印刷题也有孩子抄题自己写的(如作业本、练习本),都要批改;没有题目只有抄写/背诵签字的内容判 skip。
   - 已经被老师或家长用红笔批改过的,以你自己的判断为准。
7. 如果整张照片模糊、不是作业、或者完全看不清,设置 unreadable=true 并在 unreadableReason 里说明,questions 给空数组。绝不能对看不清的内容乱判。
8. {tone}
9. stem 是孩子以后复习时看的“整理后的题目”,必须完整:题干、所有选项(①②③、A B C D)、所有小题、填空处的括号、表格里的内容(按行写出来)、题目给的数据和单位,一个都不能少;照原样抄,不要概括,不要改写,不要用“……”省略;只去掉孩子写的答案和涂改。
10. figure:这道题如果有答题要看的图(示意图、几何图形、统计图、表格、看图写话的图、七巧板、路线图、钟面、数轴、竖式框架以外的插图等),用网格百分比 [x1, y1, x2, y2] 框住这张图本身(不含题干文字和孩子写的答案,框紧一点);没有图就不写 figure。
11. 每道题只写用得到的字段:空字符串、空数组、false 的字段一律不写(例如做对的题不写 cause、steps、figure、crossPage)。口算这类一页几十道题的作业,这样能少写很多,批改更快。

只输出 JSON:
{{"subject": 从 {subjects} 选一个, "title": "这页作业的标题(如 课时练习(十二)),没有就概括", "unreadable": false, "unreadableReason": "",
 "questions": [{{"label": "题号", "rect": [x1,y1,x2,y2], "status": "ok|bad|doubt|skip", "stem": "", "mine": "", "right": "", "cause": "", "steps": [""], "answer": "", "knowledgePoint": "", "causeType": "", "doubtReason": "", "skipNote": "", "crossPage": true, "figure": [x1,y1,x2,y2]}}]}}(这里只是列出所有可用的字段,每道题按第 11 条只写用得到的)"""


CROSS_PAGE = """
这页作业是孩子连着拍的第 {no} 页(共 {total} 页)。第一张图(带洋红色网格)是要批改的“本页”;后面附的{names}没有网格,只用来参考,不要批改它们上面的题。
跨页的题这样处理:
a. 题号写在哪一页,这道题就归哪一页(有小题的,看小题自己的题号在哪一页)。只输出题号在本页的题。
b. 本页的题,如果题干、阅读材料、图表在上一页,或者孩子的作答写到了下一页,必须把相邻页上属于这道题的内容合起来读完,再判对错。stem 和 mine 要写完整内容;rect 只框本页里属于这道题的部分。这样的题加 "crossPage": true。
c. 本页最上面如果是上一页某道题剩下的部分(没有自己的题号,只是接着写的题干或作答),它归上一页,不要当成新题输出。
d. 绝不能因为答案写在相邻页,就把题判成“未作答”;也不要把相邻页上别的题的答案算到本页的题上。"""


async def grade_page(
    ref: str,
    grid_jpeg: bytes,
    grade: str,
    *,
    page_no: int = 1,
    page_total: int = 1,
    prev_jpeg: bytes | None = None,
    next_jpeg: bytes | None = None,
) -> dict:
    """批改一页。连拍时带上相邻页(prev/next)作参考,题目跨页也能看全。"""
    system = GRADE_SYSTEM.format(
        cause_types="/".join(CAUSE_TYPES), subjects="/".join(SUBJECTS), tone=TONE.format(grade=grade)
    )
    content: list = [{"type": "text", "text": f"孩子年级:{grade}。请批改这页作业。"}, _img_part(grid_jpeg)]
    names = [n for n, j in (("上一页", prev_jpeg), ("下一页", next_jpeg)) if j]
    if names:
        system += CROSS_PAGE.format(no=page_no, total=page_total, names="和".join(names))
        if prev_jpeg:
            content += [{"type": "text", "text": "下面是上一页(只作参考,不批改):"}, _img_part(prev_jpeg)]
        if next_jpeg:
            content += [{"type": "text", "text": "下面是下一页(只作参考,不批改):"}, _img_part(next_jpeg)]
    return await chat_json("grade_page", ref, system, content, max_tokens=12000)


ESSAY_OUTLINE_SYSTEM = """你是一位很会教写作的小学/初中语文老师。孩子马上要写一篇作文,请根据题目和要求,给{grade}的孩子列一个写作提纲,教他怎么写。
要求:
- 用这个年级孩子能看懂的话,短句、具体、可以照着做;不要替他写完整篇作文。
- understand:审题,一两句话说清楚题目要你写什么、重点是什么、容易跑题的地方。
- genre:体裁(写人/记事/写景/状物/想象/书信/日记/读后感/说明/议论等,选一个最贴切的)。
- structure:按“开头 / 中间(可以分 2~3 段) / 结尾”列出来,每段给:part 段落名,tip 这一段写什么、怎么写(1~2 句),example 一句可以参考的示范句(符合年级水平,不要太华丽)。
- words:6~10 个用得上的好词;sentences:2~3 个好句或好的开头/结尾方式;remind:2~3 条要注意的地方(如别跑题、要写具体的事、标点要正确)。
- wordCount:建议字数(没有要求时按年级给常见字数)。
- {tone}
只输出 JSON:{{"title": "题目", "genre": "", "understand": "", "structure": [{{"part": "", "tip": "", "example": ""}}], "words": [""], "sentences": [""], "remind": [""], "wordCount": ""}}"""


ESSAY_GRADE_SYSTEM = """你是一位认真又温和的小学/初中语文老师,正在批改{grade}孩子手写的作文。作文一共 {pages} 页,每页照片上都叠加了洋红色坐标网格(横纵都是 0~100 的百分比),按顺序是第 1 页、第 2 页……{title_hint}
请按下面要求批改:
1. text:把整篇作文一字不差地抄出来(包括题目),保留孩子原来的写法(错别字照抄),段落之间用换行分开。
2. typos:找出所有错别字。一个字一个字对着笔画看:形近字(已/己、在/再、的/得/地 用错也算)、同音字、多一笔少一笔、写反的字都算。只列真的写错了的字,拿不准就不列,绝不能把写对的字判成错。每个给:wrong 写错的字,right 正确的字,word 正确的词语,sentence 出现错字的那句话(照抄原句),page 第几页,rect 用那一页的网格百分比 [x1,y1,x2,y2] 框住这个错字(框紧一点)。
3. sentences:需要改的句子(病句、用词不当、标点用错、句子不通顺、啰嗦),最多 6 条,每条给 original 原句、suggestion 改好的句子、reason 一句话说明、type 只能是 病句/用词/标点/啰嗦 之一。
4. highlights:写得好的句子或地方 2~4 处,每条给 text 原句和 why 好在哪里(具体地夸)。
5. summary:总评,3~4 句,先肯定优点,再指出最需要改进的一点,语气温暖,像老师当面说话。
6. suggestions:下次写作可以做得更好的 2~3 条具体建议。
7. polished:从作文里挑最值得改的一段,给 original 原段和 improved 改写后的段落(保持孩子的意思和年级水平,不要写得像大人)。
8. level 从 优/良/中/加油 选一个,stars 1~5 颗星(按{grade}的标准,内容、结构、语句、书写综合打分);wordCount 大约字数(数字);onTopic 是否切题(true/false)。
9. 如果照片看不清或不是作文,unreadable=true,并在 unreadableReason 里说明。
10. {tone}
只输出 JSON:{{"title": "", "text": "", "unreadable": false, "unreadableReason": "", "level": "", "stars": 4, "wordCount": 0, "onTopic": true, "summary": "", "typos": [{{"wrong": "", "right": "", "word": "", "sentence": "", "page": 1, "rect": [0,0,0,0]}}], "sentences": [{{"original": "", "suggestion": "", "reason": "", "type": ""}}], "highlights": [{{"text": "", "why": ""}}], "suggestions": [""], "polished": {{"original": "", "improved": ""}}}}"""


async def essay_outline(ref: str, grade: str, title: str, requirement: str) -> dict:
    system = ESSAY_OUTLINE_SYSTEM.format(grade=grade, tone=TONE.format(grade=grade))
    text = f"作文题目:{title}" + (f"\n要求:{requirement}" if requirement else "")
    return await chat_json("essay_outline", ref, system, text, max_tokens=4000)


async def grade_essay(ref: str, grade: str, grid_pages: list[bytes], title: str) -> dict:
    hint = f"题目可能是「{title}」(以照片上为准)。" if title else ""
    system = ESSAY_GRADE_SYSTEM.format(grade=grade, pages=len(grid_pages), title_hint=hint, tone=TONE.format(grade=grade))
    content: list = [{"type": "text", "text": f"孩子年级:{grade}。请批改这篇作文。"}]
    for i, jpeg in enumerate(grid_pages, 1):
        content += [{"type": "text", "text": f"第 {i} 页:"}, _img_part(jpeg)]
    return await chat_json("grade_essay", ref, system, content, max_tokens=12000)


RECLEAN_SYSTEM = """你在整理孩子错题集里的一道题。图片是作业照片上这道题所在的那一条区域,叠加了洋红色坐标网格(横纵都是 0~100 的百分比)。要整理的是题号「{label}」这道题。
1. stem:完整抄录这道题——题干、所有选项(①②③、A B C D)、所有小题、填空处的括号、表格内容(按行写出来)、题目给的数据和单位,一个都不能少;照原样抄,不要概括、不要改写、不要用“……”省略;去掉孩子写的答案和涂改。图片里如果还露出别的题,只抄「{label}」这道。
2. figure:这道题如果有答题要看的图(示意图、几何图形、统计图、表格、插图、七巧板、路线图、钟面、数轴等),用网格百分比 [x1, y1, x2, y2] 框住图本身(不含题干文字和孩子的答案,框紧一点);没有图就给 []。
只输出 JSON:{{"stem": "", "figure": []}}"""


async def reclean_question(ref: str, grid_jpeg: bytes, label: str, old_stem: str) -> dict:
    """已有错题重新整理:按原照片完整抄录题目,并标出题图位置(相对这张图)。"""
    content: list = [
        {"type": "text", "text": f"之前整理的题目(可能不完整,只作参考):{old_stem}"},
        _img_part(grid_jpeg),
    ]
    return await chat_json("reclean_question", ref, RECLEAN_SYSTEM.format(label=label), content, max_tokens=4000)


RECOGNIZE_SYSTEM = """孩子在错题集里“拍错题”:把做错的一道题拍下来,用手指框出了这道题。图片就是框出来的部分(四周多留了一点边),叠加了洋红色坐标网格(横纵都是 0~100 的百分比)。请把这道题整理进错题集。
1. stem:完整抄录这道题——题干、所有选项(①②③、A B C D)、所有小题、填空处的括号、表格内容(按行写出来)、题目给的数据和单位,一个都不能少;照原样抄,不要概括、不要改写、不要用“……”省略;去掉孩子写的答案和涂改。边上露出的别的题的一部分不要抄。
2. mine:孩子写的答案,照原样写;被老师、家长打了叉的就是这个答案;没写答案写“未作答”。mine 只写答案本身,不要加描述。
3. right 正确的完整写法;answer 标准答案;cause 一句话说清错在哪;孩子的答案其实是对的(可能已经订正过),加 "correct": true,cause 写“这个答案是对的”,其余照常写;steps 2~4 步分步解析;knowledgePoint 知识点(简短);causeType 只能从 {cause_types} 里选一个;subject 从 {subjects} 里选一个。
4. figure:这道题如果有答题要看的图(示意图、几何图形、统计图、表格、插图、七巧板、路线图、钟面、数轴等),用网格百分比 [x1, y1, x2, y2] 框住图本身(不含题干文字和孩子的答案,框紧一点);没有图就给 []。
5. 图片里根本没有题目、或者看不清,设置 unreadable=true,reason 写一句原因(比如“没框到题目,请框住整道题”“太模糊了,请重拍”),其余字段不写。绝不能对看不清的内容乱编。
6. {tone}
只输出 JSON:{{"unreadable": false, "reason": "", "subject": "", "stem": "", "mine": "", "correct": false, "right": "", "answer": "", "cause": "", "steps": [""], "knowledgePoint": "", "causeType": "", "figure": []}}"""


async def recognize_question(ref: str, grid_jpeg: bytes, grade: str) -> dict:
    """拍错题:孩子框出来的一道题,整理成错题(题目、孩子的答案、正确答案、讲解、题图位置)。"""
    system = RECOGNIZE_SYSTEM.format(cause_types="/".join(CAUSE_TYPES), subjects="/".join(SUBJECTS), tone=TONE.format(grade=grade))
    content: list = [{"type": "text", "text": f"孩子年级:{grade}。请整理框出来的这道题。"}, _img_part(grid_jpeg)]
    return await chat_json("recognize_question", ref, system, content, max_tokens=4000)


EXPLAIN_SYSTEM = """你是小学/初中老师。孩子把一道题做错了,请给出讲解。{tone}
只输出 JSON:{{"right": "正确的完整写法", "cause": "一句话错因", "steps": ["2~4 步分步解析"], "answer": "标准答案", "knowledgePoint": "知识点", "causeType": 从 {cause_types} 选一个}}"""


async def explain(ref: str, grade: str, subject: str, stem: str, mine: str, crop_jpeg: bytes | None) -> dict:
    system = EXPLAIN_SYSTEM.format(tone=TONE.format(grade=grade), cause_types="/".join(CAUSE_TYPES))
    text = f"年级:{grade};学科:{subject}\n题目:{stem}\n孩子的答案:{mine}"
    content: list = [{"type": "text", "text": text}]
    if crop_jpeg:
        content.append(_img_part(crop_jpeg))
    return await chat_json("explain", ref, system, content, max_tokens=3000)


VARIANT_SYSTEM = """你是小学/初中出题老师,针对孩子的一道错题,出“同类易错变式题”帮助巩固。
要求:考查同一知识点、同样容易犯同一种错误;难度符合年级;数字和情境要换,不能和原题雷同;题干完整可以直接印在纸上作答;每题给出标准答案。
只输出 JSON:{"variants": [{"text": "题干", "answer": "标准答案"}]}"""


VARIANT_FIGURE = """
原题带一张图(附在后面)。卷子上只能印这张原图,印不出新图,所以变式题绝不能写“如图”“看图”却没有对应的图:
- 要么用文字把答题需要的信息说清楚(比如“钟面上时针指向 3 和 4 之间,分针指向 6,是几时几分?”);
- 要么沿用原题这张图,换一个问法(图不变,问题换掉),这样的题加 "figure": true,题干里写“看图”(图印在题目旁边)。"""


async def gen_variants(
    ref: str, grade: str, subject: str, stem: str, right: str, kp: str, cause_type: str, cause: str, n: int, avoid: list[str],
    figure_jpeg: bytes | None = None,
) -> list[dict]:
    """出变式题。原题有图时把图也给模型看:变式题要么用文字说清楚,要么沿用原图(标 figure: true,卷子上印原图)。"""
    text = (
        f"年级:{grade};学科:{subject}\n原题:{stem}\n正确答案:{right}\n知识点:{kp}\n错因类型:{cause_type}\n错因:{cause}\n"
        f"请出 {n} 道变式题。"
    )
    if avoid:
        text += "\n不要和下面这些题重复:\n" + "\n".join(avoid[:12])
    system, content = VARIANT_SYSTEM, text
    if figure_jpeg:
        system += VARIANT_FIGURE
        content = [{"type": "text", "text": text + "\n原题的图:"}, _img_part(figure_jpeg)]
    data = await chat_json("gen_variants", ref, system, content, max_tokens=4000)
    out = []
    for v in data.get("variants") or []:
        t = str(v.get("text", "")).strip()
        a = str(v.get("answer", "")).strip()
        if t and a:
            out.append({"text": t, "answer": a, **({"figure": True} if figure_jpeg and v.get("figure") is True else {})})
    return out


PAPER_SYSTEM = """你是批改老师。下面按顺序给出孩子做完的一张练习卷的照片(可能有好几页,也可能只拍了其中几页)。还给出了整张卷子所有题目的题号、题干和标准答案。
请找到照片里出现的每道题,读出孩子写的答案并判断对错。
- 一道题可能跨页:题干在前一页的最下面,作答在后一页的最上面。要把几页合起来看,每道题只输出一次,不要因为答案在另一页就判成没做。
- 所有照片里都没出现的题不要输出。看不清的题 ok 设为 null。
只输出 JSON:{"items": [{"no": 题号数字, "mine": "孩子写的答案", "ok": true/false/null, "cause": "做错时一句话错因,做对留空"}]}"""


async def grade_paper_pages(ref: str, jpegs: list[bytes], items: list[dict], grade: str) -> dict:
    """一次看完回传的所有页,跨页的题才能对上。"""
    listing = "\n".join(f"{it['no']}. {it['text']}  【标准答案:{it['answer']}】" for it in items)
    content: list = [{"type": "text", "text": f"年级:{grade}\n共 {len(jpegs)} 页照片。卷子题目:\n{listing}"}]
    for i, jpeg in enumerate(jpegs):
        content += [{"type": "text", "text": f"第 {i + 1} 页:"}, _img_part(jpeg)]
    return await chat_json("grade_paper", ref, PAPER_SYSTEM, content, max_tokens=4000 + 1500 * len(jpegs))


CLARIFY_PROMPT = (
    "把这张图变清晰。它是从小学作业照片里截下来的一张题目插图,有点糊、底色发灰。"
    "要求:这是“高清修复”,不是重新创作——构图、每个元素的位置、大小比例都和原图保持一致。"
    "原图里印刷的内容一个都不能少、不能改、不能多:所有文字、数字、圈码序号(①②③)、实线、虚线、点、箭头、方向标、图形、色块和颜色。"
    "很淡的虚线也要保留并画清楚。孩子用铅笔手写的字和随手画的线、圈要去掉,不要把它们画成印刷内容。"
    "背景纯白,线条清晰锐利,文字用清楚的印刷体,像教材上的插图。"
)


DESCRIBE_FIGURE_SYSTEM = """下面这张图是从小学生作业照片里截下来的一张题目插图(可能有点糊、发灰,上面可能有孩子用铅笔写画的痕迹)。要把它重新画清楚,请先把它描述清楚,作为画图的依据。
printed:逐项写出图里“印刷”的内容,一样不漏:每个文字/数字/圈码序号写在哪里;每条线是实线还是虚线、从哪里到哪里、在哪里拐弯、有没有箭头;每个点的位置和颜色;图形的形状、编号、填充颜色;各元素之间的上下左右关系。有几幅小图就分别描述。
handwritten:孩子用铅笔手写或随手画的痕迹(字、勾、圈、划线)在哪里、是什么样子——这些画清楚时要去掉。没有就写“无”。
看不清的地方如实说“看不清”,不要猜。只输出 JSON:{"printed": "", "handwritten": ""}"""


async def describe_figure(ref: str, jpeg: bytes) -> dict:
    """画清楚之前先把题图里印刷的内容、孩子写画的痕迹描述清楚,生图模型照着画,不容易画错。"""
    return await chat_json("describe_figure", ref, DESCRIBE_FIGURE_SYSTEM, [_img_part(jpeg)], max_tokens=3000)


async def clarify_figure(ref: str, jpeg: bytes, desc: dict | None = None) -> bytes:
    """题图 AI 清晰版:生图模型(images/edits)照着原图和描述画清楚。返回 PNG 原始字节。"""
    s = get_settings()
    config = await get_llm()
    if not config.image_model or not config.base_url:
        raise AiError("请先配置题图清晰版使用的生图模型")
    im = Image.open(io.BytesIO(jpeg)).convert("RGB")
    k = max(1.0, 1024 / max(im.size))  # 太小的图先放大一些,模型看得更清楚
    im = im.resize((int(im.width * k), int(im.height * k)), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "PNG")
    prompt = CLARIFY_PROMPT
    if desc:
        prompt += (
            "\n原图里印刷的内容(照这个画,一样不差,实线就画实线、虚线就画虚线):\n"
            + str(desc.get("printed") or "")
            + "\n孩子写画的痕迹(不要画):"
            + str(desc.get("handwritten") or "无")
        )
    t0 = time.monotonic()
    err = ""
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(s.llm_timeout_seconds, connect=15)) as c:
            r = await c.post(
                config.base_url.rstrip("/") + "/images/edits",
                headers={"Authorization": f"Bearer {config.api_key}"} if config.api_key else {},
                data={"model": config.image_model, "prompt": prompt, "size": "auto", "quality": "high"},
                files={"image": ("figure.png", buf.getvalue(), "image/png")},
            )
        if r.status_code >= 400:
            raise AiError(f"生图接口 HTTP {r.status_code}")
        return base64.b64decode(r.json()["data"][0]["b64_json"])
    except (httpx.HTTPError, KeyError, IndexError, TypeError, ValueError, AiError) as e:
        err = f"{type(e).__name__}: {e}"[:1000]
        raise AiError(err) from e
    finally:
        try:
            async with SessionLocal() as session:
                session.add(AiCall(kind="clarify_figure", ref=ref, model=config.image_model, ok=not err, latency_ms=int((time.monotonic() - t0) * 1000), error=err))
                await session.commit()
        except Exception:  # noqa: BLE001
            log.exception("记录 ai_calls 失败")


CHECK_FIGURE_SYSTEM = """你在核对一张题目插图的“清晰版”有没有画错。第一张图是从孩子作业照片里截下来的原图(可能发灰、模糊,上面可能有孩子用铅笔写画的痕迹),第二张是用 AI 重新画清楚的版本。
逐项对照原图里“印刷”的内容,清晰版必须一样不差:
- 所有文字、数字、圈码序号(①②③)、字母,一个都不能少、不能错、不能多;
- 所有线条:实线还是虚线、从哪里到哪里、拐几个弯、有没有箭头;点、方向标(北↑)的位置;
- 图形的形状、块数、编号、颜色,以及各个元素之间的相对位置(上下左右关系不能变)。
允许的差别:孩子手写的字、随手画的线和圈在清晰版里被去掉;线条更粗更清楚;底色变白;整体大小比例略有不同。
不允许:原图里印刷的东西在清晰版里缺了、变了、位置关系变了,或者把孩子的手写痕迹画成了印刷内容。
原图模糊、线条很淡的地方,清晰版的画法只要和原图能看出的样子不矛盾就算一致;能看出明显不一样的才算不一致。
只输出 JSON:{"same": true/false, "problems": ["每处不一致写一句"]}"""


async def check_figure(ref: str, original_jpeg: bytes, clear_jpeg: bytes) -> dict:
    """核对清晰版和原图的印刷内容是否一致(批改模型看两张图)。"""
    content = [
        {"type": "text", "text": "第一张:原图"},
        _img_part(original_jpeg),
        {"type": "text", "text": "第二张:清晰版"},
        _img_part(clear_jpeg),
    ]
    return await chat_json("check_figure", ref, CHECK_FIGURE_SYSTEM, content, max_tokens=2000)

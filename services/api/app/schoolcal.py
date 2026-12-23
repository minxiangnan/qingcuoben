"""上学日历:哪天上学、哪天放假,用来算作业哪天交。

先按国务院公布的法定节假日和调休(chinesecalendar 包,离线数据)算,再叠加家长在“上学日历”里改过的日子
(学校运动会放假、补课等)。没有官方数据的年份只按周末算,家长可以手动改。
"""
from datetime import date, timedelta

import chinese_calendar as cc
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from .models import SchoolDay

HOLIDAY_ZH = {
    "New Year's Day": "元旦",
    "Spring Festival": "春节",
    "Tomb-sweeping Day": "清明节",
    "Labour Day": "劳动节",
    "Dragon Boat Festival": "端午节",
    "Mid-autumn Festival": "中秋节",
    "National Day": "国庆节",
    "Anti-Fascist 70th Day": "抗战胜利纪念日",
}
WEEK = "一二三四五六日"
MAX_SPAN = 120  # 作业最多布置到多少天以后交(寒暑假作业也够用)


def has_official(d: date) -> bool:
    """这一年有没有官方的放假安排数据。"""
    try:
        cc.get_holiday_detail(d)
        return True
    except NotImplementedError:
        return False


def data_until() -> int:
    """国家放假安排数据覆盖到哪一年(升级 chinesecalendar 包后会变大)。"""
    from chinese_calendar.constants import holidays

    return max(d.year for d in holidays)


def official(d: date) -> tuple[bool, str]:
    """按国家安排:(上不上学, 说明)。说明如“周末”“国庆节”“调休上课”,普通上学日为空。"""
    try:
        on_holiday, name = cc.get_holiday_detail(d)
    except NotImplementedError:
        return (d.weekday() < 5, "" if d.weekday() < 5 else "周末")
    if on_holiday:
        return False, HOLIDAY_ZH.get(name, name) if name else "周末"
    if d.weekday() >= 5:
        return True, "调休上课"
    return True, ""


async def overrides(session: AsyncSession, family_id: int | None, start: date, end: date) -> dict[date, bool]:
    """家长改过的日子:{日期: 上不上学}。"""
    if not family_id:
        return {}
    rows = (await session.execute(select(SchoolDay).where(SchoolDay.family_id == family_id, SchoolDay.day >= start, SchoolDay.day <= end))).scalars().all()
    return {r.day: r.school for r in rows}


def day_info(d: date, ov: dict[date, bool]) -> dict:
    school, reason = official(d)
    if d in ov and ov[d] != school:
        return {"day": d, "school": ov[d], "reason": "家长设为上学" if ov[d] else "家长设为放假", "official": {"school": school, "reason": reason}, "custom": True}
    return {"day": d, "school": school, "reason": reason, "official": {"school": school, "reason": reason}, "custom": False}


def is_school(d: date, ov: dict[date, bool]) -> bool:
    return ov[d] if d in ov else official(d)[0]


def next_school_day(d: date, ov: dict[date, bool]) -> date:
    """d 之后的第一个上学日。"""
    x = d + timedelta(days=1)
    for _ in range(MAX_SPAN):
        if is_school(x, ov):
            return x
        x += timedelta(days=1)
    return d + timedelta(days=1)


def span_title(assigned: date, due: date, ov: dict[date, bool]) -> str:
    """布置日和交作业日之间的日子决定这份作业叫什么:周末作业、国庆节假期作业;中间没有放假就不起名字。"""
    names: list[str] = []
    off = 0
    x = assigned + timedelta(days=1)
    while x < due:
        if not is_school(x, ov):
            off += 1
            r = day_info(x, ov)["reason"]
            if r not in ("周末", "家长设为放假") and r not in names:
                names.append(r)
        x += timedelta(days=1)
    if not off:
        return ""
    if names:
        return f"{names[0]}假期作业"
    return "周末作业" if off <= 2 else "假期作业"

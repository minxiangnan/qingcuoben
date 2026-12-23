"""把已有的题图从高清原图上原样重新截一遍(以前是从压到 2000 像素的页图上截的,偏小)。不调用模型,几秒就好。
题图位置记在 questions.figure_rect;更早的题图没记位置,就在页图上找回它原来的位置(它是从页图上原样截的)。
换好后端上会显示新图,旧图文件删掉。已经是从高清原图截的(_figo)跳过。
用法: services/api/.venv/bin/python scripts/recrop_figures.py
"""
import asyncio, io, os, sys

API = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../services/api")
sys.path.insert(0, API)
os.chdir(API)
import cv2  # noqa: E402
import numpy as np  # noqa: E402
from PIL import Image  # noqa: E402
from sqlalchemy import select  # noqa: E402

from app import imaging, storage  # noqa: E402
from app.db import SessionLocal  # noqa: E402
from app.models import Homework, Question  # noqa: E402
from app.tasks import figure_key  # noqa: E402

PAD = 0.005  # 截题图时四周多留的边(和批改时一样)


async def find_rect(page_key: str, fig_key: str) -> list[float] | None:
    """旧题图是从页图上原样截的:模板匹配找回位置,去掉当时多留的边。"""
    page = np.asarray(imaging.load_upright((await storage.get_bytes(page_key))[0]).convert("L"))
    old = np.asarray(Image.open(io.BytesIO((await storage.get_bytes(fig_key))[0])).convert("L"))
    if old.shape[0] > page.shape[0] or old.shape[1] > page.shape[1]:
        return None
    _, score, _, (x, y) = cv2.minMaxLoc(cv2.matchTemplate(page, old, cv2.TM_CCOEFF_NORMED))
    if score < 0.8:
        return None
    H, W = page.shape
    x0, y0, x1, y1 = x / W, y / H, (x + old.shape[1]) / W, (y + old.shape[0]) / H
    x0, y0 = (x0 + PAD if x0 > 0 else x0), (y0 + PAD if y0 > 0 else y0)
    x1, y1 = (x1 - PAD if x1 < 1 else x1), (y1 - PAD if y1 < 1 else y1)
    return [x0, y0, x1 - x0, y1 - y0]


async def main():
    done = skipped = 0
    async with SessionLocal() as s:
        qs = (await s.execute(select(Question).where(Question.figure_key != ""))).scalars().all()
        hires: dict[int, Image.Image] = {}
        for q in qs:
            hw = await s.get(Homework, q.homework_id)
            if not hw or not hw.image_key or not hw.original_key or q.figure_key == figure_key(hw, q.idx):
                continue
            rect = q.figure_rect
            if not rect and q.figure_key.endswith("_fig.jpg"):
                rect = await find_rect(hw.image_key, q.figure_key)
            if not rect:
                print(f"  q{q.id} 不知道题图在哪,跳过")
                skipped += 1
                continue
            if hw.id not in hires:
                hires[hw.id] = imaging.hires_of(hw.kind, (await storage.get_bytes(hw.original_key))[0])
            fig = imaging.figure_jpeg(hires[hw.id], *rect)
            if not fig:
                skipped += 1
                continue
            key = figure_key(hw, q.idx)
            await storage.put_bytes(key, fig)
            prev = [k for k in (q.figure_key, q.figure_ai_key) if k and k != key]
            q.figure_key, q.figure_rect = key, rect
            q.figure_ai_key, q.figure_ai_status = "", ""  # 题图换了,AI 清晰版作废(开着设置的话会在错题再进错题集或重新打开开关时重做)
            await s.commit()
            await storage.delete_keys(prev)
            done += 1
            print(f"  q{q.id} 换好了 → {Image.open(io.BytesIO(fig)).size}")
    print(f"从高清原图重新截了 {done} 张题图,跳过 {skipped} 张")


asyncio.run(main())

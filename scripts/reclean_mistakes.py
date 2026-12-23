"""把已有错题重新整理一遍:按原照片完整抄录题目、截出题图(批改提示词改进后,老数据也能补上)。
任务交给正在运行的后端去做(后台任务队列,失败会自动重试),所以要先启动后端。
用法: services/api/.venv/bin/python scripts/reclean_mistakes.py         只处理还没有题图的错题
      services/api/.venv/bin/python scripts/reclean_mistakes.py --all   全部错题都重新整理
"""
import asyncio, os, sys

API = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../services/api")
sys.path.insert(0, API)
os.chdir(API)
from sqlalchemy import select  # noqa: E402

from app.db import SessionLocal  # noqa: E402
from app.jobs import enqueue  # noqa: E402
from app.models import M_REMOVED, Mistake, Question  # noqa: E402


async def main():
    everything = "--all" in sys.argv
    async with SessionLocal() as s:
        rows = (await s.execute(select(Question).join(Mistake, Mistake.question_id == Question.id).where(Mistake.state != M_REMOVED))).scalars().all()
        todo = [q for q in rows if everything or not q.figure_key]
        for q in todo:
            enqueue(s, "reclean_question", str(q.id))
        await s.commit()
    print(f"错题 {len(rows)} 道,排队重新整理 {len(todo)} 道")


asyncio.run(main())

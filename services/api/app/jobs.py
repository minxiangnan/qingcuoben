"""MySQL 任务队列 + 进程内 Worker。

- enqueue() 在业务事务里写入 jobs 表,与业务数据同一事务提交,不会丢任务。
- Worker 用 SELECT ... FOR UPDATE SKIP LOCKED 抢任务,多实例部署也安全。
- 失败按指数退避重试,超过上限标记 failed 并调用失败回调(如把照片置为“批改失败”)。
"""
import asyncio
import logging
import traceback
from collections.abc import Awaitable, Callable
from datetime import timedelta

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from .config import get_settings
from .db import SessionLocal, now
from .models import Job

log = logging.getLogger(__name__)

Handler = Callable[[Job], Awaitable[None]]
_handlers: dict[str, Handler] = {}
_fail_hooks: dict[str, Handler] = {}
_wakeup = asyncio.Event()


def handler(kind: str):
    def deco(fn: Handler):
        _handlers[kind] = fn
        return fn

    return deco


def on_fail(kind: str):
    def deco(fn: Handler):
        _fail_hooks[kind] = fn
        return fn

    return deco


def enqueue(session: AsyncSession, kind: str, ref: str = "", payload: dict | None = None, delay: int = 0) -> Job:
    job = Job(kind=kind, ref=str(ref), payload=payload or {}, run_after=now() + timedelta(seconds=delay))
    session.add(job)
    return job


def wake():
    _wakeup.set()


async def remember(job: Job, **kv) -> None:
    """把中间结果存进任务的 payload。这次后面的步骤失败了(如写库撞上死锁),重试时直接用,
    不用再等模型批一遍。"""
    job.payload = {**(job.payload or {}), **kv}
    async with SessionLocal() as session:
        await session.execute(update(Job).where(Job.id == job.id).values(payload=job.payload))
        await session.commit()


# 同一进程里的几个 Worker 轮流抢:它们同时醒来、同时扫 jobs 表时会互相死锁(MySQL 1213)。
# 多实例部署仍靠 SKIP LOCKED 保证一个任务只被一个实例拿到。
_claim_lock = asyncio.Lock()


async def _claim() -> Job | None:
    async with _claim_lock, SessionLocal() as session:
        async with session.begin():
            row = (
                await session.execute(
                    select(Job)
                    .where(Job.status == "queued", Job.run_after <= now())
                    .order_by(Job.id)
                    .limit(1)
                    .with_for_update(skip_locked=True)
                )
            ).scalar_one_or_none()
            if not row:
                return None
            row.status = "running"
            row.locked_at = now()
            row.attempts += 1
        return row


async def _finish(job_id: int, ok: bool, err: str = "", retry_in: int | None = None):
    async with SessionLocal() as session:
        values: dict = {"error": err[:4000]}
        if ok:
            values.update(status="done", finished_at=now())
        elif retry_in is not None:
            values.update(status="queued", run_after=now() + timedelta(seconds=retry_in))
        else:
            values.update(status="failed", finished_at=now())
        await session.execute(update(Job).where(Job.id == job_id).values(**values))
        await session.commit()


async def _run_one(job: Job):
    fn = _handlers.get(job.kind)
    if not fn:
        await _finish(job.id, False, f"未知任务类型 {job.kind}")
        return
    try:
        await fn(job)
        await _finish(job.id, True)
    except Exception as e:  # noqa: BLE001
        err = f"{type(e).__name__}: {e}\n{traceback.format_exc()[-1500:]}"
        max_attempts = get_settings().job_max_attempts
        if job.attempts < max_attempts and not getattr(e, "no_retry", False):
            delay = 5 * (3 ** (job.attempts - 1))
            log.warning("任务 %s#%s 第 %s 次失败,%ss 后重试:%s", job.kind, job.id, job.attempts, delay, e)
            await _finish(job.id, False, err, retry_in=delay)
        else:
            log.error("任务 %s#%s 最终失败:%s", job.kind, job.id, e)
            await _finish(job.id, False, err)
            hook = _fail_hooks.get(job.kind)
            if hook:
                try:
                    await hook(job)
                except Exception:  # noqa: BLE001
                    log.exception("失败回调异常")


async def _worker(n: int, stop: asyncio.Event):
    while not stop.is_set():
        try:
            job = await _claim()
        except Exception as e:  # noqa: BLE001
            # 和别的实例或别的事务撞上死锁时,这次当没抢到,马上会再抢
            if "1213" in str(e):
                log.info("抢任务时遇到死锁,稍后再抢")
            else:
                log.exception("抢任务失败")
            job = None
        if job is None:
            _wakeup.clear()
            try:
                await asyncio.wait_for(_wakeup.wait(), timeout=2)
            except TimeoutError:
                pass
            continue
        await _run_one(job)


async def recover_stale():
    """进程重启后,把卡在 running 超过 10 分钟的任务放回队列。"""
    async with SessionLocal() as session:
        await session.execute(
            update(Job)
            .where(Job.status == "running", Job.locked_at < now() - timedelta(minutes=10))
            .values(status="queued", run_after=now())
        )
        await session.commit()


def start_workers(stop: asyncio.Event) -> list[asyncio.Task]:
    n = get_settings().worker_concurrency
    return [asyncio.create_task(_worker(i, stop), name=f"worker-{i}") for i in range(n)]


class NoRetry(Exception):
    no_retry = True

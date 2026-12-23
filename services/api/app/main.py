"""清错本 API 入口。"""
import asyncio
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import func, select, text

from . import llm_settings, storage, tasks  # noqa: F401  (tasks 注册任务处理器)
from .config import get_settings
from .db import Base, SessionLocal, engine
from .jobs import recover_stale, start_workers
from .models import ROLE_ADMIN, User
from .realtime import family_group, hub
from .routers import admin, auth, essays, homeworks, mistake_photos, patches, practice, todos
from .security import hash_password, user_from_token

settings = get_settings()
logging.basicConfig(level=settings.log_level, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("qcb")


async def bootstrap_admin():
    """库里没有管理员且配置了初始密码时,创建一个管理员账号。"""
    if not settings.bootstrap_admin_password:
        return
    async with SessionLocal() as session:
        n = (await session.execute(select(func.count()).select_from(User).where(User.role == ROLE_ADMIN))).scalar()
        if n:
            return
        session.add(
            User(
                username=settings.bootstrap_admin_username,
                password_hash=hash_password(settings.bootstrap_admin_password),
                role=ROLE_ADMIN,
                display_name="管理员",
            )
        )
        await session.commit()
        log.info("已创建管理员账号 %s", settings.bootstrap_admin_username)


@asynccontextmanager
async def lifespan(app: FastAPI):
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        # create_all 不会给已有的表加列,这里补上后加的列
        for table, column, ddl in (
            ("children", "prefs", "JSON NULL"),
            ("questions", "cross_page", "TINYINT(1) NOT NULL DEFAULT 0"),
            ("questions", "fixed", "TINYINT(1) NOT NULL DEFAULT 0"),
            ("homeworks", "superseded_by", "BIGINT NULL"),
            ("todo_meta", "due_day", "DATE NULL"),
            ("questions", "figure_key", "VARCHAR(255) NOT NULL DEFAULT ''"),
            ("questions", "figure_rect", "JSON NULL"),
            ("questions", "figure_ai_key", "VARCHAR(255) NOT NULL DEFAULT ''"),
            ("questions", "figure_ai_status", "VARCHAR(16) NOT NULL DEFAULT ''"),
            ("mistakes", "source", "VARCHAR(16) NOT NULL DEFAULT 'homework'"),
            ("mistakes", "origin_mistake_id", "BIGINT NULL"),
            ("mistakes", "paper_id", "VARCHAR(24) NULL"),
        ):
            has = (
                await conn.execute(
                    text("SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = :t AND column_name = :c"),
                    {"t": table, "c": column},
                )
            ).scalar()
            if not has:
                await conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {ddl}"))
    for attempt in range(10):
        try:
            await storage.ensure_bucket()
            break
        except Exception:
            if attempt == 9:
                raise
            await asyncio.sleep(2)
    await bootstrap_admin()
    await recover_stale()
    stop = asyncio.Event()
    workers = start_workers(stop)
    yield
    stop.set()
    for w in workers:
        w.cancel()
    await engine.dispose()


app = FastAPI(title="清错本 API", version="1.0.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=[o.strip() for o in settings.cors_origins.split(",") if o.strip()],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(HTTPException)
async def http_error(_: Request, exc: HTTPException):
    return JSONResponse({"message": exc.detail}, status_code=exc.status_code)


@app.exception_handler(Exception)
async def unhandled(_: Request, exc: Exception):
    log.exception("未处理异常")
    return JSONResponse({"message": "服务器开小差了,请稍后再试"}, status_code=500)


for r in (auth.router, todos.router, homeworks.router, mistake_photos.router, practice.router, essays.router, admin.router, patches.router):
    app.include_router(r)


@app.get("/api/health")
async def health():
    db_ok = True
    try:
        async with SessionLocal() as session:
            await session.execute(text("select 1"))
    except Exception:  # noqa: BLE001
        db_ok = False
    s3_ok = await storage.ping()
    try:
        llm = (await llm_settings.get_llm()).public()
    except Exception:  # noqa: BLE001
        llm = {"model": settings.llm_model, "effort": llm_settings.DEFAULT_EFFORT}
    body = {"ok": db_ok and s3_ok, "db": db_ok, "storage": s3_ok, "model": llm["model"],
            "effort": llm["effort"], "modelConfigured": llm.get("configured", False)}
    return JSONResponse(body, status_code=200 if body["ok"] else 503)


@app.websocket("/api/ws")
async def ws(websocket: WebSocket, token: str = ""):
    async with SessionLocal() as session:
        user = await user_from_token(token, session)
    if not user:
        await websocket.close(code=4401)
        return
    group = "admin" if user.role == ROLE_ADMIN and not user.family_id else family_group(user.family_id)
    await websocket.accept()
    await hub.join(group, websocket)
    try:
        while True:
            msg = await websocket.receive_text()
            if msg == "ping":
                await websocket.send_text('{"type":"pong"}')
    except WebSocketDisconnect:
        pass
    finally:
        await hub.leave(group, websocket)

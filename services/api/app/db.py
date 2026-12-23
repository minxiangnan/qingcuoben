from collections.abc import AsyncIterator
from datetime import datetime
from zoneinfo import ZoneInfo

from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase

from .config import get_settings

TZ = ZoneInfo("Asia/Shanghai")


def now() -> datetime:
    """统一使用北京时间(无时区信息)存库。"""
    return datetime.now(TZ).replace(tzinfo=None, microsecond=0)


class Base(DeclarativeBase):
    pass


engine = create_async_engine(
    get_settings().database_url,
    pool_pre_ping=True,
    pool_recycle=1800,
    # 读已提交:不加间隙锁。几页作业同时批完、同时写题目和错题时,默认的可重复读容易互相锁死
    isolation_level="READ COMMITTED",
    pool_size=10,
    max_overflow=20,
)
SessionLocal = async_sessionmaker(engine, expire_on_commit=False)


async def get_session() -> AsyncIterator[AsyncSession]:
    async with SessionLocal() as session:
        yield session

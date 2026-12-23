"""WebSocket 实时推送。按家庭分组广播:同一家庭的平板、手机、家长网页同时收到。

单进程内存实现;多实例部署时把 publish 换成 Redis Pub/Sub 即可,接口不变。
"""
import asyncio
import json
import logging
from collections import defaultdict

from fastapi import WebSocket

log = logging.getLogger(__name__)


class Hub:
    def __init__(self) -> None:
        self._groups: dict[str, set[WebSocket]] = defaultdict(set)
        self._lock = asyncio.Lock()

    async def join(self, group: str, ws: WebSocket):
        async with self._lock:
            self._groups[group].add(ws)

    async def leave(self, group: str, ws: WebSocket):
        async with self._lock:
            self._groups[group].discard(ws)

    async def publish(self, group: str, event: dict):
        data = json.dumps(event, ensure_ascii=False, default=str)
        targets = list(self._groups.get(group, ()))
        for ws in targets:
            try:
                await ws.send_text(data)
            except Exception:  # noqa: BLE001
                await self.leave(group, ws)

    def count(self) -> int:
        return sum(len(v) for v in self._groups.values())


hub = Hub()


def family_group(family_id: int) -> str:
    return f"family:{family_id}"


async def notify_family(family_id: int | None, event: dict):
    if family_id:
        await hub.publish(family_group(family_id), event)
    await hub.publish("admin", event)

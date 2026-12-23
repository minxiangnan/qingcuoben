"""管理后台可覆盖环境配置。模型凭据与接口地址绑定，接口只返回是否已配置密钥。"""
import base64
import contextvars
from dataclasses import dataclass, field, replace

from cryptography.fernet import Fernet
from sqlalchemy.dialects.mysql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from .config import get_settings
from .db import SessionLocal, now
from .models import AppSetting

EFFORTS = ["default", "low", "medium", "high"]
DEFAULT_EFFORT = "default"
KEY = "llm"
MINIMAX = "MiniMax-M4"
override: contextvars.ContextVar[dict | None] = contextvars.ContextVar("llm_override", default=None)


@dataclass(frozen=True)
class ModelConfig:
    base_url: str
    model: str
    fallback: str
    image_model: str
    effort: str = DEFAULT_EFFORT
    api_key: str = field(default="", repr=False)

    def models(self) -> list[str]:
        extra = MINIMAX if get_settings().minimax_api_key else ""
        return list(dict.fromkeys(m for m in (self.model, self.fallback, extra) if m and self.endpoint(m)[0]))

    def endpoint(self, model: str) -> tuple[str, str]:
        settings = get_settings()
        if model == MINIMAX and settings.minimax_api_key:
            return settings.minimax_base_url, settings.minimax_api_key
        return self.base_url, self.api_key

    def public(self) -> dict:
        return {
            "baseUrl": self.base_url,
            "model": self.model,
            "fallback": self.fallback,
            "imageModel": self.image_model,
            "effort": self.effort,
            "hasKey": bool(self.api_key),
            "configured": bool(self.model and self.endpoint(self.model)[0]),
            "models": self.models(),
            "efforts": EFFORTS,
        }


def defaults() -> ModelConfig:
    s = get_settings()
    return ModelConfig(s.llm_base_url.rstrip("/"), s.llm_model, s.llm_fallback_model, s.image_model, api_key=s.llm_api_key)


def _cipher() -> Fernet:
    key = bytes.fromhex(get_settings().model_config_key)
    return Fernet(base64.urlsafe_b64encode(key))


async def get_llm() -> ModelConfig:
    current = defaults()
    async with SessionLocal() as session:
        row = await session.get(AppSetting, KEY)
    if row:
        data = row.value
        base = data.get("baseUrl", current.base_url)
        key = current.api_key if base == current.base_url else ""
        if "encryptedKey" in data:
            key = _cipher().decrypt(data["encryptedKey"].encode()).decode()
        current = ModelConfig(
            base_url=base,
            model=data.get("model", current.model),
            fallback=data.get("fallback", current.fallback),
            image_model=data.get("imageModel", current.image_model),
            effort=data.get("effort", DEFAULT_EFFORT),
            api_key=key,
        )
    forced = override.get()
    return replace(current, **forced) if forced else current


async def set_llm(session: AsyncSession, config: ModelConfig) -> None:
    data = {
        "baseUrl": config.base_url,
        "model": config.model,
        "fallback": config.fallback,
        "imageModel": config.image_model,
        "effort": config.effort,
    }
    env = defaults()
    if config.api_key != env.api_key or config.base_url != env.base_url:
        data["encryptedKey"] = _cipher().encrypt(config.api_key.encode()).decode()
    stmt = insert(AppSetting).values(key=KEY, value=data, updated_at=now())
    await session.execute(stmt.on_duplicate_key_update(value=data, updated_at=now()))

"""对象存储(RustFS / 任意 S3 兼容服务)。boto3 是同步库,统一放到线程池执行。"""
import asyncio
import logging
from functools import lru_cache

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

from .config import get_settings

log = logging.getLogger(__name__)


@lru_cache
def _client():
    s = get_settings()
    return boto3.client(
        "s3",
        endpoint_url=s.s3_endpoint,
        aws_access_key_id=s.s3_access_key,
        aws_secret_access_key=s.s3_secret_key,
        region_name=s.s3_region,
        config=Config(s3={"addressing_style": "path"}, signature_version="s3v4", retries={"max_attempts": 3}),
    )


def _ensure_bucket_sync():
    s = get_settings()
    c = _client()
    try:
        c.head_bucket(Bucket=s.s3_bucket)
    except ClientError:
        c.create_bucket(Bucket=s.s3_bucket)
        log.info("created bucket %s", s.s3_bucket)


async def ensure_bucket():
    await asyncio.to_thread(_ensure_bucket_sync)


async def put_bytes(key: str, data: bytes, content_type: str = "image/jpeg"):
    s = get_settings()
    await asyncio.to_thread(_client().put_object, Bucket=s.s3_bucket, Key=key, Body=data, ContentType=content_type)


async def get_bytes(key: str) -> tuple[bytes, str]:
    s = get_settings()

    def _get():
        obj = _client().get_object(Bucket=s.s3_bucket, Key=key)
        return obj["Body"].read(), obj.get("ContentType", "application/octet-stream")

    return await asyncio.to_thread(_get)


async def ping() -> bool:
    try:
        await asyncio.to_thread(_client().head_bucket, Bucket=get_settings().s3_bucket)
        return True
    except Exception:  # noqa: BLE001
        return False


async def delete_keys(keys: list[str]):
    """尽力删除,删不掉只记日志(不影响业务)。"""
    s = get_settings()
    for k in {k for k in keys if k}:
        try:
            await asyncio.to_thread(_client().delete_object, Bucket=s.s3_bucket, Key=k)
        except Exception:  # noqa: BLE001
            log.warning("delete object failed: %s", k)


async def list_keys(prefix: str) -> list[tuple[str, object]]:
    s = get_settings()

    def _list():
        r = _client().list_objects_v2(Bucket=s.s3_bucket, Prefix=prefix)
        return [(o["Key"], o["LastModified"]) for o in r.get("Contents", [])]

    return await asyncio.to_thread(_list)

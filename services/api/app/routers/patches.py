"""App 热更新补丁下发(flutter_patcher 的 .fptc 文件,存在对象存储的 patches/ 下)。

每个安装包(宿主)只对应一个文件名,新补丁覆盖旧补丁。补丁本身带签名,App 只装用项目密钥签过的文件,
所以取补丁的接口不需要登录(登录页也能更新)。
"""
import re
import struct

from botocore.exceptions import ClientError
from fastapi import APIRouter, Depends, File, HTTPException, Request, Response, UploadFile
from sqlalchemy.ext.asyncio import AsyncSession

from .. import storage
from ..db import get_session
from ..models import User
from ..security import admin_user, audit, client_ip

router = APIRouter(tags=["patches"])

HEADER = 146
MAX_SIZE = 320 * 1024 * 1024
NAME = re.compile(r"^[0-9A-Za-z_-]{1,160}\.fptc$")
_cache: dict[str, bytes | None] = {}


def parse_header(data: bytes) -> dict:
    """FPTC v1 文件头:魔数 4 + 版本 2 + 指纹 32 + 序号 4 + payload 长度 8 + ...(大端)。"""
    if len(data) < HEADER or data[:4] != b"FPTC" or struct.unpack(">H", data[4:6])[0] != 1:
        raise ValueError("不是补丁文件")
    seq = struct.unpack(">I", data[38:42])[0]
    length = struct.unpack(">Q", data[42:50])[0]
    if len(data) != HEADER + length:
        raise ValueError("补丁文件不完整")
    return {"fingerprint": data[6:38].hex(), "seq": seq, "withdraw": length == 0, "size": len(data), "signed": any(data[82:146])}


async def _load(name: str) -> bytes | None:
    if name not in _cache:
        try:
            _cache[name] = (await storage.get_bytes(f"patches/{name}"))[0]
        except ClientError as e:
            if e.response.get("Error", {}).get("Code") not in ("NoSuchKey", "404"):
                raise
            _cache[name] = None
    return _cache[name]


@router.get("/api/app/patch")
async def get_patch(file: str, after: int = 0, fingerprint: str = ""):
    """App 启动时来问:有没有比我已装的(after)更新的补丁。有就返回文件,没有返回 204。"""
    if not NAME.match(file):
        raise HTTPException(422, "补丁文件名不对")
    data = await _load(file)
    if data is None:
        return Response(status_code=204)
    h = parse_header(data)
    if h["seq"] <= after or (fingerprint and fingerprint.lower() != h["fingerprint"]):
        return Response(status_code=204)
    return Response(data, media_type="application/octet-stream", headers={"Cache-Control": "no-store"})


@router.get("/api/admin/app-patches")
async def list_patches(_: User = Depends(admin_user)):
    out = []
    for key, modified in await storage.list_keys("patches/"):
        name = key.split("/", 1)[1]
        data = await _load(name)
        if data is not None:
            out.append({"fileName": name, "updatedAt": modified, **parse_header(data)})
    return out


@router.put("/api/admin/app-patches")
async def upload_patch(
    request: Request, file: UploadFile = File(...), admin: User = Depends(admin_user), session: AsyncSession = Depends(get_session)
):
    """管理员上传 `flutter_patcher patch` 生成的文件(撤回文件也是这样传)。文件名决定它发给哪个安装包。"""
    name = file.filename or ""
    if not NAME.match(name):
        raise HTTPException(422, "文件名要保持 patch 命令生成的名字,例如 2-arm64-v8a.fptc")
    data = await file.read(MAX_SIZE + 1)
    try:
        h = parse_header(data)
    except ValueError as e:
        raise HTTPException(422, str(e)) from e
    old = await _load(name)
    if old is not None and parse_header(old)["seq"] >= h["seq"]:
        raise HTTPException(409, "服务器上已有序号更新的补丁,设备不会安装这个旧文件")
    await storage.put_bytes(f"patches/{name}", data, "application/octet-stream")
    _cache[name] = data
    await audit(session, admin, "patch.upload", f"patch:{name}", f"序号 {h['seq']},{'撤回' if h['withdraw'] else '补丁'},{h['size']} 字节", client_ip(request))
    await session.commit()
    return {"fileName": name, **h}

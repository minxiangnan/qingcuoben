#!/bin/bash
# 生成热更新补丁并传到服务器。改完 Dart 代码后运行:
#   scripts/publish_patch.sh             用当前代码给每个安装包各打一个补丁并上传
#   scripts/publish_patch.sh --withdraw  撤回补丁,设备回到安装包自带的版本
# 补丁绑定安装包(构建号),所以这里遍历基线目录里的所有构建号,让新旧安装包都更新到同一份代码。
# 只想处理部分构建号: QCB_BUILDS="2 3" scripts/publish_patch.sh
# 服务器地址用 QCB_API 指定(默认本机),管理员账号从环境变量读取。
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/env.sh"
API="$QCB_API"
if [ -z "$API" ]; then
  cd "$ROOT" || exit 1
  address=$(docker compose port web 80) || exit 1
  API="http://$address"
fi
cd "$ROOT/apps/student_app" || exit 1

BUILDS="${QCB_BUILDS:-$(ls .flutter_patcher/baselines/release-default-*-arm64-v8a.tar.gz 2>/dev/null | sed -E 's/.*release-default-([0-9]+)-arm64-v8a\.tar\.gz/\1/' | sort -n | tr '\n' ' ')}"
[ -n "$BUILDS" ] || { echo "没有找到任何安装包的基线,先用 flutter_patcher build 打包"; exit 1; }

export BOOTSTRAP_ADMIN_USERNAME="${BOOTSTRAP_ADMIN_USERNAME:-admin}"
if [ -z "$BOOTSTRAP_ADMIN_PASSWORD" ]; then
  read -rs -p '管理员密码: ' BOOTSTRAP_ADMIN_PASSWORD
  echo
  export BOOTSTRAP_ADMIN_PASSWORD
fi
TOKEN=$(python3 - "$API" <<'PY'
import json, os, sys, urllib.request
req = urllib.request.Request(sys.argv[1] + "/api/auth/login", json.dumps({"username": os.environ["BOOTSTRAP_ADMIN_USERNAME"], "password": os.environ["BOOTSTRAP_ADMIN_PASSWORD"]}).encode(), {"Content-Type": "application/json"})
print(json.load(urllib.request.urlopen(req))["token"])
PY
) || { echo "登录服务器失败: $API"; exit 1; }

field() { python3 -c 'import json,sys
try: print(json.loads(sys.argv[1]).get(sys.argv[2]) or "")
except Exception: print("")' "$1" "$2"; }

FAILED=""
SUMMARY=""
for B in $BUILDS; do
  ERR=$(mktemp)
  OUT=$(dart run flutter_patcher patch android --version-code "$B" "$@" 2>"$ERR" | tail -1)
  FILE=$(field "$OUT" file)
  if [ -f "$FILE" ]; then
    RES=$(curl -sS -X PUT "$API/api/admin/app-patches" -H "Authorization: Bearer $TOKEN" -F "file=@$FILE")
    if [ -n "$(field "$RES" seq)" ]; then
      SUMMARY="$SUMMARY\n  构建号 $B: 已上传,序号 $(field "$RES" seq),$(field "$RES" size) 字节"
    else
      SUMMARY="$SUMMARY\n  构建号 $B: 上传失败 $RES"; FAILED="$FAILED $B"
    fi
  else
    CODE=$(field "$(grep -E '^\{' "$ERR" | tail -1)" code)
    MSG=$(field "$(grep -E '^\{' "$ERR" | tail -1)" message)
    case "$CODE" in
      PATCH_NO_CHANGES) SUMMARY="$SUMMARY\n  构建号 $B: 代码和这个安装包一样,不需要补丁" ;;
      # 这个包之后改过原生代码或插件:补丁没法用在它上面,装着它的设备要重装新包。这是旧包的正常情况,不算失败
      PATCH_NATIVE_CHANGE) SUMMARY="$SUMMARY\n  构建号 $B: 跳过(之后改过原生代码或插件,装这个包的设备要重装新包)" ;;
      *) SUMMARY="$SUMMARY\n  构建号 $B: 失败 ${CODE:-未知} $MSG"; FAILED="$FAILED $B" ;;
    esac
  fi
  rm -f "$ERR"
done
echo -e "结果:$SUMMARY"
[ -z "$FAILED" ] || { echo "没更新到的构建号:$FAILED"; exit 2; }

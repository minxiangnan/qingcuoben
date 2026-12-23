#!/usr/bin/env bash
set -e
source "$(dirname "$0")/env.sh"
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
  echo '请传入 flutter_patcher build 输出的 APK 路径' >&2
  exit 1
fi
adb install -r "$1"
adb shell am start -n io.github.minxiangnan.qingcuoben/.MainActivity

"""用环境变量 LLM_BASE_URL、IMAGE_MODEL 和可选的 LLM_API_KEY 生成测试图片。"""
import base64
import json
import os
import sys
import urllib.request
from pathlib import Path

out, desc = sys.argv[1:]
prompt = ("白色作业纸平放在木桌上，俯拍，光线明亮清晰，整页入镜。印刷体题目，铅笔手写答案。"
          "按下面的内容逐字书写。\n" + desc)
body = {"model": os.environ["IMAGE_MODEL"], "size": "1024x1536", "prompt": prompt}
headers = {"Content-Type": "application/json"}
if key := os.getenv("LLM_API_KEY"):
    headers["Authorization"] = f"Bearer {key}"
url = os.environ["LLM_BASE_URL"].rstrip("/") + "/images/generations"
request = urllib.request.Request(url, json.dumps(body).encode(), headers)
with urllib.request.urlopen(request, timeout=400) as response:
    Path(out).write_bytes(base64.b64decode(json.load(response)["data"][0]["b64_json"]))

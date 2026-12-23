"""端到端接口自测:注册 → 布置作业 → 上传作业照片 → AI 批改 → 改判 → 错题 → 出练习卷 → 打印。
用法: uv run --with httpx python scripts/e2e_api.py <作业图片>
"""
import sys, time, uuid, os
import httpx

BASE = os.environ["QCB_API"]
c = httpx.Client(base_url=BASE, timeout=300)

def ok(r):
    if r.status_code >= 400:
        print("FAIL", r.request.method, r.request.url, r.status_code, r.text[:500]); sys.exit(1)
    return r.json()

user = os.environ.get("QCB_USER", "e2e_" + uuid.uuid4().hex[:6])
pwd = os.environ.get("QCB_PASS", uuid.uuid4().hex)
r = c.post("/api/auth/login", json={"username": user, "password": pwd})
if r.status_code != 200:
    r = c.post("/api/auth/register", json={"username": user, "password": pwd, "displayName": "测试家长", "childName": "测试娃", "grade": "三年级"})
s = ok(r); c.headers["Authorization"] = "Bearer " + s["token"]; cid = s["children"][0]["id"]
print("login", user, "child", cid)

p = ok(c.post("/api/todos/parse", json={"text": "【作业】\n数学:\n1. 课时练习(十二)\n2. 口算题卡第 15 页\n语文:背诵古诗;生字抄写 2 遍"}))
assert len(p["items"]) == 4, p
t = ok(c.put(f"/api/children/{cid}/todos", json={"items": p["items"], "sourceText": "x"}))
ok(c.patch(f"/api/todos/{t['items'][0]['id']}", json={"done": True}))
print("todos", [(i["subject"], i["text"], i["done"]) for i in ok(c.get(f"/api/children/{cid}/todos"))["items"]])

def wait(fn, pred, timeout=720):
    t0 = time.time()
    while time.time() - t0 < timeout:
        v = fn()
        if pred(v): return v
        time.sleep(3)
    print("TIMEOUT"); sys.exit(1)

img = sys.argv[1]
hw = ok(c.post(f"/api/children/{cid}/homeworks", data={"clientId": uuid.uuid4().hex, "batchId": "b1"}, files={"file": ("a.jpg", open(img, "rb"), "image/jpeg")}))
t0 = time.time()
hw = wait(lambda: ok(c.get(f"/api/homeworks/{hw['id']}")), lambda h: h["stage"] in ("done", "fail"))
print(f"graded in {time.time()-t0:.0f}s stage={hw['stage']} err={hw['error']} {hw['subject']} {hw['title']} counts={hw['counts']}")
for q in hw["questions"]:
    print(" ", q["label"], q["status"], q["rect"], "|", q["stem"][:30], "| mine:", q["mine"][:20], "| right:", q["right"][:24], "|", q["causeType"], "|", q["cause"][:40])
print("stats", ok(c.get(f"/api/children/{cid}/stats")))
ms = ok(c.get(f"/api/children/{cid}/mistakes"))
print("mistakes", len(ms["items"]), ms["tally"])
if not ms["items"]: sys.exit(0)

# 改判:错→对→错
q0 = ms["items"][0]["question"]["id"]
ok(c.post(f"/api/questions/{q0}/judge", json={"verdict": "ok"}))
assert len(ok(c.get(f"/api/children/{cid}/mistakes"))["items"]) == len(ms["items"]) - 1
ok(c.post(f"/api/questions/{q0}/judge", json={"verdict": "bad"}))
ms = ok(c.get(f"/api/children/{cid}/mistakes"))
print("judge roundtrip ok", len(ms["items"]))

paper = ok(c.post(f"/api/children/{cid}/papers", json={"mistakeIds": [m["id"] for m in ms["items"][:2]], "mode": "variant", "perCount": 2}))
paper = wait(lambda: ok(c.get(f"/api/papers/{paper['id']}")), lambda p: p["genStatus"] != "generating")
print("paper", paper["id"], paper["title"], paper["genStatus"])
for it in paper["items"]: print("  ", it["no"], it["kind"], it["text"][:50], "=>", it["answer"][:20])
paper = ok(c.post(f"/api/papers/{paper['id']}/swap", json={"pick": 0, "vi": 0})); print("swap ->", paper["items"][1]["text"][:40])
paper = ok(c.post(f"/api/papers/{paper['id']}/drop", json={"pick": 0, "vi": 1})); print("drop -> items", len(paper["items"]))
paper = ok(c.post(f"/api/papers/{paper['id']}/confirm"))
paper = ok(c.post(f"/api/papers/{paper['id']}/printed", json={"withAnswers": False})); print("status", paper["status"])
print("mistake states", [m["state"] for m in ok(c.get(f"/api/children/{cid}/mistakes", params={"state": "all"}))["items"]])
print("QCB_USER", user)

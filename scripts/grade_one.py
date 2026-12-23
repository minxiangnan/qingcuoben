"""上传一张作业图并打印批改结果(真实链路)。用法: QCB_API=.. QCB_USER=.. QCB_PASS=.. python scripts/grade_one.py <图片>"""
import os, sys, time, uuid
import httpx
c = httpx.Client(base_url=os.environ["QCB_API"], timeout=300)
s = c.post("/api/auth/login", json={"username": os.environ["QCB_USER"], "password": os.environ["QCB_PASS"]}).json()
c.headers["Authorization"] = "Bearer " + s["token"]; cid = s["children"][0]["id"]
hw = c.post(f"/api/children/{cid}/homeworks", data={"clientId": uuid.uuid4().hex}, files={"file": ("a.jpg", open(sys.argv[1], "rb"), "image/jpeg")}).json()
t0 = time.time()
while hw["stage"] not in ("done", "fail") and time.time() - t0 < 240:
    time.sleep(3); hw = c.get(f"/api/homeworks/{hw['id']}").json()
print(f"{time.time()-t0:.0f}s stage={hw['stage']} err={hw['error']} | {hw['subject']} · {hw['title']} | {hw['counts']}")
for q in hw["questions"]:
    print(f" [{q['status']}] {q['label']} | {q['stem'][:28]} | 写:{q['mine'][:22]} | 对:{q['right'][:22]} | {q['causeType']} | {(q['cause'] or q['skipNote'] or q['doubtReason'])[:44]}")

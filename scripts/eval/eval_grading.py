"""用带标准答案的测试卷,比较各模型/推理强度的批改准确率。走和线上一样的 grade_page(带网格图、同一套提示词)。

先造图(每张卷子的内容和标准答案写在 specs_*.json 里,图片用 scripts/gen_test_image.py 生成到同一个目录,
文件名是 <id>.jpg,生成后要人工核对一遍图上内容和 truth 一致),再运行:
  services/api/.venv/bin/python scripts/eval/eval_grading.py <图片和 specs.json 所在目录> <轮数> [模型:强度 ...]
例: ... /tmp/qcbeval 2 vision-a:high vision-b:high
"""
import asyncio, json, re, sys, time, os
API = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../services/api")
sys.path.insert(0, API)
D = os.path.abspath(sys.argv[1])
os.chdir(API)
from app import ai, imaging, llm_settings

specs = [s for s in json.load(open(f"{D}/specs.json")) if os.path.exists(f"{D}/{s['id']}.jpg") and not s.get("skip")]
rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 1
configs = sys.argv[3:] or [f"{m}:{e}" for m in llm_settings.defaults().models() for e in llm_settings.EFFORTS]
sem = asyncio.Semaphore(5)

def norm(label):
    m = re.search(r"\d+", str(label)); return m.group(0) if m else str(label)

async def one(cfg, spec, r):
    model, effort = cfg.rsplit(":", 1)
    llm_settings.override.set({"model": model, "effort": effort})
    img = imaging.load_upright(open(f"{D}/{spec['id']}.jpg", "rb").read())
    async with sem:
        t = time.time()
        try:
            res = await ai.grade_page(f"eval:{spec['id']}", imaging.with_grid(img), spec.get("grade", "三年级"))
            err = "unreadable" if res.get("unreadable") else ""
        except Exception as e:
            res, err = {}, str(e)[:80]
        dt = time.time() - t
    got = {}
    for q in res.get("questions") or []:
        got.setdefault(norm(q.get("label")), []).append(q.get("status"))
    row = dict(cfg=cfg, page=spec["id"], sec=dt, err=err, n=0, right=0, false_bad=0, missed=0, doubt=0, absent=0, detail=[])
    for label, truth in spec["truth"].items():
        row["n"] += 1
        sts = got.get(label)
        if not sts: row["absent"] += 1; row["detail"].append(f"{label}:缺"); continue
        # 一道题被拆成几个小题时:都对才算对,有一个错就算错
        st = "bad" if "bad" in sts else "doubt" if "doubt" in sts else "ok" if all(s == "ok" for s in sts) else sts[0]
        if st == truth: row["right"] += 1
        elif st == "doubt": row["doubt"] += 1; row["detail"].append(f"{label}:存疑")
        elif truth == "ok": row["false_bad"] += 1; row["detail"].append(f"{label}:对判成错")
        else: row["missed"] += 1; row["detail"].append(f"{label}:错没发现")
    return row

async def main():
    rows = await asyncio.gather(*[one(c, s, r) for r in range(rounds) for c in configs for s in specs])
    json.dump(rows, open(f"{D}/result_{int(time.time())}.json", "w"), ensure_ascii=False)
    print(f"测试卷 {len(specs)} 页 × {rounds} 轮")
    print(f"{'配置':24} 题数 判对  准确率 对判成错 错没发现 存疑 缺题 调用失败 平均秒 最长秒")
    for c in configs:
        rs = [r for r in rows if r["cfg"] == c]
        n = sum(r["n"] for r in rs); ok = sum(r["right"] for r in rs)
        fails = sum(1 for r in rs if r["err"]); secs = [r["sec"] for r in rs]
        print(f"{c:26} {n:3} {ok:4} {100*ok/max(n,1):6.1f}% {sum(r['false_bad'] for r in rs):6} {sum(r['missed'] for r in rs):8} {sum(r['doubt'] for r in rs):5} {sum(r['absent'] for r in rs):4} {fails:6}/{len(rs)} {sum(secs)/len(secs):7.0f} {max(secs):6.0f}")
    print("\n判错明细:")
    for r in rows:
        if r["detail"] or r["err"]: print(f"  {r['cfg']:24} {r['page']}: {' '.join(r['detail'])} {r['err']}")
asyncio.run(main())

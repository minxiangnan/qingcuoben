import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import { api, SUBJECT_COLOR, type Any } from './api'

export function SubjectTag({ s }: { s: string }) {
  const c = SUBJECT_COLOR[s] || SUBJECT_COLOR['其他']
  return <span className="tag" style={{ background: c[0], color: c[1] }}>{s || '其他'}</span>
}

const STATUS: Record<string, [string, string, string]> = {
  ok: ['正确', 'var(--ok-soft)', 'var(--ok-ink)'], bad: ['错误', 'var(--bad-soft)', 'var(--bad-ink)'],
  doubt: ['存疑', 'var(--doubt-soft)', 'var(--doubt-ink)'], skip: ['开放题', '#edf1ef', '#5c6066'],
  todo: ['待攻克', 'var(--bad-soft)', 'var(--bad-ink)'], practicing: ['巩固练习中', 'var(--doubt-soft)', 'var(--doubt-ink)'],
  mastered: ['已掌握', 'var(--ok-soft)', 'var(--ok-ink)'], removed: ['已移除', '#edf1ef', '#5c6066'],
  compose: ['未确定', '#edf1ef', '#5c6066'], draft: ['待回传', '#e0edff', '#1d4fa8'], printed: ['待回传', '#e0edff', '#1d4fa8'], returned: ['已回传', 'var(--ok-soft)', 'var(--ok-ink)'],
  grade: ['批改中', 'var(--doubt-soft)', 'var(--doubt-ink)'], up: ['上传中', 'var(--doubt-soft)', 'var(--doubt-ink)'],
  active: ['正常', 'var(--ok-soft)', 'var(--ok-ink)'], disabled: ['已停用', 'var(--fill)', 'var(--ink2)'],
  done: ['完成', 'var(--ok-soft)', 'var(--ok-ink)'], fail: ['失败', 'var(--bad-soft)', 'var(--bad-ink)'], failed: ['失败', 'var(--bad-soft)', 'var(--bad-ink)'],
  queued: ['排队中', '#e0edff', '#1d4fa8'], running: ['执行中', 'var(--doubt-soft)', 'var(--doubt-ink)'],
}
export function StatusTag({ s }: { s: string }) {
  const c = STATUS[s] || [s, '#edf1ef', '#5c6066']
  return <span className="tag" style={{ background: c[1], color: c[2] }}>{c[0]}</span>
}
export const statusColor = (s: string) => ({ ok: '#2e8b57', bad: '#c8483c', doubt: '#b7821a' } as Any)[s] || '#7a7d83'

export function Modal({ title, onClose, children, wide }: { title: string; onClose: () => void; children: ReactNode; wide?: boolean }) {
  return (
    <div className="modal-bg" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className={'modal' + (wide ? ' wide' : '')}>
        <div className="row" style={{ marginBottom: 14 }}>
          <h2 className="grow" style={{ fontSize: 19 }}>{title}</h2>
          <button className="icon-btn" onClick={onClose} aria-label="关闭">✕</button>
        </div>
        {children}
      </div>
    </div>
  )
}

/** 取数 hook:返回 data / error / loading / reload */
export function useLoad<T = Any>(fn: () => Promise<T>, deps: unknown[]) {
  const [data, setData] = useState<T | null>(null)
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(true)
  const ref = useRef(fn)
  ref.current = fn
  const reload = useCallback(async () => {
    try {
      setData(await ref.current())
      setError('')
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setLoading(false)
    }
  }, [])
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => { setLoading(true); reload() }, deps)
  return { data, error, loading, reload }
}

let toastTimer = 0
export function toast(msg: string) {
  let el = document.querySelector('.toast') as HTMLElement | null
  if (!el) { el = document.createElement('div'); el.className = 'toast'; document.body.appendChild(el) }
  el.textContent = msg
  el.style.display = 'block'
  clearTimeout(toastTimer)
  toastTimer = window.setTimeout(() => { el!.style.display = 'none' }, 2600)
}

export function Loading({ error, loading, reload }: { error: string; loading: boolean; reload: () => void }) {
  if (error) return <div className="msg err row"><span className="grow">{error}</span><button className="btn sm" onClick={reload}>重试</button></div>
  if (loading) return <div className="empty">加载中…</div>
  return null
}

export function Pager({ page, size, total, onPage }: { page: number; size: number; total: number; onPage: (p: number) => void }) {
  const pages = Math.max(1, Math.ceil(total / size))
  return (
    <div className="row small muted" style={{ marginTop: 12, justifyContent: 'flex-end' }}>
      <span>共 {total} 条</span>
      <button className="btn sm" disabled={page <= 1} onClick={() => onPage(page - 1)}>上一页</button>
      <span>{page} / {pages}</span>
      <button className="btn sm" disabled={page >= pages} onClick={() => onPage(page + 1)}>下一页</button>
    </div>
  )
}

/** 批改结果:原图 + 题框 + 逐题解析(家长可改判) */
export function HomeworkView({ hw, onJudge }: { hw: Any; onJudge?: (qid: number, verdict: string) => void }) {
  const first = hw.questions.find((q: Any) => q.status === 'bad') || hw.questions[0]
  const [sel, setSel] = useState<number | null>(first?.id ?? null)
  const q = hw.questions.find((x: Any) => x.id === sel)
  const [zoom, setZoom] = useState<string | null>(null)
  // 口算这类一页几十道题:错的、存疑的单独一行;全部题先收起来,不然要翻很久才看到解析
  const wrong = hw.questions.filter((x: Any) => x.status === 'bad' || x.status === 'doubt')
  const [showAll, setShowAll] = useState(hw.questions.length <= 20)
  const pill = (x: Any) => (
    <button key={x.id} className="pill" onClick={() => setSel(x.id)}
      style={{ background: x.id === sel ? statusColor(x.status) : undefined, color: x.id === sel ? '#fff' : statusColor(x.status), fontWeight: 700 }}>{x.label}</button>
  )
  return (
    <div className="row wrap" style={{ alignItems: 'flex-start', gap: 20 }}>
      <div className="sheet" style={{ flex: '1 1 420px' }}>
        <img src={hw.imageUrl} alt="作业原图" />
        {hw.questions.map((x: Any) => (
          <div key={x.id} className="qbox" onClick={() => setSel(x.id)} title={`第 ${x.label} 题`}
            style={{ left: x.rect.x * 100 + '%', top: x.rect.y * 100 + '%', width: x.rect.w * 100 + '%', height: x.rect.h * 100 + '%',
              border: `${x.id === sel ? 4 : x.status === 'bad' ? 3 : 2}px solid ${statusColor(x.status)}`, background: x.id === sel ? statusColor(x.status) + '22' : 'transparent' }} />
        ))}
      </div>
      <div className="col" style={{ flex: '1 1 340px' }}>
        {wrong.length > 0 && hw.questions.length > 6 && (
          <div className="row wrap"><span className="small" style={{ color: 'var(--bad)', fontWeight: 700 }}>要看的 {wrong.length} 道</span>{wrong.map(pill)}</div>
        )}
        {hw.questions.length > 0 && (
          <div className="row wrap">
            {hw.questions.length > 6 && <span className="small muted">全部 {hw.questions.length} 道</span>}
            {showAll ? hw.questions.map(pill) : <button className="btn sm" onClick={() => setShowAll(true)}>展开</button>}
          </div>
        )}
        {!hw.questions.length && <div className="empty">{hw.stage === 'fail' ? hw.error || '批改失败' : '这一页没有识别到题目'}</div>}
        {q && (
          <div className="col">
            <div className="row"><StatusTag s={q.status} /><span className="small muted">{q.knowledgePoint}{q.overridden ? ' · 已人工改判' : ''}</span>{q.fixed && q.status === 'ok' && <span className="tag" style={{ background: 'var(--ok-soft)', color: 'var(--ok-ink)' }}>订正后改对</span>}</div>
            <StemView q={q} />
            {/* 照片里的这道题(孩子写的原样),点一下放大 */}
            {q.cropUrl && <div>
              <div className="tiny muted" style={{ marginBottom: 4 }}>照片里的这道题 · 点一下放大</div>
              <img src={q.cropUrl} alt="照片里的这道题" onClick={() => setZoom(q.cropUrl)} style={{ width: '100%', borderRadius: 10, cursor: 'zoom-in', display: 'block', border: '1px solid var(--line)' }} />
            </div>}
            <div className="row" style={{ alignItems: 'stretch' }}>
              <div className="grow msg err"><div className="tiny">孩子写的</div><b>{q.mine || '—'}</b></div>
              <div className="grow msg ok"><div className="tiny">正确的</div><b>{q.right || q.answer || '—'}</b></div>
            </div>
            {q.doubtReason && <div className="msg" style={{ background: 'var(--doubt-soft)', color: 'var(--doubt-ink)' }}>存疑原因:{q.doubtReason}</div>}
            {q.skipNote && <div className="msg" style={{ background: '#edf1ef' }}>{q.skipNote}</div>}
            {q.cause && <div className="msg" style={{ background: '#fff5d1' }}><div className="tiny muted">错因 · {q.causeType}</div>{q.cause}</div>}
            {q.steps?.length > 0 && <ol style={{ margin: 0, paddingLeft: 20 }}>{q.steps.map((s: string, i: number) => <li key={i} style={{ marginBottom: 4 }}>{s}</li>)}</ol>}
            {q.explainPending && <div className="muted small">讲解生成中…</div>}
            {onJudge && q.status !== 'skip' && (
              <div className="row">
                {q.status !== 'ok' && <button className="btn sm" onClick={() => onJudge(q.id, 'ok')}>改判为正确</button>}
                {q.status !== 'bad' && <button className="btn sm danger" onClick={() => onJudge(q.id, 'bad')}>改判为错题</button>}
              </div>
            )}
          </div>
        )}
      </div>
      {zoom && <div className="zoom-bg" onClick={() => setZoom(null)} title="点一下关闭"><img src={zoom} alt="照片里的这道题(放大)" /></div>}
    </div>
  )
}

// ---------- 一份作业(一次连拍的几页) ----------

/** 一份作业 = 孩子同一次连拍的几页(同一个 batchId),按页码排好。 */
export function groupPapers(items: Any[]): Any[][] {
  const map = new Map<string, Any[]>()
  for (const h of items) {
    const k = h.batchId ? `b:${h.batchId}` : `h:${h.id}`
    if (!map.has(k)) map.set(k, [])
    map.get(k)!.push(h)
  }
  return [...map.values()].map((ps) => ps.sort((a, b) => a.pageNo - b.pageNo))
}

/** 一份作业的合计:批改完的页加起来的对/错/存疑/改对,科目,标题,整体状态。 */
export function paperInfo(pages: Any[]) {
  const done = pages.filter((p) => p.stage === 'done')
  const sum = (k: string) => done.reduce((a, p) => a + (p.counts?.[k] || 0), 0)
  return {
    done,
    ok: sum('ok'), bad: sum('bad'), doubt: sum('doubt'), fixed: sum('fixed'),
    subject: [...new Set(done.map((p) => p.subject).filter(Boolean))].join('、'),
    title: done.map((p) => p.title).find(Boolean) || '',
    stage: pages.some((p) => p.stage === 'fail') ? 'fail' : pages.some((p) => p.stage !== 'done') ? 'grade' : 'done',
  }
}

/** 一页的缩略图:画题框,左上角标“第几页”,批改中/失败盖一层。 */
export function PageThumb({ h, width, onClick, more = 0 }: { h: Any; width: number; onClick?: () => void; more?: number }) {
  return (
    <div className="thumb" style={{ width, cursor: onClick ? 'pointer' : 'default' }} onClick={onClick} title={`第 ${h.pageNo} 页`}>
      <img src={h.thumbUrl} alt="" />
      {h.stage === 'done' && h.questions.map((q: Any) => <div key={q.id} style={{ position: 'absolute', left: q.rect.x * 100 + '%', top: q.rect.y * 100 + '%', width: q.rect.w * 100 + '%', height: q.rect.h * 100 + '%', border: `${q.status === 'bad' ? 2 : 1}px solid ${statusColor(q.status)}`, borderRadius: 3 }} />)}
      <span className="page-no">第{h.pageNo}页</span>
      {h.stage !== 'done' && <div className="page-cover" style={{ background: h.stage === 'fail' ? 'rgba(200,72,60,.82)' : 'rgba(31,42,55,.45)' }}>{h.stage === 'fail' ? (h.unreadable ? '没看清' : '没成功') : '批改中…'}</div>}
      {more > 0 && <div className="page-cover" style={{ background: 'rgba(31,42,55,.6)', fontSize: 22 }}>+{more}</div>}
    </div>
  )
}

/** 打开一份作业:顶部切换第几页,下面是那一页的批改详情(可改判)。pages 只传批改完的页。 */
export function PaperModal({ pages, index, onClose, onJudge }: { pages: Any[]; index: number; onClose: () => void; onJudge?: (qid: number, verdict: string) => void }) {
  const [idx, setIdx] = useState(index)
  const i = Math.min(idx, pages.length - 1)
  const hw = pages[i]
  if (!hw) return null
  return (
    <Modal wide title={[hw.subject, hw.title].filter(Boolean).join(' · ') + (pages.length > 1 ? ` · 第 ${i + 1} / ${pages.length} 页` : '')} onClose={onClose}>
      {pages.length > 1 && (
        <div className="row wrap" style={{ marginBottom: 14 }}>
          {pages.map((p, k) => (
            <button key={p.id} className={'pill' + (k === i ? ' on' : '')} onClick={() => setIdx(k)}>
              第 {p.pageNo} 页{p.counts?.bad ? ` · 错 ${p.counts.bad}` : ''}
            </button>
          ))}
        </div>
      )}
      <HomeworkView key={hw.id} hw={hw} onJudge={onJudge} />
    </Modal>
  )
}

// ---------- 上学日历 / 交作业日期 ----------

const WK = ['日', '一', '二', '三', '四', '五', '六']
const parseDay = (s: string) => { const [y, m, d] = s.split('-').map(Number); return new Date(y, m - 1, d) }
export const fmtDay = (s: string) => { const d = parseDay(s); return `周${WK[d.getDay()]} ${d.getMonth() + 1}月${d.getDate()}日` }
export const addDays = (s: string, n: number) => { const d = parseDay(s); d.setDate(d.getDate() + n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}` }

/** 一份作业清单的标题:周末作业 · 周一 12月7日交 */
export function listTitle(l: Any) {
  return [l.title || '作业', l.dueDay ? fmtDay(l.dueDay) + '交' : ''].filter(Boolean).join(' · ')
}

/** 选哪天交:默认“下一个上学日”(按上学日历自动算),也可以选明天或任意一天。value 为 null 表示自动。 */
export function DuePicker({ day, auto, value, onChange }: { day: string; auto?: string; value: string | null; onChange: (v: string | null) => void }) {
  const tomorrow = addDays(day, 1)
  const custom = value && value !== tomorrow
  return (
    <div className="col" style={{ gap: 8 }}>
      <b className="small muted">哪天交</b>
      <div className="row wrap">
        <button className={'pill' + (value == null ? ' on' : '')} onClick={() => onChange(null)}>下一个上学日{auto ? ` · ${fmtDay(auto)}` : ''}</button>
        {auto !== tomorrow && <button className={'pill' + (value === tomorrow ? ' on' : '')} onClick={() => onChange(tomorrow)}>明天 · {fmtDay(tomorrow)}</button>}
        <label className={'pill' + (custom ? ' on' : '')} style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
          {custom ? fmtDay(value!) + '交' : '选日期'}
          <input type="date" min={tomorrow} max={addDays(day, 120)} value={value || ''} onChange={(e) => e.target.value && onChange(e.target.value)} style={{ width: 130, height: 28, padding: '0 6px' }} />
        </label>
      </div>
      <div className="tiny muted">{value == null ? '自动按上学日历算:周五布置的周一交,放假前布置的开学那天交,调休上课也算上学日。' : ''}交之前的每一天,孩子都能看到这份作业。</div>
    </div>
  )
}

/** 上学日历:一个月一页,法定节假日和调休已经标好;点一下某天在“上学/放假”之间切换,再点一下恢复国家安排。 */
export function SchoolCalendar() {
  const now = new Date()
  const [month, setMonth] = useState(`${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`)
  const cal = useLoad(() => api(`/family/calendar`, { query: { month } }), [month])
  const shift = (n: number) => { const [y, m] = month.split('-').map(Number); const d = new Date(y, m - 1 + n, 1); setMonth(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`) }
  const toggle = async (x: Any) => {
    // 改过的再点一下恢复国家安排;没改过的切成相反
    const school = x.custom ? null : !x.school
    try { await api('/family/calendar', { method: 'PUT', body: { day: x.day, school } }); cal.reload() } catch (e) { toast((e as Error).message) }
  }
  const days: Any[] = cal.data?.days || []
  const lead = days.length ? (parseDay(days[0].day).getDay() + 6) % 7 : 0 // 周一开头
  const todayStr = (() => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}` })()
  return (
    <div className="col" style={{ gap: 10 }}>
      <div className="row"><h2 className="grow">上学日历</h2>
        <button className="icon-btn" onClick={() => shift(-1)} aria-label="上个月">‹</button>
        <b style={{ minWidth: 90, textAlign: 'center' }}>{month.replace('-', ' 年 ')} 月</b>
        <button className="icon-btn" onClick={() => shift(1)} aria-label="下个月">›</button>
      </div>
      <Loading {...cal} />
      <div className="cal">
        {['一', '二', '三', '四', '五', '六', '日'].map((w) => <div key={w} className="cal-head">{w}</div>)}
        {Array.from({ length: lead }).map((_, i) => <div key={'e' + i} />)}
        {days.map((x) => (
          <button key={x.day} className={'cal-day' + (x.school ? ' school' : ' off') + (x.custom ? ' custom' : '') + (x.day === todayStr ? ' today' : '')} onClick={() => toggle(x)}
            title={x.custom ? `国家安排:${x.official.school ? '上学' : '放假'},点一下恢复` : `点一下改成${x.school ? '放假' : '上学'}`}>
            <b>{Number(x.day.slice(8))}</b>
            <span>{x.reason && x.reason !== '周末' ? x.reason.replace('家长设为', '') : x.school ? '上学' : '休息'}</span>
          </button>
        ))}
      </div>
      <div className="row tiny muted wrap" style={{ gap: 12 }}>
        <span><i className="dot school" /> 上学</span><span><i className="dot off" /> 放假</span><span><i className="dot custom" /> 家长改过</span>
      </div>
      <div className="tiny muted">法定节假日和调休已按国家安排标好{cal.data && !cal.data.hasOfficial ? '(这一年的国家安排还没有数据,只按周末算)' : ''}。学校另有安排时(运动会放假、补课等)点一下那天就能改,再点一下恢复。布置作业时按这里自动算哪天交。</div>
    </div>
  )
}

// ---------- 整理后的题目 ----------

/** 题目排版:选项(①②③…、A. B. C. D.)和小题((1)(2)…)各占一行,空括号统一成“（　　）”。和 App 一致。 */
export function stemLines(raw: string): string[] {
  let t = (raw || '').replace(/\r/g, '').trim()
  t = t.replace(/[（(][\s_＿　]*[）)]/g, '（　　）')
  t = t.replace(/\s*([①②③④⑤⑥⑦⑧⑨⑩])/g, '\n$1')
  t = t.replace(/(^|[。？?！!；;：:，,\s）)])\s*([A-D])\s*[.．、:：]\s*/g, '$1\n$2. ')
  t = t.replace(/([。？?！!；;\s])\s*([（(][1-9][）)])/g, '$1\n$2')
  return t.split('\n').map((s) => s.trim()).filter(Boolean)
}
const isOption = (l: string) => /^([①②③④⑤⑥⑦⑧⑨⑩]|[A-D]\. |[（(][1-9][）)])/.test(l)

/** 整理后的题目:文字(选项/小题各一行)+ 题图(点一下放大) */
export function StemView({ q, onZoom, ai = false }: { q: Any; onZoom?: (url: string) => void; ai?: boolean }) {
  return (
    <div className="col" style={{ gap: 6 }}>
      {stemLines(q.stem).map((l, i) => <div key={i} className={isOption(l) ? 'stem-opt' : 'stem-line'}>{l}</div>)}
      {q.figureUrl && <FigureBox key={q.figureUrl} q={q} ai={ai} onZoom={onZoom} />}
    </div>
  )
}

/** 题图:设置里开了“题图 AI 清晰版”、而且已经画好并核对过,默认显示清晰版,可以切回原图 */
function FigureBox({ q, ai, onZoom }: { q: Any; ai: boolean; onZoom?: (url: string) => void }) {
  const [orig, setOrig] = useState(false)
  const aiUrl = ai ? q.figureAiUrl || '' : ''
  const url = aiUrl && !orig ? aiUrl : q.figureUrl
  return (
    <div className="col" style={{ gap: 4 }}>
      {aiUrl && (
        <div className="row" style={{ justifyContent: 'space-between' }}>
          <span className="tag" style={orig ? undefined : { background: '#e3f1ff', color: '#1d4fa8' }}>{orig ? '原图' : 'AI 清晰版 · 已核对和原图一致'}</span>
          <button className="btn sm" onClick={() => setOrig(!orig)}>{orig ? '看 AI 清晰版' : '看原图'}</button>
        </div>
      )}
      {!aiUrl && ai && q.figureAiStatus === 'wait' && <div className="tiny muted">AI 正在把这张图画清楚,好了会自动换上</div>}
      <FigureImg key={url} url={url} onZoom={onZoom} />
    </div>
  )
}

/** 题图(原样从高清原图上截的):整张图按宽度缩小显示(高的图最高 320),点一下放大 */
function FigureImg({ url, onZoom }: { url: string; onZoom?: (url: string) => void }) {
  return <img src={url} alt="题图" title="点一下放大" className="stem-fig" onClick={() => (onZoom ? onZoom(url) : window.open(url))} />
}

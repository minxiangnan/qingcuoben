import { useEffect, useState } from 'react'
import { api, hm, subscribe, SUBJECT_COLOR, SUBJECTS, today, type Any } from '../api'
import { DuePicker, fmtDay, groupPapers, listTitle, Loading, PaperModal, paperInfo, SubjectTag, toast, useLoad } from '../ui'

type Item = { key: number; subject: string; text: string }
let seq = 1

export default function Today({ child }: { child: Any }) {
  const day = today()
  // 正在编辑哪天布置的清单(默认今天;周末也可以改周五布置的那份)
  const [editDay, setEditDay] = useState(day)
  const todos = useLoad(() => api(`/children/${child.id}/todos`, { query: { day: editDay } }), [child.id, editDay])
  // 孩子今天看到的:今天布置的 + 之前布置、还没到交作业日的
  const view = useLoad(() => api(`/children/${child.id}/todos`, { query: { day } }), [child.id])
  const [due, setDue] = useState<string | null>(null)
  const hws = useLoad(() => api(`/children/${child.id}/homeworks`, { query: { day } }), [child.id])
  const stats = useLoad(() => api(`/children/${child.id}/stats`, { query: { day } }), [child.id])
  const [text, setText] = useState('')
  const [items, setItems] = useState<Item[]>([])
  const [dirty, setDirty] = useState(false)
  const [msg, setMsg] = useState('')
  const [open, setOpen] = useState<{ ids: number[]; idx: number } | null>(null)

  // 首次加载:把已发布的清单放进编辑区
  useEffect(() => {
    if (todos.data && !dirty) {
      setItems(todos.data.items.map((t: Any) => ({ key: seq++, subject: t.subject, text: t.text })))
      if (todos.data.meta?.sourceText && !text) setText(todos.data.meta.sourceText)
      setDue(todos.data.dueAuto === false ? todos.data.dueDay : null)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [todos.data])

  useEffect(() => subscribe((e) => {
    if (e.type === 'todos') { todos.reload(); view.reload() }
    if (e.type === 'homework') { hws.reload(); stats.reload() }
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }), [child.id])

  const touch = (next: Item[]) => { setItems(next); setDirty(true); setMsg('有改动还没发布') }
  const parse = async () => {
    try {
      const r = await api('/todos/parse', { body: { text } })
      setMsg(r.message)
      if (r.items.length) { setItems(r.items.map((t: Any) => ({ key: seq++, ...t }))); setDirty(true) }
    } catch (e) { setMsg((e as Error).message) }
  }
  const publish = async () => {
    try {
      await api(`/children/${child.id}/todos`, { method: 'PUT', query: { day: editDay }, body: { items: items.filter((i) => i.text.trim()).map(({ subject, text }) => ({ subject, text })), sourceText: text, dueDay: due } })
      setDirty(false); setMsg('已发布,孩子的设备已同步'); todos.reload(); view.reload()
    } catch (e) { setMsg((e as Error).message) }
  }
  const judge = async (qid: number, verdict: string) => {
    try { await api(`/questions/${qid}/judge`, { body: { verdict } }); hws.reload(); stats.reload(); toast('已改判') } catch (e) { toast((e as Error).message) }
  }
  const papers = groupPapers(hws.data?.items || [])
  const openPages = open ? open.ids.map((id) => hws.data?.items.find((h: Any) => h.id === id)).filter(Boolean) : []

  const editList = (d: string) => { setEditDay(d); setDirty(false); setMsg(''); setText('') }
  const lists: Any[] = view.data?.lists || []
  const pub: Any[] = lists.flatMap((l) => l.items)
  const done = pub.filter((t) => t.done).length
  const st = stats.data

  return (
    <div className="grid2">
      <div className="col" style={{ gap: 16 }}>
        <div>
          <div className="row"><h1 className="grow">{editDay === day ? '布置今日作业' : `修改 ${fmtDay(editDay)} 布置的作业`}</h1>{editDay !== day && <button className="btn sm" onClick={() => editList(day)}>改成布置今天的</button>}</div>
          <div className="muted small">把老师在群里发的作业贴进来,发布后孩子的平板和手机立即显示。</div>
        </div>
        <div className="card col">
          <b className="small muted">粘贴老师群消息</b>
          <textarea rows={8} value={text} onChange={(e) => setText(e.target.value)} placeholder={'数学:\n1. 课时练习(十二)\n2. 口算题卡第 15 页\n语文:背诵古诗;生字抄写 2 遍'} />
          <div className="row"><span className="grow tiny muted">先写学科(如“数学:”),下面每行一项;同一学科可以有多项,行首序号会自动去掉。</span><button className="btn" onClick={parse}>识别作业</button></div>
        </div>
        <div className="card col">
          <div className="row"><b className="grow small muted">{editDay === day ? '今天布置的作业' : fmtDay(editDay) + '布置的作业'} · {items.length} 项</b><span className="small" style={{ color: dirty ? 'var(--doubt-ink)' : 'var(--ok-ink)' }}>{msg}</span></div>
          {items.map((it) => {
            const c = SUBJECT_COLOR[it.subject] || SUBJECT_COLOR['其他']
            return (
              <div className="row" key={it.key}>
                <button title="点一下切换学科" onClick={() => touch(items.map((x) => x === it ? { ...x, subject: SUBJECTS[(SUBJECTS.indexOf(x.subject) + 1) % SUBJECTS.length] } : x))}
                  style={{ minWidth: 56, height: 44, border: 0, borderRadius: 12, background: c[0], color: c[1], fontWeight: 700, cursor: 'pointer' }}>{it.subject}</button>
                <input value={it.text} placeholder="作业内容" onChange={(e) => touch(items.map((x) => x === it ? { ...x, text: e.target.value } : x))} />
                <button className="icon-btn" aria-label="删除" onClick={() => touch(items.filter((x) => x !== it))}>🗑</button>
              </div>
            )
          })}
          {!items.length && <div className="empty">还没有作业。粘贴群消息后点“识别作业”,或手动添加。</div>}
          <button className="btn" style={{ borderStyle: 'dashed' }} onClick={() => touch([...items, { key: seq++, subject: items.at(-1)?.subject || '数学', text: '' }])}>＋ 添加一项</button>
          <DuePicker day={editDay} auto={todos.data?.defaultDue} value={due} onChange={(v) => { setDue(v); setDirty(true); setMsg('有改动还没发布') }} />
          <button className="btn primary big" onClick={publish}>发布给{child.name}</button>
        </div>
      </div>

      <div className="col" style={{ gap: 16 }}>
        <div className="card">
          <div className="row"><h2>孩子端显示</h2><span className="small muted">已完成 {done} / {pub.length}</span><div className="bar grow"><div style={{ width: (pub.length ? done / pub.length * 100 : 0) + '%' }} /></div></div>
          <div className="tiny muted" style={{ marginTop: 2 }}>
            {view.data && !view.data.school ? `今天${view.data.dayNote && view.data.dayNote !== '周末' ? view.data.dayNote + ',' : ''}不上学 · ` : ''}
            {lists.length ? '孩子端只读,勾选状态实时同步' : '今天没有要做的作业'}
          </div>
          <Loading {...view} />
          {lists.map((l) => (
            <div key={l.assignedDay}>
              {(!l.isToday || l.title || lists.length > 1) && (
                <div className={'list-head' + (l.title ? '' : ' plain')}>
                  <span className="grow">{listTitle(l)}{l.isToday ? '' : ` · ${fmtDay(l.assignedDay)}布置`}</span>
                  {!l.isToday && <button className="btn sm" onClick={() => editList(l.assignedDay)}>修改</button>}
                </div>
              )}
              {SUBJECTS.filter((s) => l.items.some((t: Any) => t.subject === s)).map((s) => {
                const list = l.items.filter((t: Any) => t.subject === s)
                return (
                  <div key={s} style={{ borderTop: '1px solid var(--line)', marginTop: 8, paddingTop: 8 }}>
                    <div className="row"><SubjectTag s={s} /><span className="small muted">{list.filter((t: Any) => t.done).length} / {list.length}</span></div>
                    {list.map((t: Any) => <div key={t.id} className="todo-line"><span style={{ color: t.done ? 'var(--ok)' : 'var(--ink3)', fontSize: 20 }}>{t.done ? '●' : '○'}</span>
                      <span style={{ color: t.done ? 'var(--ink3)' : undefined, textDecoration: t.done ? 'line-through' : undefined }}>{t.text}</span></div>)}
                  </div>
                )
              })}
              {l.meta && <div className="tiny muted" style={{ marginTop: 6 }}>{l.meta.publishedBy} {hm(l.meta.publishedAt)} 发布</div>}
            </div>
          ))}
        </div>
        <div className="card col">
          <h2>今天的批改</h2>
          <div className="stats">
            <div className="stat" style={{ background: '#e8f1ff' }}><span className="tiny muted">批改题数</span><b style={{ color: '#1d4fa8' }}>{st?.graded ?? 0}</b></div>
            <div className="stat" style={{ background: '#e1f6ea' }}><span className="tiny muted">正确率</span><b style={{ color: '#226b43' }}>{st?.accuracy == null ? '—' : st.accuracy + '%'}</b></div>
            <div className="stat" style={{ background: '#ffebe6' }}><span className="tiny muted">待攻克错题</span><b style={{ color: '#b23a2f' }}>{st?.todoMistakes ?? 0}</b></div>
          </div>
          <Loading {...hws} />
          {hws.data && !hws.data.items.length && <div className="empty">孩子今天还没有拍照检查作业</div>}
          {/* 一次连拍是一份作业,一行一份,缩略图并排显示这份的几页 */}
          {papers.map((pages) => {
            const info = paperInfo(pages)
            const ids = info.done.map((p) => p.id)
            return (
              <div key={pages[0].id} className="row" style={{ padding: '10px 12px', borderRadius: 14, background: 'var(--bg)', cursor: ids.length ? 'pointer' : 'default' }} onClick={() => ids.length && setOpen({ ids, idx: 0 })}>
                <div className="row" style={{ gap: 4, flex: 'none' }}>
                  {pages.slice(0, 3).map((h) => <img key={h.id} src={h.thumbUrl} alt="" title={`第 ${h.pageNo} 页`} style={{ width: 44, height: 58, objectFit: 'cover', borderRadius: 8, border: `1px solid ${h.stage === 'fail' ? 'var(--bad)' : 'var(--stroke)'}` }} />)}
                  {pages.length > 3 && <span className="small muted">+{pages.length - 3}</span>}
                </div>
                <div className="grow">
                  <b>{info.stage === 'grade' ? '批改中…' : [info.subject, info.title].filter(Boolean).join(' · ') || '没批改成功'}</b>
                  <div className="row small wrap" style={{ gap: 10 }}><span className="muted">{hm(pages[0].createdAt)}</span>
                    {pages.length > 1 && <span className="tag" style={{ background: 'var(--accent-soft)', color: 'var(--accent-ink)' }}>共 {pages.length} 页</span>}
                    {info.done.length > 0 && <><span style={{ color: 'var(--ok-ink)' }}>对 {info.ok}</span><span style={{ color: 'var(--bad-ink)', fontWeight: 700 }}>错 {info.bad}</span>{info.doubt > 0 && <span style={{ color: 'var(--doubt-ink)' }}>存疑 {info.doubt}</span>}{info.fixed > 0 && <span style={{ color: 'var(--ok-ink)' }}>改对 {info.fixed}</span>}</>}
                    {pages.filter((h) => h.stage === 'fail').map((h) => <span key={h.id} style={{ color: 'var(--bad-ink)' }}>第 {h.pageNo} 页没批改成功</span>)}
                  </div>
                </div>
                {ids.length > 0 && <span className="muted">›</span>}
              </div>
            )
          })}
          <div className="small muted">孩子拍照检查后,对错和解析由 App 直接给出;错题自动进入错题集,可在孩子端“练习卷”里出同类题巩固。AI 判错了可以点开改判。</div>
        </div>
      </div>
      {open && openPages.length > 0 && <PaperModal pages={openPages} index={open.idx} onClose={() => setOpen(null)} onJudge={judge} />}
    </div>
  )
}

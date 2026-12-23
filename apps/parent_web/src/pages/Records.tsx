import { useEffect, useRef, useState } from 'react'
import { api, hm, today, type Any } from '../api'
import { groupPapers, Loading, PageThumb, PaperModal, paperInfo, StatusTag, toast, useLoad } from '../ui'

export default function Records({ child }: { child: Any }) {
  const [day, setDay] = useState(today())
  const hws = useLoad(() => api(`/children/${child.id}/homeworks`, { query: { day } }), [child.id, day])
  const stats = useLoad(() => api(`/children/${child.id}/stats`, { query: { day } }), [child.id, day])
  const picker = useRef<HTMLInputElement>(null)
  const [uploading, setUploading] = useState(false)
  const pending = hws.data?.items.some((page: Any) => page.stage === 'grade')
  const reloadPages = hws.reload
  const reloadStats = stats.reload
  useEffect(() => {
    if (!pending) return
    const timer = window.setInterval(() => { reloadPages(); reloadStats() }, 5000)
    return () => window.clearInterval(timer)
  }, [pending, reloadPages, reloadStats])

  const upload = async (file: File) => {
    if (file.size > 20 * 1024 * 1024) return toast('请选一张 20 MB 以内的作业照片')
    setUploading(true)
    try {
      const health = await api('/health')
      if (!health.modelConfigured) return toast('请先让管理员在「运维」中配置批改模型')
      const form = new FormData()
      form.append('file', file)
      form.append('clientId', crypto.getRandomValues(new Uint32Array(4)).join('-'))
      const page = await api('/children/' + child.id + '/homeworks', { body: form })
      if (page.day !== day) setDay(page.day)
      else { reloadPages(); reloadStats() }
      toast('照片已上传，正在批改')
    } catch (e) { toast((e as Error).message) }
    finally { setUploading(false) }
  }

  // 打开的一份作业:这份里批改完的页 id,和从第几页开始看
  const [open, setOpen] = useState<{ ids: number[]; idx: number } | null>(null)
  const judge = async (qid: number, verdict: string) => {
    try { await api(`/questions/${qid}/judge`, { body: { verdict } }); hws.reload(); stats.reload(); toast('已改判') } catch (e) { toast((e as Error).message) }
  }
  const papers = groupPapers(hws.data?.items || [])
  const openPaper = (pages: Any[], h: Any) => {
    const ids = pages.filter((p) => p.stage === 'done').map((p) => p.id)
    if (ids.includes(h.id)) setOpen({ ids, idx: ids.indexOf(h.id) })
  }
  const openPages = open ? open.ids.map((id) => hws.data?.items.find((h: Any) => h.id === id)).filter(Boolean) : []
  const retry = async (id: number) => { try { await api(`/homeworks/${id}/retry`, { method: 'POST' }); hws.reload() } catch (e) { toast((e as Error).message) } }
  const st = stats.data
  return (
    <div className="col" style={{ gap: 16 }}>
      <div className="row wrap">
        <h1 className="grow">批改记录</h1>
        <input type="date" style={{ width: 170 }} value={day} max={today()} onChange={(e) => setDay(e.target.value)} />
        <input ref={picker} hidden type="file" accept="image/jpeg,image/png,image/webp" onChange={event => {
          const file = event.target.files?.[0]
          event.target.value = ''
          if (file) upload(file)
        }} />
        <button className="btn primary" disabled={uploading} onClick={() => picker.current?.click()}>{uploading ? '上传中…' : '上传作业照片'}</button>
      </div>
      <div className="stats">
        <div className="stat" style={{ background: '#fff' }}><span className="tiny muted">拍了几份 · 共 {st?.pages ?? 0} 页</span><b>{papers.length}</b></div>
        <div className="stat" style={{ background: '#e8f1ff' }}><span className="tiny muted">批改题数</span><b>{st?.graded ?? 0}</b></div>
        <div className="stat" style={{ background: '#e1f6ea' }}><span className="tiny muted">正确率</span><b>{st?.accuracy == null ? '—' : st.accuracy + '%'}</b></div>
        <div className="stat" style={{ background: '#ffebe6' }}><span className="tiny muted">做错</span><b>{st?.bad ?? 0}</b></div>
        {(st?.fixed ?? 0) > 0 && <div className="stat" style={{ background: '#e1f6ea' }}><span className="tiny muted">订正后改对</span><b>{st?.fixed}</b></div>}
        <div className="stat" style={{ background: 'var(--doubt-soft)' }}><span className="tiny muted">存疑待确认</span><b>{st?.doubt ?? 0}</b></div>
      </div>
      <Loading {...hws} />
      {hws.data && !hws.data.items.length && <div className="empty">这一天没有拍照检查作业</div>}
      {/* 一次连拍是一份作业:一张卡片里并排放这份的每一页 */}
      <div className="row wrap" style={{ alignItems: 'flex-start', gap: 16 }}>
        {papers.map((pages, i) => {
          const info = paperInfo(pages)
          const shown = pages.slice(0, 3)
          const w = pages.length === 1 ? 150 : 120
          return (
            <div key={pages[0].id} className={'paper col' + (info.stage === 'fail' ? ' fail' : '')} style={{ gap: 6 }}>
              <div className="row" style={{ gap: 8, alignItems: 'flex-start' }}>
                {shown.map((h, k) => <PageThumb key={h.id} h={h} width={w} more={k === 2 ? pages.length - 3 : 0} onClick={h.stage === 'done' ? () => openPaper(pages, h) : undefined} />)}
              </div>
              <div className="row small wrap" style={{ gap: 6 }}>
                <b>{i + 1}</b><span className="muted">{hm(pages[0].createdAt)}</span>
                {pages.length > 1 && <span className="tag" style={{ background: 'var(--accent-soft)', color: 'var(--accent-ink)' }}>共 {pages.length} 页</span>}
                <StatusTag s={info.stage} />
              </div>
              {info.done.length > 0 && <div className="small">对 {info.ok} · <b style={{ color: 'var(--bad-ink)' }}>错 {info.bad}</b>{info.doubt ? ` · 存疑 ${info.doubt}` : ''}{info.fixed ? <span style={{ color: 'var(--ok-ink)' }}> · 改对 {info.fixed}</span> : null}</div>}
              {info.done.length > 0 && <div className="tiny muted" style={{ maxWidth: shown.length * (w + 8) }}>{[info.subject, info.title].filter(Boolean).join(' · ')}</div>}
              {pages.filter((h) => h.stage === 'fail').map((h) => (
                <div key={h.id} className="row tiny" style={{ color: 'var(--bad-ink)', maxWidth: shown.length * (w + 8) }}>
                  <span className="grow">第 {h.pageNo} 页:{h.error}</span>{!h.unreadable && <button className="btn sm" onClick={() => retry(h.id)}>重试</button>}
                </div>
              ))}
            </div>
          )
        })}
      </div>
      {open && openPages.length > 0 && <PaperModal pages={openPages} index={open.idx} onClose={() => setOpen(null)} onJudge={judge} />}
    </div>
  )
}

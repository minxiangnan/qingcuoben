import { useEffect, useState } from 'react'
import { api, subscribe, type Any } from '../api'
import { Loading, Modal, toast, useLoad } from '../ui'

const LEVEL: Record<string, [string, string]> = { 优: ['var(--ok-soft)', 'var(--ok-ink)'], 良: ['#e8f1ff', '#1d4fa8'], 中: ['var(--doubt-soft)', 'var(--doubt-ink)'], 加油: ['var(--bad-soft)', 'var(--bad-ink)'] }
const STAGE: Record<string, string> = { plan: '列了提纲,还没交', up: '上传中', grade: '批改中…', fail: '没批改成功' }
const Stars = ({ n }: { n: number }) => <span style={{ color: '#f2b01e', letterSpacing: 1 }}>{'★'.repeat(n)}<span style={{ color: '#c9ced3' }}>{'★'.repeat(Math.max(0, 5 - n))}</span></span>

/** 家长看作文:孩子列的提纲、批改结果(错别字、要改的句子、亮点、总评、示范修改)和错别字本 */
export default function Essays({ child }: { child: Any }) {
  const list = useLoad(() => api(`/children/${child.id}/essays`), [child.id])
  const book = useLoad(() => api(`/children/${child.id}/essay-typos`), [child.id])
  const [open, setOpen] = useState<Any | null>(null)
  const [zoom, setZoom] = useState<string | null>(null)
  useEffect(() => subscribe((e) => { if (e.type === 'essay') { list.reload(); book.reload() } }), // eslint-disable-line react-hooks/exhaustive-deps
    [child.id])
  const show = async (id: number) => { try { setOpen(await api(`/essays/${id}`)) } catch (e) { toast((e as Error).message) } }
  const items: Any[] = list.data?.items || []
  const typos: Any[] = book.data?.items || []
  return (
    <div className="col" style={{ gap: 16 }}>
      <h1>作文</h1>
      <div className="grid2">
        <div className="card col">
          <h2>{child.name}的作文</h2>
          <Loading {...list} />
          {list.data && !items.length && <div className="empty">还没有作文。孩子可以在平板“作文”里列提纲、拍照批改。</div>}
          {items.map((e) => (
            <div key={e.id} className="row" style={{ padding: '10px 12px', borderRadius: 14, background: 'var(--bg)', cursor: 'pointer' }} onClick={() => show(e.id)}>
              {e.thumbUrl ? <img src={e.thumbUrl} alt="" style={{ width: 44, height: 58, objectFit: 'cover', borderRadius: 8, border: '1px solid var(--stroke)' }} /> : <div style={{ width: 44, height: 58, borderRadius: 8, background: '#efeafb', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#6b4fbb' }}>提纲</div>}
              <div className="grow">
                <b>{e.title || '(没写题目)'}</b>
                <div className="row small wrap" style={{ gap: 8 }}>
                  {e.stage === 'done'
                    ? <><span className="tag" style={{ background: LEVEL[e.level]?.[0], color: LEVEL[e.level]?.[1] }}>{e.level}</span><Stars n={e.stars} /><span style={{ color: e.typoCount ? 'var(--bad-ink)' : 'var(--ok-ink)' }}>错别字 {e.typoCount} 个</span></>
                    : <span className="tag" style={{ background: 'var(--fill)' }}>{e.stage === 'plan' && e.outlineStatus === 'running' ? '正在列提纲…' : STAGE[e.stage] || e.stage}</span>}
                  {e.pageCount > 1 && <span className="muted">共 {e.pageCount} 页</span>}
                  <span className="muted">{String(e.day).slice(5)}</span>
                </div>
              </div>
              <span className="muted">›</span>
            </div>
          ))}
        </div>
        <div className="card col">
          <h2>错别字本</h2>
          <div className="tiny muted">所有作文里写错的字,写错次数多的在前面。可以让孩子照着正确的字写三遍。</div>
          {book.data && !typos.length && <div className="empty">还没有错别字</div>}
          <div className="row wrap" style={{ gap: 10 }}>
            {typos.map((t) => (
              <div key={t.wrong + t.right} className="row" style={{ padding: '8px 12px', borderRadius: 12, background: 'var(--bad-soft)', gap: 8 }}>
                <span style={{ fontSize: 22, color: 'var(--bad-ink)', textDecoration: 'line-through' }}>{t.wrong}</span>→<b style={{ fontSize: 24, color: 'var(--ok-ink)' }}>{t.right}</b>
                <span className="small">{t.words.join(' ')}</span>{t.count > 1 && <span className="tag" style={{ background: '#fff' }}>×{t.count}</span>}
              </div>
            ))}
          </div>
        </div>
      </div>
      {open && <EssayModal e={open} onClose={() => setOpen(null)} onZoom={setZoom} />}
      {zoom && <div className="zoom-bg" onClick={() => setZoom(null)} title="点一下关闭"><img src={zoom} alt="作文(放大)" /></div>}
    </div>
  )
}

function EssayModal({ e, onClose, onZoom }: { e: Any; onClose: () => void; onZoom: (u: string) => void }) {
  const r = e.result
  const o = e.outline
  return (
    <Modal wide title={e.title ? `《${e.title}》` : '作文'} onClose={onClose}>
      <div className="row wrap" style={{ alignItems: 'flex-start', gap: 20 }}>
        {e.pages.length > 0 && (
          <div className="col" style={{ flex: '1 1 380px', gap: 10 }}>
            {e.pages.map((p: Any) => (
              <div key={p.no} className="sheet" style={{ cursor: 'zoom-in' }} onClick={() => onZoom(p.url)}>
                {e.pages.length > 1 && <span className="page-no" style={{ zIndex: 1 }}>第 {p.no} 页 / 共 {e.pages.length} 页</span>}
                <img src={p.url} alt={`第 ${p.no} 页`} />
                {(r?.typos || []).map((t: Any, i: number) => t.page === p.no && t.rect && (
                  <div key={i} className="qbox" title={`${t.wrong} → ${t.right}`} style={{ left: t.rect[0] * 100 + '%', top: t.rect[1] * 100 + '%', width: t.rect[2] * 100 + '%', height: t.rect[3] * 100 + '%', border: '3px solid #c8483c', background: '#c8483c22' }} />
                ))}
              </div>
            ))}
          </div>
        )}
        <div className="col" style={{ flex: '1 1 360px', gap: 12 }}>
          {r ? <>
            <div className="row" style={{ gap: 12 }}>
              <span className="tag" style={{ fontSize: 22, padding: '6px 14px', background: LEVEL[r.level]?.[0], color: LEVEL[r.level]?.[1] }}>{r.level}</span>
              <div><Stars n={r.stars} /><div className="small muted">大约 {r.wordCount} 字 · 错别字 {r.typos.length} 个{r.onTopic === false ? ' · 有点跑题' : ''}</div></div>
            </div>
            {r.prev && <div className="msg ok small">和上一次({String(r.prev.day).slice(5)})比:等级 {r.prev.level}→{r.level},错别字 {r.prev.typoCount}→{r.typos.length} 个</div>}
            <div className="q-card"><div className="q-card-title">老师的话</div>{r.summary}</div>
            <div className="q-card"><div className="q-card-title">错别字 {r.typos.length} 个</div>
              {r.typos.length ? <div className="col" style={{ gap: 6 }}>{r.typos.map((t: Any, i: number) => <div key={i} className="small"><b style={{ color: 'var(--bad-ink)', textDecoration: 'line-through', fontSize: 18 }}>{t.wrong}</b> → <b style={{ color: 'var(--ok-ink)', fontSize: 18 }}>{t.right}</b> {t.word}{e.pages.length > 1 && <span className="muted"> · 第{t.page}页</span>} <span className="muted">· {t.sentence}</span></div>)}</div> : <span style={{ color: 'var(--ok-ink)' }}>没有错别字</span>}
            </div>
            {r.sentences?.length > 0 && <div className="q-card"><div className="q-card-title">要改的句子</div>{r.sentences.map((x: Any, i: number) => <div key={i} style={{ marginBottom: 8 }}><span className="tag" style={{ background: 'var(--doubt-soft)', color: 'var(--doubt-ink)' }}>{x.type}</span><div style={{ textDecoration: 'line-through', color: 'var(--bad-ink)' }}>{x.original}</div><div style={{ color: 'var(--ok-ink)', fontWeight: 600 }}>{x.suggestion}</div><div className="tiny muted">{x.reason}</div></div>)}</div>}
            {r.highlights?.length > 0 && <div className="q-card"><div className="q-card-title">写得好的地方</div>{r.highlights.map((h: Any, i: number) => <div key={i} style={{ marginBottom: 6 }}>“{h.text}”<div className="tiny" style={{ color: 'var(--ok-ink)' }}>{h.why}</div></div>)}</div>}
            {r.suggestions?.length > 0 && <div className="q-card"><div className="q-card-title">下次可以这样写</div><ol style={{ margin: 0, paddingLeft: 20 }}>{r.suggestions.map((x: string, i: number) => <li key={i}>{x}</li>)}</ol></div>}
            {r.polished?.improved && <div className="q-card"><div className="q-card-title">示范修改</div><div className="small muted">{r.polished.original}</div><div style={{ marginTop: 6, padding: 10, borderRadius: 10, background: '#efeafb' }}>{r.polished.improved}</div></div>}
            {e.text && <details><summary className="small muted">识别出的全文</summary><div style={{ whiteSpace: 'pre-wrap', marginTop: 6 }}>{e.text}</div></details>}
          </> : e.stage === 'grade' || e.stage === 'up' ? <div className="empty">正在批改…</div> : e.stage === 'fail' ? <div className="msg err">{e.error || '批改没成功'}</div> : null}
          {o && <div className="q-card"><div className="q-card-title">写之前列的提纲 · {o.genre} · {o.wordCount}</div>
            <div className="small" style={{ marginBottom: 6 }}><b>审题:</b>{o.understand}</div>
            {o.structure?.map((st: Any, i: number) => <div key={i} className="small" style={{ marginBottom: 6 }}><b>{i + 1}. {st.part}</b> {st.tip}<div className="tiny muted">示范:{st.example}</div></div>)}
            {o.words?.length > 0 && <div className="small"><b>好词:</b>{o.words.join('、')}</div>}
          </div>}
        </div>
      </div>
    </Modal>
  )
}

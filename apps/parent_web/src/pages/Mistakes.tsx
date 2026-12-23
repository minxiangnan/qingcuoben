import { useState } from 'react'
import { api, SUBJECTS, type Any } from '../api'
import { Loading, Modal, StatusTag, StemView, SubjectTag, toast, useLoad } from '../ui'

const CAUSES = ['计算粗心', '审题漏条件/漏单位', '概念/公式未掌握', '字词/单词拼写错', '步骤跳步不规范']

export default function Mistakes({ child }: { child: Any }) {
  const [f, setF] = useState({ state: 'todo', subject: '', causeType: '', range: 'all' })
  const list = useLoad(() => api(`/children/${child.id}/mistakes`, { query: f }), [child.id, f])
  const [open, setOpen] = useState<Any | null>(null)
  const [zoom, setZoom] = useState<string | null>(null)
  const act = async (id: number, a: string) => { try { await api(`/mistakes/${id}/${a}`, { method: 'POST' }); setOpen(null); list.reload(); toast('已更新') } catch (e) { toast((e as Error).message) } }
  const pills = (key: keyof typeof f, opts: [string, string][]) => (
    <div className="row wrap">{opts.map(([v, t]) => <button key={v} className={'pill' + (f[key] === v ? ' on' : '')} onClick={() => setF({ ...f, [key]: v })}>{t}</button>)}</div>
  )
  const t = list.data?.tally || {}
  // 薄弱点:按知识点聚合当前列表
  const weak: Record<string, number> = {}
  list.data?.items.forEach((m: Any) => { const k = m.question.knowledgePoint || '未分类'; weak[k] = (weak[k] || 0) + 1 })
  const top = Object.entries(weak).sort((a, b) => b[1] - a[1]).slice(0, 6)
  return (
    <div className="col" style={{ gap: 14 }}>
      <h1>错题集</h1>
      <div className="card col">
        {pills('state', [['todo', `待攻克 ${t.todo ?? 0}`], ['practicing', `巩固练习中 ${t.practicing ?? 0}`], ['mastered', `已掌握 ${t.mastered ?? 0}`], ['all', '全部']])}
        {pills('subject', [['', '全部学科'], ...SUBJECTS.map((s) => [s, s] as [string, string])])}
        {pills('causeType', [['', '全部错因'], ...CAUSES.map((s) => [s, s] as [string, string])])}
        {pills('range', [['all', '全部时间'], ['today', '今天'], ['7d', '近 7 天'], ['30d', '近 30 天']])}
      </div>
      {top.length > 0 && <div className="card"><b className="small muted">薄弱知识点</b><div className="row wrap" style={{ marginTop: 8 }}>{top.map(([k, n]) => <span key={k} className="tag" style={{ background: 'var(--bad-soft)', color: 'var(--bad-ink)' }}>{k} × {n}</span>)}</div></div>}
      <Loading {...list} />
      {list.data && !list.data.items.length && <div className="empty">没有符合条件的错题</div>}
      <div className="grid2" style={{ gap: 12 }}>
        {list.data?.items.map((m: Any) => (
          <div key={m.id} className="card col" style={{ padding: 14, gap: 6, cursor: 'pointer' }} onClick={() => setOpen(m)}>
            <div className="row"><SubjectTag s={m.subject} /><StatusTag s={m.state} />{m.source === 'variant' && <VariantTag />}<span className="grow" /><span className="tiny muted">{m.dayLabel}</span></div>
            <div>{m.question.stem}</div>
            <div className="small muted">{m.causeType} · {m.question.knowledgePoint}</div>
          </div>
        ))}
      </div>
      {open && (
        <Modal title="错题详情" onClose={() => setOpen(null)}>
          <div className="col">
            <div className="row"><SubjectTag s={open.subject} /><StatusTag s={open.state} />{open.source === 'variant' && <VariantTag />}<span className="tiny muted">{open.dayLabel} · {open.homeworkTitle}</span></div>
            {open.source === 'variant' && <div className="msg" style={{ background: '#f1ecff', color: '#5a3fa8' }}>
              <b>这是巩固卷 {open.paperId} 里的变式题,做错了</b>
              {open.originStem && <div className="small" style={{ marginTop: 4 }}>它是这道原错题的变式:{open.originStem}</div>}
            </div>}
            {/* 两张卡片:整理后的题目(文字 + 题图)、孩子写的原图;图片都能点开放大 */}
            <div className="q-card"><div className="q-card-title">整理后的题目</div><StemView q={open.question} onZoom={setZoom} ai={child.prefs?.aiFigure === true} /></div>
            {open.question.cropUrl && <div className="q-card">
              <div className="q-card-title">孩子写的原图 <span className="tiny muted" style={{ fontWeight: 400 }}>点图片放大</span></div>
              <img src={open.question.cropUrl} alt="原始手写" title="点一下放大" onClick={() => setZoom(open.question.cropUrl)} style={{ width: '100%', borderRadius: 10, cursor: 'zoom-in', display: 'block' }} />
            </div>}
            <div className="row" style={{ alignItems: 'stretch' }}>
              <div className="grow msg err"><div className="tiny">孩子写的</div><b>{open.question.mine || '—'}</b></div>
              <div className="grow msg ok"><div className="tiny">正确的</div><b>{open.question.right || '—'}</b></div>
            </div>
            {open.question.cause && <div className="msg" style={{ background: '#fff5d1' }}><div className="tiny muted">错因 · {open.causeType}</div>{open.question.cause}</div>}
            <ol style={{ margin: 0, paddingLeft: 20 }}>{open.question.steps.map((s: string, i: number) => <li key={i}>{s}</li>)}</ol>
            {open.log.length > 0 && <div><b className="small muted">练习记录</b>{open.log.map((l: Any, i: number) => <div key={i} className="small"><span className="muted">{l.d}</span> {l.t}</div>)}</div>}
            <div className="row">
              {open.state === 'mastered' && <button className="btn sm" onClick={() => act(open.id, 'reset')}>重置为待攻克</button>}
              {open.state !== 'removed' && <button className="btn sm danger" onClick={() => confirm('移除后它不会再出现在错题集和练习卷里,确定吗?') && act(open.id, 'remove')}>移除</button>}
            </div>
          </div>
        </Modal>
      )}
      {zoom && <div className="zoom-bg" onClick={() => setZoom(null)} title="点一下关闭"><img src={zoom} alt="孩子写的(放大)" /></div>}
    </div>
  )
}

/** 巩固卷里做错的变式题,醒目标出来 */
const VariantTag = () => <span className="tag" style={{ background: '#e9e1ff', color: '#5a3fa8' }}>变式题</span>

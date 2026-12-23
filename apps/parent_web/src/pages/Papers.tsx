import { useEffect, useState } from 'react'
import { api, subscribe, type Any } from '../api'
import { Loading, Modal, StatusTag, SubjectTag, toast, useLoad } from '../ui'

export default function Papers({ child }: { child: Any }) {
  const list = useLoad(() => api(`/children/${child.id}/papers`), [child.id])
  const [open, setOpen] = useState<Any | null>(null)
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => subscribe((e) => { if (e.type === 'paper') list.reload() }), [child.id])
  // 删掉一张练习卷:先说清楚删了会怎样,确认了再删
  const del = async (p: Any) => {
    const msg = p.status === 'printed' ? '这张卷子还没回传。删掉后,卷子里的错题回到“待攻克”。'
      : p.status === 'returned' ? '卷子和回传结果一起删掉;错题掌握情况、做错进了错题集的变式题都保留。'
      : '删掉后这张卷子就没有了,要的话可以在平板上重新出。'
    if (!confirm(`删掉练习卷 ${p.id}?\n${msg}`)) return
    try { await api(`/papers/${p.id}`, { method: 'DELETE' }); setOpen(null); list.reload(); toast('已删除') } catch (e) { toast((e as Error).message) }
  }
  return (
    <div className="col" style={{ gap: 14 }}>
      <div><h1>练习卷</h1><div className="muted small">练习卷由孩子在平板上从错题里出题,确定后就可以打印出来做,做完拍照回传批改。这里可以查看题目、答案和回传结果。</div></div>
      <Loading {...list} />
      {list.data && !list.data.items.length && <div className="empty">还没有练习卷</div>}
      <div className="grid2" style={{ gap: 12 }}>
        {list.data?.items.map((p: Any) => (
          <div key={p.id} className="card col" style={{ padding: 14, gap: 6, cursor: 'pointer' }} onClick={() => setOpen(p)}>
            <div className="row"><SubjectTag s={p.subject} /><StatusTag s={p.status} />{p.grading && <span className="small muted">批改中…</span>}{p.genStatus !== 'ready' && <StatusTag s={p.genStatus === 'failed' ? 'failed' : 'running'} />}<span className="grow" /><b className="small muted">{p.id}</b></div>
            <b style={{ fontSize: 17 }}>{p.title}</b>
            <div className="small muted">{p.dayLabel} · {p.picks.length} 道错题 · 共 {p.items.length} 题
              {p.result && ` · 掌握 ${p.result.passedMistakeIds.length} / 未过关 ${p.result.failedMistakeIds.length}`}</div>
          </div>
        ))}
      </div>
      {open && (
        <Modal wide title={`${open.title} · ${open.id}`} onClose={() => setOpen(null)}>
          <div className="table-wrap"><table>
            <thead><tr><th>题号</th><th>类型</th><th>题目</th><th>标准答案</th>{open.result && <><th>孩子写的</th><th>结果</th></>}</tr></thead>
            <tbody>{(open.result?.items || open.items).map((it: Any) => (
              <tr key={it.no}><td>{it.no}</td><td>{it.kind === 'orig' ? '原错题' : '变式题'}</td>
                <td>{it.text}{it.figureUrl && <div><img src={(child.prefs?.aiFigure && it.figureAiUrl) || it.figureUrl} alt="题图" className="stem-fig" style={{ maxHeight: 160 }} /></div>}</td><td>{it.answer}</td>
                {open.result && <><td>{it.mine || '—'}</td><td>{it.ok === true ? <StatusTag s="ok" /> : it.ok === false ? <StatusTag s="bad" /> : <StatusTag s="doubt" />}</td></>}</tr>
            ))}</tbody>
          </table></div>
          <div className="row" style={{ marginTop: 12 }}><span className="grow" /><button className="btn danger" disabled={open.grading} onClick={() => del(open)}>删除这张练习卷</button></div>
        </Modal>
      )}
    </div>
  )
}

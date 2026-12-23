import { useState } from 'react'
import { api, dt, GRADES, type Any } from '../api'
import { HomeworkView, Loading, Modal, Pager, StatusTag, SubjectTag, toast, useLoad } from '../ui'

const Stat = ({ label, value, bg = '#fff' }: { label: string; value: React.ReactNode; bg?: string }) => (
  <div className="stat" style={{ background: bg, boxShadow: bg === '#fff' ? 'var(--shadow)' : undefined }}><span className="tiny muted">{label}</span><b>{value}</b></div>
)

// ---------------- 平台总览 ----------------
export function AdminOverview() {
  const o = useLoad(() => api('/admin/overview'), [])
  const d = o.data
  const max = Math.max(1, ...(d?.trend || []).map((t: Any) => t.pages))
  return (
    <div className="col" style={{ gap: 16 }}>
      <div className="row"><h1 className="grow">平台总览</h1><button className="btn sm" onClick={o.reload}>刷新</button></div>
      <Loading {...o} />
      {d && <>
        <div className="stats">
          <Stat label="家庭" value={d.families} /><Stat label="家长账号" value={d.parents} /><Stat label="学生" value={d.children} /><Stat label="今日活跃学生" value={d.activeToday} bg="#e1f6ea" />
          <Stat label="今日批改页数" value={d.pagesToday} bg="#e8f1ff" /><Stat label="今日失败页数" value={d.failedToday} bg={d.failedToday ? '#ffebe6' : '#fff'} />
          <Stat label="今日题目 对/错" value={`${d.questionsToday.ok} / ${d.questionsToday.bad}`} /><Stat label="练习卷" value={d.papers} />
        </div>
        <div className="grid2">
          <div className="card col">
            <h2>近 14 天批改页数</h2>
            <div className="spark">{d.trend.map((t: Any) => <div key={t.day} title={`${t.day}: ${t.pages} 页, ${t.questions} 题, 正确率 ${t.accuracy ?? '—'}%`} style={{ height: (t.pages / max) * 100 + '%' }} />)}</div>
            <div className="row tiny muted"><span>{d.trend[0].day.slice(5)}</span><span className="grow" /><span>{d.trend.at(-1).day.slice(5)}</span></div>
          </div>
          <div className="card col">
            <h2>错题库</h2>
            <div className="stats"><Stat label="待攻克" value={d.mistakes.todo} bg="var(--bad-soft)" /><Stat label="巩固练习中" value={d.mistakes.practicing} bg="var(--doubt-soft)" /><Stat label="已掌握" value={d.mistakes.mastered} bg="var(--ok-soft)" /></div>
            <div className="small muted">近 14 天人工改判率:{d.overrideRate14d == null ? '—' : d.overrideRate14d + '%'}(越低说明 AI 批改越准)</div>
          </div>
          <div className="card col">
            <h2>AI 调用(今天)</h2>
            <div className="stats"><Stat label="调用次数" value={d.aiToday.calls} bg="var(--fill)" /><Stat label="失败" value={d.aiToday.failed} bg={d.aiToday.failed ? '#ffebe6' : 'var(--fill)'} /><Stat label="平均耗时" value={(d.aiToday.avgLatencyMs / 1000).toFixed(1) + 's'} bg="var(--fill)" /></div>
            <div className="small muted">输入 {d.aiToday.promptTokens.toLocaleString()} tokens · 输出 {d.aiToday.completionTokens.toLocaleString()} tokens</div>
          </div>
          <div className="card col">
            <h2>系统状态</h2>
            <div className="row wrap">
              <span className="tag" style={{ background: d.storageOk ? 'var(--ok-soft)' : 'var(--bad-soft)' }}>对象存储 {d.storageOk ? '正常' : '异常'}</span>
              <span className="tag" style={{ background: 'var(--fill)' }}>在线连接 {d.wsConnections}</span>
              {d.holidayDataUntil && (() => {
                // 12 月还没有下一年的放假安排,就该升级节假日数据了
                const need = new Date().getFullYear() + (new Date().getMonth() === 11 ? 1 : 0)
                const ok = d.holidayDataUntil >= need
                return <span className="tag" title="升级:cd services/api && uv lock --upgrade-package chinesecalendar && uv sync,然后重启后端" style={{ background: ok ? 'var(--ok-soft)' : 'var(--doubt-soft)', color: ok ? undefined : 'var(--doubt-ink)' }}>节假日数据到 {d.holidayDataUntil} 年{ok ? '' : ' · 该更新了'}</span>
              })()}
              {Object.entries(d.jobs).map(([k, v]) => <span key={k} className="tag" style={{ background: k === 'failed' ? 'var(--bad-soft)' : 'var(--fill)' }}>任务 {k}: {String(v)}</span>)}
            </div>
          </div>
        </div>
      </>}
    </div>
  )
}

// ---------------- 账号 ----------------
export function AdminUsers({ me }: { me: Any }) {
  const [q, setQ] = useState('')
  const [role, setRole] = useState('')
  const [page, setPage] = useState(1)
  const list = useLoad(() => api('/admin/users', { query: { q, role, page } }), [q, role, page])
  const [dlg, setDlg] = useState<Any | null>(null)
  const run = async (fn: () => Promise<unknown>, ok: string) => { try { await fn(); toast(ok); setDlg(null); list.reload() } catch (e) { toast((e as Error).message) } }
  const set = (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setDlg({ ...dlg, [k]: e.target.value })
  return (
    <div className="col" style={{ gap: 14 }}>
      <div className="row wrap"><h1 className="grow">账号管理</h1>
        <input style={{ width: 220 }} placeholder="搜索账号 / 称呼 / 家庭" value={q} onChange={(e) => { setQ(e.target.value); setPage(1) }} />
        <select style={{ width: 130 }} value={role} onChange={(e) => { setRole(e.target.value); setPage(1) }}><option value="">全部角色</option><option value="parent">家长</option><option value="admin">管理员</option></select>
        <button className="btn primary" onClick={() => setDlg({ type: 'new', username: '', password: '', role: 'parent', displayName: '家长', childName: '', grade: '三年级', familyId: '' })}>新建账号</button>
      </div>
      <Loading {...list} />
      {list.data && <div className="card table-wrap"><table>
        <thead><tr><th>ID</th><th>账号</th><th>称呼</th><th>角色</th><th>家庭</th><th>状态</th><th>最近登录</th><th>注册时间</th><th></th></tr></thead>
        <tbody>{list.data.items.map((u: Any) => (
          <tr key={u.id}><td>{u.id}</td><td><b>{u.username}</b></td><td>{u.displayName}</td><td>{u.role === 'admin' ? '管理员' : '家长'}</td><td>{u.familyName || '—'}</td>
            <td><StatusTag s={u.isActive ? 'active' : 'disabled'} /></td><td className="small">{dt(u.lastLoginAt)}</td><td className="small">{dt(u.createdAt)}</td>
            <td><div className="row" style={{ gap: 6 }}>
              <button className="btn sm" onClick={() => setDlg({ type: 'pwd', id: u.id, username: u.username, password: '' })}>重置密码</button>
              {u.id !== me.id && <button className={'btn sm' + (u.isActive ? ' danger' : '')} onClick={() => run(() => api(`/admin/users/${u.id}`, { method: 'PATCH', body: { isActive: !u.isActive } }), u.isActive ? '已停用' : '已启用')}>{u.isActive ? '停用' : '启用'}</button>}
            </div></td></tr>
        ))}</tbody></table>
        {!list.data.items.length && <div className="empty">没有账号</div>}
        <Pager page={page} size={list.data.size} total={list.data.total} onPage={setPage} /></div>}
      {dlg?.type === 'new' && <Modal title="新建账号" onClose={() => setDlg(null)}><div className="col">
        <label className="field">角色<select value={dlg.role} onChange={set('role')}><option value="parent">家长</option><option value="admin">管理员</option></select></label>
        <label className="field">账号<input value={dlg.username} onChange={set('username')} /></label>
        <label className="field">初始密码(至少 6 位)<input value={dlg.password} onChange={set('password')} /></label>
        <label className="field">称呼<input value={dlg.displayName} onChange={set('displayName')} /></label>
        {dlg.role === 'parent' && <>
          <label className="field">加入已有家庭 ID(留空则新建家庭)<input value={dlg.familyId} onChange={set('familyId')} /></label>
          {!dlg.familyId && <div className="row"><label className="field grow">孩子昵称<input value={dlg.childName} onChange={set('childName')} /></label>
            <label className="field grow">年级<select value={dlg.grade} onChange={set('grade')}>{GRADES.map((g) => <option key={g}>{g}</option>)}</select></label></div>}
        </>}
        <button className="btn primary" onClick={() => run(() => api('/admin/users', { body: { ...dlg, familyId: dlg.familyId ? Number(dlg.familyId) : null } }), '已创建')}>创建</button>
      </div></Modal>}
      {dlg?.type === 'pwd' && <Modal title={`重置 ${dlg.username} 的密码`} onClose={() => setDlg(null)}><div className="col">
        <label className="field">新密码(至少 6 位)<input value={dlg.password} onChange={set('password')} /></label>
        <div className="tiny muted">重置后该账号在所有设备上都需要重新登录。</div>
        <button className="btn primary" onClick={() => run(() => api(`/admin/users/${dlg.id}/reset-password`, { body: { password: dlg.password } }), '已重置')}>重置</button>
      </div></Modal>}
    </div>
  )
}

// ---------------- 家庭与学生 ----------------
export function AdminFamilies() {
  const [q, setQ] = useState('')
  const [page, setPage] = useState(1)
  const list = useLoad(() => api('/admin/families', { query: { q, page } }), [q, page])
  const [sum, setSum] = useState<Any | null>(null)
  const [dlg, setDlg] = useState<Any | null>(null)
  const run = async (fn: () => Promise<unknown>, ok: string) => { try { await fn(); toast(ok); setDlg(null); list.reload() } catch (e) { toast((e as Error).message) } }
  const openChild = async (id: number) => { try { setSum(await api(`/admin/children/${id}/summary`)) } catch (e) { toast((e as Error).message) } }
  return (
    <div className="col" style={{ gap: 14 }}>
      <div className="row wrap"><h1 className="grow">家庭与学生</h1><input style={{ width: 260 }} placeholder="搜索家庭 / 家长 / 学生" value={q} onChange={(e) => { setQ(e.target.value); setPage(1) }} /></div>
      <Loading {...list} />
      {list.data?.items.map((f: Any) => (
        <div key={f.id} className="card col">
          <div className="row wrap"><h2 className="grow">{f.name} <span className="small muted">#{f.id} · {dt(f.createdAt)} 创建{f.hasPin ? ' · 已设家长 PIN' : ''}</span></h2>
            <button className="btn sm" onClick={() => setDlg({ type: 'child', fid: f.id, name: '', grade: '三年级' })}>添加学生</button>
            <button className="btn sm" onClick={() => setDlg({ type: 'edit', fid: f.id, name: f.name, note: f.note })}>编辑</button>
            {f.hasPin && <button className="btn sm danger" onClick={() => confirm('清除后该家庭的家长功能不再需要 PIN,确定吗?') && run(() => api(`/admin/families/${f.id}`, { method: 'PATCH', body: { clearPin: true } }), '已清除 PIN')}>清除 PIN</button>}
          </div>
          {f.note && <div className="small muted">备注:{f.note}</div>}
          <div className="small"><span className="muted">家长:</span>{f.members.map((m: Any) => `${m.displayName}(${m.username})`).join('、') || '—'}</div>
          <div className="row wrap">{f.children.map((c: Any) => (
            <button key={c.id} className="btn sm" onClick={() => openChild(c.id)}>{c.name} · {c.grade} · {c.pages} 页{c.lastActiveAt ? ` · 最近 ${dt(c.lastActiveAt)}` : ''}</button>
          ))}</div>
        </div>
      ))}
      {list.data && !list.data.items.length && <div className="empty">没有家庭</div>}
      {list.data && <Pager page={page} size={list.data.size} total={list.data.total} onPage={setPage} />}
      {sum && <Modal title={`${sum.child.name} · ${sum.child.grade}`} onClose={() => setSum(null)}><div className="col">
        <div className="stats"><Stat label="批改页数" value={sum.pages} bg="var(--fill)" /><Stat label="总正确率" value={sum.accuracy == null ? '—' : sum.accuracy + '%'} bg="#e1f6ea" /><Stat label="练习卷" value={sum.papers} bg="var(--fill)" /><Stat label="布置作业天数" value={sum.todoDays} bg="var(--fill)" /></div>
        <div className="stats"><Stat label="待攻克" value={sum.mistakes.todo || 0} bg="var(--bad-soft)" /><Stat label="巩固中" value={sum.mistakes.practicing || 0} bg="var(--doubt-soft)" /><Stat label="已掌握" value={sum.mistakes.mastered || 0} bg="var(--ok-soft)" /></div>
        <div><b className="small muted">待攻克按学科</b><div className="row wrap" style={{ marginTop: 6 }}>{sum.todoBySubject.map((x: Any) => <span key={x.subject}><SubjectTag s={x.subject} /> × {x.count}</span>)}{!sum.todoBySubject.length && <span className="muted small">无</span>}</div></div>
        <div><b className="small muted">错因分布</b><div className="row wrap" style={{ marginTop: 6 }}>{sum.byCause.map((x: Any) => <span key={x.causeType} className="tag" style={{ background: 'var(--fill)' }}>{x.causeType} × {x.count}</span>)}{!sum.byCause.length && <span className="muted small">无</span>}</div></div>
      </div></Modal>}
      {dlg?.type === 'child' && <Modal title="添加学生" onClose={() => setDlg(null)}><div className="col">
        <label className="field">昵称<input value={dlg.name} onChange={(e) => setDlg({ ...dlg, name: e.target.value })} /></label>
        <label className="field">年级<select value={dlg.grade} onChange={(e) => setDlg({ ...dlg, grade: e.target.value })}>{GRADES.map((g) => <option key={g}>{g}</option>)}</select></label>
        <button className="btn primary" onClick={() => run(() => api(`/admin/families/${dlg.fid}/children`, { body: { name: dlg.name, grade: dlg.grade } }), '已添加')}>添加</button>
      </div></Modal>}
      {dlg?.type === 'edit' && <Modal title="编辑家庭" onClose={() => setDlg(null)}><div className="col">
        <label className="field">家庭名称<input value={dlg.name} onChange={(e) => setDlg({ ...dlg, name: e.target.value })} /></label>
        <label className="field">备注<input value={dlg.note} onChange={(e) => setDlg({ ...dlg, note: e.target.value })} /></label>
        <button className="btn primary" onClick={() => run(() => api(`/admin/families/${dlg.fid}`, { method: 'PATCH', body: { name: dlg.name, note: dlg.note } }), '已保存')}>保存</button>
      </div></Modal>}
    </div>
  )
}

// ---------------- 业务数据 ----------------
export function AdminData() {
  const [tab, setTab] = useState('homeworks')
  const [page, setPage] = useState(1)
  const [flt, setFlt] = useState<Any>({})
  const list = useLoad(() => api(`/admin/${tab}`, { query: { ...flt, page } }), [tab, page, flt])
  const [open, setOpen] = useState<Any | null>(null)
  const sw = (t: string) => { setTab(t); setPage(1); setFlt({}) }
  const del = async (id: number) => {
    if (!confirm('删除这条批改记录及其错题,不能恢复,确定吗?')) return
    try { await api(`/admin/homeworks/${id}`, { method: 'DELETE' }); toast('已删除'); list.reload() } catch (e) { toast((e as Error).message) }
  }
  const sel = (key: string, opts: [string, string][]) => (
    <select style={{ width: 140 }} value={flt[key] || ''} onChange={(e) => { setFlt({ ...flt, [key]: e.target.value }); setPage(1) }}>{opts.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select>
  )
  return (
    <div className="col" style={{ gap: 14 }}>
      <div className="row wrap"><h1 className="grow">业务数据</h1>
        {[['homeworks', '批改记录'], ['mistakes', '错题'], ['papers', '练习卷']].map(([k, t]) => <button key={k} className={'pill' + (tab === k ? ' on' : '')} onClick={() => sw(k)}>{t}</button>)}
      </div>
      <div className="row wrap">
        <input style={{ width: 150 }} placeholder="学生 ID" value={flt.childId || ''} onChange={(e) => { setFlt({ ...flt, childId: e.target.value.replace(/\D/g, '') }); setPage(1) }} />
        {tab === 'homeworks' && <>{sel('stage', [['', '全部状态'], ['grade', '批改中'], ['done', '完成'], ['fail', '失败']])}{sel('kind', [['', '全部类型'], ['homework', '作业'], ['paper', '练习卷回传'], ['mistake', '拍错题']])}<input type="date" style={{ width: 170 }} value={flt.day || ''} onChange={(e) => setFlt({ ...flt, day: e.target.value })} /></>}
        {tab === 'mistakes' && sel('state', [['', '全部状态'], ['todo', '待攻克'], ['practicing', '巩固练习中'], ['mastered', '已掌握'], ['removed', '已移除']])}
        {tab === 'papers' && sel('status', [['', '全部状态'], ['compose', '未确定'], ['printed', '待回传'], ['returned', '已回传']])}
      </div>
      <Loading {...list} />
      {list.data && <div className="card table-wrap">
        {tab === 'homeworks' && <table><thead><tr><th>ID</th><th>学生</th><th>时间</th><th>类型</th><th>状态</th><th>内容</th><th>对/错/存疑</th><th></th></tr></thead>
          <tbody>{list.data.items.map((h: Any) => <tr key={h.id}><td>{h.id}</td><td>{h.childName} <span className="tiny muted">#{h.childId}</span></td><td className="small">{dt(h.createdAt)}</td><td>{h.kind === 'paper' ? '回传' : h.kind === 'mistake' ? '拍错题' : '作业'}</td><td><StatusTag s={h.stage} /></td>
            <td className="wrap-cell">{h.stage === 'fail' ? <span style={{ color: 'var(--bad-ink)' }}>{h.error}</span> : `${h.subject} ${h.title}`}</td><td>{h.counts.ok} / {h.counts.bad} / {h.counts.doubt}</td>
            <td><div className="row" style={{ gap: 6 }}><button className="btn sm" onClick={() => setOpen(h)}>查看</button><button className="btn sm danger" onClick={() => del(h.id)}>删除</button></div></td></tr>)}</tbody></table>}
        {tab === 'mistakes' && <table><thead><tr><th>ID</th><th>学生</th><th>日期</th><th>学科</th><th>状态</th><th>题目</th><th>错因</th><th>知识点</th></tr></thead>
          <tbody>{list.data.items.map((m: Any) => <tr key={m.id}><td>{m.id}</td><td>{m.childName}</td><td className="small">{m.dayLabel}</td><td><SubjectTag s={m.subject} /></td><td><StatusTag s={m.state} /></td><td className="wrap-cell" style={{ maxWidth: 380 }}>{m.question.stem}</td><td className="small">{m.causeType}</td><td className="small">{m.question.knowledgePoint}</td></tr>)}</tbody></table>}
        {tab === 'papers' && <table><thead><tr><th>批次码</th><th>学生</th><th>日期</th><th>学科</th><th>状态</th><th>标题</th><th>题数</th><th>结果</th></tr></thead>
          <tbody>{list.data.items.map((p: Any) => <tr key={p.id}><td><b>{p.id}</b></td><td>{p.childName}</td><td className="small">{p.dayLabel}</td><td><SubjectTag s={p.subject} /></td><td><StatusTag s={p.status} /></td><td>{p.title}</td><td>{p.items.length}</td>
            <td className="small">{p.result ? `掌握 ${p.result.passedMistakeIds.length} / 未过关 ${p.result.failedMistakeIds.length}` : '—'}</td></tr>)}</tbody></table>}
        {!list.data.items.length && <div className="empty">没有数据</div>}
        <Pager page={page} size={list.data.size} total={list.data.total} onPage={setPage} />
      </div>}
      {open && <Modal wide title={`#${open.id} ${open.childName} · ${open.subject} ${open.title}`} onClose={() => setOpen(null)}><HomeworkView hw={open} /></Modal>}
    </div>
  )
}

// ---------------- 批改模型 ----------------
const EFFORT_NAME: Record<string, string> = { default: '由模型决定', low: '低', medium: '中', high: '高' }

function LlmCard() {
  const cur = useLoad(() => api('/admin/llm'), [])
  const [busy, setBusy] = useState(false)
  const [draft, setDraft] = useState<Any>({})
  const d = cur.data
  if (!d) return <Loading {...cur} />
  const value = { ...d, ...draft }
  const sameEndpoint = value.baseUrl.trim().replace(/\/+$/, '') === d.baseUrl
  const save = async () => {
    setBusy(true)
    try {
      const { baseUrl, model, fallback, imageModel, effort } = value
      const apiKey = draft.clearKey ? '' : draft.apiKey?.trim() || undefined
      await api('/admin/llm', { method: 'PUT', body: { baseUrl, model, fallback, imageModel, effort, apiKey } })
      toast('模型配置已保存')
      setDraft({})
      cur.reload()
    } catch (err) { toast((err as Error).message) }
    finally { setBusy(false) }
  }
  const update = (field: string, text: string) => setDraft({ ...draft, [field]: text })
  return (
    <div className="card col" style={{ gap: 14 }}>
      <h2>批改模型</h2>
      <div className="grid2">
        <label>OpenAI 兼容接口地址<input type="url" placeholder="https://api.example.com/v1" value={value.baseUrl} onChange={ev => update('baseUrl', ev.target.value)} /></label>
        <label>API 密钥<input type="password" autoComplete="new-password" disabled={!!draft.clearKey} value={draft.apiKey || ''} onChange={ev => update('apiKey', ev.target.value)} placeholder={d.hasKey && sameEndpoint ? '已配置，留空沿用' : '本地免鉴权服务可留空'} /></label>
        <label>视觉模型<input list="llm-models" value={value.model} onChange={ev => update('model', ev.target.value)} /></label>
        <datalist id="llm-models">{d.models.map((m: string) => <option value={m} key={m} />)}</datalist>
        <label>推理强度<select value={value.effort} onChange={ev => update('effort', ev.target.value)}>{d.efforts.map((x: string) => <option key={x} value={x}>{EFFORT_NAME[x]}</option>)}</select></label>
        <label>备用视觉模型（可选）<input value={value.fallback} onChange={ev => update('fallback', ev.target.value)} /></label>
        <label>题图清晰版生图模型（可选）<input value={value.imageModel} onChange={ev => update('imageModel', ev.target.value)} /></label>
      </div>
      <div className="row wrap">
        <span className="grow small">作业照片将发送到配置的模型服务。切换接口地址时请重新填写密钥。</span>
        {d.hasKey && sameEndpoint && <label className="row small"><input type="checkbox" checked={!!draft.clearKey} onChange={ev => setDraft({ ...draft, clearKey: ev.target.checked, apiKey: '' })} />清除密钥</label>}
        <button className="btn primary" disabled={busy || !value.baseUrl.trim() || !value.model.trim()} onClick={save}>保存配置</button>
      </div>
    </div>
  )
}

// ---------------- 运维 ----------------
export function AdminOps() {
  const [tab, setTab] = useState('jobs')
  const [page, setPage] = useState(1)
  const [status, setStatus] = useState('')
  const list = useLoad(() => api(`/admin/${tab}`, { query: { page, ...(tab === 'jobs' ? { status } : {}) } }), [tab, page, status])
  const retry = async (id: number) => { try { await api(`/admin/jobs/${id}/retry`, { method: 'POST' }); toast('已重新排队'); list.reload() } catch (e) { toast((e as Error).message) } }
  return (
    <div className="col" style={{ gap: 14 }}>
      <div className="row wrap"><h1 className="grow">运维</h1>
        {[['jobs', '后台任务'], ['ai-calls', 'AI 调用'], ['audit-logs', '操作日志']].map(([k, t]) => <button key={k} className={'pill' + (tab === k ? ' on' : '')} onClick={() => { setTab(k); setPage(1) }}>{t}</button>)}
        {tab === 'jobs' && <select style={{ width: 130 }} value={status} onChange={(e) => { setStatus(e.target.value); setPage(1) }}><option value="">全部状态</option><option value="queued">排队中</option><option value="running">执行中</option><option value="done">完成</option><option value="failed">失败</option></select>}
        <button className="btn sm" onClick={list.reload}>刷新</button>
      </div>
      <LlmCard />
      <Loading {...list} />
      {list.data && <div className="card table-wrap">
        {tab === 'jobs' && <table><thead><tr><th>ID</th><th>类型</th><th>对象</th><th>状态</th><th>次数</th><th>创建</th><th>结束</th><th>错误</th><th></th></tr></thead>
          <tbody>{list.data.items.map((j: Any) => <tr key={j.id}><td>{j.id}</td><td>{j.kind}</td><td>{j.ref}</td><td><StatusTag s={j.status} /></td><td>{j.attempts}</td><td className="small">{dt(j.createdAt)}</td><td className="small">{dt(j.finishedAt)}</td>
            <td className="tiny wrap-cell" style={{ maxWidth: 320, whiteSpace: 'pre-wrap', wordBreak: 'break-all' }}>{(j.error || '').slice(0, 200)}</td><td>{j.status === 'failed' && <button className="btn sm" onClick={() => retry(j.id)}>重试</button>}</td></tr>)}</tbody></table>}
        {tab === 'ai-calls' && <table><thead><tr><th>ID</th><th>时间</th><th>用途</th><th>对象</th><th>模型</th><th>结果</th><th>耗时</th><th>输入/输出 tokens</th><th>错误</th></tr></thead>
          <tbody>{list.data.items.map((a: Any) => <tr key={a.id}><td>{a.id}</td><td className="small">{dt(a.createdAt)}</td><td>{a.kind}</td><td>{a.ref}</td><td className="small">{a.model}</td><td><StatusTag s={a.ok ? 'done' : 'failed'} /></td><td>{(a.latencyMs / 1000).toFixed(1)}s</td><td>{a.promptTokens} / {a.completionTokens}</td><td className="tiny wrap-cell" style={{ maxWidth: 280, wordBreak: 'break-all' }}>{a.error.slice(0, 160)}</td></tr>)}</tbody></table>}
        {tab === 'audit-logs' && <table><thead><tr><th>ID</th><th>时间</th><th>账号</th><th>操作</th><th>对象</th><th>详情</th><th>IP</th></tr></thead>
          <tbody>{list.data.items.map((a: Any) => <tr key={a.id}><td>{a.id}</td><td className="small">{dt(a.createdAt)}</td><td>{a.username}</td><td>{a.action}</td><td>{a.target}</td><td className="tiny wrap-cell" style={{ maxWidth: 320, wordBreak: 'break-all' }}>{a.detail}</td><td className="small">{a.ip}</td></tr>)}</tbody></table>}
        {!list.data.items.length && <div className="empty">没有数据</div>}
        <Pager page={page} size={list.data.size} total={list.data.total} onPage={setPage} />
      </div>}
    </div>
  )
}

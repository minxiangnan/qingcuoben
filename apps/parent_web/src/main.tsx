import { StrictMode, useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter, Navigate, NavLink, Route, Routes } from 'react-router-dom'
import './styles.css'
import { api, getToken, setToken, type Any } from './api'
import Login from './pages/Login'
import Today from './pages/Today'
import Records from './pages/Records'
import Mistakes from './pages/Mistakes'
import Papers from './pages/Papers'
import Essays from './pages/Essays'
import Family from './pages/Family'
import { AdminOverview, AdminUsers, AdminFamilies, AdminData, AdminOps } from './pages/Admin'

export type Session = { user: Any; family: Any | null; children: Any[] }

function App() {
  const [session, setSession] = useState<Session | null>(null)
  const [booting, setBooting] = useState(!!getToken())
  const [childId, setChildId] = useState<number>(Number(localStorage.getItem('qcb_child')) || 0)

  const load = async () => {
    try { setSession(await api<Session>('/auth/me')) } catch { setSession(null) } finally { setBooting(false) }
  }
  useEffect(() => {
    if (getToken()) load()
    const out = () => setSession(null)
    window.addEventListener('qcb-logout', out)
    return () => window.removeEventListener('qcb-logout', out)
  }, [])

  if (booting) return <div className="login muted">加载中…</div>
  if (!session) return <Login onDone={(s) => setSession(s)} />

  const isAdmin = session.user.role === 'admin'
  const child = session.children.find((c) => c.id === childId) || session.children[0]
  const pick = (id: number) => { setChildId(id); localStorage.setItem('qcb_child', String(id)) }
  const logout = () => { setToken(''); setSession(null) }
  const link = (to: string, text: string) => <NavLink to={to} end={to === '/' || to === '/admin'}>{text}</NavLink>

  return (
    <BrowserRouter>
      <div className="topbar">
        <div className="logo">清</div>
        <b style={{ fontSize: 18 }}>清错本 · {isAdmin ? '管理后台' : '家长后台'}</b>
        <nav className="nav row grow wrap" style={{ gap: 2 }}>
          {child && <>{link('/', '今日作业')}{link('/records', '批改记录')}{link('/mistakes', '错题集')}{link('/papers', '练习卷')}{link('/essays', '作文')}{link('/family', '家庭设置')}</>}
          {isAdmin && <>{link('/admin', '平台总览')}{link('/admin/users', '账号')}{link('/admin/families', '家庭与学生')}{link('/admin/data', '业务数据')}{link('/admin/ops', '运维')}</>}
        </nav>
        {session.children.length > 1 && (
          <select style={{ width: 'auto' }} value={child?.id} onChange={(e) => pick(Number(e.target.value))}>
            {session.children.map((c) => <option key={c.id} value={c.id}>{c.name} · {c.grade}</option>)}
          </select>
        )}
        {child && session.children.length === 1 && <span className="tag" style={{ background: 'var(--accent-soft)', color: 'var(--accent-ink)' }}>{child.name} · {child.grade}</span>}
        <span className="small muted">{session.user.displayName}</span>
        <button className="btn sm" onClick={logout}>退出</button>
      </div>
      <div className="page">
        <Routes>
          {child && <>
            <Route path="/" element={<Today child={child} key={child.id} />} />
            <Route path="/records" element={<Records child={child} key={child.id} />} />
            <Route path="/mistakes" element={<Mistakes child={child} key={child.id} />} />
            <Route path="/papers" element={<Papers child={child} key={child.id} />} />
            <Route path="/essays" element={<Essays child={child} key={child.id} />} />
            <Route path="/family" element={<Family session={session} reload={load} />} />
          </>}
          {isAdmin && <>
            <Route path="/admin" element={<AdminOverview />} />
            <Route path="/admin/users" element={<AdminUsers me={session.user} />} />
            <Route path="/admin/families" element={<AdminFamilies />} />
            <Route path="/admin/data" element={<AdminData />} />
            <Route path="/admin/ops" element={<AdminOps />} />
          </>}
          <Route path="*" element={<Navigate to={child ? '/' : '/admin'} replace />} />
        </Routes>
      </div>
    </BrowserRouter>
  )
}

createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>)

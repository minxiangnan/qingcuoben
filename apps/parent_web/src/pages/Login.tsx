import { useState } from 'react'
import { api, GRADES, setToken, type Any } from '../api'
import type { Session } from '../main'

export default function Login({ onDone }: { onDone: (s: Session) => void }) {
  const [reg, setReg] = useState(false)
  const [f, setF] = useState({ username: '', password: '', displayName: '妈妈', childName: '', grade: '三年级' })
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const set = (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setF({ ...f, [k]: e.target.value })

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!f.username.trim()) return setErr('请输入账号')
    if (f.password.length < 6) return setErr('密码至少 6 位')
    if (reg && !f.childName.trim()) return setErr('请填写孩子的昵称')
    setBusy(true)
    try {
      const r = await api<Any>(reg ? '/auth/register' : '/auth/login', { body: reg ? f : { username: f.username, password: f.password } })
      setToken(r.token)
      onDone(r as Session)
    } catch (e) {
      setErr((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="login">
      <form className="card col" style={{ width: 420, padding: 28 }} onSubmit={submit}>
        <div className="row"><div className="logo">清</div><h1>清错本</h1></div>
        <div className="muted">{reg ? '注册家庭账号:家长网页、孩子的平板和手机都用它登录。' : '家长后台 / 管理后台登录'}</div>
        <label className="field">账号<input value={f.username} onChange={set('username')} autoFocus autoComplete="username" /></label>
        <label className="field">密码<input type="password" value={f.password} onChange={set('password')} autoComplete={reg ? 'new-password' : 'current-password'} /></label>
        {reg && <>
          <div className="row">
            <label className="field grow">孩子昵称<input value={f.childName} onChange={set('childName')} /></label>
            <label className="field grow">年级<select value={f.grade} onChange={set('grade')}>{GRADES.map((g) => <option key={g}>{g}</option>)}</select></label>
          </div>
          <label className="field">家长称呼<input value={f.displayName} onChange={set('displayName')} /></label>
        </>}
        {err && <div className="msg err">{err}</div>}
        <button className="btn primary big" disabled={busy}>{busy ? '请稍候…' : reg ? '注册并进入' : '登录'}</button>
        <a href="#" onClick={(e) => { e.preventDefault(); setReg(!reg); setErr('') }}>{reg ? '已有账号,去登录' : '还没有账号?注册一个'}</a>
        <a className="small muted" href="https://github.com/minxiangnan/qingcuoben" target="_blank" rel="noreferrer">清错本源码 · AGPL-3.0</a>
      </form>
    </div>
  )
}

import { useState } from 'react'
import { api, GRADES, setToken, type Any } from '../api'
import type { Session } from '../main'
import { Loading, Modal, SchoolCalendar, toast, useLoad } from '../ui'

export default function Family({ session, reload }: { session: Session; reload: () => void }) {
  const fam = useLoad(() => api('/family'), [])
  const [dlg, setDlg] = useState<Any | null>(null)
  const [f, setF] = useState<Any>({})
  const set = (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setF({ ...f, [k]: e.target.value })
  const open = (type: string, init: Any = {}) => { setF(init); setDlg({ type }) }
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    try { await fn(); toast(ok); setDlg(null); fam.reload(); reload() } catch (e) { toast((e as Error).message) }
  }
  const d = fam.data
  return (
    <div className="col" style={{ gap: 16 }}>
      <h1>家庭设置</h1>
      <Loading {...fam} />
      {d && <div className="grid2">
        <div className="card col">
          <div className="row"><h2 className="grow">孩子</h2><button className="btn sm" onClick={() => open('child', { name: '', grade: '三年级' })}>添加孩子</button></div>
          {d.children.map((c: Any) => (
            <div key={c.id} className="row" style={{ opacity: c.isActive ? 1 : .5 }}>
              <div className="logo" style={{ borderRadius: '50%' }}>{c.name[0]}</div>
              <div className="grow"><b>{c.name}</b><div className="small muted">{c.grade}{c.isActive ? '' : ' · 已停用'}</div></div>
              <button className="btn sm" onClick={() => open('child', c)}>修改</button>
            </div>
          ))}
          <div className="tiny muted">年级决定讲解用语和出题难度。</div>
        </div>
        <div className="card col">
          <div className="row"><h2 className="grow">家长账号</h2><button className="btn sm" onClick={() => open('member', { username: '', password: '', displayName: '爸爸' })}>添加家长</button></div>
          {d.members.map((m: Any) => <div key={m.id} className="row"><div className="grow"><b>{m.displayName}</b> <span className="small muted">{m.username}{m.id === session.user.id ? ' (我)' : ''}</span></div></div>)}
          <div className="tiny muted">家里每位家长可以有自己的账号,数据是同一份。孩子的平板用任意一个账号登录即可。</div>
        </div>
        <div className="card col">
          <h2>安全</h2>
          <div className="row"><div className="grow"><b>家长 PIN</b><div className="small muted">{d.family.hasPin ? '已开启:孩子在平板上进不了“家长”功能' : '未设置:孩子可以在平板上自己改作业清单'}</div></div>
            <button className="btn sm" onClick={() => open('pin', { password: '', pin: '' })}>{d.family.hasPin ? '修改 / 关闭' : '设置'}</button></div>
          <div className="row"><div className="grow"><b>登录密码</b></div><button className="btn sm" onClick={() => open('pwd', { oldPassword: '', newPassword: '' })}>修改</button></div>
        </div>
        <div className="card col"><SchoolCalendar /></div>
        <div className="card col">
          <h2>偏好</h2>
          <label className="row"><input type="checkbox" style={{ width: 20, height: 20 }} checked={d.family.printWithAnswers}
            onChange={(e) => run(() => api('/family', { method: 'PATCH', body: { printWithAnswers: e.target.checked } }), '已保存')} />
            <span>打印练习卷时默认附一页答案</span></label>
        </div>
      </div>}

      {dlg?.type === 'child' && <Modal title={f.id ? '修改孩子档案' : '添加孩子'} onClose={() => setDlg(null)}><div className="col">
        <label className="field">昵称<input value={f.name} onChange={set('name')} /></label>
        <label className="field">年级<select value={f.grade} onChange={set('grade')}>{GRADES.map((g) => <option key={g}>{g}</option>)}</select></label>
        {f.id && <label className="row"><input type="checkbox" style={{ width: 20, height: 20 }} checked={f.isActive} onChange={(e) => setF({ ...f, isActive: e.target.checked })} />启用</label>}
        <button className="btn primary" onClick={() => run(() => f.id ? api(`/children/${f.id}`, { method: 'PATCH', body: { name: f.name, grade: f.grade, isActive: f.isActive } }) : api('/children', { body: { name: f.name, grade: f.grade } }), '已保存')}>保存</button>
      </div></Modal>}
      {dlg?.type === 'member' && <Modal title="添加家长账号" onClose={() => setDlg(null)}><div className="col">
        <label className="field">账号<input value={f.username} onChange={set('username')} /></label>
        <label className="field">密码(至少 6 位)<input type="password" value={f.password} onChange={set('password')} /></label>
        <label className="field">称呼<input value={f.displayName} onChange={set('displayName')} /></label>
        <button className="btn primary" onClick={() => run(() => api('/family/members', { body: f }), '已添加')}>添加</button>
      </div></Modal>}
      {dlg?.type === 'pin' && <Modal title="家长 PIN" onClose={() => setDlg(null)}><div className="col">
        <label className="field">登录密码(验证是家长本人)<input type="password" value={f.password} onChange={set('password')} /></label>
        <label className="field">新 PIN(4~6 位数字,留空表示关闭)<input inputMode="numeric" maxLength={6} value={f.pin} onChange={set('pin')} /></label>
        <button className="btn primary" onClick={() => run(() => api('/family/pin', { method: 'PUT', body: f }), f.pin ? 'PIN 已设置' : 'PIN 已关闭')}>保存</button>
      </div></Modal>}
      {dlg?.type === 'pwd' && <Modal title="修改登录密码" onClose={() => setDlg(null)}><div className="col">
        <label className="field">原密码<input type="password" value={f.oldPassword} onChange={set('oldPassword')} /></label>
        <label className="field">新密码(至少 6 位)<input type="password" value={f.newPassword} onChange={set('newPassword')} /></label>
        <div className="tiny muted">修改后,其他设备需要用新密码重新登录。</div>
        <button className="btn primary" onClick={() => run(async () => { const r = await api('/auth/password', { body: f }); setToken(r.token) }, '密码已修改')}>保存</button>
      </div></Modal>}
    </div>
  )
}

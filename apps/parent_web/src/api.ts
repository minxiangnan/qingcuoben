// 与后端的全部交互。开发时由 Vite 代理 /api,生产时同域部署。
export type Any = Record<string, any>

let token = localStorage.getItem('qcb_token') || ''
export const getToken = () => token
export function setToken(t: string) {
  token = t
  if (t) localStorage.setItem('qcb_token', t)
  else localStorage.removeItem('qcb_token')
}

export class ApiError extends Error {
  code: number
  constructor(message: string, code: number) {
    super(message)
    this.code = code
  }
}

export async function api<T = Any>(path: string, opts: { method?: string; body?: unknown; query?: Any } = {}): Promise<T> {
  const qs = opts.query
    ? '?' + new URLSearchParams(Object.entries(opts.query).filter(([, v]) => v !== '' && v != null).map(([k, v]) => [k, String(v)])).toString()
    : ''
  let res: Response
  try {
    const form = opts.body instanceof FormData ? opts.body : null
    res = await fetch('/api' + path + qs, {
      method: opts.method || (opts.body ? 'POST' : 'GET'),
      headers: { ...(opts.body && !form ? { 'Content-Type': 'application/json' } : {}), ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      body: form ?? (opts.body ? JSON.stringify(opts.body) : undefined),
    })
  } catch {
    throw new ApiError('连不上服务器,请检查网络', 0)
  }
  const data = await res.json().catch(() => ({}))
  if (!res.ok) {
    if (res.status === 401 && token && !path.startsWith('/auth/login')) {
      setToken('')
      window.dispatchEvent(new Event('qcb-logout'))
    }
    const msg = data.message || (typeof data.detail === 'string' ? data.detail : '填写的内容不对,请检查一下')
    throw new ApiError(msg, res.status)
  }
  return data as T
}

/** 订阅服务端实时事件,断线自动重连。返回取消函数。 */
export function subscribe(onEvent: (e: Any) => void): () => void {
  let ws: WebSocket | null = null
  let closed = false
  let timer = 0
  const connect = () => {
    if (closed || !token) return
    ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/api/ws?token=${token}`)
    ws.onmessage = (m) => {
      try {
        const e = JSON.parse(m.data)
        if (e.type !== 'pong') onEvent(e)
      } catch { /* ignore */ }
    }
    ws.onclose = () => { if (!closed) timer = window.setTimeout(connect, 4000) }
  }
  connect()
  const ping = window.setInterval(() => ws?.readyState === 1 && ws.send('ping'), 25000)
  return () => { closed = true; clearTimeout(timer); clearInterval(ping); ws?.close() }
}

export const SUBJECTS = ['数学', '语文', '英语', '科学', '道法', '其他']
export const SUBJECT_COLOR: Record<string, [string, string]> = {
  数学: ['#e0edff', '#1d4fa8'], 语文: ['#ffe6e0', '#a8351b'], 英语: ['#ece5ff', '#5a3ab8'],
  科学: ['#d9f4ee', '#0b6b5a'], 道法: ['#fff0d0', '#7a5200'], 其他: ['#e9eef1', '#47525c'],
}
export const GRADES = ['一年级', '二年级', '三年级', '四年级', '五年级', '六年级', '七年级', '八年级', '九年级', '高中']
export const today = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}` }
export const hm = (iso?: string) => (iso ? iso.slice(11, 16) : '')
export const dt = (iso?: string) => (iso ? iso.slice(5, 16).replace('T', ' ') : '—')

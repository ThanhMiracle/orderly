import { useState } from 'react'
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import { useApp } from '../store'

const appEnv = import.meta.env.VITE_APP_ENV || (import.meta.env.DEV ? 'local' : '')
const localLogin = appEnv === 'local'
const cloudDemoLogin = appEnv === 'dev' || appEnv === 'staging'
const demoAccounts = [
  { email: 'khach@orderly.vn', label: 'Khách hàng' },
  { email: 'staff@orderly.vn', label: 'Barista' },
  { email: 'admin@orderly.vn', label: 'Quản lý' },
]
const localPasswords = localLogin ? {
  'khach@orderly.vn': 'Khach@123',
  'staff@orderly.vn': 'Staff@123',
  'admin@orderly.vn': 'Admin@123',
} : {}

function AuthShell({ title, sub, children }) {
  return (
    <div className="auth">
      <div className="auth-card">
        <div className="auth-logo"><Icon name="coffee" size={26} /></div>
        <h1>{title}</h1>
        <p className="muted">{sub}</p>
        {children}
      </div>
      <div className="auth-art"><img src="/img/hero/latte-muoi.svg" alt="" /><img src="/img/hero/tra-vai.svg" alt="" /></div>
    </div>
  )
}

function useAfterLogin() {
  const { setUser, toast, setCartOpen } = useApp()
  const [params] = useSearchParams()
  const nav = useNavigate()
  return (user) => {
    setUser(user)
    toast(`Xin chào, ${user.full_name}`)
    if (params.get('next') === 'checkout') { nav('/menu'); setCartOpen(true) }
    else nav(user.role === 'staff' ? '/staff' : user.role === 'admin' ? '/admin' : '/menu')
  }
}

export function Login() {
  const done = useAfterLogin()
  const { search } = useLocation()
  const [f, setF] = useState({ email: '', password: '' })
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e) => {
    e.preventDefault(); setBusy(true); setErr('')
    try { done(await api('/api/auth/login', { method: 'POST', body: f })) } catch (e2) { setErr(e2.message) } finally { setBusy(false) }
  }
  return (
    <AuthShell title="Đăng nhập" sub="Chào mừng bạn quay lại Orderly.">
      <form onSubmit={submit} className="form">
        <label>Email<input type="email" required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></label>
        <label>Mật khẩu<input type="password" required value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></label>
        {err && <div className="form-error">{err}</div>}
        <button className="btn btn-primary btn-block" disabled={busy}>{busy ? 'Đang đăng nhập…' : 'Đăng nhập'}</button>
      </form>
      {(localLogin || cloudDemoLogin) && <div className="demo-accounts">
        <span className="muted small">{localLogin ? 'Tài khoản demo' : 'Điền email tài khoản mẫu'}</span>
        {demoAccounts.map(({ email, label }) => (
          <button key={email} type="button" onClick={() => setF({ email, password: localPasswords[email] || '' })}>
            {label}
          </button>
        ))}
        {cloudDemoLogin && <span className="muted small">Dùng mật khẩu của môi trường này trong AWS Secrets Manager.</span>}
      </div>}
      <p className="muted small center">Chưa có tài khoản? <Link to={{ pathname: '/register', search }} className="link">Đăng ký</Link></p>
    </AuthShell>
  )
}

export function Register() {
  const done = useAfterLogin()
  const { search } = useLocation()
  const [f, setF] = useState({ full_name: '', email: '', phone: '', password: '' })
  const [err, setErr] = useState('')
  const submit = async (e) => {
    e.preventDefault(); setErr('')
    try { done(await api('/api/auth/register', { method: 'POST', body: { ...f, phone: f.phone || null } })) } catch (e2) { setErr(e2.message) }
  }
  return (
    <AuthShell title="Tạo tài khoản" sub="Tích điểm và theo dõi đơn ở mọi cửa hàng.">
      <form onSubmit={submit} className="form">
        <label>Họ tên<input required minLength={2} value={f.full_name} onChange={(e) => setF({ ...f, full_name: e.target.value })} /></label>
        <label>Email<input type="email" required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></label>
        <label>Số điện thoại<input value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></label>
        <label>Mật khẩu<input type="password" required minLength={8} value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></label>
        {err && <div className="form-error">{err}</div>}
        <button className="btn btn-primary btn-block">Đăng ký</button>
      </form>
      <p className="muted small center">Đã có tài khoản? <Link to={{ pathname: '/login', search }} className="link">Đăng nhập</Link></p>
    </AuthShell>
  )
}

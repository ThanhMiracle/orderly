import { useState } from 'react'
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import { useApp } from '../store'

const appEnv = import.meta.env.VITE_APP_ENV || (import.meta.env.DEV ? 'local' : '')
const localLogin = appEnv === 'local'
const devLogin = appEnv === 'dev'
const stagingLogin = appEnv === 'staging'
const demoAccounts = [
  { email: 'khach@orderly.vn', label: 'Khách hàng' },
  { email: 'staff@orderly.vn', label: 'Barista' },
  { email: 'admin@orderly.vn', label: 'Quản lý' },
]
const demoPasswords = localLogin || devLogin ? {
  'khach@orderly.vn': 'Khach@123',
  'staff@orderly.vn': 'Staff@123',
  ...(localLogin ? { 'admin@orderly.vn': 'Admin@123' } : {}),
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
  const [f, setF] = useState({ identifier: '', password: '' })
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e) => {
    e.preventDefault(); setBusy(true); setErr('')
    try { done(await api('/api/auth/login', { method: 'POST', body: f })) } catch (e2) { setErr(e2.message) } finally { setBusy(false) }
  }
  return (
    <AuthShell title="Đăng nhập" sub="Chào mừng bạn quay lại Orderly.">
      <form onSubmit={submit} className="form">
        <label>Email hoặc số điện thoại<input name="username" autoComplete="username" autoCapitalize="none" spellCheck={false} required maxLength={320} value={f.identifier} onChange={(e) => setF({ ...f, identifier: e.target.value })} /></label>
        <label>Mật khẩu<input name="password" type="password" autoComplete="current-password" required value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></label>
        <Link to={{ pathname: '/reset-password', search }} className="link small">Quên mật khẩu?</Link>
        {err && <div className="form-error">{err}</div>}
        <button className="btn btn-primary btn-block" disabled={busy}>{busy ? 'Đang đăng nhập…' : 'Đăng nhập'}</button>
      </form>
      {(localLogin || devLogin || stagingLogin) && <div className="demo-accounts">
        <span className="muted small">{stagingLogin ? 'Điền email tài khoản mẫu' : 'Tài khoản demo'}</span>
        {demoAccounts.map(({ email, label }) => (
          <button key={email} type="button" onClick={() => setF({ identifier: email, password: demoPasswords[email] || '' })}>
            {label}
          </button>
        ))}
        {devLogin && <span className="muted small">Quản lý dùng mật khẩu riêng trong AWS Secrets Manager.</span>}
        {stagingLogin && <span className="muted small">Dùng mật khẩu của môi trường này trong AWS Secrets Manager.</span>}
      </div>}
      <p className="muted small center">Chưa có tài khoản? <Link to={{ pathname: '/register', search }} className="link">Đăng ký</Link></p>
    </AuthShell>
  )
}

export function Register() {
  const done = useAfterLogin()
  const { toast } = useApp()
  const { search } = useLocation()
  const [f, setF] = useState({ full_name: '', email: '', phone: '', password: '' })
  const [err, setErr] = useState('')
  const submit = async (e) => {
    e.preventDefault(); setErr('')
    try {
      const user = await api('/api/auth/register', { method: 'POST', body: { ...f, phone: f.phone || null } })
      done(user)
      if (f.phone && user.login_phone === null) {
        toast('Bạn có thể chọn số điện thoại đăng nhập trong Tài khoản.', 'warn')
      }
    } catch (e2) { setErr(e2.message) }
  }
  return (
    <AuthShell title="Tạo tài khoản" sub="Tích điểm và theo dõi đơn ở mọi cửa hàng.">
      <form onSubmit={submit} className="form">
        <label>Họ tên<input required minLength={2} value={f.full_name} onChange={(e) => setF({ ...f, full_name: e.target.value })} /></label>
        <label>Email<input type="email" required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></label>
        <label>Số điện thoại<input type="tel" autoComplete="tel" maxLength={20} value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></label>
        <label>Mật khẩu<input type="password" required minLength={8} value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></label>
        {err && <div className="form-error">{err}</div>}
        <button className="btn btn-primary btn-block">Đăng ký</button>
      </form>
      <p className="muted small center">Đã có tài khoản? <Link to={{ pathname: '/login', search }} className="link">Đăng nhập</Link></p>
    </AuthShell>
  )
}

export function ResetPassword() {
  const { setUser } = useApp()
  const { search } = useLocation()
  const [phone, setPhone] = useState('')
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const [confirmation, setConfirmation] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(false)

  async function submit(event) {
    event.preventDefault()
    if (password !== confirmation) {
      setError('Mật khẩu nhập lại không khớp')
      return
    }
    setBusy(true)
    setError('')
    try {
      await api('/api/auth/reset-password', { method: 'POST', body: { phone, code, password } })
      setUser(null)
      setCode('')
      setPassword('')
      setConfirmation('')
      setDone(true)
    } catch (failure) {
      setError(failure.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <AuthShell title="Đặt lại mật khẩu" sub="Nhập số điện thoại và mã khôi phục đã lưu trong Tài khoản.">
      {done ? <p role="status">Mật khẩu đã được cập nhật. Bạn có thể đăng nhập bằng mật khẩu mới.</p> : (
        <form onSubmit={submit} className="form">
          <label>Số điện thoại<input type="tel" autoComplete="tel" required maxLength={32} value={phone} onChange={(e) => setPhone(e.target.value)} /></label>
          <label>Mã khôi phục<input type="password" autoComplete="off" required maxLength={64} value={code} onChange={(e) => setCode(e.target.value)} /></label>
          <label>Mật khẩu mới<input type="password" autoComplete="new-password" required minLength={8} maxLength={128} value={password} onChange={(e) => setPassword(e.target.value)} /></label>
          <label>Nhập lại mật khẩu<input type="password" autoComplete="new-password" required minLength={8} maxLength={128} value={confirmation} onChange={(e) => setConfirmation(e.target.value)} /></label>
          {error && <p className="form-error" role="alert">{error}</p>}
          <button className="btn btn-primary btn-block" disabled={busy}>{busy ? 'Đang cập nhật…' : 'Đặt lại mật khẩu'}</button>
        </form>
      )}
      <Link to={{ pathname: '/login', search }} className="link">{done ? 'Đăng nhập' : 'Quay lại đăng nhập'}</Link>
    </AuthShell>
  )
}

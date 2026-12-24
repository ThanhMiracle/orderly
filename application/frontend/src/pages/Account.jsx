import { useEffect, useState } from 'react'
import { api } from '../api'
import Icon from '../components/Icon'
import ItemCard from '../components/ItemCard'
import ItemModal from '../components/ItemModal'
import { vnd } from '../format'
import { useApp } from '../store'

function LoginPhone({ onSaved }) {
  const [phone, setPhone] = useState('')
  const [password, setPassword] = useState('')
  const [ready, setReady] = useState(false)
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    const request = new AbortController()
    api('/api/auth/login-phone', { signal: request.signal }).then((data) => {
      setPhone(data.login_phone || '')
      setReady(true)
    }).catch((failure) => {
      if (!request.signal.aborted) setError(failure.message)
    })
    return () => request.abort()
  }, [])

  async function submit(event) {
    event.preventDefault()
    setBusy(true)
    setError('')
    setSaved(false)
    try {
      const result = await api('/api/auth/login-phone', { method: 'PUT', body: { phone, current_password: password } })
      setPhone(result.login_phone)
      setPassword('')
      setSaved(true)
      onSaved()
    } catch (failure) {
      setError(failure.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="card" aria-labelledby="login-phone-title">
      <h2 id="login-phone-title">Số điện thoại đăng nhập</h2>
      {error && <p className="form-error" role="alert">{error}</p>}
      {saved && <p role="status">Đã lưu số điện thoại đăng nhập.</p>}
      {ready && (
        <form onSubmit={submit} className="form">
          <label>Số điện thoại<input type="tel" autoComplete="tel" required maxLength={32} value={phone} onChange={(e) => { setPhone(e.target.value); setSaved(false) }} /></label>
          <label>Mật khẩu hiện tại<input type="password" autoComplete="current-password" required maxLength={128} value={password} onChange={(e) => setPassword(e.target.value)} /></label>
          <button className="btn btn-primary" disabled={busy}>{busy ? 'Đang lưu…' : 'Lưu số điện thoại'}</button>
        </form>
      )}
    </section>
  )
}

function RecoveryCode() {
  const [status, setStatus] = useState(null)
  const [password, setPassword] = useState('')
  const [code, setCode] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    const request = new AbortController()
    api('/api/auth/recovery-code', { signal: request.signal }).then((data) => {
      setStatus(data)
    }).catch((failure) => {
      if (!request.signal.aborted) setError(failure.message)
    })
    return () => request.abort()
  }, [])

  async function submit(event) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const result = await api('/api/auth/recovery-code', {
        method: 'POST', body: { phone: status.phone, current_password: password },
      })
      setStatus({ has_code: true, phone: result.phone })
      setCode(result.code)
      setPassword('')
    } catch (failure) {
      setError(failure.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="card" aria-labelledby="recovery-title">
      <h2 id="recovery-title">Mã khôi phục mật khẩu</h2>
      <p className="muted">Mã dùng một lần với số điện thoại đăng nhập hiện tại. Đổi số sẽ vô hiệu hóa mã cũ.</p>
      {error && <p className="form-error" role="alert">{error}</p>}
      {code && (
        <div role="status">
          <p>Hãy lưu mã này ở nơi an toàn. Mã chỉ hiển thị tại đây.</p>
          <code className="recovery-code">{code}</code>
        </div>
      )}
      {status && !status.phone && <p role="status">Hãy lưu số điện thoại đăng nhập trước khi tạo mã.</p>}
      {status?.phone && (
        <form onSubmit={submit} className="form">
          {status.has_code && <p className="muted small">Tạo mã mới sẽ vô hiệu hóa mã hiện tại.</p>}
          <p>Số điện thoại đăng nhập: <strong>{status.phone}</strong></p>
          <label>Mật khẩu hiện tại<input type="password" autoComplete="current-password" required maxLength={128} value={password} onChange={(e) => setPassword(e.target.value)} /></label>
          <button className="btn btn-primary" disabled={busy}>{busy ? 'Đang tạo…' : status.has_code ? 'Tạo mã mới' : 'Tạo mã khôi phục'}</button>
        </form>
      )}
    </section>
  )
}

function AccountSecurity() {
  const [recoveryKey, setRecoveryKey] = useState(0)

  return (
    <div className="account-security">
      <LoginPhone onSaved={() => setRecoveryKey((key) => key + 1)} />
      <RecoveryCode key={recoveryKey} />
    </div>
  )
}

export default function Account() {
  const { user, favorites } = useApp()
  const [items, setItems] = useState([])
  const [orders, setOrders] = useState([])
  const [open, setOpen] = useState(null)
  useEffect(() => {
    api('/api/menu').then((m) => setItems(m.items)).catch(() => {})
    api('/api/orders').then(setOrders).catch(() => {})
  }, [])
  const spent = orders.filter((o) => o.status !== 'cancelled').reduce((s, o) => s + o.total, 0)
  const tier = user.points >= 500 ? 'Vàng' : user.points >= 200 ? 'Bạc' : 'Thành viên'
  const next = user.points >= 500 ? null : user.points >= 200 ? 500 : 200
  return (
    <div className="page">
      <div className="member-card">
        <div><span className="muted-light small">Hạng {tier}</span><h2>{user.full_name}</h2><span className="muted-light small">{user.email}</span></div>
        <div className="points"><b>{user.points}</b><span>điểm</span></div>
        {next && <div className="tier-bar"><div style={{ width: `${(user.points / next) * 100}%` }} /><span>Còn {next - user.points} điểm để lên hạng tiếp theo</span></div>}
      </div>
      <div className="kpis">
        <div className="kpi"><Icon name="receipt" /><b>{orders.length}</b><span>đơn đã đặt</span></div>
        <div className="kpi"><Icon name="chart" /><b>{vnd(spent)}</b><span>đã chi tiêu</span></div>
        <div className="kpi"><Icon name="heart" /><b>{favorites.length}</b><span>món yêu thích</span></div>
      </div>
      <AccountSecurity key={user.id} />
      <div className="section-head"><h2>Món yêu thích</h2></div>
      {favorites.length ? <div className="grid">{items.filter((i) => favorites.includes(i.id)).map((i) => <ItemCard key={i.id} item={i} onOpen={setOpen} />)}</div>
        : <p className="muted">Nhấn biểu tượng trái tim trên món để lưu vào đây.</p>}
      {open && <ItemModal item={open} onClose={() => setOpen(null)} />}
    </div>
  )
}

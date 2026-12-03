import { useState } from 'react'
import { Link, NavLink, useNavigate } from 'react-router-dom'
import { api } from '../api'
import { useApp } from '../store'
import Icon from './Icon'

export default function Navbar() {
  const { user, setUser, cartCount, setCartOpen, toast } = useApp()
  const [open, setOpen] = useState(false)
  const nav = useNavigate()
  const logout = async () => {
    await api('/api/auth/logout', { method: 'POST' }).catch(() => {})
    setUser(null); setOpen(false); toast('Đã đăng xuất'); nav('/')
  }
  return (
    <header className="nav">
      <div className="nav-inner">
        <Link to="/" className="brand"><span className="brand-mark"><Icon name="coffee" size={20} /></span>Orderly</Link>
        <nav className="nav-links">
          <NavLink to="/menu">Thực đơn</NavLink>
          {user && <NavLink to="/orders">Đơn của tôi</NavLink>}
          {user && ['staff', 'admin'].includes(user.role) && <NavLink to="/staff">Quầy pha chế</NavLink>}
          {user?.role === 'admin' && <NavLink to="/admin">Quản trị</NavLink>}
        </nav>
        <div className="nav-actions">
          <button className="icon-btn cart-btn" onClick={() => setCartOpen(true)} aria-label="Giỏ hàng">
            <Icon name="cart" />
            {cartCount > 0 && <span className="badge-dot">{cartCount}</span>}
          </button>
          {user ? (
            <div className="user-menu">
              <button className="avatar" onClick={() => setOpen((o) => !o)}>{user.full_name.split(' ').pop()[0]}</button>
              {open && (
                <div className="dropdown" onMouseLeave={() => setOpen(false)}>
                  <div className="dropdown-head"><b>{user.full_name}</b><span>{user.email}</span></div>
                  <Link to="/account" onClick={() => setOpen(false)}><Icon name="user" size={16} /> Tài khoản · {user.points} điểm</Link>
                  <Link to="/orders" onClick={() => setOpen(false)}><Icon name="receipt" size={16} /> Đơn của tôi</Link>
                  <button onClick={logout}><Icon name="logout" size={16} /> Đăng xuất</button>
                </div>
              )}
            </div>
          ) : (
            <Link to="/login" className="btn btn-dark btn-sm">Đăng nhập</Link>
          )}
        </div>
      </div>
    </header>
  )
}

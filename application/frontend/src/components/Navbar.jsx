import { useEffect, useState } from 'react'
import { Link, NavLink, useNavigate } from 'react-router-dom'
import { api } from '../api'
import { useApp } from '../store'
import Icon from './Icon'

export default function Navbar() {
  const { user, setUser, cartCount, setCartOpen, toast, unreadMessageCount, onChatEvent } = useApp()
  const [open, setOpen] = useState(false)
  const [messageNotice, setMessageNotice] = useState(null)
  const nav = useNavigate()
  const userId = user?.id

  useEffect(() => {
    setMessageNotice(null)
    if (!userId) return
    let timer
    const unsubscribe = onChatEvent((event) => {
      if (!event || event.sender_id === userId) return
      clearTimeout(timer)
      setMessageNotice({ userId, threadId: event.thread_id })
      timer = setTimeout(() => setMessageNotice(null), 8000)
    })
    return () => { unsubscribe(); clearTimeout(timer) }
  }, [onChatEvent, userId])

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
          {user && (
            <div className="nav-chat-group">
              <NavLink to="/chat" className="icon-btn nav-chat" title="Tin nhắn"
                aria-label={unreadMessageCount ? `Tin nhắn, ${unreadMessageCount} chưa đọc` : 'Tin nhắn'}
                onClick={() => setMessageNotice(null)}>
                <Icon name="chat" />
                {unreadMessageCount > 0 && (
                  <span className="badge-dot" aria-hidden="true">{unreadMessageCount > 99 ? '99+' : unreadMessageCount}</span>
                )}
              </NavLink>
              <div aria-live="polite">
                {messageNotice?.userId === userId && (
                  <div className="message-notice">
                    <Link to={`/chat?thread=${messageNotice.threadId}`} onClick={() => setMessageNotice(null)}>
                      <strong>Bạn có tin nhắn mới</strong>
                      <span className="small">Mở cuộc trò chuyện</span>
                    </Link>
                    <button type="button" className="icon-btn" aria-label="Đóng thông báo tin nhắn" onClick={() => setMessageNotice(null)}>
                      <Icon name="x" size={16} />
                    </button>
                  </div>
                )}
              </div>
            </div>
          )}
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
                  {user.role === 'admin' && <Link className="mobile-only" to="/admin" onClick={() => setOpen(false)}><Icon name="chart" size={16} /> Quản trị</Link>}
                  {['admin', 'staff'].includes(user.role) && <Link className="mobile-only" to="/staff" onClick={() => setOpen(false)}><Icon name="coffee" size={16} /> Quầy pha chế</Link>}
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

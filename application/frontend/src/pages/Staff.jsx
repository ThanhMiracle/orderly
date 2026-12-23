import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import { ago, optionText, vnd } from '../format'
import { useApp } from '../store'

const COLS = [
  { key: 'pending', title: 'Đơn mới', next: 'preparing', action: 'Bắt đầu pha' },
  { key: 'preparing', title: 'Đang pha', next: 'ready', action: 'Đã xong' },
  { key: 'ready', title: 'Chờ khách lấy', next: 'completed', action: 'Khách đã nhận' },
]

export default function Staff() {
  const { user, onOrderEvent, toast } = useApp()
  const isAdmin = user.role === 'admin'
  const unassigned = !isAdmin && !user.store_id
  const [orders, setOrders] = useState([])
  const [stores, setStores] = useState([])
  const [store, setStore] = useState(user.store_id || 0)
  const [fresh, setFresh] = useState(new Set())
  const [showMenu, setShowMenu] = useState(false)
  const [, tick] = useState(0)

  useEffect(() => { api('/api/stores').then(setStores).catch((e) => toast(e.message, 'warn')) }, [toast])
  useEffect(() => {
    if (unassigned) return
    const controller = new AbortController()
    setOrders([])
    api(`/api/staff/orders${store ? `?store_id=${store}` : ''}`, { signal: controller.signal })
      .then(setOrders).catch((e) => { if (!controller.signal.aborted) toast(e.message, 'warn') })
    return () => controller.abort()
  }, [store, unassigned, toast])
  useEffect(() => { const t = setInterval(() => tick((x) => x + 1), 30000); return () => clearInterval(t) }, [])
  useEffect(() => onOrderEvent(({ type, order }) => {
    if (unassigned || (store && order.store_id !== store)) return
    setOrders((list) => {
      const rest = list.filter((o) => o.id !== order.id)
      return ['pending', 'preparing', 'ready'].includes(order.status) ? [...rest, { ...order, customer_name: list.find((o) => o.id === order.id)?.customer_name }] : rest
    })
    if (type === 'order.created') {
      toast(`Đơn mới ${order.code}`)
      setFresh((s) => new Set(s).add(order.id))
      setTimeout(() => setFresh((s) => { const n = new Set(s); n.delete(order.id); return n }), 4000)
    }
  }), [onOrderEvent, store, unassigned, toast])

  const move = async (o, status) => {
    try {
      const updated = await api(`/api/staff/orders/${o.code}/status`, { method: 'POST', body: { status } })
      // Apply the answer directly too, so the board is right even if the live stream drops.
      setOrders((list) => list.filter((x) => x.id !== updated.id).concat(['pending', 'preparing', 'ready'].includes(updated.status) ? [{ ...updated, customer_name: o.customer_name }] : []))
    } catch (e) { toast(e.message, 'warn') }
  }

  if (unassigned) return (
    <div className="page narrow">
      <h1>Quầy pha chế</h1>
      <p className="card">Bạn chưa được phân công chi nhánh. Vui lòng liên hệ quản lý để nhận đơn.</p>
    </div>
  )

  return (
    <div className="page wide">
      <div className="board-head">
        <div><h1>Quầy pha chế</h1><p className="muted"><span className="live-dot" /> Đơn mới hiện ra ngay, không cần tải lại trang</p></div>
        <div className="row staff-actions">
          {isAdmin ? (
            <select aria-label="Lọc đơn theo cửa hàng" value={store} onChange={(e) => setStore(Number(e.target.value))}>
              <option value={0}>Tất cả cửa hàng</option>
              {stores.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
            </select>
          ) : <b className="row"><Icon name="pin" size={18} /> {stores.find((s) => s.id === store)?.name}</b>}
          <button className="btn btn-ghost" aria-expanded={showMenu} onClick={() => setShowMenu((open) => !open)}>
            <Icon name="coffee" size={16} /> Trạng thái món
          </button>
        </div>
      </div>
      {showMenu && <MenuAvailability />}
      <div className="board">
        {COLS.map((col) => {
          const list = orders.filter((o) => o.status === col.key).sort((a, b) => new Date(a.created_at) - new Date(b.created_at))
          return (
            <section key={col.key} className={`col col-${col.key}`}>
              <header><b>{col.title}</b><span className="count">{list.length}</span></header>
              {list.length === 0 && <div className="col-empty">Trống</div>}
              {list.map((o) => {
                const mins = (Date.now() - new Date(o.created_at)) / 60000
                return (
                  <article key={o.id} className={`ticket ${fresh.has(o.id) ? 'fresh' : ''} ${mins > 10 && col.key !== 'ready' ? 'late' : ''}`}>
                    <div className="ticket-head"><b className="code">{o.code}</b><span className="muted small"><Icon name="clock" size={12} /> {ago(o.created_at)}</span></div>
                    <div className="muted small">{o.customer_name || o.guest_name || 'Khách'} · {stores.find((s) => s.id === o.store_id)?.name.replace('Orderly ', '')}</div>
                    {o.guest_phone && <div className="muted small"><a href={`tel:${o.guest_phone}`} className="link">{o.guest_phone}</a></div>}
                    <ul>{o.items.map((i, k) => <li key={k}><b>{i.quantity}×</b> {i.name}<span className="muted small"> {optionText(i.options)}</span></li>)}</ul>
                    {o.note && <div className="ticket-note">“{o.note}”</div>}
                    <div className="ticket-foot">
                      <span className="muted small">{vnd(o.total)}</span>
                      {o.user_id !== null && (
                        <Link className="icon-btn" to={`/chat?order=${encodeURIComponent(o.code)}`} aria-label={`Nhắn tin về đơn ${o.code}`} title="Nhắn tin về đơn">
                          <Icon name="chat" size={17} />
                        </Link>
                      )}
                      <div className="row">
                        {col.key !== 'ready' && <button className="btn btn-ghost btn-sm" onClick={() => move(o, 'cancelled')}>Hủy</button>}
                        <button className="btn btn-primary btn-sm" onClick={() => move(o, col.next)}>{col.action}</button>
                      </div>
                    </div>
                  </article>
                )
              })}
            </section>
          )
        })}
      </div>
    </div>
  )
}

function MenuAvailability() {
  const { toast } = useApp()
  const [items, setItems] = useState(null)
  const [loadError, setLoadError] = useState('')
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    api('/api/menu').then((menu) => setItems(menu.items)).catch((error) => setLoadError(error.message))
  }, [])

  const toggle = async (item) => {
    setSaving(true)
    try {
      const updated = await api(`/api/staff/items/${item.id}/availability`, {
        method: 'PATCH', body: { is_available: !item.is_available },
      })
      setItems((list) => list.map((entry) => entry.id === updated.id ? { ...entry, is_available: updated.is_available } : entry))
      toast(`${updated.name}: ${updated.is_available ? 'đang bán' : 'tạm hết'}`)
    } catch (error) {
      toast(error.message, 'warn')
    } finally {
      setSaving(false)
    }
  }

  return (
    <section className="card staff-menu" aria-labelledby="staff-menu-title">
      <h2 className="card-title" id="staff-menu-title">Trạng thái món</h2>
      <p className="muted small">Áp dụng cho tất cả cửa hàng.</p>
      {loadError && <p role="alert">{loadError}</p>}
      {!items && !loadError && <p role="status">Đang tải thực đơn…</p>}
      {items?.length === 0 && <p>Chưa có món trong thực đơn.</p>}
      {items?.length > 0 && (
        <ul className="staff-menu-items">
          {items.map((item) => (
            <li key={item.id}>
              <span>{item.name}</span>
              <div className="row">
                <button
                  className={`switch ${item.is_available ? 'on' : ''}`}
                  role="switch"
                  aria-label={`Mở bán ${item.name}`}
                  aria-checked={item.is_available}
                  disabled={saving}
                  onClick={() => toggle(item)}
                ><span /></button>
                <span className="small">{item.is_available ? 'Đang bán' : 'Tạm hết'}</span>
              </div>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

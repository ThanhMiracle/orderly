import { useEffect, useState } from 'react'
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
  const { onOrderEvent, toast } = useApp()
  const [orders, setOrders] = useState([])
  const [stores, setStores] = useState([])
  const [store, setStore] = useState(0)
  const [fresh, setFresh] = useState(new Set())
  const [, tick] = useState(0)

  useEffect(() => { api('/api/stores').then(setStores) }, [])
  useEffect(() => { api(`/api/staff/orders${store ? `?store_id=${store}` : ''}`).then(setOrders).catch(() => {}) }, [store])
  useEffect(() => { const t = setInterval(() => tick((x) => x + 1), 30000); return () => clearInterval(t) }, [])
  useEffect(() => onOrderEvent(({ type, order }) => {
    if (store && order.store_id !== store) return
    setOrders((list) => {
      const rest = list.filter((o) => o.id !== order.id)
      return ['pending', 'preparing', 'ready'].includes(order.status) ? [...rest, { ...order, customer_name: list.find((o) => o.id === order.id)?.customer_name }] : rest
    })
    if (type === 'order.created') {
      toast(`Đơn mới ${order.code}`)
      setFresh((s) => new Set(s).add(order.id))
      setTimeout(() => setFresh((s) => { const n = new Set(s); n.delete(order.id); return n }), 4000)
    }
  }), [onOrderEvent, store, toast])

  const move = async (o, status) => {
    try {
      const updated = await api(`/api/staff/orders/${o.code}/status`, { method: 'POST', body: { status } })
      // Apply the answer directly too, so the board is right even if the live stream drops.
      setOrders((list) => list.filter((x) => x.id !== updated.id).concat(['pending', 'preparing', 'ready'].includes(updated.status) ? [{ ...updated, customer_name: o.customer_name }] : []))
    } catch (e) { toast(e.message, 'warn') }
  }

  return (
    <div className="page wide">
      <div className="board-head">
        <div><h1>Quầy pha chế</h1><p className="muted"><span className="live-dot" /> Đơn mới hiện ra ngay, không cần tải lại trang</p></div>
        <select value={store} onChange={(e) => setStore(Number(e.target.value))}>
          <option value={0}>Tất cả cửa hàng</option>
          {stores.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
        </select>
      </div>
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
                    <div className="muted small">{o.customer_name || 'Khách'} · {stores.find((s) => s.id === o.store_id)?.name.replace('Orderly ', '')}</div>
                    <ul>{o.items.map((i, k) => <li key={k}><b>{i.quantity}×</b> {i.name}<span className="muted small"> {optionText(i.options)}</span></li>)}</ul>
                    {o.note && <div className="ticket-note">“{o.note}”</div>}
                    <div className="ticket-foot">
                      <span className="muted small">{vnd(o.total)}</span>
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

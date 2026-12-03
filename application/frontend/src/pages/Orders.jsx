import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { api } from '../api'
import StatusBadge from '../components/StatusBadge'
import { dateTime, vnd } from '../format'
import { useApp } from '../store'

export default function Orders() {
  const { onOrderEvent } = useApp()
  const [orders, setOrders] = useState(null)
  const [tab, setTab] = useState('active')
  useEffect(() => { api('/api/orders').then(setOrders).catch(() => setOrders([])) }, [])
  useEffect(() => onOrderEvent(({ order }) => setOrders((list) => list && (list.some((o) => o.id === order.id) ? list.map((o) => (o.id === order.id ? order : o)) : [order, ...list]))), [onOrderEvent])
  const active = (o) => ['pending', 'preparing', 'ready'].includes(o.status)
  const shown = (orders || []).filter((o) => (tab === 'active' ? active(o) : !active(o)))
  return (
    <div className="page narrow">
      <h1>Đơn của tôi</h1>
      <div className="chips">
        <button className={tab === 'active' ? 'chip active' : 'chip'} onClick={() => setTab('active')}>Đang xử lý ({(orders || []).filter(active).length})</button>
        <button className={tab === 'done' ? 'chip active' : 'chip'} onClick={() => setTab('done')}>Lịch sử</button>
      </div>
      {orders === null ? <div className="spinner" /> : shown.length === 0 ? (
        <div className="empty"><p>{tab === 'active' ? 'Không có đơn nào đang xử lý.' : 'Chưa có đơn nào.'}</p><Link to="/menu" className="btn btn-primary">Đặt món</Link></div>
      ) : (
        <div className="order-list">
          {shown.map((o) => (
            <Link key={o.id} to={`/orders/${o.code}`} className="order-row">
              <div className="order-thumbs">{o.items.slice(0, 3).map((i, k) => <span key={k} className="thumb-dot">{i.quantity}×</span>)}</div>
              <div className="grow">
                <div className="order-row-top"><b>{o.code}</b><StatusBadge status={o.status} /></div>
                <div className="muted small">{o.items.map((i) => `${i.quantity}× ${i.name}`).join(', ')}</div>
                <div className="muted small">{o.store?.name} · {dateTime(o.created_at)}</div>
              </div>
              <b>{vnd(o.total)}</b>
            </Link>
          ))}
        </div>
      )}
    </div>
  )
}

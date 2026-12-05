import { useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import StatusBadge from '../components/StatusBadge'
import { STATUS, optionText, time, vnd } from '../format'
import { useApp } from '../store'

const STEPS = ['pending', 'preparing', 'ready', 'completed']
const HINT = {
  pending: 'Quán đã nhận đơn và sẽ bắt đầu pha trong giây lát.',
  preparing: 'Barista đang pha món của bạn.',
  ready: 'Món đã sẵn sàng! Ghé quầy và đọc mã đơn để nhận.',
  completed: 'Cảm ơn bạn. Hẹn gặp lại!',
  cancelled: 'Đơn đã được hủy.',
}

export default function OrderDetail() {
  const { code } = useParams()
  const { onOrderEvent, toast, setUser } = useApp()
  const [order, setOrder] = useState(null)
  const [flash, setFlash] = useState(false)
  useEffect(() => { api(`/api/orders/${code}`).then(setOrder).catch((e) => toast(e.message, 'warn')) }, [code]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => onOrderEvent(({ order: o }) => {
    if (o.code === code) { setOrder(o); setFlash(true); setTimeout(() => setFlash(false), 1200) }
  }), [code, onOrderEvent])
  if (!order) return <div className="page"><div className="spinner" /></div>

  const idx = STEPS.indexOf(order.status)
  const at = (s) => order.events.find((e) => e.status === s)?.created_at
  const cancel = async () => {
    try { setOrder(await api(`/api/orders/${code}/cancel`, { method: 'POST' })); toast('Đã hủy đơn'); api('/api/auth/me').then(setUser) } catch (e) { toast(e.message, 'warn') }
  }
  return (
    <div className="page narrow">
      <Link to="/orders" className="link small">← Đơn của tôi</Link>
      <div className={`track-card ${flash ? 'flash' : ''}`}>
        <div className="track-head">
          <div><span className="muted small">Mã đơn</span><h1 className="code">{order.code}</h1></div>
          <StatusBadge status={order.status} />
        </div>
        <p className="track-hint">{HINT[order.status]}</p>
        <Link to={`/chat?order=${encodeURIComponent(order.code)}`} className="btn btn-ghost btn-sm">
          <Icon name="chat" size={16} /> Nhắn tin về đơn
        </Link>
        {order.status !== 'cancelled' && (
          <div className="stepper-track">
            {STEPS.map((s, i) => (
              <div key={s} className={`step ${i <= idx ? 'done' : ''} ${i === idx ? 'current' : ''}`}>
                <div className="step-dot">{i < idx || order.status === 'completed' ? <Icon name="check" size={14} /> : i + 1}</div>
                <div className="step-label">{STATUS[s].label}</div>
                <div className="muted small">{at(s) ? time(at(s)) : ''}</div>
              </div>
            ))}
          </div>
        )}
        <div className="live-note"><span className="live-dot" /> Cập nhật trực tiếp từ quầy pha chế</div>
      </div>

      <div className="card">
        <div className="card-title"><Icon name="pin" size={16} /> {order.store?.name}<span className="muted small">{order.store?.address}</span></div>
        {order.items.map((i, k) => (
          <div key={k} className="line"><div><b>{i.quantity}× {i.name}</b><div className="muted small">{optionText(i.options)}</div></div><span>{vnd(i.line_total)}</span></div>
        ))}
        {order.note && <div className="line muted small">Ghi chú: {order.note}</div>}
        <div className="sum-row"><span>Tạm tính</span><span>{vnd(order.subtotal)}</span></div>
        {order.discount > 0 && <div className="sum-row discount"><span>Giảm giá ({order.promo_code})</span><span>-{vnd(order.discount)}</span></div>}
        <div className="sum-row total"><span>Tổng cộng</span><span>{vnd(order.total)}</span></div>
        <div className="muted small">+{order.points_earned} điểm thưởng</div>
      </div>
      {order.status === 'pending' && <button className="btn btn-ghost danger" onClick={cancel}>Hủy đơn</button>}
    </div>
  )
}

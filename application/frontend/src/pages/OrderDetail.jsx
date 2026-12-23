import { useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { api, eventsUrl } from '../api'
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
  const { code: orderCode } = useParams()
  const code = orderCode.toUpperCase()
  const path = `/api/orders/${encodeURIComponent(code)}`
  const { user, onOrderEvent, toast, setUser } = useApp()
  const userId = user?.id
  const [order, setOrder] = useState(null)
  const [error, setError] = useState('')
  const [flash, setFlash] = useState(false)
  const [guestLive, setGuestLive] = useState(false)
  const isGuest = order?.user_id === null && !order.account_deleted
  const status = order?.status
  const active = ['pending', 'preparing', 'ready'].includes(status)
  const watchGuest = isGuest && order.code === code && active && !['staff', 'admin'].includes(user?.role)

  useEffect(() => {
    const request = new AbortController()
    setOrder(null)
    setError('')
    api(path, { signal: request.signal }).then((data) => {
      if (!request.signal.aborted) setOrder(data)
    }).catch((e) => {
      if (!request.signal.aborted) setError(e.message)
    })
    return () => request.abort()
  }, [path, userId])

  useEffect(() => {
    const update = ({ order: next }) => {
      if (next.code !== code) return
      setOrder(next)
      setFlash(true)
      setTimeout(() => setFlash(false), 1200)
    }
    if (!watchGuest) return onOrderEvent(update)

    const request = new AbortController()
    const refresh = () => {
      api(path, { signal: request.signal }).then((data) => {
        if (request.signal.aborted) return
        // A delayed HTTP response must not overwrite a newer live update.
        setOrder((current) => current?.code === code && data.events.length > current.events.length ? data : current)
      }).catch(() => {})
    }
    let timer = setInterval(refresh, 5000)
    const source = new EventSource(eventsUrl(path), { withCredentials: true })
    source.addEventListener('order.updated', (event) => update(JSON.parse(event.data)))
    source.addEventListener('ready', () => {
      clearInterval(timer)
      timer = null
      setGuestLive(true)
      refresh()
    })
    source.onerror = () => {
      setGuestLive(false)
      if (!timer) timer = setInterval(refresh, 5000)
    }
    return () => {
      source.close()
      clearInterval(timer)
      request.abort()
      setGuestLive(false)
    }
  }, [code, path, watchGuest, onOrderEvent])

  if (error) return <div className="page narrow"><p role="alert">{error}</p><Link to="/menu" className="link">← Thực đơn</Link></div>
  if (order?.code !== code) return <div className="page"><div className="spinner" /></div>

  const idx = STEPS.indexOf(order.status)
  const at = (s) => order.events.find((e) => e.status === s)?.created_at
  const canCancel = isGuest ? !user || user.role === 'customer' : userId === order.user_id
  const cancel = async () => {
    try {
      setOrder(await api(`${path}/cancel`, { method: 'POST' }))
      toast('Đã hủy đơn')
      if (!isGuest) api('/api/auth/me').then(setUser).catch(() => {})
    } catch (e) { toast(e.message, 'warn') }
  }
  return (
    <div className="page narrow">
      {isGuest ? <Link to="/menu" className="link small">← Thực đơn</Link> : <Link to="/orders" className="link small">← Đơn của tôi</Link>}
      <div className={`track-card ${flash ? 'flash' : ''}`}>
        <div className="track-head">
          <div><span className="muted small">Mã đơn</span><h1 className="code">{order.code}</h1></div>
          <StatusBadge status={order.status} />
        </div>
        <p className="track-hint">{HINT[order.status]}</p>
        {!isGuest && !order.account_deleted && (
          <Link to={`/chat?order=${encodeURIComponent(order.code)}`} className="btn btn-ghost btn-sm">
            <Icon name="chat" size={16} /> Nhắn tin về đơn
          </Link>
        )}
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
        {active && (!watchGuest || guestLive) && (
          <div className="live-note"><span className="live-dot" /> Cập nhật trực tiếp từ quầy pha chế</div>
        )}
        {isGuest && active && <div className="live-note">Giữ trang này để theo dõi đơn trên cùng trình duyệt.</div>}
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
        {status !== 'cancelled' && order.points_earned > 0 && <div className="muted small">+{order.points_earned} điểm thưởng</div>}
      </div>
      {status === 'pending' && canCancel && <button className="btn btn-ghost danger" onClick={cancel}>Hủy đơn</button>}
    </div>
  )
}

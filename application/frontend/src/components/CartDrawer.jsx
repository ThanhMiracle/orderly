import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { api } from '../api'
import { optionText, vnd } from '../format'
import { useApp } from '../store'
import Icon from './Icon'

export default function CartDrawer() {
  const { cart, cartOpen, setCartOpen, setQty, cartTotal, clearCart, user, toast, setUser } = useApp()
  const [stores, setStores] = useState([])
  const [storeId, setStoreId] = useState(null)
  const [code, setCode] = useState('')
  const [promo, setPromo] = useState(null)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const nav = useNavigate()

  useEffect(() => {
    if (cartOpen && !stores.length) api('/api/stores').then((s) => { setStores(s); setStoreId((id) => id || s[0]?.id) }).catch(() => {})
  }, [cartOpen]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setPromo(null) }, [cartTotal])

  const applyPromo = async () => {
    if (!user) { toast('Đăng nhập để dùng mã giảm giá', 'warn'); return }
    try { setPromo(await api('/api/promotions/validate', { method: 'POST', body: { code, subtotal: cartTotal } })) }
    catch (e) { setPromo(null); toast(e.message, 'warn') }
  }
  const checkout = async () => {
    if (!user) { setCartOpen(false); nav('/login?next=checkout'); return }
    setBusy(true)
    try {
      const order = await api('/api/orders', {
        method: 'POST',
        body: { store_id: storeId, note, promo_code: promo?.code, items: cart.map((l) => ({ item_id: l.item_id, quantity: l.quantity, options: l.options })) },
      })
      clearCart(); setPromo(null); setCode(''); setNote(''); setCartOpen(false)
      api('/api/auth/me').then(setUser).catch(() => {})
      toast(`Đặt đơn ${order.code} thành công`)
      nav(`/orders/${order.code}`)
    } catch (e) { toast(e.message, 'warn') } finally { setBusy(false) }
  }

  const discount = promo?.discount || 0
  return (
    <>
      <div className={`drawer-backdrop ${cartOpen ? 'show' : ''}`} onClick={() => setCartOpen(false)} />
      <aside className={`drawer ${cartOpen ? 'open' : ''}`} aria-hidden={!cartOpen}>
        <div className="drawer-head">
          <h3>Giỏ hàng</h3>
          <button className="icon-btn" onClick={() => setCartOpen(false)}><Icon name="x" /></button>
        </div>
        {cart.length === 0 ? (
          <div className="drawer-empty">
            <div className="empty-cup"><Icon name="coffee" size={40} /></div>
            <p>Giỏ hàng đang trống</p>
            <button className="btn btn-primary" onClick={() => { setCartOpen(false); nav('/menu') }}>Xem thực đơn</button>
          </div>
        ) : (
          <>
            <div className="drawer-body">
              {cart.map((l) => (
                <div className="cart-line" key={l.key}>
                  <img src={l.image_url} alt="" />
                  <div className="grow">
                    <b>{l.name}</b>
                    <div className="muted small">{optionText(l.options)}</div>
                    <div className="cart-line-foot">
                      <div className="stepper stepper-sm">
                        <button onClick={() => setQty(l.key, l.quantity - 1)}><Icon name="minus" size={14} /></button>
                        <span>{l.quantity}</span>
                        <button onClick={() => setQty(l.key, l.quantity + 1)}><Icon name="plus" size={14} /></button>
                      </div>
                      <b>{vnd(l.unit * l.quantity)}</b>
                    </div>
                  </div>
                </div>
              ))}
              <label className="field-label">Lấy tại cửa hàng</label>
              <div className="store-pick">
                {stores.map((s) => (
                  <button key={s.id} className={`store-opt ${s.id === storeId ? 'active' : ''}`} onClick={() => setStoreId(s.id)}>
                    <Icon name="pin" size={16} /><div><b>{s.name}</b><span>{s.address}</span></div>
                  </button>
                ))}
              </div>
              <label className="field-label">Ghi chú</label>
              <input placeholder="Ví dụ: lấy lúc 8 giờ, ít ngọt" value={note} onChange={(e) => setNote(e.target.value)} />
              <label className="field-label">Mã giảm giá</label>
              <div className="row">
                <input placeholder="CHAOBAN, HAPPYHOUR…" value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} />
                <button className="btn btn-ghost" onClick={applyPromo} disabled={!code}>Áp dụng</button>
              </div>
              {promo && <div className="promo-ok"><Icon name="tag" size={14} /> {promo.description}</div>}
            </div>
            <div className="drawer-foot">
              <div className="sum-row"><span>Tạm tính</span><span>{vnd(cartTotal)}</span></div>
              {discount > 0 && <div className="sum-row discount"><span>Giảm giá</span><span>-{vnd(discount)}</span></div>}
              <div className="sum-row total"><span>Tổng cộng</span><span>{vnd(cartTotal - discount)}</span></div>
              <div className="muted small">Bạn nhận {Math.floor((cartTotal - discount) / 10000)} điểm thưởng</div>
              <button className="btn btn-primary btn-block" disabled={busy} onClick={checkout}>{user ? (busy ? 'Đang đặt…' : 'Đặt đơn') : 'Đăng nhập để đặt'}</button>
            </div>
          </>
        )}
      </aside>
    </>
  )
}

import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { api } from '../api'
import { optionText, vnd } from '../format'
import { useApp } from '../store'
import Icon from './Icon'

export default function CartDrawer() {
  const { cart, cartOpen, setCartOpen, setQty, cartTotal, clearCart, user, toast, setUser } = useApp()
  const [stores, setStores] = useState(null)
  const [storeId, setStoreId] = useState(null)
  const [code, setCode] = useState('')
  const [promo, setPromo] = useState(null)
  const [note, setNote] = useState('')
  const [guestName, setGuestName] = useState('')
  const [guestPhone, setGuestPhone] = useState('')
  const [busy, setBusy] = useState(false)
  const nav = useNavigate()
  const userId = user?.id

  useEffect(() => {
    if (!cartOpen) return
    const controller = new AbortController()
    setStores(null)
    api('/api/stores', { signal: controller.signal }).then((list) => {
      setStores(list)
      setStoreId((id) => list.some((s) => s.id === id) ? id : list[0]?.id)
    }).catch(() => {
      if (!controller.signal.aborted) toast('Không tải được danh sách chi nhánh', 'warn')
    })
    return () => controller.abort()
  }, [cartOpen, toast])
  useEffect(() => { setPromo(null) }, [cartTotal, userId])

  const applyPromo = async () => {
    try { setPromo(await api('/api/promotions/validate', { method: 'POST', body: { code, subtotal: cartTotal } })) }
    catch (e) { setPromo(null); toast(e.message, 'warn') }
  }

  const handlePromoKey = (e) => {
    if (e.key !== 'Enter') return
    e.preventDefault()
    if (code) applyPromo()
  }

  const checkout = async (e) => {
    e.preventDefault()
    if (busy || !stores || !storeId || user === undefined) return
    setBusy(true)
    try {
      const order = await api('/api/orders', {
        method: 'POST',
        body: {
          store_id: storeId,
          note,
          items: cart.map((l) => ({ item_id: l.item_id, quantity: l.quantity, options: l.options })),
          ...(user ? { promo_code: promo?.code } : { guest_name: guestName.trim(), guest_phone: guestPhone.trim() }),
        },
      })
      clearCart(); setPromo(null); setCode(''); setNote(''); setCartOpen(false)
      setGuestName(''); setGuestPhone('')
      if (order.user_id !== null) api('/api/auth/me').then(setUser).catch(() => {})
      toast(`Đặt đơn ${order.code} thành công`)
      nav(`/orders/${order.code}`)
    } catch (e) { toast(e.message, 'warn') } finally { setBusy(false) }
  }

  const discount = user ? promo?.discount || 0 : 0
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
            <form className="drawer-body" id="checkout-form" onSubmit={checkout}>
              {cart.map((l) => (
                <div className="cart-line" key={l.key}>
                  <img src={l.image_url} alt="" />
                  <div className="grow">
                    <b>{l.name}</b>
                    <div className="muted small">{optionText(l.options)}</div>
                    <div className="cart-line-foot">
                      <div className="stepper stepper-sm">
                        <button type="button" onClick={() => setQty(l.key, l.quantity - 1)}><Icon name="minus" size={14} /></button>
                        <span>{l.quantity}</span>
                        <button type="button" onClick={() => setQty(l.key, l.quantity + 1)}><Icon name="plus" size={14} /></button>
                      </div>
                      <b>{vnd(l.unit * l.quantity)}</b>
                    </div>
                  </div>
                </div>
              ))}
              <label className="field-label">Lấy tại cửa hàng</label>
              <div className="store-pick">
                {stores?.length === 0 && <span className="muted small">Chưa có chi nhánh nhận đơn.</span>}
                {stores?.map((s) => (
                  <button type="button" key={s.id} className={`store-opt ${s.id === storeId ? 'active' : ''}`} onClick={() => setStoreId(s.id)}>
                    <Icon name="pin" size={16} /><div><b>{s.name}</b><span>{s.address}</span></div>
                  </button>
                ))}
              </div>
              {user === null && (
                <>
                  <label className="field-label" htmlFor="checkout-name">Họ tên</label>
                  <input id="checkout-name" autoComplete="name" required maxLength={80} value={guestName} onChange={(e) => setGuestName(e.target.value)} />
                  <label className="field-label" htmlFor="checkout-phone">Số điện thoại</label>
                  <input id="checkout-phone" type="tel" autoComplete="tel" required maxLength={25} value={guestPhone} onChange={(e) => setGuestPhone(e.target.value)} />
                </>
              )}
              <label className="field-label" htmlFor="checkout-note">Ghi chú</label>
              <input id="checkout-note" placeholder="Ví dụ: lấy lúc 8 giờ, ít ngọt" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
              {user && (
                <>
                  <label className="field-label" htmlFor="checkout-promo">Mã giảm giá</label>
                  <div className="row">
                    <input id="checkout-promo" placeholder="CHAOBAN, HAPPYHOUR…" value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} onKeyDown={handlePromoKey} />
                    <button type="button" className="btn btn-ghost" onClick={applyPromo} disabled={!code}>Áp dụng</button>
                  </div>
                  {promo && <div className="promo-ok"><Icon name="tag" size={14} /> {promo.description}</div>}
                </>
              )}
            </form>
            <div className="drawer-foot">
              <div className="sum-row"><span>Tạm tính</span><span>{vnd(cartTotal)}</span></div>
              {discount > 0 && <div className="sum-row discount"><span>Giảm giá</span><span>-{vnd(discount)}</span></div>}
              <div className="sum-row total"><span>Tổng cộng</span><span>{vnd(cartTotal - discount)}</span></div>
              {user && <div className="muted small">Bạn nhận {Math.floor((cartTotal - discount) / 10000)} điểm thưởng</div>}
              {user === null && (
                <div className="muted small">
                  <Link className="link" to="/register?next=checkout" onClick={() => setCartOpen(false)}>Đăng ký</Link> hoặc{' '}
                  <Link className="link" to="/login?next=checkout" onClick={() => setCartOpen(false)}>đăng nhập</Link> để tích điểm.
                </div>
              )}
              <button type="submit" form="checkout-form" className="btn btn-primary btn-block" disabled={busy || !stores || !storeId || user === undefined}>{busy ? 'Đang đặt…' : 'Đặt đơn'}</button>
            </div>
          </>
        )}
      </aside>
    </>
  )
}

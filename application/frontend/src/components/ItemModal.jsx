import { useEffect, useState } from 'react'
import { api } from '../api'
import { SIZE_EXTRA, ago, vnd } from '../format'
import { useApp } from '../store'
import Icon from './Icon'
import Stars from './Stars'

const SUGAR = ['0%', '30%', '50%', '70%', '100%']
const ICE = ['0%', '50%', '100%']

function Choice({ label, values, value, onChange, render }) {
  return (
    <div className="choice">
      <div className="choice-label">{label}</div>
      <div className="segmented">
        {values.map((v) => (
          <button key={v} className={v === value ? 'active' : ''} onClick={() => onChange(v)}>{render ? render(v) : v}</button>
        ))}
      </div>
    </div>
  )
}

export default function ItemModal({ item, onClose }) {
  const { addToCart, toast, setCartOpen, user } = useApp()
  const [detail, setDetail] = useState(null)
  const [opts, setOpts] = useState({ size: 'M', sugar: '100%', ice: '100%' })
  const [qty, setQty] = useState(1)
  const [myRating, setMyRating] = useState(0)
  const [comment, setComment] = useState('')
  const isDrink = item.category_id !== 4

  const load = () => api(`/api/menu/items/${item.id}`).then(setDetail).catch(() => {})
  useEffect(() => { load() }, [item.id]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    const onKey = (e) => e.key === 'Escape' && onClose()
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const unit = Math.max(item.price + (isDrink ? SIZE_EXTRA[opts.size] : 0), 0)
  const add = () => {
    addToCart(item, isDrink ? opts : { size: 'M', sugar: '100%', ice: '100%' }, qty)
    toast(`Đã thêm ${qty} ${item.name}`)
    onClose(); setCartOpen(true)
  }
  const review = async () => {
    try {
      await api(`/api/menu/items/${item.id}/reviews`, { method: 'POST', body: { rating: myRating, comment } })
      toast('Cảm ơn bạn đã đánh giá'); setComment(''); setMyRating(0); load()
    } catch (e) { toast(e.message, 'warn') }
  }

  return (
    <div className="overlay" onClick={onClose}>
      <div className="modal" onClick={(e) => e.stopPropagation()}>
        <button className="icon-btn modal-close" onClick={onClose}><Icon name="x" /></button>
        <div className="modal-grid">
          <div className="modal-img"><img src={item.image_url} alt={item.name} /></div>
          <div className="modal-body">
            <h2>{item.name}</h2>
            {item.review_count > 0 && <div className="rating"><Stars value={item.rating} /> <b>{item.rating}</b> <span className="muted">· {item.review_count} đánh giá</span></div>}
            <p className="muted">{item.description}</p>
            {isDrink && (
              <>
                <Choice label="Kích cỡ" values={['S', 'M', 'L']} value={opts.size} onChange={(size) => setOpts({ ...opts, size })}
                  render={(v) => <>{v}<small>{SIZE_EXTRA[v] > 0 ? ` +${SIZE_EXTRA[v] / 1000}k` : SIZE_EXTRA[v] < 0 ? ` ${SIZE_EXTRA[v] / 1000}k` : ''}</small></>} />
                <Choice label="Lượng đường" values={SUGAR} value={opts.sugar} onChange={(sugar) => setOpts({ ...opts, sugar })} />
                <Choice label="Lượng đá" values={ICE} value={opts.ice} onChange={(ice) => setOpts({ ...opts, ice })} />
              </>
            )}
            <div className="modal-actions">
              <div className="stepper">
                <button onClick={() => setQty(Math.max(1, qty - 1))}><Icon name="minus" size={16} /></button>
                <span>{qty}</span>
                <button onClick={() => setQty(Math.min(20, qty + 1))}><Icon name="plus" size={16} /></button>
              </div>
              <button className="btn btn-primary grow" onClick={add}>Thêm vào giỏ · {vnd(unit * qty)}</button>
            </div>
            <div className="reviews">
              <h4>Đánh giá</h4>
              {user && (
                <div className="review-form">
                  <Stars value={myRating} size={20} onPick={setMyRating} />
                  {myRating > 0 && (
                    <div className="row">
                      <input placeholder="Cảm nhận của bạn (không bắt buộc)" value={comment} onChange={(e) => setComment(e.target.value)} />
                      <button className="btn btn-dark btn-sm" onClick={review}>Gửi</button>
                    </div>
                  )}
                </div>
              )}
              {detail?.reviews?.slice(0, 4).map((r) => (
                <div key={r.id} className="review">
                  <div className="review-head"><b>{r.full_name}</b><Stars value={r.rating} size={11} /><span className="muted small">{ago(r.created_at)}</span></div>
                  {r.comment && <p>{r.comment}</p>}
                </div>
              ))}
              {detail && detail.reviews.length === 0 && <p className="muted small">Chưa có đánh giá.</p>}
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}

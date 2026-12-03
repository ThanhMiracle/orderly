import { vnd } from '../format'
import { useApp } from '../store'
import Icon from './Icon'
import Stars from './Stars'

export default function ItemCard({ item, onOpen, sold }) {
  const { favorites, toggleFavorite } = useApp()
  const fav = favorites.includes(item.id)
  return (
    <article className={`item-card ${item.is_available ? '' : 'sold-out'}`} onClick={() => item.is_available && onOpen(item)}>
      <div className="item-img">
        <img src={item.image_url || '/img/placeholder.svg'} alt={item.name} loading="lazy" />
        {item.tags?.map((t) => <span key={t} className={`tag tag-${t.toLowerCase() === 'mới' ? 'new' : 'hot'}`}>{t}</span>)}
        <button className={`fav ${fav ? 'on' : ''}`} onClick={(e) => { e.stopPropagation(); toggleFavorite(item.id) }} aria-label="Yêu thích">
          <Icon name="heart" size={18} fill={fav ? 'currentColor' : 'none'} />
        </button>
        {!item.is_available && <div className="sold-out-label">Tạm hết</div>}
      </div>
      <div className="item-body">
        <h3>{item.name}</h3>
        <p>{item.description}</p>
        <div className="item-meta">
          {item.review_count > 0 ? <span className="rating"><Stars value={item.rating} size={12} /> {item.rating} ({item.review_count})</span> : <span />}
          {sold ? <span className="muted small">Đã bán {sold}</span> : null}
        </div>
        <div className="item-foot">
          <b className="price">{vnd(item.price)}</b>
          <span className="add-btn"><Icon name="plus" size={18} /></span>
        </div>
      </div>
    </article>
  )
}

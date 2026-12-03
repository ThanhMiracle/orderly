import { useEffect, useMemo, useState } from 'react'
import { api } from '../api'
import Icon from '../components/Icon'
import ItemCard from '../components/ItemCard'
import ItemModal from '../components/ItemModal'
import { useApp } from '../store'

export default function Menu() {
  const { favorites } = useApp()
  const [menu, setMenu] = useState(null)
  const [cat, setCat] = useState('all')
  const [q, setQ] = useState('')
  const [sort, setSort] = useState('default')
  const [open, setOpen] = useState(null)
  useEffect(() => { api('/api/menu').then(setMenu).catch(() => setMenu({ categories: [], items: [] })) }, [])

  const items = useMemo(() => {
    if (!menu) return []
    const norm = (s) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/đ/g, 'd').toLowerCase()
    let list = menu.items.filter((i) => (cat === 'all' || (cat === 'fav' ? favorites.includes(i.id) : i.category_id === cat)) && (!q || norm(i.name + ' ' + i.description).includes(norm(q))))
    if (sort === 'price-asc') list = [...list].sort((a, b) => a.price - b.price)
    if (sort === 'price-desc') list = [...list].sort((a, b) => b.price - a.price)
    if (sort === 'rating') list = [...list].sort((a, b) => b.rating - a.rating)
    return list
  }, [menu, cat, q, sort, favorites])

  return (
    <div className="page">
      <div className="menu-head">
        <div><h1>Thực đơn</h1><p className="muted">Pha mới mỗi ngày. Chạm vào món để chọn size, đường và đá.</p></div>
        <div className="search"><Icon name="search" size={18} /><input placeholder="Tìm món… (vd: dao, matcha)" value={q} onChange={(e) => setQ(e.target.value)} /></div>
      </div>
      <div className="toolbar">
        <div className="chips">
          <button className={cat === 'all' ? 'chip active' : 'chip'} onClick={() => setCat('all')}>Tất cả</button>
          {menu?.categories.map((c) => <button key={c.id} className={cat === c.id ? 'chip active' : 'chip'} onClick={() => setCat(c.id)}>{c.name}</button>)}
          <button className={cat === 'fav' ? 'chip active' : 'chip'} onClick={() => setCat('fav')}><Icon name="heart" size={14} /> Yêu thích</button>
        </div>
        <select value={sort} onChange={(e) => setSort(e.target.value)}>
          <option value="default">Sắp xếp: mặc định</option>
          <option value="price-asc">Giá thấp đến cao</option>
          <option value="price-desc">Giá cao đến thấp</option>
          <option value="rating">Đánh giá cao nhất</option>
        </select>
      </div>
      {!menu ? <div className="grid">{Array.from({ length: 8 }).map((_, i) => <div key={i} className="item-card skeleton" />)}</div> : (
        items.length ? <div className="grid">{items.map((i) => <ItemCard key={i.id} item={i} onOpen={setOpen} />)}</div>
          : <div className="empty"><p>Không có món nào khớp.</p></div>
      )}
      {open && <ItemModal item={open} onClose={() => setOpen(null)} />}
    </div>
  )
}

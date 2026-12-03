import { useEffect, useState } from 'react'
import { api } from '../api'
import Icon from '../components/Icon'
import ItemCard from '../components/ItemCard'
import ItemModal from '../components/ItemModal'
import { vnd } from '../format'
import { useApp } from '../store'

export default function Account() {
  const { user, favorites } = useApp()
  const [items, setItems] = useState([])
  const [orders, setOrders] = useState([])
  const [open, setOpen] = useState(null)
  useEffect(() => {
    api('/api/menu').then((m) => setItems(m.items)).catch(() => {})
    api('/api/orders').then(setOrders).catch(() => {})
  }, [])
  const spent = orders.filter((o) => o.status !== 'cancelled').reduce((s, o) => s + o.total, 0)
  const tier = user.points >= 500 ? 'Vàng' : user.points >= 200 ? 'Bạc' : 'Thành viên'
  const next = user.points >= 500 ? null : user.points >= 200 ? 500 : 200
  return (
    <div className="page">
      <div className="member-card">
        <div><span className="muted-light small">Hạng {tier}</span><h2>{user.full_name}</h2><span className="muted-light small">{user.email}</span></div>
        <div className="points"><b>{user.points}</b><span>điểm</span></div>
        {next && <div className="tier-bar"><div style={{ width: `${(user.points / next) * 100}%` }} /><span>Còn {next - user.points} điểm để lên hạng tiếp theo</span></div>}
      </div>
      <div className="kpis">
        <div className="kpi"><Icon name="receipt" /><b>{orders.length}</b><span>đơn đã đặt</span></div>
        <div className="kpi"><Icon name="chart" /><b>{vnd(spent)}</b><span>đã chi tiêu</span></div>
        <div className="kpi"><Icon name="heart" /><b>{favorites.length}</b><span>món yêu thích</span></div>
      </div>
      <div className="section-head"><h2>Món yêu thích</h2></div>
      {favorites.length ? <div className="grid">{items.filter((i) => favorites.includes(i.id)).map((i) => <ItemCard key={i.id} item={i} onOpen={setOpen} />)}</div>
        : <p className="muted">Nhấn biểu tượng trái tim trên món để lưu vào đây.</p>}
      {open && <ItemModal item={open} onClose={() => setOpen(null)} />}
    </div>
  )
}

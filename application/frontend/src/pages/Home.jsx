import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import ItemCard from '../components/ItemCard'
import ItemModal from '../components/ItemModal'

export default function Home() {
  const [popular, setPopular] = useState([])
  const [featured, setFeatured] = useState([])
  const [stores, setStores] = useState([])
  const [open, setOpen] = useState(null)
  useEffect(() => {
    api('/api/menu/popular?limit=4').then(setPopular).catch(() => {})
    api('/api/menu').then((m) => setFeatured(m.items.filter((i) => i.is_featured).slice(0, 4))).catch(() => {})
    api('/api/stores').then(setStores).catch(() => {})
  }, [])
  return (
    <>
      <section className="hero">
        <div className="hero-inner">
          <div className="hero-text">
            <span className="eyebrow"><Icon name="bolt" size={14} /> Đặt trước, không phải xếp hàng</span>
            <h1>Ly cà phê của bạn,<br /><em>sẵn sàng</em> khi bạn tới.</h1>
            <p>Chọn món, chỉnh đường đá theo ý, theo dõi quầy pha chế theo thời gian thực và ghé lấy tại chi nhánh Orderly bạn chọn.</p>
            <div className="hero-cta">
              <Link to="/menu" className="btn btn-primary btn-lg">Đặt ngay <Icon name="arrow" size={18} /></Link>
              <span className="hero-promo"><Icon name="gift" size={16} /> Nhập <b>CHAOBAN</b> giảm 20% đơn đầu</span>
            </div>
            <div className="hero-stats">
              <div><b>~5 phút</b><span>thời gian pha trung bình</span></div>
              <div><b>4.6★</b><span>từ khách hàng</span></div>
              {stores.length > 0 && <div><b>{stores.length}</b><span>chi nhánh Orderly</span></div>}
            </div>
          </div>
          <div className="hero-art">
            <img className="hero-cup c1" src="/img/hero/tra-dao.svg" alt="" />
            <img className="hero-cup c2" src="/img/hero/ca-phe-sua-da.svg" alt="" />
            <img className="hero-cup c3" src="/img/hero/matcha-latte.svg" alt="" />
          </div>
        </div>
      </section>

      <section className="page">
        <div className="section-head"><h2>Bán chạy nhất</h2><Link to="/menu" className="link">Xem cả thực đơn <Icon name="arrow" size={16} /></Link></div>
        <div className="grid">{popular.map((i) => <ItemCard key={i.id} item={i} sold={i.sold} onOpen={setOpen} />)}</div>

        <div className="section-head"><h2>Gợi ý từ barista</h2></div>
        <div className="grid">{featured.map((i) => <ItemCard key={i.id} item={i} onOpen={setOpen} />)}</div>

        <div className="how">
          {[['coffee', 'Chọn món', 'Size, đường, đá theo đúng khẩu vị.'], ['bolt', 'Theo dõi trực tiếp', 'Biết ngay khi quầy bắt đầu pha và khi ly đã xong.'], ['gift', 'Tích điểm', 'Thành viên nhận 1 điểm cho mỗi 10.000đ.']].map(([ic, t, d]) => (
            <div key={t} className="how-step"><span className="how-icon"><Icon name={ic} size={22} /></span><b>{t}</b><p>{d}</p></div>
          ))}
        </div>

        <div className="section-head"><h2>Cửa hàng</h2></div>
        <div className="stores">
          {stores.map((s) => (
            <div key={s.id} className="store-card"><Icon name="pin" /><div><b>{s.name}</b><p>{s.address}</p><span className="muted small"><Icon name="clock" size={13} /> {s.open_hours}</span></div></div>
          ))}
        </div>
      </section>
      {open && <ItemModal item={open} onClose={() => setOpen(null)} />}
    </>
  )
}

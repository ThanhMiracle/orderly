import { useEffect, useRef, useState } from 'react'
import { NavLink, Route, Routes } from 'react-router-dom'
import { api } from '../api'
import BarChart from '../components/BarChart'
import Icon from '../components/Icon'
import { dateTime, vnd } from '../format'
import { useApp } from '../store'
import AdminStores from './AdminStores'

export default function Admin() {
  return (
    <div className="page wide admin">
      <aside className="admin-nav">
        <NavLink end to="/admin"><Icon name="chart" size={18} /> Tổng quan</NavLink>
        <NavLink to="/admin/items"><Icon name="coffee" size={18} /> Thực đơn</NavLink>
        <NavLink to="/admin/stores"><Icon name="pin" size={18} /> Chi nhánh</NavLink>
        <NavLink to="/admin/promotions"><Icon name="tag" size={18} /> Khuyến mãi</NavLink>
        <NavLink to="/admin/users"><Icon name="users" size={18} /> Người dùng</NavLink>
      </aside>
      <div className="admin-main">
        <Routes>
          <Route index element={<Dashboard />} />
          <Route path="items" element={<Items />} />
          <Route path="stores" element={<AdminStores />} />
          <Route path="promotions" element={<Promotions />} />
          <Route path="users" element={<Users />} />
        </Routes>
      </div>
    </div>
  )
}

function Dashboard() {
  const { onOrderEvent } = useApp()
  const [s, setS] = useState(null)
  const load = () => api('/api/admin/stats?days=14').then(setS).catch(() => {})
  useEffect(() => { load() }, [])
  useEffect(() => onOrderEvent(() => setTimeout(load, 600)), [onOrderEvent])
  if (!s) return <div className="spinner" />
  const maxStore = Math.max(1, ...s.by_store.map((x) => x.revenue))
  return (
    <>
      <div className="admin-title"><h1>Tổng quan</h1><span className="muted">14 ngày gần nhất · cập nhật trực tiếp</span></div>
      <div className="kpis four">
        <div className="kpi"><Icon name="chart" /><b>{vnd(s.total_revenue)}</b><span>doanh thu</span></div>
        <div className="kpi"><Icon name="receipt" /><b>{s.total_orders}</b><span>đơn hoàn tất</span></div>
        <div className="kpi"><Icon name="coffee" /><b>{vnd(s.avg_ticket)}</b><span>giá trị trung bình</span></div>
        <div className="kpi"><Icon name="users" /><b>{s.customers}</b><span>khách hàng</span></div>
      </div>
      <div className="admin-grid">
        <div className="card span2">
          <div className="card-title">Doanh thu theo ngày</div>
          <BarChart data={s.daily.map((d) => ({ ...d, label: new Date(d.day).getDate() + '/' + (new Date(d.day).getMonth() + 1) }))} valueKey="revenue" labelKey="label" format={vnd} />
        </div>
        <div className="card">
          <div className="card-title">Đang xử lý</div>
          <div className="live-stats">
            <div><b className="amber">{s.live.pending}</b><span>chờ xác nhận</span></div>
            <div><b className="blue">{s.live.preparing}</b><span>đang pha</span></div>
            <div><b className="green">{s.live.ready}</b><span>chờ lấy</span></div>
          </div>
          <div className="card-title mt">Theo cửa hàng</div>
          {s.by_store.map((x) => (
            <div key={x.name} className="hbar"><div className="hbar-top"><span>{x.name.replace('Orderly ', '')}</span><b>{vnd(x.revenue)}</b></div><div className="hbar-track"><div style={{ width: `${(x.revenue / maxStore) * 100}%` }} /></div></div>
          ))}
        </div>
        <div className="card span3">
          <div className="card-title">Món bán chạy</div>
          <table className="table">
            <thead><tr><th>#</th><th>Món</th><th>Số ly</th><th>Doanh thu</th></tr></thead>
            <tbody>{s.top_items.map((t, i) => <tr key={t.name}><td>{i + 1}</td><td>{t.name}</td><td>{t.qty}</td><td>{vnd(t.revenue)}</td></tr>)}</tbody>
          </table>
        </div>
      </div>
    </>
  )
}

const EMPTY = { name: '', description: '', price: 35000, category_id: 1, image_url: '', is_available: true, is_featured: false, tags: [] }

function Items() {
  const { toast } = useApp()
  const [items, setItems] = useState([])
  const [cats, setCats] = useState([])
  const [edit, setEdit] = useState(null)
  const fileRef = useRef()
  const load = () => api('/api/admin/items').then(setItems)
  useEffect(() => { load(); api('/api/admin/categories').then(setCats) }, [])

  const toggle = async (i) => {
    await api(`/api/admin/items/${i.id}/availability`, { method: 'PATCH', body: { is_available: !i.is_available } })
    toast(i.is_available ? `${i.name}: tạm hết` : `${i.name}: bán lại`); load()
  }
  const upload = async (file) => {
    const form = new FormData(); form.append('file', file)
    try { const { url } = await api('/api/admin/uploads', { method: 'POST', form }); setEdit((e) => ({ ...e, image_url: url })); toast('Đã tải ảnh lên') } catch (e) { toast(e.message, 'warn') }
  }
  const save = async () => {
    const body = { ...edit, price: Number(edit.price), category_id: Number(edit.category_id), image_url: edit.image_url || null }
    try {
      await api(edit.id ? `/api/admin/items/${edit.id}` : '/api/admin/items', { method: edit.id ? 'PUT' : 'POST', body })
      toast(edit.id ? 'Đã lưu món' : 'Đã thêm món'); setEdit(null); load()
    } catch (e) { toast(e.message, 'warn') }
  }
  return (
    <>
      <div className="admin-title"><h1>Thực đơn</h1><button className="btn btn-primary" onClick={() => setEdit(EMPTY)}><Icon name="plus" size={16} /> Thêm món</button></div>
      <div className="card flush">
        <table className="table">
          <thead><tr><th></th><th>Món</th><th>Danh mục</th><th>Giá</th><th>Trạng thái</th><th></th></tr></thead>
          <tbody>
            {items.map((i) => (
              <tr key={i.id}>
                <td><img className="table-img" src={i.image_url || '/img/placeholder.svg'} alt="" /></td>
                <td><b>{i.name}</b>{i.is_featured && <span className="pill pill-amber ml">Gợi ý</span>}<div className="muted small clamp">{i.description}</div></td>
                <td>{cats.find((c) => c.id === i.category_id)?.name}</td>
                <td>{vnd(i.price)}</td>
                <td><button className={`switch ${i.is_available ? 'on' : ''}`} onClick={() => toggle(i)}><span /></button> <span className="small">{i.is_available ? 'Đang bán' : 'Tạm hết'}</span></td>
                <td><button className="icon-btn" onClick={() => setEdit({ ...i, image_url: i.image_url || '' })}><Icon name="edit" size={16} /></button></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {edit && (
        <div className="overlay" onClick={() => setEdit(null)}>
          <div className="modal modal-sm" onClick={(e) => e.stopPropagation()}>
            <button className="icon-btn modal-close" onClick={() => setEdit(null)}><Icon name="x" /></button>
            <h2>{edit.id ? 'Sửa món' : 'Thêm món'}</h2>
            <div className="form">
              <div className="upload" onClick={() => fileRef.current.click()}>
                {edit.image_url ? <img src={edit.image_url} alt="" /> : <div className="upload-empty"><Icon name="upload" /><span>Tải ảnh lên (tối đa 2 MB)</span></div>}
                <input ref={fileRef} type="file" accept="image/*" hidden onChange={(e) => e.target.files[0] && upload(e.target.files[0])} />
              </div>
              <label>Tên món<input value={edit.name} onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></label>
              <label>Mô tả<textarea rows={2} value={edit.description} onChange={(e) => setEdit({ ...edit, description: e.target.value })} /></label>
              <div className="row">
                <label className="grow">Giá (đ)<input type="number" step={1000} value={edit.price} onChange={(e) => setEdit({ ...edit, price: e.target.value })} /></label>
                <label className="grow">Danh mục<select value={edit.category_id} onChange={(e) => setEdit({ ...edit, category_id: e.target.value })}>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
              </div>
              <label>Nhãn (cách nhau bằng dấu phẩy)<input value={edit.tags.join(', ')} onChange={(e) => setEdit({ ...edit, tags: e.target.value.split(',').map((t) => t.trim()).filter(Boolean) })} /></label>
              <label className="check"><input type="checkbox" checked={edit.is_featured} onChange={(e) => setEdit({ ...edit, is_featured: e.target.checked })} /> Gợi ý trên trang chủ</label>
              <button className="btn btn-primary btn-block" onClick={save} disabled={!edit.name}>Lưu</button>
            </div>
          </div>
        </div>
      )}
    </>
  )
}

function Promotions() {
  const { toast } = useApp()
  const [list, setList] = useState([])
  const [f, setF] = useState({ code: '', description: '', percent_off: 10, max_discount: 0, min_subtotal: 0, first_order_only: false, is_active: true })
  const load = () => api('/api/admin/promotions').then(setList)
  useEffect(() => { load() }, [])
  const save = async (p) => {
    try {
      await api(`/api/admin/promotions/${p.code}`, { method: 'PUT', body: { ...p, percent_off: Number(p.percent_off), max_discount: Number(p.max_discount), min_subtotal: Number(p.min_subtotal), expires_at: p.expires_at || null } })
      toast(`Đã lưu mã ${p.code.toUpperCase()}`); load()
    } catch (e) { toast(e.message, 'warn') }
  }
  return (
    <>
      <div className="admin-title"><h1>Khuyến mãi</h1></div>
      <div className="promo-grid">
        {list.map((p) => (
          <div key={p.code} className={`promo-card ${p.is_active ? '' : 'off'}`}>
            <div className="promo-top"><b className="code">{p.code}</b><button className={`switch ${p.is_active ? 'on' : ''}`} onClick={() => save({ ...p, is_active: !p.is_active })}><span /></button></div>
            <p>{p.description}</p>
            <div className="promo-meta"><span>-{p.percent_off}%</span>{p.max_discount > 0 && <span>tối đa {vnd(p.max_discount)}</span>}{p.min_subtotal > 0 && <span>đơn từ {vnd(p.min_subtotal)}</span>}{p.first_order_only && <span>đơn đầu</span>}</div>
            <div className="muted small">Đã dùng {p.used} lần</div>
          </div>
        ))}
      </div>
      <div className="card">
        <div className="card-title">Tạo mã mới</div>
        <div className="form">
          <div className="row">
            <label className="grow">Mã<input value={f.code} onChange={(e) => setF({ ...f, code: e.target.value.toUpperCase() })} placeholder="VD: CUOITUAN" /></label>
            <label className="grow">Giảm (%)<input type="number" value={f.percent_off} onChange={(e) => setF({ ...f, percent_off: e.target.value })} /></label>
            <label className="grow">Giảm tối đa (đ)<input type="number" step={1000} value={f.max_discount} onChange={(e) => setF({ ...f, max_discount: e.target.value })} /></label>
            <label className="grow">Đơn tối thiểu (đ)<input type="number" step={1000} value={f.min_subtotal} onChange={(e) => setF({ ...f, min_subtotal: e.target.value })} /></label>
          </div>
          <label>Mô tả<input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="Giảm 25% cuối tuần" /></label>
          <button className="btn btn-primary" disabled={!f.code || !f.description} onClick={() => save(f)}>Tạo mã</button>
        </div>
      </div>
    </>
  )
}

function Users() {
  const { toast, user: me } = useApp()
  const [list, setList] = useState([])
  const [stores, setStores] = useState([])
  const [saving, setSaving] = useState(false)
  const [query, setQuery] = useState('')
  const [loading, setLoading] = useState(true)
  const [deleting, setDeleting] = useState(null)
  const [deleteError, setDeleteError] = useState('')
  const dialog = useRef(null)

  useEffect(() => {
    api('/api/stores').then(setStores).catch((e) => toast(e.message, 'warn'))
  }, [toast])

  useEffect(() => {
    const controller = new AbortController()
    const { signal } = controller
    const timer = setTimeout(async () => {
      try {
        const users = await api(`/api/admin/users?q=${encodeURIComponent(query.trim())}`, { signal })
        if (!signal.aborted) setList(users)
      } catch (e) {
        if (!signal.aborted) toast(e.message, 'warn')
      } finally {
        if (!signal.aborted) setLoading(false)
      }
    }, query ? 250 : 0)
    return () => { clearTimeout(timer); controller.abort() }
  }, [query, toast])

  async function removeUser() {
    if (saving || !deleting) return
    setSaving(true)
    setDeleteError('')
    try {
      await api(`/api/admin/users/${deleting.id}`, { method: 'DELETE' })
      setList((users) => users.filter((u) => u.id !== deleting.id))
      dialog.current.close()
      toast(`Đã xóa tài khoản ${deleting.email}`)
    } catch (e) {
      setDeleteError(e.message)
    } finally {
      setSaving(false)
    }
  }

  async function update(user, field, body) {
    setSaving(true)
    try {
      const saved = await api(`/api/admin/users/${user.id}/${field}`, { method: 'PATCH', body })
      setList((users) => users.map((u) => u.id === saved.id ? { ...u, ...saved } : u))
      toast(field === 'role' ? 'Đã cập nhật vai trò' : `Đã cập nhật phân công cho ${user.full_name}`)
    } catch (e) { toast(e.message, 'warn') } finally { setSaving(false) }
  }

  return (
    <>
      <div className="admin-title">
        <h1>Người dùng</h1>
        <label className="search">
          <Icon name="search" size={18} />
          <input type="search" placeholder="Tìm theo tên hoặc email" aria-label="Tìm theo tên hoặc email"
            value={query} maxLength={254} disabled={saving}
            onChange={(e) => { setLoading(true); setList([]); setQuery(e.target.value) }} />
        </label>
      </div>
      <p className="muted small">Nhân viên chỉ xử lý đơn tại chi nhánh được phân công.</p>
      <div className="card flush users-table">
        <table className="table">
          <thead><tr><th>Tài khoản</th><th>Vai trò</th><th>Chi nhánh</th><th>Đơn</th><th>Điểm</th><th>Tham gia</th><th>Thao tác</th></tr></thead>
          <tbody>{list.map((u) => (
            <tr key={u.id}>
              <td><b>{u.full_name}</b><div className="muted small">{u.email}</div></td>
              <td>
                <select aria-label={`Vai trò của ${u.full_name}`} value={u.role} disabled={saving || u.id === me.id}
                  onChange={(e) => update(u, 'role', { role: e.target.value })}>
                  <option value="customer">Khách</option><option value="staff">Nhân viên</option><option value="admin">Quản lý</option>
                </select>
              </td>
              <td>
                {u.role === 'staff' ? (
                  <select aria-label={`Chi nhánh của ${u.full_name}`} value={u.store_id ?? ''} disabled={saving}
                    onChange={(e) => update(u, 'store', { store_id: Number(e.target.value) || null })}>
                    <option value="">Chưa phân công</option>
                    {stores.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
                  </select>
                ) : u.role === 'admin' ? 'Tất cả chi nhánh' : '—'}
              </td>
              <td>{u.orders}</td><td>{u.points}</td><td className="muted small">{dateTime(u.created_at)}</td>
              <td>
                {u.id !== me.id && (
                  <button className="btn btn-ghost btn-sm delete-action" disabled={saving}
                    aria-label={`Xóa tài khoản ${u.email}`}
                    onClick={() => { setDeleting(u); setDeleteError(''); dialog.current.showModal() }}>
                    Xóa
                  </button>
                )}
              </td>
            </tr>
          ))}</tbody>
        </table>
        {!list.length && <p className="center muted" role="status">{loading ? 'Đang tải…' : 'Không tìm thấy tài khoản.'}</p>}
      </div>
      <dialog ref={dialog} className="modal modal-sm admin-dialog" aria-labelledby="delete-user-title"
        aria-describedby="delete-user-details" onCancel={(e) => { if (saving) e.preventDefault() }}
        onClose={() => setDeleting(null)}>
        <h2 id="delete-user-title">Xóa tài khoản?</h2>
        <div id="delete-user-details">
          <b>{deleting?.full_name}</b>
          <div className="muted">{deleting?.email}</div>
          <p>Tài khoản, điểm tích lũy và món yêu thích sẽ bị xóa. Email có thể dùng để đăng ký lại. Đơn hàng, đánh giá và tin nhắn đã có vẫn được lưu.</p>
        </div>
        {deleteError && <p className="form-error" role="alert">{deleteError}</p>}
        <div className="modal-actions">
          <button className="btn btn-ghost" disabled={saving} onClick={() => dialog.current.close()}>Hủy</button>
          <button className="btn btn-danger grow" disabled={saving} onClick={removeUser}>
            {saving ? 'Đang xóa…' : 'Xóa tài khoản'}
          </button>
        </div>
      </dialog>
    </>
  )
}

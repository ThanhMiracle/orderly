import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import Icon from '../components/Icon'
import { useApp } from '../store'

export default function AdminStores() {
  const { toast } = useApp()
  const [stores, setStores] = useState(null)
  const [loadError, setLoadError] = useState(false)
  const [edit, setEdit] = useState(null)

  const load = () => {
    setLoadError(false)
    api('/api/stores').then(setStores).catch(() => setLoadError(true))
  }
  useEffect(load, [])

  function saved(store) {
    if (edit.deleting) {
      setStores((list) => list.filter((entry) => entry.id !== store.id))
      toast('Đã xóa chi nhánh')
      setEdit(null)
      return
    }
    setStores((list) => edit.id ? list.map((s) => s.id === store.id ? store : s) : [...list, store])
    toast(edit.id ? 'Đã cập nhật địa chỉ' : 'Đã thêm chi nhánh')
    setEdit(null)
  }

  return (
    <>
      <div className="admin-title">
        <h1>Chi nhánh</h1>
        <button className="btn btn-primary" disabled={!stores} onClick={() => setEdit({})}>
          <Icon name="plus" size={16} /> Thêm chi nhánh
        </button>
      </div>
      {loadError ? (
        <div className="form-error" role="alert">Không tải được chi nhánh. <button className="link" onClick={load}>Thử lại</button></div>
      ) : !stores ? <div className="spinner" /> : (
        <div className="store-list">
          {!stores.length && <p className="card muted">Thêm chi nhánh đầu tiên để khách có thể chọn nơi nhận đơn.</p>}
          {stores.map((store) => (
            <article className="store-card" key={store.id}>
              <Icon name="pin" />
              <div className="grow">
                <b>{store.name}</b>
                <p>{store.address}</p>
                <span className="muted small"><Icon name="clock" size={14} /> {store.open_hours}</span>
              </div>
              <div className="row store-actions">
                <button className="btn btn-ghost btn-sm" aria-label={`Sửa địa chỉ ${store.name}`} onClick={() => setEdit(store)}>
                  <Icon name="edit" size={16} /> Sửa địa chỉ
                </button>
                <button className="btn btn-ghost btn-sm delete-action" aria-label={`Xóa chi nhánh ${store.name}`}
                  onClick={() => setEdit({ ...store, deleting: true })}>
                  Xóa
                </button>
              </div>
            </article>
          ))}
        </div>
      )}
      {edit && <StoreDialog store={edit} onSave={saved} onCancel={() => setEdit(null)} />}
    </>
  )
}

function StoreDialog({ store, onSave, onCancel }) {
  const dialog = useRef(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const title = store.deleting ? 'Xóa chi nhánh' : store.id ? 'Sửa địa chỉ' : 'Thêm chi nhánh'
  useEffect(() => {
    const el = dialog.current
    el.showModal()
    return () => el.close()
  }, [])

  async function submit(event) {
    event.preventDefault()
    if (busy) return
    const form = new FormData(event.currentTarget)
    const address = form.get('address')?.trim()
    const name = store.id ? store.name : form.get('name').trim()
    if (!store.deleting && (!name || !address)) return setError('Vui lòng nhập đầy đủ tên và địa chỉ chi nhánh.')
    setBusy(true)
    setError('')
    try {
      if (store.deleting) {
        await api(`/api/admin/stores/${store.id}`, { method: 'DELETE' })
        onSave(store)
        return
      }
      const result = store.id
        ? await api(`/api/admin/stores/${store.id}`, { method: 'PATCH', body: { address } })
        : await api('/api/admin/stores', {
          method: 'POST', body: { name, address, open_hours: `${form.get('opens')} - ${form.get('closes')}` },
        })
      onSave(result)
    } catch (e) {
      setError(e.message)
      setBusy(false)
    }
  }

  return (
    <dialog className="modal modal-sm admin-dialog" ref={dialog} aria-labelledby="store-title"
      aria-describedby={store.deleting ? 'delete-action-description' : undefined}
      onCancel={(e) => { e.preventDefault(); if (!busy) onCancel() }}>
      <h2 id="store-title">{title}</h2>
      <form className="form" onSubmit={submit}>
        {store.deleting ? (
          <div id="delete-action-description">
            <b>{store.name}</b>
            <p>Chi nhánh sẽ ngừng nhận đơn và nhân viên tại đây sẽ trở về trạng thái Chưa phân công. Lịch sử đơn hàng vẫn được lưu.</p>
          </div>
        ) : (
          <>
            {store.id ? <b>{store.name}</b> : (
              <label>Tên chi nhánh<input required name="name" maxLength={100} placeholder="Orderly Bến Thành" /></label>
            )}
            <label>Địa chỉ<textarea required name="address" rows={2} maxLength={300} defaultValue={store.address} placeholder="Số nhà, tên đường, phường, thành phố" /></label>
            {!store.id && (
              <div className="row">
                <label className="grow">Giờ mở cửa<input type="time" required name="opens" defaultValue="06:30" /></label>
                <label className="grow">Giờ đóng cửa<input type="time" required name="closes" defaultValue="22:00" /></label>
              </div>
            )}
          </>
        )}
        {error && <div role="alert" className="form-error">{error}</div>}
        <div className="modal-actions">
          <button type="button" className="btn btn-ghost" disabled={busy} onClick={onCancel}>Hủy</button>
          <button className={`btn grow ${store.deleting ? 'btn-danger' : 'btn-primary'}`} disabled={busy}>
            {busy ? (store.deleting ? 'Đang xóa…' : 'Đang lưu…') : store.id && !store.deleting ? 'Lưu địa chỉ' : title}
          </button>
        </div>
      </form>
    </dialog>
  )
}

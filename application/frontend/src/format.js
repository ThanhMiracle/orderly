export const vnd = (n) => (n ?? 0).toLocaleString('vi-VN') + 'đ'
export const time = (s) => new Date(s).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })
export const dateTime = (s) => new Date(s).toLocaleString('vi-VN', { hour: '2-digit', minute: '2-digit', day: '2-digit', month: '2-digit' })
export const ago = (s) => {
  const m = Math.max(0, Math.round((Date.now() - new Date(s)) / 60000))
  if (m < 1) return 'vừa xong'
  if (m < 60) return `${m} phút trước`
  const h = Math.round(m / 60)
  return h < 24 ? `${h} giờ trước` : dateTime(s)
}
export const STATUS = {
  pending: { label: 'Chờ xác nhận', tone: 'amber' },
  preparing: { label: 'Đang pha chế', tone: 'blue' },
  ready: { label: 'Sẵn sàng lấy', tone: 'green' },
  completed: { label: 'Hoàn tất', tone: 'gray' },
  cancelled: { label: 'Đã hủy', tone: 'red' },
}
export const SIZE_EXTRA = { S: -5000, M: 0, L: 8000 }
export const optionText = (o) => [`Size ${o.size}`, o.sugar !== '100%' && `Đường ${o.sugar}`, o.ice !== '100%' && `Đá ${o.ice}`].filter(Boolean).join(' · ')

import { STATUS } from '../format'

export default function StatusBadge({ status }) {
  const s = STATUS[status] || { label: status, tone: 'gray' }
  return <span className={`pill pill-${s.tone}`}>{s.label}</span>
}

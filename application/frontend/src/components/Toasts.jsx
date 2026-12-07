import { useApp } from '../store'
import Icon from './Icon'

export default function Toasts() {
  const { toasts } = useApp()
  return (
    <div className="toasts" aria-live="polite">
      {toasts.map((t) => (
        <div key={t.id} className={`toast toast-${t.tone}`}><Icon name={t.tone === 'ok' ? 'check' : 'bolt'} size={16} />{t.text}</div>
      ))}
    </div>
  )
}

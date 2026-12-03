import { useState } from 'react'

// Dependency-free column chart. Values in VND; labels are day strings.
export default function BarChart({ data, valueKey, labelKey, format }) {
  const [hover, setHover] = useState(null)
  const max = Math.max(1, ...data.map((d) => d[valueKey]))
  return (
    <div className="bars">
      {data.map((d, i) => (
        <div key={i} className="bar-col" onMouseEnter={() => setHover(i)} onMouseLeave={() => setHover(null)}>
          {hover === i && <div className="bar-tip">{format(d[valueKey])}<span>{d.orders} đơn</span></div>}
          <div className={`bar ${i === data.length - 1 ? 'today' : ''}`} style={{ height: `${(d[valueKey] / max) * 100}%` }} />
          <div className="bar-label">{d[labelKey]}</div>
        </div>
      ))}
    </div>
  )
}

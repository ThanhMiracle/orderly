import Icon from './Icon'

export default function Stars({ value, size = 14, onPick }) {
  return (
    <span className={`stars ${onPick ? 'stars-pick' : ''}`}>
      {[1, 2, 3, 4, 5].map((i) => (
        <span key={i} onClick={onPick ? () => onPick(i) : undefined} className={i <= Math.round(value) ? 'on' : ''}>
          <Icon name="star" size={size} fill="currentColor" />
        </span>
      ))}
    </span>
  )
}

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react'
import { api, eventsUrl } from './api'
import { SIZE_EXTRA } from './format'

const Ctx = createContext(null)
export const useApp = () => useContext(Ctx)

const loadCart = () => { try { return JSON.parse(localStorage.getItem('orderly.cart')) || [] } catch { return [] } }

export function AppProvider({ children }) {
  const [user, setUser] = useState(undefined) // undefined = still checking
  const [cart, setCart] = useState(loadCart)
  const [cartOpen, setCartOpen] = useState(false)
  const [toasts, setToasts] = useState([])
  const [favorites, setFavorites] = useState([])
  const [chatUnread, setChatUnread] = useState(null)
  const listeners = useRef(new Set())
  const chatListeners = useRef(new Set())

  useEffect(() => { api('/api/auth/me').then(setUser).catch(() => setUser(null)) }, [])
  useEffect(() => { try { localStorage.setItem('orderly.cart', JSON.stringify(cart)) } catch { /* private mode */ } }, [cart])
  useEffect(() => {
    if (user) api('/api/me/favorites').then(setFavorites).catch(() => {})
    else setFavorites([])
  }, [user])

  const toast = useCallback((text, tone = 'ok') => {
    const id = Math.random()
    setToasts((items) => [...items, { id, text, tone }])
    setTimeout(() => setToasts((items) => items.filter((item) => item.id !== id)), 3200)
  }, [])

  // One EventSource carries order updates and chat notifications.
  useEffect(() => {
    if (!user) return
    let request
    const endSession = () => {
      setUser((current) => current?.id === user.id ? null : current)
    }
    const refreshUnread = () => {
      request?.abort()
      request = new AbortController()
      const { signal } = request
      api('/api/chat/unread', { signal }).then(({ count }) => {
        if (!signal.aborted) setChatUnread({ userId: user.id, count })
      }).catch((error) => {
        if (!signal.aborted && error.status === 401) endSession()
      })
    }
    const es = new EventSource(eventsUrl(), { withCredentials: true })
    es.addEventListener('session.ended', endSession)
    es.addEventListener('access', (e) => {
      const access = JSON.parse(e.data)
      if (access.role !== user.role || access.store_id !== user.store_id) {
        setUser((current) => current?.id === user.id ? { ...current, ...access } : current)
      }
    })
    const handler = (e) => { const data = JSON.parse(e.data); listeners.current.forEach((fn) => fn(data)) }
    es.addEventListener('order.created', handler)
    es.addEventListener('order.updated', handler)
    es.addEventListener('chat.changed', (e) => {
      const event = JSON.parse(e.data)
      chatListeners.current.forEach((fn) => fn(event))
      if (event.sender_id !== user.id) refreshUnread()
    })
    es.addEventListener('chat.read', refreshUnread)
    es.addEventListener('open', () => {
      refreshUnread()
      chatListeners.current.forEach((fn) => fn())
    })
    refreshUnread()
    const timer = setInterval(refreshUnread, 20000)
    return () => { es.close(); clearInterval(timer); request?.abort() }
  }, [user])
  const onOrderEvent = useCallback((fn) => { listeners.current.add(fn); return () => listeners.current.delete(fn) }, [])
  const onChatEvent = useCallback((fn) => { chatListeners.current.add(fn); return () => chatListeners.current.delete(fn) }, [])

  const addToCart = useCallback((item, options, quantity) => {
    const key = `${item.id}-${options.size}-${options.sugar}-${options.ice}`
    const unit = Math.max(item.price + SIZE_EXTRA[options.size], 0)
    setCart((c) => {
      const found = c.find((l) => l.key === key)
      if (found) return c.map((l) => (l.key === key ? { ...l, quantity: Math.min(l.quantity + quantity, 20) } : l))
      return [...c, { key, item_id: item.id, name: item.name, image_url: item.image_url, unit, options, quantity }]
    })
  }, [])
  const setQty = (key, q) => setCart((c) => (q <= 0 ? c.filter((l) => l.key !== key) : c.map((l) => (l.key === key ? { ...l, quantity: Math.min(q, 20) } : l))))
  const clearCart = () => setCart([])

  const toggleFavorite = async (itemId) => {
    if (!user) { toast('Đăng nhập để lưu món yêu thích', 'warn'); return }
    const on = favorites.includes(itemId)
    setFavorites((f) => (on ? f.filter((x) => x !== itemId) : [itemId, ...f]))
    await api(`/api/me/favorites/${itemId}`, { method: on ? 'DELETE' : 'PUT' }).catch(() => {})
  }

  const value = useMemo(() => ({
    user, setUser, cart, addToCart, setQty, clearCart, cartOpen, setCartOpen, toast, toasts, onOrderEvent, onChatEvent, favorites, toggleFavorite,
    unreadMessageCount: chatUnread?.userId === user?.id ? (chatUnread?.count ?? 0) : 0,
    cartCount: cart.reduce((s, l) => s + l.quantity, 0),
    cartTotal: cart.reduce((s, l) => s + l.quantity * l.unit, 0),
  }), [user, cart, cartOpen, toasts, favorites, chatUnread]) // eslint-disable-line react-hooks/exhaustive-deps
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>
}

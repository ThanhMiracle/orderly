import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { api } from '../api'
import Icon from '../components/Icon'
import { dateTime } from '../format'
import { useApp } from '../store'

const CHAT_URL = '/api/chat'
const ROLE_LABELS = { customer: 'Khách hàng', staff: 'Barista', admin: 'Quản lý' }

function threadTitle(thread, isStaff) {
  if (thread.order_code) return `Đơn ${thread.order_code}`
  return isStaff ? thread.customer_name : 'Trò chuyện với quán'
}

function useChatSync(load, threadId) {
  const { onChatEvent } = useApp()
  const [loadError, setLoadError] = useState('')

  useEffect(() => {
    const controller = new AbortController()
    const { signal } = controller
    let running = false
    let queued = false

    async function refresh() {
      queued = true
      if (running) return
      running = true
      while (queued && !signal.aborted) {
        queued = false
        try {
          await load(signal)
          if (!signal.aborted) setLoadError('')
        } catch (error) {
          if (!signal.aborted) setLoadError(error.message)
        }
      }
      running = false
    }

    const unsubscribe = onChatEvent((event) => {
      if (!event || !threadId || String(event.thread_id) === threadId) refresh()
    })
    refresh()
    // Recover saved messages even if a Redis notification was missed.
    const timer = setInterval(refresh, 20000)
    return () => { unsubscribe(); clearInterval(timer); controller.abort() }
  }, [load, onChatEvent, threadId])

  return loadError
}

export default function Chat() {
  const { user } = useApp()
  const [params, setParams] = useSearchParams()
  const threadId = params.get('thread')
  const orderCode = params.get('order')
  const isStaff = user.role === 'staff' || user.role === 'admin'
  const [threads, setThreads] = useState(null)
  const [showCustomers, setShowCustomers] = useState(false)
  const [opening, setOpening] = useState(false)
  const [startError, setStartError] = useState('')
  const [orderError, setOrderError] = useState(null)

  const loadInbox = useCallback(async (signal) => {
    const list = await api(`${CHAT_URL}/threads`, { signal })
    if (!signal.aborted) setThreads(list)
  }, [])
  const inboxError = useChatSync(loadInbox)

  useEffect(() => {
    if (!orderCode || threadId) return
    const controller = new AbortController()
    const { signal } = controller
    api(`${CHAT_URL}/orders/${encodeURIComponent(orderCode)}`, { method: 'POST', signal })
      .then(({ id }) => { if (!signal.aborted) setParams({ thread: id }, { replace: true }) })
      .catch((error) => { if (!signal.aborted) setOrderError({ code: orderCode, message: error.message }) })
    return () => controller.abort()
  }, [orderCode, setParams, threadId])

  async function openGeneral(customerId) {
    setOpening(true)
    setStartError('')
    try {
      const body = customerId ? { customer_id: customerId } : {}
      const { id } = await api(`${CHAT_URL}/general`, { method: 'POST', body })
      setShowCustomers(false)
      setParams({ thread: id })
    } catch (error) {
      setStartError(error.message)
    } finally {
      setOpening(false)
    }
  }

  return (
    <div className="page chat-page">
      <h1>Tin nhắn</h1>
      <div className={`chat-layout ${threadId || orderCode ? 'has-thread' : ''}`}>
        <aside className="card chat-inbox" aria-label="Hộp thư">
          <button className="btn btn-ghost btn-block" disabled={opening || (user.role === 'staff' && !user.store_id)} aria-expanded={isStaff ? showCustomers : undefined}
            onClick={isStaff ? () => setShowCustomers((visible) => !visible) : () => openGeneral()}>
            <Icon name={isStaff ? 'plus' : 'chat'} size={18} /> {isStaff ? 'Nhắn cho khách hàng' : 'Nhắn cho quán'}
          </button>
          {showCustomers && <CustomerPicker onSelect={openGeneral} opening={opening} />}
          {startError && <p className="form-error" role="alert">{startError}</p>}
          {inboxError && <p className="form-error" role="alert">{inboxError}</p>}
          {!threads && !inboxError && <p className="muted" role="status">Đang tải hộp thư…</p>}
          {threads?.length === 0 && <p className="muted">Chưa có cuộc trò chuyện.</p>}
          <ul className="chat-inbox-list">
            {threads?.map((thread) => (
              <li key={thread.id}>
                <Link to={`/chat?thread=${thread.id}`} aria-current={String(thread.id) === threadId ? 'page' : undefined}>
                  <span className="chat-inbox-heading">
                    <strong>{threadTitle(thread, isStaff)}</strong>
                    <time className="small muted" dateTime={thread.last_message_at}>{dateTime(thread.last_message_at)}</time>
                  </span>
                  {isStaff && thread.order_code && <span className="small muted">{thread.customer_name}</span>}
                  <span className="chat-preview muted small">{thread.preview}</span>
                </Link>
              </li>
            ))}
          </ul>
        </aside>
        {threadId ? <Conversation key={threadId} threadId={threadId} user={user} isStaff={isStaff} /> : (
          <section className="card chat-placeholder">
            {orderCode && <Link className="link chat-mobile-back" to="/chat">← Hộp thư</Link>}
            <Icon name="chat" size={28} />
            {!orderCode && <p>Chọn một cuộc trò chuyện để xem tin nhắn.</p>}
            {orderCode && orderError?.code !== orderCode && <p role="status">Đang mở cuộc trò chuyện…</p>}
            {orderCode && orderError?.code === orderCode && <p role="alert">{orderError.message}</p>}
          </section>
        )}
      </div>
    </div>
  )
}

function CustomerPicker({ onSelect, opening }) {
  const [query, setQuery] = useState('')
  const [customers, setCustomers] = useState(null)
  const [error, setError] = useState('')

  useEffect(() => {
    const controller = new AbortController()
    const { signal } = controller
    const timer = setTimeout(() => {
      api(`${CHAT_URL}/customers?q=${encodeURIComponent(query.trim())}`, { signal })
        .then((rows) => { if (!signal.aborted) setCustomers(rows) })
        .catch((failure) => { if (!signal.aborted) setError(failure.message) })
    }, 200)
    return () => { clearTimeout(timer); controller.abort() }
  }, [query])

  return (
    <div className="chat-customer-picker">
      <input type="search" aria-label="Tên khách hàng" placeholder="Tìm theo tên khách hàng" maxLength={120} value={query}
        onChange={(event) => { setCustomers(null); setError(''); setQuery(event.target.value) }} />
      {error && <p className="form-error" role="alert">{error}</p>}
      {!customers && !error && <p className="small muted" role="status">Đang tìm khách hàng…</p>}
      {customers?.length === 0 && <p className="small muted">Không tìm thấy khách hàng.</p>}
      <ul className="chat-customer-list">
        {customers?.map((customer) => (
          <li key={customer.id}><button type="button" disabled={opening} onClick={() => onSelect(customer.id)}>{customer.full_name}</button></li>
        ))}
      </ul>
    </div>
  )
}

function mergeMessages(current, incoming) {
  const messages = new Map(current.map((message) => [message.id, message]))
  for (const message of incoming) messages.set(message.id, message)
  return Array.from(messages.values()).sort((a, b) => a.id - b.id)
}

function Conversation({ threadId, user, isStaff }) {
  const path = `${CHAT_URL}/threads/${encodeURIComponent(threadId)}`
  const [thread, setThread] = useState(null)
  const [messages, setMessages] = useState([])
  const [hasOlder, setHasOlder] = useState(false)
  const [loadingOlder, setLoadingOlder] = useState(false)
  const [historyError, setHistoryError] = useState('')
  const [draft, setDraft] = useState('')
  const [sending, setSending] = useState(false)
  const [sendError, setSendError] = useState('')
  const clientId = useRef(null)
  const cursor = useRef(null)
  const readThrough = useRef(0)
  const log = useRef(null)
  const follow = useRef(true)
  const previousHeight = useRef(null)

  const markRead = useCallback(() => {
    const messageId = cursor.current
    if (document.hidden || !follow.current || !messageId || messageId <= readThrough.current) return
    const previous = readThrough.current
    readThrough.current = messageId
    api(`${path}/read`, { method: 'POST', body: { message_id: messageId } }).catch(() => {
      if (readThrough.current === messageId) readThrough.current = previous
    })
  }, [path])

  const loadMessages = useCallback(async (signal) => {
    let page
    let initial
    let received = false
    do {
      initial = cursor.current === null
      page = await api(initial ? path : `${path}?after=${cursor.current}`, { signal })
      if (signal.aborted) return
      if (initial) {
        setThread(page.thread)
        setHasOlder(page.has_more)
      }
      const incoming = page.messages
      cursor.current = incoming.at(-1)?.id ?? cursor.current ?? 0
      if (incoming.length) {
        received = true
        setMessages((current) => mergeMessages(current, incoming))
      }
    } while (!initial && page.has_more)
    if (!received) markRead()
  }, [markRead, path])
  const loadError = useChatSync(loadMessages, threadId)

  useEffect(() => {
    document.addEventListener('visibilitychange', markRead)
    return () => document.removeEventListener('visibilitychange', markRead)
  }, [markRead])

  useLayoutEffect(() => {
    if (!log.current) return
    if (previousHeight.current !== null) {
      log.current.scrollTop += log.current.scrollHeight - previousHeight.current
      previousHeight.current = null
    } else if (follow.current) log.current.scrollTop = log.current.scrollHeight
    markRead()
  }, [markRead, messages])

  async function loadOlder() {
    setLoadingOlder(true)
    setHistoryError('')
    try {
      const page = await api(`${path}?before=${messages[0].id}`)
      previousHeight.current = log.current?.scrollHeight ?? null
      setHasOlder(page.has_more)
      setMessages((current) => mergeMessages(current, page.messages))
    } catch (error) {
      setHistoryError(error.message)
    } finally {
      setLoadingOlder(false)
    }
  }

  async function send(event) {
    event.preventDefault()
    const body = draft.trim()
    if (!body || sending) return
    setSending(true)
    setSendError('')
    try {
      clientId.current ??= Array.from(crypto.getRandomValues(new Uint8Array(16)), (byte) => byte.toString(16).padStart(2, '0')).join('')
      const message = await api(`${path}/messages`, { method: 'POST', body: { body, client_id: clientId.current } })
      follow.current = true
      setMessages((current) => mergeMessages(current, [message]))
      setDraft('')
      clientId.current = null
    } catch (error) {
      setSendError(error.message)
    } finally {
      setSending(false)
    }
  }

  return (
    <section className="card chat-thread" aria-label="Cuộc trò chuyện">
      <Link className="link chat-mobile-back" to="/chat">← Hộp thư</Link>
      {loadError && <p className="form-error" role="alert">{loadError}</p>}
      {!thread && !loadError && <p className="muted" role="status">Đang tải tin nhắn…</p>}
      {thread && (
        <>
          <header className="chat-thread-header">
            <div>
              <h2>{threadTitle(thread, isStaff)}</h2>
              {(isStaff || thread.order_code) && <span className="muted small">{isStaff ? thread.customer_name : 'Barista và quản lý'}</span>}
            </div>
            {thread.order_code && <Link className="link small" to={`/orders/${encodeURIComponent(thread.order_code)}`}>Xem đơn</Link>}
          </header>
          <div className="chat-log" ref={log} role="log" aria-label="Nội dung trò chuyện" tabIndex={0}
            onScroll={(event) => {
              const box = event.currentTarget
              follow.current = box.scrollHeight - box.clientHeight - box.scrollTop < 64
              markRead()
            }}>
            {hasOlder && <button type="button" className="btn btn-ghost btn-sm chat-older" disabled={loadingOlder} onClick={loadOlder}>Xem tin nhắn cũ hơn</button>}
            {historyError && <p className="form-error" role="alert">{historyError}</p>}
            {messages.length === 0 && <p className="muted chat-empty">Chưa có tin nhắn. Hãy gửi tin đầu tiên.</p>}
            <ol className="chat-messages">
              {messages.map((message) => (
                <li key={message.id} className={message.sender_id === user.id ? 'chat-message own' : 'chat-message'}>
                  <div className="chat-message-meta muted small">
                    <span>{message.sender_id === user.id ? 'Bạn' : `${message.sender_name} · ${ROLE_LABELS[message.sender_role]}`}</span>
                    <time dateTime={message.created_at}>{dateTime(message.created_at)}</time>
                  </div>
                  <div className="chat-bubble">{message.body}</div>
                </li>
              ))}
            </ol>
          </div>
          <form className="chat-composer" onSubmit={send}>
            <textarea aria-label="Tin nhắn" placeholder="Nhập tin nhắn…" rows={2} maxLength={2000} value={draft} readOnly={sending}
              onChange={(event) => { setDraft(event.target.value); clientId.current = null; setSendError('') }}
              onKeyDown={(event) => {
                if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) {
                  event.preventDefault()
                  event.currentTarget.form.requestSubmit()
                }
              }} />
            <button type="submit" className="btn btn-primary" disabled={!draft.trim() || sending}>{sending ? 'Đang gửi…' : 'Gửi'}</button>
          </form>
          {sendError && <p className="form-error" role="alert">{sendError}</p>}
        </>
      )}
    </section>
  )
}

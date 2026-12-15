// Thin fetch wrapper. Session is an HttpOnly cookie, so the browser sends it automatically.
const BASE = (window.ORDERLY_CONFIG && window.ORDERLY_CONFIG.apiBase) || ''

export class ApiError extends Error {
  constructor(status, message) { super(message); this.status = status }
}

export async function api(path, { method = 'GET', body, form, signal } = {}) {
  const res = await fetch(BASE + path, {
    method,
    credentials: 'include',
    signal,
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: form || (body ? JSON.stringify(body) : undefined),
  })
  if (res.status === 204) return null
  const data = await res.json().catch(() => null)
  if (!res.ok) {
    let msg = data?.detail
    if (Array.isArray(msg)) msg = msg.map((d) => d.msg).join(', ')
    throw new ApiError(res.status, msg || `Lỗi ${res.status}`)
  }
  return data
}

export const eventsUrl = (path = '/api') => BASE + path + '/events'

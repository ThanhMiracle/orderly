import test from 'node:test'
import assert from 'node:assert/strict'
import { optionText, SIZE_EXTRA, STATUS } from '../src/format.js'

globalThis.window = { ORDERLY_CONFIG: { apiBase: 'https://test.invalid' } }
const { api, ApiError, eventsUrl } = await import('../src/api.js')

test('guest checkout sends options and accepts a tracking cookie', async (t) => {
  const options = { size: 'L', ice: '100%', sugar: '50%' }
  const payload = { store_id: 1, items: [{ item_id: 1, quantity: 2, options }] }
  const order = { code: 'OD123456', status: 'pending', total: 74000 }
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    assert.equal(url, 'https://test.invalid/api/orders')
    assert.equal(init.credentials, 'include')
    assert.equal(init.method, 'POST')
    assert.equal(init.headers['Content-Type'], 'application/json')
    assert.deepEqual(JSON.parse(init.body), payload)
    return Response.json(order, { status: 201 })
  })
  const result = await api('/api/orders', { method: 'POST', body: payload })
  assert.equal(result.total, (29000 + SIZE_EXTRA.L) * 2)
  assert.equal(STATUS[result.status].label, 'Chờ xác nhận')
  assert.equal(optionText(options), 'Size L · Đường 50%')
  assert.equal(eventsUrl('/api/orders/' + result.code), 'https://test.invalid/api/orders/OD123456/events')
})

test('checkout preserves validation errors', async (t) => {
  t.mock.method(globalThis, 'fetch', async () =>
    Response.json({ detail: [{ msg: 'Thiếu tên' }, { msg: 'Thiếu số điện thoại' }] }, { status: 422 }))
  await assert.rejects(api('/api/orders', { method: 'POST', body: {} }),
    (e) => e instanceof ApiError && e.status === 422 && e.message === 'Thiếu tên, Thiếu số điện thoại')
})

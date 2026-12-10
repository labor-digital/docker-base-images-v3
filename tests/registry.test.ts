import { test } from 'node:test'
import assert from 'node:assert/strict'
import { digestOf } from '../ci/registry.ts'

const digest = `sha256:${'a'.repeat(64)}`
const rateLimited = () => new Response(null, { status: 429, headers: { 'retry-after': '0.01' } })
const token = () => Response.json({ token: 't' })
const manifest = () => new Response(null, { headers: { 'docker-content-digest': digest } })

test('waits and retries when Docker Hub rate-limits the CI runner', async (t) => {
  const answers = [rateLimited(), token(), rateLimited(), manifest()]
  t.mock.method(globalThis, 'fetch', async () => answers.shift())
  assert.equal(await digestOf('php', '8.4.28-apache'), digest)
})

test('gives up after 3 rate-limited tries', async (t) => {
  const fetch = t.mock.method(globalThis, 'fetch', async () => rateLimited())
  await assert.rejects(digestOf('php', '8.4.28-apache'), /HTTP 429/)
  assert.equal(fetch.mock.callCount(), 3)
})

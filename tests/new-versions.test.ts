// What the weekly new-versions run proposes, from endoflife.date data and Docker Hub.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { plan } from '../ci/new-versions.ts'
import type { Versions } from '../ci/versions.ts'

const digest = (n: number) => `sha256:${String(n).repeat(64).slice(0, 64)}`
const today = '2026-12-01'
const versions: Versions = {
  php: {
    rows: [
      { line: '8.2', image: 'php', tag: '8.2.30-apache', digest: digest(1) },
      { line: '8.4', image: 'php', tag: '8.4.20-apache', digest: digest(2) },
    ],
    eolLines: [],
    keepLines: [],
  },
  node: { rows: [{ line: '22', image: 'node', tag: '22.20.0-trixie-slim', digest: digest(3) }], eolLines: [], keepLines: [] },
}
const hub: Record<string, string> = { 'php:8.5.1-apache': digest(4), 'node:24.3.0-trixie-slim': digest(5) }
const lookup = async (image: string, tag: string) => hub[`${image}:${tag}`] ?? null

const php = (cycle: string, releaseDate: string, eol: string | boolean, latest: string) => ({ cycle, releaseDate, eol, latest })
const node = (cycle: string, releaseDate: string, eol: string, latest: string, lts: string | boolean) => ({ cycle, releaseDate, eol, latest, lts })

test('adds a released PHP line with the Docker Hub digest, sorted by version', async () => {
  const feed = [php('8.5', '2025-11-20', '2029-12-31', '8.5.1'), php('8.4', '2024-11-21', '2028-12-31', '8.4.20'), php('8.2', '2022-12-08', '2026-12-31', '8.2.30')]
  const result = await plan('php', versions, feed, today, lookup)
  assert.deepEqual(result.versions.php.rows.map(row => row.line), ['8.2', '8.4', '8.5'])
  assert.deepEqual(result.versions.php.rows[2], { line: '8.5', image: 'php', tag: '8.5.1-apache', digest: digest(4) })
  assert.equal(result.title, 'feat(php): add PHP 8.5')
  assert.match(result.body, /PHP 8.2 reaches end of life on 2026-12-31/)
})

test('adds a Node line only once it is LTS', async () => {
  const notYet = await plan('node', versions, [node('24', '2025-05-06', '2028-04-30', '24.3.0', '2026-12-20')], today, lookup)
  assert.equal(notYet.title, 'No new or end-of-life lines')
  const lts = await plan('node', versions, [node('24', '2025-05-06', '2028-04-30', '24.3.0', '2025-10-28')], today, lookup)
  assert.equal(lts.title, 'feat(node): add Node 24')
  assert.equal(lts.versions.node.rows[1].tag, '24.3.0-trixie-slim')
})

test('removes a line past end of life and records it in EOL_LINES', async () => {
  const result = await plan('php', versions, [php('8.2', '2022-12-08', '2026-11-30', '8.2.30')], today, lookup)
  assert.deepEqual(result.versions.php.rows.map(row => row.line), ['8.4'])
  assert.deepEqual(result.versions.php.eolLines, ['8.2'])
  assert.equal(result.title, 'feat(php): drop PHP 8.2 (EOL)')
})

test('keeps a line past end of life that is in KEEP_LINES', async () => {
  const result = await plan('php', { ...versions, php: { ...versions.php, keepLines: ['8.2'] } }, [php('8.2', '2022-12-08', true, '8.2.30')], today, lookup)
  assert.equal(result.versions.php.rows.length, 2)
  assert.match(result.body, /still built because it is in PHP_KEEP_LINES/)
})

test('skips a line whose image is not on Docker Hub yet, and keeps its PR open', async () => {
  const result = await plan('php', versions, [php('8.6', '2026-11-26', '2030-12-31', '8.6.0')], today, lookup)
  assert.equal(result.versions.php.rows.length, 2)
  assert.equal(result.waiting, true)
  assert.match(result.body, /php:8.6.0-apache` is not on Docker Hub yet/)
})

test('stops on broken feed data instead of guessing', async () => {
  await assert.rejects(plan('php', versions, [php('8.5', 'soon', '2029-12-31', '8.5.1')], today, lookup), /releaseDate/)
  await assert.rejects(plan('php', versions, [php('8.5', '2025-11-20', '2029-12-31', '9.0.0')], today, lookup), /latest/)
  await assert.rejects(plan('php', versions, {} as any, today, lookup), /not a list/)
})

// Which PRs may merge without a review. A wrong "pass" here would let an unreviewed change into the images.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { checkUpdate } from '../ci/renovate-guard.ts'
import { formatVersions, type Versions } from '../ci/versions.ts'

const digest = (n: number) => `sha256:${String(n).repeat(64).slice(0, 64)}`
const base: Versions = {
  php: {
    rows: [
      { line: '8.3', image: 'php', tag: '8.3.10-apache', digest: digest(1) },
      { line: '8.4', image: 'php', tag: '8.4.5-apache', digest: digest(2) },
    ],
    eolLines: [],
    keepLines: [],
  },
  node: { rows: [{ line: '22', image: 'node', tag: '22.1.0-trixie-slim', digest: digest(3) }], eolLines: [], keepLines: [] },
}
const files = [{ filename: 'docker-bake.json', status: 'modified' }]

// Docker Hub as the test sees it
const hub: Record<string, string> = {
  'php:8.4.6-apache': digest(4),
  'php:8.4.5-apache': digest(5),
  'php:8.5.0-apache': digest(6),
  'node:22.2.0-trixie-slim': digest(7),
  'node:23.0.0-trixie-slim': digest(8),
}
const lookup = async (image: string, tag: string) => hub[`${image}:${tag}`] ?? null

function withRow(stack: 'php' | 'node', index: number, change: object): string {
  const versions = structuredClone(base)
  Object.assign(versions[stack].rows[index], change)
  return formatVersions(versions)
}

async function guard(after: string, changed = files) {
  return checkUpdate(changed, formatVersions(base), after, lookup)
}

test('passes a PHP patch update with the digest Docker Hub serves', async () => {
  assert.deepEqual(await guard(withRow('php', 1, { tag: '8.4.6-apache', digest: digest(4) })), [
    `ok: php 8.4 8.4.5-apache -> 8.4.6-apache (${digest(4)})`,
  ])
})

test('passes a digest-only update', async () => {
  await guard(withRow('php', 1, { digest: digest(5) }))
})

test('passes a Node minor update', async () => {
  await guard(withRow('node', 0, { tag: '22.2.0-trixie-slim', digest: digest(7) }))
})

test('needs a review when the digest is not what Docker Hub serves', async () => {
  await assert.rejects(guard(withRow('php', 1, { tag: '8.4.6-apache', digest: digest(9) })), /is sha256:4+ on Docker Hub/)
})

test('needs a review when a PHP line moves to another minor', async () => {
  await assert.rejects(guard(withRow('php', 1, { tag: '8.5.0-apache', digest: digest(6) })), /not in line 8.4/)
})

test('needs a review when a Node line moves to another major', async () => {
  await assert.rejects(guard(withRow('node', 0, { tag: '23.0.0-trixie-slim', digest: digest(8) })), /not in line 22/)
})

test('needs a review for a downgrade', async () => {
  await assert.rejects(guard(withRow('php', 0, { tag: '8.3.9-apache' })), /goes back/)
})

test('needs a review when a line is added', async () => {
  const versions = structuredClone(base)
  versions.php.rows.push({ line: '8.5', image: 'php', tag: '8.5.0-apache', digest: digest(6) })
  await assert.rejects(guard(formatVersions(versions)), /adding or removing a line/)
})

test('needs a review when the EOL or KEEP lines change', async () => {
  await assert.rejects(guard(formatVersions({ ...base, php: { ...base.php, keepLines: ['8.3'] } })), /EOL or KEEP lines changed/)
})

test('needs a review when the file has anything besides versions', async () => {
  const after = JSON.parse(formatVersions(base))
  after.target = { php: { args: { EXTRA: '1' } } }
  await assert.rejects(guard(JSON.stringify(after, null, 2)), /more than versions/)
})

test('needs a review when another file changes too', async () => {
  const twoFiles = [...files, { filename: '.github/workflows/pr.yml', status: 'modified' }]
  await assert.rejects(guard(withRow('php', 1, { digest: digest(5) }), twoFiles), /changes 2 files/)
})

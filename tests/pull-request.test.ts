import { test } from 'node:test'
import assert from 'node:assert/strict'

process.env.GH_TOKEN = 'test'
process.env.GITHUB_REPOSITORY = 'labor-digital/docker-base-images-v3'
process.env.BOT = 'bot[bot]'
const { syncPullRequest } = await import('../ci/pull-request.ts')

// A fake GitHub API holding one open new-lines PR whose branch is <behindBy> commits behind master
function fakeGitHub(t: any, behindBy: number) {
  const calls: string[] = []
  t.mock.method(globalThis, 'fetch', async (url: string, init: RequestInit) => {
    const call = `${init.method} ${url.replace('https://api.github.com/repos/labor-digital/docker-base-images-v3/', '')}`
    calls.push(init.body ? `${call} ${init.body}` : call)
    if (call.startsWith('GET pulls?')) return Response.json([{ number: 22, head: { sha: 'tip' }, html_url: 'pr22' }])
    if (call === 'GET git/ref/heads/feature/new-lines-node') return Response.json({ object: { sha: 'tip' } })
    if (call.startsWith('GET contents/')) return new Response('old content')
    if (call === 'GET compare/master...tip') return Response.json({ behind_by: behindBy, commits: [{ sha: 'tip', author: { login: 'bot[bot]' } }] })
    if (call.startsWith('GET git/commits/')) return Response.json({ tree: { sha: 'tree' } })
    if (init.method === 'DELETE') return new Response(null, { status: 204 })
    return Response.json({ sha: 'new', html_url: 'pr' })
  })
  return calls
}

const options = { branch: 'feature/new-lines-node', master: 'master', changed: true, content: 'new content', title: 'feat(node): add Node 26', body: 'body', waiting: false }
const commitParent = (calls: string[]) => JSON.parse(calls.find(c => c.startsWith('POST git/commits'))!.split(' ').slice(2).join(' ')).parents

test('adds a commit to the open PR while its branch is up to date with master', async (t) => {
  const calls = fakeGitHub(t, 0)
  await syncPullRequest(options)
  assert.deepEqual(commitParent(calls), ['tip'])
  assert.ok(calls.some(c => c.startsWith('PATCH git/refs/heads/feature/new-lines-node')))
  assert.ok(!calls.some(c => c.includes('"state":"closed"')))
})

test('replaces the open PR when master has moved on, so it cannot conflict', async (t) => {
  const calls = fakeGitHub(t, 3)
  await syncPullRequest(options)
  assert.ok(calls.some(c => c.startsWith('PATCH pulls/22') && c.includes('"state":"closed"')))
  assert.ok(calls.includes('DELETE git/refs/heads/feature/new-lines-node'))
  assert.deepEqual(commitParent(calls), ['master'])
  assert.ok(calls.some(c => c.startsWith('POST pulls ')))
})

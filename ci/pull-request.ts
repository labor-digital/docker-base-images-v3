// Opens, updates or closes the new-versions PR of one stack, through the Renovate App's token
// (PRs made with the default GITHUB_TOKEN would not trigger pr.yml).
//
// Commits are made with the git data API, so no git credentials touch the disk. The app has no `workflows`
// permission, so the branch never moves across master's history (GitHub would count that as changing workflows):
// - no open PR: the branch is deleted and recreated as master + one commit
// - open PR: one commit is added on top (fast-forward), only if the branch holds nothing but the app's commits
// - master already has the result (e.g. the line was put in KEEP_LINES): an open PR is closed
import { api, fileAt, HttpError, repo } from './github.ts'

const file = 'docker-bake.json'

interface Options {
  branch: string
  master: string
  changed: boolean
  content: string
  title: string
  body: string
  waiting: boolean
}

export async function syncPullRequest({ branch, master, changed, content, title, body, waiting }: Options): Promise<void> {
  const owner = repo.split('/')[0]
  const [pr] = await api(`repos/${repo}/pulls?state=open&base=master&head=${owner}:${encodeURIComponent(branch)}`)

  if (!changed) {
    // While a new line waits for its image, the open PR (and any work on it) is still needed
    if (!pr || waiting) return
    const others = await commitsByOthers(master, pr.head.sha)
    if (others.length) {
      console.log(`PR #${pr.number} looks stale but has commits by others (${others.join(' ')}), leaving it open`)
      return
    }
    await api(`repos/${repo}/issues/${pr.number}/comments`, { method: 'POST', body: { body: 'master already matches what new-versions.yml computes, so this PR is no longer needed.' } })
    await api(`repos/${repo}/pulls/${pr.number}`, { method: 'PATCH', body: { state: 'closed' } })
    return
  }

  const prBody = `${body}\n---\nEvery run of the workflow rewrites this text; comment instead of editing it.\nThe branch may be behind master: use "Update branch" before merging.\n`
  const tip = await api(`repos/${repo}/git/ref/heads/${branch}`).then(
    ref => ref.object.sha as string,
    error => { if (error instanceof HttpError && error.status === 404) return null; throw error },
  )

  if (!pr) {
    if (tip) await api(`repos/${repo}/git/refs/heads/${branch}`, { method: 'DELETE' })
    const commit = await commitOn(master, content, title)
    await api(`repos/${repo}/git/refs`, { method: 'POST', body: { ref: `refs/heads/${branch}`, sha: commit } })
    const created = await api(`repos/${repo}/pulls`, { method: 'POST', body: { base: 'master', head: branch, title, body: prBody } })
    console.log(`Opened ${created.html_url}`)
    return
  }

  if (!tip) throw new Error(`PR #${pr.number} is open but ${branch} does not exist`)
  if ((await fileAt(file, tip)) === content) {
    console.log(`${branch} already has this ${file}`)
  } else {
    const others = await commitsByOthers(master, tip)
    if (others.length) throw new Error(`${branch} has commits by others (${others.join(' ')}). Merge or close PR #${pr.number}, then rerun.`)
    const commit = await commitOn(tip, content, title)
    // Not forced: rejected if the branch moved in the meantime
    await api(`repos/${repo}/git/refs/heads/${branch}`, { method: 'PATCH', body: { sha: commit, force: false } })
  }
  await api(`repos/${repo}/pulls/${pr.number}`, { method: 'PATCH', body: { title, body: prBody } })
  console.log(`Updated ${pr.html_url}`)
}

// Short SHAs of the branch's commits that the app (BOT) did not make
async function commitsByOthers(master: string, tip: string): Promise<string[]> {
  const { commits } = await api(`repos/${repo}/compare/${master}...${tip}`)
  return commits.filter((c: any) => c.author?.login !== process.env.BOT).map((c: any) => c.sha.slice(0, 7))
}

// A new commit on <parent> whose tree only changes docker-bake.json
async function commitOn(parent: string, content: string, message: string): Promise<string> {
  const { tree: { sha: baseTree } } = await api(`repos/${repo}/git/commits/${parent}`)
  const blob = await api(`repos/${repo}/git/blobs`, { method: 'POST', body: { content, encoding: 'utf-8' } })
  const tree = await api(`repos/${repo}/git/trees`, {
    method: 'POST',
    body: { base_tree: baseTree, tree: [{ path: file, mode: '100644', type: 'blob', sha: blob.sha }] },
  })
  const commit = await api(`repos/${repo}/git/commits`, { method: 'POST', body: { message, tree: tree.sha, parents: [parent] } })
  return commit.sha
}

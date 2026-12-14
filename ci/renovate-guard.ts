// The "renovate-guard" check: may this PR merge without a human review?
// Green if the PR is a verified upstream update of existing lines, or if someone with write access approved it.
// The PR's code is never run: its files are only read through the GitHub API.
import { api, apiList, fileAt, repo, writeSummary } from './github.ts'
import { digestOf, type DigestLookup } from './registry.ts'
import { compareVersions, formatVersions, parseVersions, splitTag, stacks } from './versions.ts'

interface ChangedFile {
  filename: string
  status: string
}

// Returns one "ok" line per updated row, throws with the reason if the PR needs a review.
// Allowed: PHP patch or digest updates, Node minor, patch or digest updates, never into another line.
export async function checkUpdate(files: ChangedFile[], before: string | null, after: string | null, lookup: DigestLookup): Promise<string[]> {
  if (files.length !== 1) throw new Error(`the PR changes ${files.length} files, the auto lane allows only docker-bake.json`)
  if (files[0].filename !== 'docker-bake.json') throw new Error(`the changed file is ${files[0].filename}, not docker-bake.json`)
  if (files[0].status !== 'modified' || before === null || after === null) throw new Error(`docker-bake.json is ${files[0].status}, not modified`)

  const old = parseVersions(before)
  const updated = parseVersions(after)
  // Anything besides the known fields would change the file's format, e.g. an added bake target
  if (after !== formatVersions(updated)) throw new Error('docker-bake.json changes more than versions')

  const ok: string[] = []
  for (const stack of stacks) {
    const { rows, eolLines, keepLines } = updated[stack]
    if (JSON.stringify([eolLines, keepLines]) !== JSON.stringify([old[stack].eolLines, old[stack].keepLines])) {
      throw new Error(`the ${stack} EOL or KEEP lines changed`)
    }
    if (rows.map(row => row.line).join() !== old[stack].rows.map(row => row.line).join()) {
      throw new Error(`${stack} lines change: adding or removing a line needs a review`)
    }
    for (const [i, row] of rows.entries()) {
      const was = old[stack].rows[i]
      if (row.tag === was.tag && row.digest === was.digest) continue
      const from = splitTag(was.tag)
      const to = splitTag(row.tag)
      if (to.variant !== from.variant) throw new Error(`${stack} ${row.line} changes variant ${from.variant} -> ${to.variant}`)
      if (compareVersions(to.version, from.version) < 0) throw new Error(`${stack} ${row.line} goes back from ${was.tag} to ${row.tag}`)
      const current = await lookup(stack, row.tag)
      if (current !== row.digest) throw new Error(`${stack}:${row.tag} is ${current ?? 'missing'} on Docker Hub, the PR pins ${row.digest}`)
      ok.push(`ok: ${stack} ${row.line} ${was.tag} -> ${row.tag} (${row.digest})`)
    }
  }
  if (!ok.length) throw new Error('no version was changed')
  return ok
}

// Someone with write access, other than the author, approved the head commit.
// Only each reviewer's latest decisive review counts, so a later "changes requested" cancels an approval.
async function approvedBy(pr: string, author: string, headSha: string): Promise<string | null> {
  const latest = new Map<string, any>()
  for (const review of await apiList(`repos/${repo}/pulls/${pr}/reviews`)) {
    if (review.state !== 'COMMENTED' && review.user) latest.set(review.user.login, review)
  }
  for (const [login, review] of latest) {
    if (review.state !== 'APPROVED' || review.commit_id !== headSha || login === author) continue
    // A reviewer whose permission can't be looked up (bot, deleted account) doesn't count
    const permission = await api(`repos/${repo}/collaborators/${login}/permission`).then(r => r.permission, () => null)
    if (['admin', 'maintain', 'write'].includes(permission)) return `${login} (${permission})`
  }
  return null
}

if (import.meta.main) {
  const { PR = '', AUTHOR = '', BASE_SHA = '', HEAD_SHA = '' } = process.env
  const compare = await api(`repos/${repo}/compare/${BASE_SHA}...${HEAD_SHA}`)
  const mergeBase = compare.merge_base_commit.sha

  let verdict: string
  try {
    const before = await fileAt('docker-bake.json', mergeBase)
    const after = await fileAt('docker-bake.json', HEAD_SHA)
    verdict = (await checkUpdate(compare.files ?? [], before, after, digestOf)).join('\n')
    writeSummary(`### Auto lane: verified upstream update\n\n\`\`\`\n${verdict}\n\`\`\``)
    process.exit(0)
  } catch (error) {
    verdict = `needs review: ${(error as Error).message}`
    console.log(verdict)
  }

  const approver = await approvedBy(PR, AUTHOR, HEAD_SHA)
  if (approver) {
    writeSummary(`### Approved by ${approver}\n\n\`\`\`\n${verdict}\n\`\`\``)
  } else {
    writeSummary(`### Needs an approving review\n\n\`\`\`\n${verdict}\n\`\`\`\n\nNo approval from a person with write access on ${HEAD_SHA.slice(0, 7)}.`)
    console.log('::error::needs an approving review (see summary)')
    process.exitCode = 1
  }
}

// Adds new PHP and Node lines and removes lines past end of life, using endoflife.date and Docker Hub.
//
//   STACK=php node ci/new-versions.ts
//
// Prints the result. In GitHub Actions with GH_TOKEN set, it opens, updates or closes the stack's PR with the new
// docker-bake.json. Adding or removing a line is never a plain update, so these PRs always need a review.
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { digestOf, type DigestLookup } from './registry.ts'
import { writeSummary } from './github.ts'
import { syncPullRequest } from './pull-request.ts'
import { bakeFile, compareVersions, formatVersions, linePattern, parseVersions, splitTag, type Row, type Stack, type Versions } from './versions.ts'

const names = { php: 'PHP', node: 'Node' }
const feeds = { php: 'https://endoflife.date/api/php.json', node: 'https://endoflife.date/api/nodejs.json' }
const datePattern = /^\d{4}-\d{2}-\d{2}$/

// One release cycle as endoflife.date lists it
interface Cycle {
  cycle: string
  releaseDate: string
  eol: string | boolean
  latest?: string
  lts?: string | boolean
}

export interface Plan {
  versions: Versions
  title: string
  body: string
  // A new line is released but its image is not on Docker Hub yet
  waiting: boolean
}

export async function plan(stack: Stack, versions: Versions, feed: Cycle[], today: string, lookup: DigestLookup): Promise<Plan> {
  if (!Array.isArray(feed) || !feed.length) throw new Error(`the ${stack} feed is not a list of cycles`)
  const name = names[stack]
  const prefix = stack.toUpperCase()
  const soon = new Date(Date.parse(today) + 90 * 86400_000).toISOString().slice(0, 10)
  const variant = splitTag(versions[stack].rows[0].tag).variant
  const { keepLines } = versions[stack]

  let rows = [...versions[stack].rows]
  const eolLines = [...versions[stack].eolLines]
  const titles: string[] = []
  const added: string[] = []
  const removed: string[] = []
  const kept: string[] = []
  const eolSoon: string[] = []
  const skipped: string[] = []

  for (const { cycle, releaseDate, eol, latest, lts } of feed) {
    const inBake = rows.some(row => row.line === cycle)
    // Old cycles with odd data (e.g. node 0.8) are ignored, so they can't stop the run
    if (!inBake && !linePattern[stack].test(cycle)) continue
    const pastEol = eol === true || (typeof eol === 'string' && datePattern.test(eol) && eol < today)
    if (!pastEol && eol !== false && !datePattern.test(String(eol))) throw new Error(`${stack} ${cycle}: eol is ${JSON.stringify(eol)}`)

    if (inBake) {
      if (pastEol && keepLines.includes(cycle)) {
        kept.push(`- ${name} ${cycle}: past end of life since ${eol}, still built because it is in ${prefix}_KEEP_LINES.`)
      } else if (pastEol) {
        rows = rows.filter(row => row.line !== cycle)
        if (!eolLines.includes(cycle)) eolLines.push(cycle)
        removed.push(`- ${name} ${cycle}`)
        titles.push(`drop ${name} ${cycle} (EOL)`)
      } else if (typeof eol === 'string' && eol < soon) {
        eolSoon.push(`- ${name} ${cycle} reaches end of life on ${eol}. After that, this workflow removes it unless it is in ${prefix}_KEEP_LINES.`)
      }
      continue
    }

    // A missing line is added once it is released, not past end of life, and (Node) LTS
    if (pastEol) continue
    if (!datePattern.test(releaseDate)) throw new Error(`${stack} ${cycle}: releaseDate is ${JSON.stringify(releaseDate)}`)
    if (releaseDate > today) continue
    if (stack === 'node') {
      if (lts !== true && lts !== false && !datePattern.test(String(lts))) throw new Error(`node ${cycle}: lts is ${JSON.stringify(lts)}`)
      if (lts === false || (typeof lts === 'string' && lts > today)) continue
    }
    if (!/^\d+\.\d+\.\d+$/.test(latest ?? '') || !latest!.startsWith(`${cycle}.`)) throw new Error(`${stack} ${cycle}: latest is ${JSON.stringify(latest)}`)

    const tag = `${latest}${variant}`
    const digest = await lookup(stack, tag)
    if (!digest) {
      skipped.push(`- ${name} ${cycle}: \`${stack}:${tag}\` is not on Docker Hub yet, retried next run.`)
      continue
    }
    rows.push({ line: cycle, image: stack, tag, digest } satisfies Row)
    added.push(`- ${name} ${cycle}: \`${stack}:${tag}@${digest}\``)
    titles.push(`add ${name} ${cycle}`)
  }

  if (!rows.length) throw new Error(`every ${stack} line would be removed`)
  rows.sort((a, b) => compareVersions(a.line, b.line))

  const section = (heading: string, lines: string[], intro = '') =>
    lines.length ? `\n### ${heading}\n\n${intro}${lines.join('\n')}\n` : ''
  const body = [
    'Opened by `.github/workflows/new-versions.yml` with data from endoflife.date. Needs a review.\n',
    section('New lines', added),
    section('Past end of life: removed', removed,
      `No longer rebuilt; the published tags stay. Recorded in ${prefix}_EOL_LINES; to keep building a line, add it to ${prefix}_KEEP_LINES instead.\n\n`),
    section('Kept past end of life', kept),
    section('End of life in less than 90 days', eolSoon),
    section('Skipped', skipped),
    added.length ? '\nBefore merging: check the boilerplates and any line-specific code (e.g. in `images/*/Dockerfile`) for the new lines.\n' : '',
  ].join('')

  return {
    versions: { ...versions, [stack]: { rows, eolLines, keepLines } },
    title: titles.length ? `feat(${stack}): ${titles.join(', ')}` : 'No new or end-of-life lines',
    body,
    waiting: skipped.length > 0,
  }
}

async function fetchFeed(url: string): Promise<Cycle[]> {
  for (let attempt = 1; ; attempt++) {
    const response = await fetch(url).catch(error => error as Error)
    if (!(response instanceof Error) && response.ok) return response.json()
    const reason = response instanceof Error ? response.message : `HTTP ${response.status}`
    if (attempt === 3) throw new Error(`${url}: ${reason}`)
    await new Promise(resolve => setTimeout(resolve, attempt * 10_000))
  }
}

if (import.meta.main) {
  const stack = process.env.STACK as Stack
  if (stack !== 'php' && stack !== 'node') throw new Error('STACK must be php or node')

  const current = readFileSync(bakeFile, 'utf8')
  const today = new Date().toISOString().slice(0, 10)
  const result = await plan(stack, parseVersions(current), await fetchFeed(feeds[stack]), today, digestOf)
  const content = formatVersions(result.versions)
  console.log(`${result.title}\n\n${result.body}`)
  writeSummary(`## ${result.title}\n\n${result.body}`)

  if (process.env.GITHUB_ACTIONS && process.env.GH_TOKEN) {
    const master = execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
    await syncPullRequest({ branch: `feature/new-lines-${stack}`, master, changed: content !== current, content, ...result })
  }
}

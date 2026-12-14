// Reads and writes docker-bake.json: the image lines of each stack and the upstream image each one is built from.

export type Stack = 'php' | 'node'
export const stacks: Stack[] = ['php', 'node']

export interface Row {
  line: string
  image: Stack
  tag: string
  digest: string
}

export interface StackVersions {
  rows: Row[]
  // Lines removed after their end of life
  eolLines: string[]
  // Lines still built after their end of life (set by people only)
  keepLines: string[]
}

export type Versions = Record<Stack, StackVersions>

export const bakeFile = new URL('../docker-bake.json', import.meta.url)

// A PHP line is a minor (8.4), a Node line is an LTS major (22)
export const linePattern = { php: /^\d+\.\d+$/, node: /^\d+$/ }
const tagPattern = /^(\d+\.\d+\.\d+)(-[a-z0-9.-]+)$/
const digestPattern = /^sha256:[a-f0-9]{64}$/

const variableNames = (stack: Stack) => {
  const prefix = stack.toUpperCase()
  return { rows: `${prefix}_VERSIONS`, eolLines: `${prefix}_EOL_LINES`, keepLines: `${prefix}_KEEP_LINES` }
}

export function splitTag(tag: string): { version: string; variant: string } {
  const match = tagPattern.exec(tag)
  if (!match) throw new Error(`tag ${tag} is not <x.y.z>-<variant>`)
  return { version: match[1], variant: match[2] }
}

// Compares "8.4.28" and "8.4.3" by number, not as text
export function compareVersions(a: string, b: string): number {
  const x = a.split('.').map(Number)
  const y = b.split('.').map(Number)
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) - (y[i] ?? 0)
  }
  return 0
}

export function parseVersions(text: string): Versions {
  const variables = JSON.parse(text).variable ?? {}
  const known = stacks.flatMap(stack => Object.values(variableNames(stack)))
  const unknown = Object.keys(variables).filter(name => !known.includes(name))
  if (unknown.length) throw new Error(`unknown variables in docker-bake.json: ${unknown.join(', ')}`)

  const list = (name: string): any[] => {
    const value = variables[name]?.default
    if (!Array.isArray(value)) throw new Error(`${name} is missing or not a list`)
    return value
  }
  const lines = (name: string, stack: Stack): string[] => {
    const result = list(name)
    for (const line of result) {
      if (typeof line !== 'string' || !linePattern[stack].test(line)) throw new Error(`${name}: ${JSON.stringify(line)} is not a ${stack} line`)
    }
    return result
  }

  const parseStack = (stack: Stack): StackVersions => {
    const names = variableNames(stack)
    const rows = list(names.rows).map(row => checkRow(row, stack))
    if (!rows.length) throw new Error(`${names.rows} is empty`)
    if (new Set(rows.map(row => row.line)).size !== rows.length) throw new Error(`${names.rows} lists a line twice`)
    if (new Set(rows.map(row => splitTag(row.tag).variant)).size !== 1) throw new Error(`${names.rows} mixes image variants`)
    return { rows, eolLines: lines(names.eolLines, stack), keepLines: lines(names.keepLines, stack) }
  }
  return { php: parseStack('php'), node: parseStack('node') }
}

function checkRow(row: Row, stack: Stack): Row {
  const text = JSON.stringify(row)
  if (Object.keys(row).sort().join() !== 'digest,image,line,tag') throw new Error(`unexpected fields in ${text}`)
  if (row.image !== stack) throw new Error(`${text} is not a ${stack} image`)
  if (!linePattern[stack].test(row.line)) throw new Error(`${text}: "${row.line}" is not a ${stack} line`)
  if (!splitTag(row.tag).version.startsWith(`${row.line}.`)) throw new Error(`${text}: tag is not in line ${row.line}`)
  if (!digestPattern.test(row.digest)) throw new Error(`${text}: digest is not sha256:<64 hex>`)
  return row
}

// One row per line, so Renovate's regex manager and reviewers see one change per line
export function formatVersions(versions: Versions): string {
  const block = (name: string, items: string[]) =>
    items.length
      ? `    "${name}": {\n      "default": [\n${items.map(item => `        ${item}`).join(',\n')}\n      ]\n    }`
      : `    "${name}": {\n      "default": []\n    }`
  const row = (r: Row) => `{ "line": "${r.line}", "image": "${r.image}", "tag": "${r.tag}", "digest": "${r.digest}" }`

  const blocks = stacks.flatMap(stack => {
    const names = variableNames(stack)
    const { rows, eolLines, keepLines } = versions[stack]
    return [
      block(names.rows, rows.map(row)),
      block(names.eolLines, eolLines.map(line => JSON.stringify(line))),
      block(names.keepLines, keepLines.map(line => JSON.stringify(line))),
    ]
  })
  return `{\n  "variable": {\n${blocks.join(',\n')}\n  }\n}\n`
}

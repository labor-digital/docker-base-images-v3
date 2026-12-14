// A minimal GitHub REST client for the workflows, using GH_TOKEN and GITHUB_REPOSITORY.
import { appendFileSync } from 'node:fs'

const token = process.env.GH_TOKEN
export const repo = process.env.GITHUB_REPOSITORY ?? ''

export class HttpError extends Error {
  status: number
  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

export async function api<T = any>(path: string, options: { method?: string; body?: unknown; accept?: string } = {}): Promise<T> {
  const response = await request(path.startsWith('https://') ? path : `https://api.github.com/${path}`, options)
  if (response.status === 204) return undefined as T
  return options.accept === 'application/vnd.github.raw' ? ((await response.text()) as T) : response.json()
}

// Every page of a list endpoint
export async function apiList<T = any>(path: string): Promise<T[]> {
  const items: T[] = []
  let url: string | undefined = `https://api.github.com/${path}${path.includes('?') ? '&' : '?'}per_page=100`
  while (url) {
    const response = await request(url, {})
    items.push(...(await response.json()))
    url = /<([^>]+)>; rel="next"/.exec(response.headers.get('link') ?? '')?.[1]
  }
  return items
}

// A file's content at a commit, or null if it does not exist there
export async function fileAt(path: string, ref: string): Promise<string | null> {
  try {
    return await api<string>(`repos/${repo}/contents/${path}?ref=${ref}`, { accept: 'application/vnd.github.raw' })
  } catch (error) {
    if (error instanceof HttpError && error.status === 404) return null
    throw error
  }
}

async function request(url: string, { method = 'GET', body, accept = 'application/vnd.github+json' }: { method?: string; body?: unknown; accept?: string }) {
  if (!token) throw new Error('GH_TOKEN is not set')
  const response = await fetch(url, {
    method,
    headers: { Authorization: `Bearer ${token}`, Accept: accept, 'X-GitHub-Api-Version': '2022-11-28' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  if (!response.ok) throw new HttpError(response.status, `${method} ${url}: HTTP ${response.status} ${await response.text()}`)
  return response
}

export function writeSummary(markdown: string): void {
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${markdown}\n`)
}

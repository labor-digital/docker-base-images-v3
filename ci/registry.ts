// Looks up what Docker Hub serves for an official image tag right now.
// A HEAD request on the manifest, which Docker Hub does not count as a pull.

const accept = [
  'application/vnd.oci.image.index.v1+json',
  'application/vnd.docker.distribution.manifest.list.v2+json',
  'application/vnd.oci.image.manifest.v1+json',
  'application/vnd.docker.distribution.manifest.v2+json',
].join(', ')

// Shared CI runners hit Docker Hub's anonymous rate limit now and then; wait as long as it asks, up to 3 tries.
async function get(url: string, init?: RequestInit): Promise<Response> {
  for (let attempt = 1; ; attempt++) {
    const response = await fetch(url, init)
    if (response.status !== 429 || attempt === 3) return response
    const seconds = Math.min(Number(response.headers.get('retry-after')) || 10, 60)
    await new Promise((resolve) => setTimeout(resolve, seconds * 1000))
  }
}

// The digest, or null if the tag does not exist. Throws on anything else (network, rate limit after 3 tries).
export async function digestOf(image: string, tag: string): Promise<string | null> {
  const repo = image.includes('/') ? image : `library/${image}`
  const auth = await get(`https://auth.docker.io/token?service=registry.docker.io&scope=repository:${repo}:pull`)
  if (!auth.ok) throw new Error(`Docker Hub token: HTTP ${auth.status}`)
  const { token } = await auth.json()

  const response = await get(`https://registry-1.docker.io/v2/${repo}/manifests/${tag}`, {
    method: 'HEAD',
    headers: { Authorization: `Bearer ${token}`, Accept: accept },
  })
  if (response.status === 404) return null
  if (!response.ok) throw new Error(`Docker Hub ${image}:${tag}: HTTP ${response.status}`)
  const digest = response.headers.get('docker-content-digest') ?? ''
  if (!/^sha256:[a-f0-9]{64}$/.test(digest)) throw new Error(`Docker Hub ${image}:${tag}: no digest in the response`)
  return digest
}

export type DigestLookup = typeof digestOf

// node ci/registry.ts php:8.4.28-apache: prints the digest; exit 2 if the tag does not exist, 1 on any other error
if (import.meta.main) {
  const [image, tag] = (process.argv[2] ?? '').split(':')
  const digest = await digestOf(image, tag)
  if (digest) console.log(digest)
  else process.exitCode = 2
}

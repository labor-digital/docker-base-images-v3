// docker-bake.json is edited by hand (KEEP_LINES), by Renovate and by new-versions; all of them must keep it readable.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { bakeFile, formatVersions, parseVersions } from '../ci/versions.ts'

test('docker-bake.json is valid and in the standard format', () => {
  const text = readFileSync(bakeFile, 'utf8')
  assert.equal(formatVersions(parseVersions(text)), text)
})

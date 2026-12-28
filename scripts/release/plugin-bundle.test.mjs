// The luna plugin as Luna.app carries it. Three places must agree: the files
// in tools/plugins/luna, the bundling phase's inputFiles and outputFiles in
// apple/project.yml (Xcode reads them to know when the phase runs), and what
// scripts/notch/bundle-claude-plugin.sh copies. A file one of them misses is a
// mod that Settings installs without it, or a build that keeps an old copy.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, relative } from 'node:path'

const root = new URL('../../', import.meta.url).pathname
const plugin = join(root, 'tools/plugins/luna')
const yml = readFileSync(join(root, 'apple/project.yml'), 'utf8')

const PHASE = 'Bundle the luna Claude Code plugin'
const SOURCE = '$(SRCROOT)/../tools/plugins/luna'
const RESOURCES = '$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)'

// What ships of the plugin, by its path there: the manifest, the README, and
// every file of these folders. Its tests, its tsconfig.json, its evals and the
// types Claude Code lays in .claude-plugin/types do not ship.
const FOLDERS = ['hooks', 'skills', 'bin', 'types']

/** Every file under `dir`, by its path from it. Finder's own file is no file of ours. */
function files(dir) {
  return readdirSync(dir, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name !== '.DS_Store')
    .map((entry) => relative(dir, join(entry.parentPath, entry.name)))
    .sort()
}

function shipped() {
  const folders = FOLDERS.filter((folder) => existsSync(join(plugin, folder)))
  return ['.claude-plugin/plugin.json', 'README.md', ...folders.flatMap((folder) => files(join(plugin, folder)).map((file) => `${folder}/${file}`))]
}

/** The entries of one list (`inputFiles`, `outputFiles`) of a script phase, read line by line. */
function listed(text, phase, key) {
  const lines = text.split('\n')
  const start = lines.findIndex((line) => line.trim() === `- name: ${phase}`)
  assert.notEqual(start, -1, `apple/project.yml has no script phase named "${phase}"`)
  const at = lines.findIndex((line, i) => i > start && line.trim() === `${key}:`)
  assert.notEqual(at, -1, `the phase has no ${key}`)
  const indent = lines[at].search(/\S/)
  const out = []
  for (const line of lines.slice(at + 1)) {
    if (!line.trim() || /^\s*#/.test(line)) continue
    if (line.search(/\S/) <= indent || !line.trim().startsWith('- ')) break
    out.push(line.trim().slice(2))
  }
  return out
}

const sorted = (list) => [...list].sort()

test('the phase reads every file the plugin ships', () => {
  assert.deepEqual(sorted(listed(yml, PHASE, 'inputFiles')), sorted([
    '$(SRCROOT)/../scripts/notch/bundle-claude-plugin.sh',
    `${SOURCE}/marketplace.json`,
    `${SOURCE}/codex/luna-codex-hook.js`,
    ...shipped().map((file) => `${SOURCE}/${file}`),
  ]), 'inputFiles in apple/project.yml and the files in tools/plugins/luna differ')
})

test('the phase writes every file the plugin ships', () => {
  assert.deepEqual(sorted(listed(yml, PHASE, 'outputFiles')), sorted([
    `${RESOURCES}/ClaudePlugin/.claude-plugin/marketplace.json`,
    `${RESOURCES}/CodexHook/luna-codex-hook.js`,
    ...shipped().map((file) => `${RESOURCES}/ClaudePlugin/plugin/luna/${file}`),
  ]), 'outputFiles in apple/project.yml and the files in tools/plugins/luna differ')
})

test('the script copies the files the phase says it writes, and no other', () => {
  const build = mkdtempSync(join(tmpdir(), 'plugin-bundle-'))
  try {
    const run = spawnSync('bash', [join(root, 'scripts/notch/bundle-claude-plugin.sh')], {
      encoding: 'utf8',
      env: { PATH: process.env.PATH, SRCROOT: join(root, 'apple'), TARGET_BUILD_DIR: build, UNLOCALIZED_RESOURCES_FOLDER_PATH: 'Luna.app/Contents/Resources' },
    })
    assert.equal(run.status, 0, run.stderr)
    assert.deepEqual(
      files(join(build, 'Luna.app/Contents/Resources')).map((file) => `${RESOURCES}/${file}`),
      sorted(listed(yml, PHASE, 'outputFiles')),
      'what bundle-claude-plugin.sh copied and outputFiles in apple/project.yml differ',
    )
  } finally {
    rmSync(build, { recursive: true, force: true })
  }
})

test('the scanner reads one list of one phase', () => {
  const sample = [
    'postBuildScripts:', '  - name: Other', '    inputFiles:', '      - x', '  - name: Mine', '    showEnvVars: false',
    '    inputFiles:', '      - a', '      # a comment', '', '      - b', '    outputFiles:', '      - c', 'targets:',
  ].join('\n')
  assert.deepEqual(listed(sample, 'Mine', 'inputFiles'), ['a', 'b'])
  assert.deepEqual(listed(sample, 'Mine', 'outputFiles'), ['c'])
})

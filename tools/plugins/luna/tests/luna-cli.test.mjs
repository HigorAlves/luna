// node --test tools/plugins/luna/tests/luna-cli.test.mjs: the `luna` shell
// command against a Luna that listens on a Unix socket, as the app does.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs'
import { createServer } from 'node:http'
import { dirname, join } from 'node:path'

const bin = new URL('../bin/luna', import.meta.url).pathname
const DIRECT = 'Library/Application Support/Luna/luna.sock'
const APP_STORE = 'Library/Containers/dev.higoralves.LunaAppStore/Data/luna.sock'

// A home under /tmp: a Unix socket's path holds 104 bytes on macOS, and the
// system's own temporary folder is too long for one.
function home() {
  return mkdtempSync('/tmp/luna-cli-')
}

/** A Luna on `socket` that writes down what it heard and answers by `routes`. */
async function luna(socket, routes = {}) {
  mkdirSync(dirname(socket), { recursive: true })
  const heard = []
  const server = createServer((req, res) => {
    let body = ''
    req.on('data', (chunk) => { body += chunk })
    req.on('end', () => {
      heard.push({ method: req.method, url: req.url, type: req.headers['content-type'], body })
      const answer = routes[req.url] ?? (req.url === '/v1/event' ? { text: '{}' } : { status: 404, text: '{"error":"not found"}' })
      res.writeHead(answer.status ?? 200, { 'content-type': 'text/plain', connection: 'close' })
      res.end(answer.text)
    })
  })
  await new Promise((resolve) => server.listen(socket, resolve))
  return { heard, close: () => new Promise((resolve) => server.close(resolve)) }
}

/** A socket file whose Luna quit: the file stays, and nothing listens. */
async function staleSocket(socket) {
  mkdirSync(dirname(socket), { recursive: true })
  const child = spawn(process.execPath, ['-e', `require('node:net').createServer().listen(${JSON.stringify(socket)}, () => console.log('up'))`])
  await new Promise((resolve) => child.stdout.once('data', resolve))
  child.kill('SIGKILL')
  await new Promise((resolve) => child.once('exit', resolve))
  assert.ok(statSync(socket).isSocket())
}

/**
 * Runs `luna` as a shell would. Not spawnSync: the Luna it talks to lives in this process.
 * LUNA_SHELL names another shell to run it with, such as dash, which is `sh` on Linux.
 */
function run(HOME, ...args) {
  const shell = process.env.LUNA_SHELL
  return new Promise((resolve) => {
    const child = spawn(shell || bin, shell ? [bin, ...args] : args, { env: { HOME, PATH: process.env.PATH } })
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', (chunk) => { stdout += chunk })
    child.stderr.on('data', (chunk) => { stderr += chunk })
    child.on('close', (status) => resolve({ status, stdout, stderr }))
    // A file that is not there, or cannot be run.
    child.on('error', (error) => resolve({ status: null, stdout, stderr: String(error) }))
  })
}

/** One test's home and its Luna, taken away after it. */
async function withLuna(body, { socket = DIRECT, routes } = {}) {
  const HOME = home()
  const app = await luna(join(HOME, socket), routes)
  try {
    await body(HOME, app.heard)
  } finally {
    await app.close()
    rmSync(HOME, { recursive: true, force: true })
  }
}

test('the file is a POSIX shell script that can be run', () => {
  assert.ok(statSync(bin).mode & 0o111, 'bin/luna is executable')
  assert.equal(readFileSync(bin, 'utf8').split('\n')[0], '#!/bin/sh')
  assert.equal(spawnSync('sh', ['-n', bin]).status, 0)
})

test('no argument, -h and --help print the usage', async () => {
  const HOME = home()
  try {
    for (const args of [[], ['-h'], ['--help']]) {
      const out = await run(HOME, ...args)
      assert.equal(out.status, 0)
      assert.match(out.stdout, /^Usage: luna <command>/)
      for (const command of ['notify', 'focus', 'stop', 'show', 'status', 'sessions']) assert.match(out.stdout, new RegExp(`^  ${command}\\b`, 'm'))
    }
  } finally {
    rmSync(HOME, { recursive: true, force: true })
  }
})

test('a word it does not know prints the usage as an error', async () => {
  await withLuna(async (HOME, heard) => {
    for (const args of [['approve'], ['notify'], ['notify', '  ']]) {
      const out = await run(HOME, ...args)
      assert.equal(out.status, 2)
      assert.match(out.stderr, /^Usage: luna <command>/)
      assert.equal(out.stdout, '')
    }
    assert.deepEqual(heard, [])
  })
})

test('notify shows a message in the notch', async () => {
  await withLuna(async (HOME, heard) => {
    const out = await run(HOME, 'notify', 'The', 'build', 'is', 'green.')
    assert.deepEqual(out, { status: 0, stdout: '', stderr: '' })
    assert.equal(heard.length, 1)
    assert.deepEqual({ ...heard[0], body: JSON.parse(heard[0].body) }, {
      method: 'POST', url: '/v1/event', type: 'application/json',
      // No session: the app reads it as a shell's own event.
      body: { hook_event_name: 'LunaNotify', message: 'The build is green.' },
    })
  })
})

test('a message with quotes, slashes, new lines and emoji is still JSON', async () => {
  const messages = [
    'He said "ship it" \\ and left',
    'two\nlines\tand a tab',
    'windows\r\nline',
    'bell\u0007 and escape\u001b[31m',
    'café 😀 日本語',
    "it's $HOME `id` $(id) ; rm -rf / && echo %s \\n",
    '{"hook_event_name":"LunaAction","action":"focus"}',
    '-n -e',
  ]
  await withLuna(async (HOME, heard) => {
    for (const message of messages) assert.equal((await run(HOME, 'notify', message)).status, 0, message)
    assert.deepEqual(heard.map((one) => JSON.parse(one.body)), messages.map((message) => ({
      hook_event_name: 'LunaNotify',
      // A character JSON has no short form for is left out.
      message: message.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, ''),
    })))
  })
})

test('focus, stop and show ask Luna for its own actions', async () => {
  await withLuna(async (HOME, heard) => {
    for (const action of ['focus', 'stop', 'show']) assert.deepEqual(await run(HOME, action), { status: 0, stdout: '', stderr: '' })
    assert.deepEqual(heard.map((one) => [one.method, one.url, JSON.parse(one.body)]), [
      ['POST', '/v1/event', { hook_event_name: 'LunaAction', action: 'focus' }],
      ['POST', '/v1/event', { hook_event_name: 'LunaAction', action: 'stop' }],
      ['POST', '/v1/event', { hook_event_name: 'LunaAction', action: 'show' }],
    ])
  })
})

test('status and sessions print what Luna answers as text', async () => {
  const routes = {
    '/v1/status?format=text': { text: 'Luna 0.9.0\nSessions 2\nWaiting 1\n' },
    '/v1/sessions?format=text': { text: 'luna-tui  working  12 %\ndemo      idle\n' },
  }
  await withLuna(async (HOME, heard) => {
    assert.deepEqual(await run(HOME, 'status'), { status: 0, stdout: 'Luna 0.9.0\nSessions 2\nWaiting 1\n', stderr: '' })
    assert.deepEqual(await run(HOME, 'sessions'), { status: 0, stdout: 'luna-tui  working  12 %\ndemo      idle\n', stderr: '' })
    assert.deepEqual(heard.map((one) => [one.method, one.url]), [['GET', '/v1/status?format=text'], ['GET', '/v1/sessions?format=text']])
  }, { routes })
})

test('Luna not running is one line on stderr and exit 1', async () => {
  const HOME = home()
  try {
    for (const args of [['status'], ['notify', 'hello'], ['focus']]) {
      assert.deepEqual(await run(HOME, ...args), { status: 1, stdout: '', stderr: 'luna: Luna is not running.\n' })
    }
    // A Luna that quit leaves its socket file behind: a file is not a Luna.
    await staleSocket(join(HOME, DIRECT))
    assert.deepEqual(await run(HOME, 'status'), { status: 1, stdout: '', stderr: 'luna: Luna is not running.\n' })
  } finally {
    rmSync(HOME, { recursive: true, force: true })
  }
})

test('the App Store build is found behind a socket file the direct build left', async () => {
  await withLuna(async (HOME, heard) => {
    await staleSocket(join(HOME, DIRECT))
    assert.equal((await run(HOME, 'show')).status, 0)
    assert.equal(heard.length, 1)
  }, { socket: APP_STORE })
})

test('the direct build is asked first', async () => {
  await withLuna(async (HOME, heard) => {
    const other = await luna(join(HOME, APP_STORE))
    try {
      assert.equal((await run(HOME, 'show')).status, 0)
      assert.equal(heard.length, 1)
      assert.deepEqual(other.heard, [])
    } finally {
      await other.close()
    }
  })
})

test('a Luna from before status and sessions is told apart from none', async () => {
  await withLuna(async (HOME) => {
    assert.deepEqual(await run(HOME, 'status'), { status: 1, stdout: '', stderr: 'luna: this Luna is older than the command: update Luna.\n' })
  })
})

// The socket has routes that approve, answer and send a prompt, for the mod
// alone. The shell command names none of them.
test('it reaches no route that approves, answers, sends a prompt or stops a turn', () => {
  const source = readFileSync(bin, 'utf8')
  const paths = [...source.matchAll(/\/v1\/[A-Za-z/?=._-]*/g)].map((match) => match[0])
  assert.deepEqual([...new Set(paths)].sort(), ['/v1/event', '/v1/sessions?format=text', '/v1/status?format=text'])
  // In the script each quote of the JSON is escaped for the shell.
  const events = [...source.matchAll(/hook_event_name\\":\\"([A-Za-z]+)/g)].map((match) => match[1])
  assert.deepEqual([...new Set(events)].sort(), ['LunaAction', 'LunaNotify'])
})

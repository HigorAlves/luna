// /luna's words: the bug in its lookup, /luna doctor and /luna status.

import { expect, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import { CONNECTED, MACHINE, SOCKET, TOKEN, lunaAnd, machineSays, sent, start, stubLuna, toMachine, typed, written, type Answer, type Call, type Repo } from './stub'

/// `toString` and `constructor` are keys every object inherits: a lookup that
/// finds them took them for actions, and sent them to Luna.
test('/luna with a word every object inherits explains itself and sends nothing', async ($, on) => {
  const { calls } = stubLuna($, on)
  await start($)
  for (const word of ['toString', 'constructor', 'hasOwnProperty', '__proto__']) {
    expect((await $.command.run(typed(word))).text).toMatch(/^Usage: /)
  }
  expect(sent(calls, 'LunaAction')).toEqual([])
})

// MARK: - /luna doctor

const HEALTH = [
  'acme/demo: linked, image ready, 2 checks',
  'Project: demo. Settings: saved 2026-12-20.',
  'Last environment stop: none.',
].join('\n')

test('/luna doctor checks Claude Code, Luna, the mod, the machine and the repository', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { mod: '1.0.0' })
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''

  expect(out).toMatch(/ok +Claude Code +2\.1\.352/)
  expect(out).toMatch(/ok +Luna +/)
  expect(out).toMatch(/ok +Mod +1\.0\.0/)
  expect(out).toMatch(/ok +Machine +http:\/\/127\.0\.0\.1:4318/)
  expect(out).toMatch(/ok +Repository +acme\/demo: linked, image ready, 2 checks/)
  // The whole report follows the table.
  expect(out).toContain('Last environment stop: none.')
  expect(out).not.toMatch(/fail/)
})

test('the doctor asks the machine for the health of the folder, once, with the setup token', { options: CONNECTED }, async ($, on) => {
  const { calls } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)))
  await start($)
  await $.command.run(typed('doctor'))

  const asked = calls.filter(toMachine)
  expect(asked.length).toBe(1)
  expect(asked[0]).toMatchObject({
    url: MACHINE + '/agent/mcp',
    method: 'POST',
    headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', authorization: 'Bearer ' + TOKEN },
    body: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'repo_health', arguments: { repo: '/work/demo' } } },
  })
  // The machine is not Luna: nothing goes to it over Luna's socket.
  expect(asked[0]?.socketPath).toBeUndefined()
})

test('the doctor never prints the token', { options: CONNECTED }, async ($, on) => {
  // A machine that repeats what it was sent.
  stubLuna($, on, lunaAnd(() => machineSays(`No project for the caller of ${TOKEN}.`, true)))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/fail +Repository +No project for the caller of/)
  expect(out).not.toContain(TOKEN)
})

test('with no Luna and no machine, each row names its fix', async ($, on) => {
  const { calls } = stubLuna($, on, () => ({ deny: 'connect ENOENT' }), { sockets: [] })
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''

  expect(out).toMatch(/fail +Luna +.*open Luna/)
  expect(out).toMatch(/off +Mod +/)
  expect(out).toMatch(/off +Machine +not connected: install the mod from Luna's settings/)
  expect(out).toMatch(/off +Repository +/)
  expect(calls.filter(toMachine)).toEqual([])
})

test('a Claude Code under the floor is told to update', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' })), { version: '2.1.340' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/fail +Claude Code +2\.1\.340 is older than 2\.1\.352: update Claude Code/)
})

test('a development build of Claude Code is read by the release it is built from', async ($, on) => {
  stubLuna($, on, undefined, { version: '2.1.360-dev.20261220.t101500.sha1a2b3c4', base: '2.1.360-dev' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/ok +Claude Code +2\.1\.360-dev/)
})

test('a Luna that does not say which mod it carries is an older Luna', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' }), null), { mod: '1.0.0' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/fail +Mod +.*older Luna: update Luna/)
})

test('a mod older than the one Luna carries is told to update', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' }), { buddy: 'Mochi', bundledMod: '1.10.0' }), { mod: '1.9.3' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/fail +Mod +1\.9\.3 is older than Luna's 1\.10\.0: update the mod in Luna's settings/)
})

test('a mod newer than the one Luna carries is fine', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' }), { buddy: 'Mochi', bundledMod: '1.0.0' }), { mod: '1.1.0' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/ok +Mod +1\.1\.0/)
})

test('a machine that is not running, refuses the token or is older, each names its fix', { options: CONNECTED }, async ($, on) => {
  let machine: Answer = { deny: 'connect ECONNREFUSED' }
  stubLuna($, on, lunaAnd(() => machine))
  await start($)
  const doctor = async () => (await $.command.run(typed('doctor'))).text ?? ''

  expect(await doctor()).toMatch(/fail +Machine +no answer at http:\/\/127\.0\.0\.1:4318: start the Luna machine/)
  machine = { status: 401, text: '{"error":"unauthorized"}' }
  expect(await doctor()).toMatch(/fail +Machine +it refused the token: install the mod again from Luna's settings/)
  // The machine's MCP server answers a tool it does not have as a failed call.
  machine = machineSays('MCP error -32602: Tool repo_health not found', true)
  expect(await doctor()).toMatch(/fail +Machine +it is older than the plugin: update the Luna machine/)
  machine = { text: JSON.stringify({ jsonrpc: '2.0', id: 1, error: { code: -32601, message: 'Method not found' } }) }
  expect(await doctor()).toMatch(/fail +Machine +it is older than the plugin/)
  machine = { status: 500, text: 'oops' }
  const broken = await doctor()
  expect(broken).toMatch(/fail +Machine +it answered HTTP 500/)
  expect(broken).toMatch(/off +Repository +/)
})

test('a machine that answers as a stream is read too', { options: CONNECTED }, async ($, on) => {
  const frame = 'event: message\ndata: ' + machineSays(HEALTH).text + '\n\n'
  stubLuna($, on, lunaAnd(() => ({ text: frame })))
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/ok +Repository +acme\/demo/)
})

test('the doctor waits five seconds at most for a machine that never answers', { options: CONNECTED }, async ($, on) => {
  const { clock } = stubLuna($, on, lunaAnd(() => ({ held: new Promise(() => {}) })))
  await start($)
  let out: string | undefined
  $.command.run(typed('doctor')).then((r) => { out = r.text })
  await clock.advance(4_000)
  expect(out).toBeUndefined()
  await clock.advance(1_500)
  expect(out).toMatch(/fail +Machine +no answer at/)
})

test('the doctor waits three seconds at most for a Luna that never answers', async ($, on) => {
  let wedged = false
  const { clock } = stubLuna($, on, (c) => wedged && c.body?.hook_event_name === 'LunaHello' ? { held: new Promise(() => {}) } : { text: c.method === 'GET' ? '[]' : '{}' })
  await start($)
  wedged = true
  let out: string | undefined
  $.command.run(typed('doctor')).then((r) => { out = r.text })
  await clock.advance(2_000)
  expect(out).toBeUndefined()
  await clock.advance(1_500)
  expect(out).toMatch(/fail +Luna +.*no answer/)
})

/// A Luna started after the session: the poll finds it within ten seconds.
/// The doctor's hello found it already, so /luna works at once.
test('a Luna the doctor found is linked at once', async ($, on) => {
  const sockets: string[] = []
  const { calls } = stubLuna($, on, lunaAnd(() => ({ deny: 'unused' })), { sockets })
  await start($)
  expect((await $.command.run(typed('focus'))).text).toMatch(/not running/)
  sockets.push(SOCKET)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/ok +Luna +/)
  expect((await $.command.run(typed('focus'))).text).toMatch(/[Ff]ocus/)
  expect(sent(calls, 'LunaAction').map(b => b.action)).toEqual(['focus'])
})

// MARK: - How the machine says its report stands

/// The machine answers every state as a report, never as a failed call: a
/// repository that it does not see is one too. Beside the text it says how
/// the machine and the repository stand, and the rows are marked from that.
const UNSEEN = '/work/demo: the machine does not see a repository at this path\nLuna machine: healthy'
const WAITING = 'acme/demo: linked, settings imported (rev 2), image build failed, a Dockerfile waits for approval\nLuna machine: healthy'
const NO_SANDBOX = 'acme/demo: linked, settings imported (rev 2), its own image, nothing waits, no sandbox\nLuna machine: has problems'

test('a repository that the machine does not see is a failed row', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(UNSEEN, false, { machine: 'ok', repository: 'unseen' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/ok +Machine +http:\/\/127\.0\.0\.1:4318/)
  expect(out).toMatch(/fail +Repository +\/work\/demo: the machine does not see a repository at this path/)
  // The report follows the table: it says where the machine looks.
  expect(out).toContain('Luna machine: healthy')
})

test('a repository that waits for a person is a failed row, and its first line says for what', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(WAITING, false, { machine: 'ok', repository: 'attention' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/ok +Machine +/)
  expect(out).toMatch(/fail +Repository +acme\/demo: linked, settings imported \(rev 2\), image build failed, a Dockerfile waits for approval/)
})

test('a machine that reports problems is a failed row, whatever the repository', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(NO_SANDBOX, false, { machine: 'problems', repository: 'ok' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/fail +Machine +http:\/\/127\.0\.0\.1:4318 reports problems, or has no sandbox: \/luna doctor prints its report/)
  expect(out).toMatch(/ok +Repository +acme\/demo: linked/)
  expect(out).toContain('Luna machine: has problems')
})

test('a machine and a repository that are both ok are two ok rows', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(HEALTH, false, { machine: 'ok', repository: 'ok' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/ok +Machine +http:\/\/127\.0\.0\.1:4318\n/)
  expect(out).toMatch(/ok +Repository +acme\/demo: linked, image ready, 2 checks/)
  expect(out).not.toMatch(/fail/)
})

/// An older machine says nothing beside its text, and a newer one may say a
/// word that this mod does not know: each row then stands as it did before.
test('with no marks, or marks the mod does not know, a report is two ok rows', { options: CONNECTED }, async ($, on) => {
  let marks: object | undefined
  stubLuna($, on, lunaAnd(() => machineSays(UNSEEN, false, marks)))
  await start($)
  for (marks of [undefined, { machine: 'tired', repository: 7 }, { repository: null }, 'unseen' as unknown as object, []]) {
    const out = (await $.command.run(typed('doctor'))).text ?? ''
    expect(out).toMatch(/ok +Machine +http:\/\/127\.0\.0\.1:4318\n/)
    expect(out).toMatch(/ok +Repository +\/work\/demo: the machine does not see/)
  }
})

/// One word that the mod knows is read, whatever stands beside it.
test('each mark is read on its own', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(UNSEEN, false, { machine: 'tired', repository: 'unseen' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/ok +Machine +/)
  expect(out).toMatch(/fail +Repository +/)
})

test('/luna status says the same first line, whatever the marks', { options: CONNECTED }, async ($, on) => {
  let machine: Answer = machineSays(UNSEEN, false, { machine: 'ok', repository: 'unseen' })
  stubLuna($, on, lunaAnd(() => machine))
  await start($)
  expect((await $.command.run(typed('status'))).text).toMatch(/Repository +\/work\/demo: the machine does not see a repository at this path/)
  machine = machineSays(WAITING, false, { machine: 'ok', repository: 'attention' })
  expect((await $.command.run(typed('status'))).text).toMatch(/Repository +acme\/demo: linked, settings imported \(rev 2\), image build failed/)
})

// MARK: - Where the token goes

/// Every request that did not go over Luna's socket.
const outside = (calls: Call[]) => calls.filter(c => !c.url.startsWith('http://luna/'))
const at = (address: string) => ({ machine_url: address, machine_token: TOKEN })

/// The token opens the machine's setup tools, and the request names the
/// folder. Both go to the machine on this Mac over http, or to an address
/// over https, and nowhere else: the app holds its own machine to the same.
for (const [address, asked] of [
  ['http://127.0.0.1:4318', 'http://127.0.0.1:4318/agent/mcp'],
  ['http://localhost:4318/', 'http://localhost:4318/agent/mcp'],
  ['http://[::1]:4318', 'http://[::1]:4318/agent/mcp'],
  ['HTTP://LOCALHOST:4318', 'http://localhost:4318/agent/mcp'],
  ['https://machine.example.com', 'https://machine.example.com/agent/mcp'],
  ['https://machine.example.com:8443/luna/', 'https://machine.example.com:8443/luna/agent/mcp'],
  // The address is read as a URL, and only its origin and path are asked.
  ['https://someone:secret@machine.example.com/?debug=1#top', 'https://machine.example.com/agent/mcp'],
] as const) {
  test(`a machine at ${address} is asked, with the token`, { options: at(address) }, async ($, on) => {
    const { calls } = stubLuna($, on, c => c.url.startsWith('http://luna/') ? { text: c.method === 'GET' ? '[]' : '{}' } : machineSays(HEALTH))
    await start($)
    const out = (await $.command.run(typed('doctor'))).text ?? ''
    expect(out).toMatch(/ok +Machine +/)
    expect(outside(calls).map(c => c.url)).toEqual([asked])
    expect(outside(calls)[0]?.headers?.authorization).toBe('Bearer ' + TOKEN)
  })
}

for (const address of [
  // Another host, in the clear.
  'http://192.168.1.20:4318',
  'http://machine.example.com',
  // Names that only look like this Mac.
  'http://localhost.example.com:4318',
  'http://127.0.0.1:4318@example.com',
  'http://127.0.0.1.example.com',
  // No http or https address.
  'ftp://127.0.0.1:4318',
  'file:///etc/hosts',
  '127.0.0.1:4318',
  '//127.0.0.1:4318',
  'not an address',
  '',
]) {
  test(`a machine at "${address}" is not asked, and the row says why`, { options: at(address) }, async ($, on) => {
    const { calls } = stubLuna($, on, c => c.url.startsWith('http://luna/') ? { text: c.method === 'GET' ? '[]' : '{}' } : machineSays(HEALTH))
    await start($)
    const out = (await $.command.run(typed('doctor'))).text ?? ''
    expect(out).toMatch(/fail +Machine +.* is not asked: the token goes only to http on this Mac, or to https\. Change the address in the plugin's options/)
    expect(out).toMatch(/off +Repository +/)
    expect((await $.command.run(typed('status'))).text).toMatch(/Repository +the Luna machine is not asked: try \/luna doctor/)
    expect(outside(calls)).toEqual([])
    expect(out).not.toContain(TOKEN)
  })
}

/// A machine sends its client nowhere else. An address that does would get
/// the token carried to a place the rule above refuses.
test('a redirect of the machine is not followed', { options: CONNECTED }, async ($, on) => {
  const { calls } = stubLuna($, on, lunaAnd(() => ({ status: 302, text: '' })))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/fail +Machine +it answered HTTP 302/)
  expect(calls.filter(toMachine).map(c => c.redirect)).toEqual(['manual'])
})

// MARK: - What the machine wrote, in the terminal

/// A terminal obeys the control characters of a line it prints. The machine's
/// report holds text that other people wrote: a branch, a build's output.
const CONTROL = /[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/
const DIRTY = 'acme/demo: \u001b[2J\u001b[31mlinked\u0007\r, image ready\u009b0m\u0000\u007f\r\n\tLast environment stop: none.\u0085'
const CLEAN = 'acme/demo: [2J[31mlinked, image ready0m\n\tLast environment stop: none.'

/// Every text in a value, however deep.
function texts(value: unknown): string[] {
  if (typeof value === 'string') return [value]
  return value && typeof value === 'object' ? Object.values(value).flatMap(texts) : []
}

function panes(on: On) {
  on('ui.open', () => ({ value: { isPlaced: true } }))
}

test('control characters of a report are in nothing the mod prints, but a newline and a tab', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(DIRTY)))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).not.toMatch(CONTROL)
  expect(out).toMatch(/ok +Repository +acme\/demo: \[2J\[31mlinked, image ready0m\n/)
  expect(out).toContain(CLEAN)
  expect((await $.command.run(typed('status'))).text).not.toMatch(CONTROL)
})

test('control characters of a refusal or of an error are in nothing the mod prints', { options: CONNECTED }, async ($, on) => {
  let machine: Answer = machineSays('No project \u001b[31mfor\u0007 this caller.', true)
  stubLuna($, on, lunaAnd(() => machine))
  await start($)
  const refused = (await $.command.run(typed('doctor'))).text ?? ''
  expect(refused).toMatch(/fail +Repository +No project \[31mfor this caller\./)
  expect(refused).not.toMatch(CONTROL)

  machine = { text: JSON.stringify({ jsonrpc: '2.0', id: 1, error: { code: -32000, message: 'Out \u001b]0;of\u0007 order\u009c' } }) }
  const broken = (await $.command.run(typed('doctor'))).text ?? ''
  expect(broken).toMatch(/fail +Machine +it answered: Out \]0;of order/)
  expect(broken).not.toMatch(CONTROL)
})

/// A token that a control character cuts in two is whole again once the
/// character is out: it is still in no text the mod prints.
test('a token cut by a control character is still never printed', { options: CONNECTED }, async ($, on) => {
  const cut = TOKEN.slice(0, 5) + '\u001b' + TOKEN.slice(5)
  stubLuna($, on, lunaAnd(() => machineSays(`No project for the caller of ${cut}.`, true)))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/fail +Repository +No project for the caller of \[token\]\./)
  expect(out).not.toContain(TOKEN)
})

test('control characters of the machine are in nothing the mod keeps in the session', { options: CONNECTED }, async ($, on) => {
  const { clock } = stubLuna($, on, lunaAnd(() => machineSays(DIRTY)))
  const session = written(on)
  panes(on)
  await start($)
  await $.command.run(typed(''))
  await clock.settle()
  const ui = await $.ui.mount({ plugin: 'luna', component: 'Pane', requestId: 'luna', surface: 'terminal',
    props: { title: 'Luna', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 20 }, view: {} } })
  await ui.press({ key: 'doctor' })
  await ui.unmount()

  const stored = texts(session)
  expect(stored.some(text => text.includes('acme/demo: [2J[31mlinked, image ready0m'))).toBe(true)
  expect(stored.filter(text => CONTROL.test(text))).toEqual([])
})

// MARK: - Which repository the machine is asked for

/// The machine knows a checkout by its name on GitHub, and runs no git in a
/// folder that it does not know. So the mod sends `owner/name` when the
/// session's repository has a GitHub remote, in lower case, and the folder
/// when it has none.
const askedFor = (calls: Call[]) => calls.filter(toMachine).map(c => c.body.params.arguments.repo)

test('the machine is asked for the repository by its name on GitHub', { options: CONNECTED }, async ($, on) => {
  let remote: string | null = null
  const { calls } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { repo: () => ({ root: '/work/demo', remote }) })
  await start($)
  const remotes = [
    'https://github.com/acme/demo', 'https://github.com/Acme/Demo.git', 'https://github.com/acme/demo/',
    'git@github.com:acme/demo', 'git@github.com:Acme/Demo.git', 'github.com:acme/demo.git',
    'ssh://git@github.com/acme/demo.git', 'ssh://git@github.com:22/acme/demo', 'git://github.com/acme/demo.git',
  ]
  for (remote of remotes) await $.command.run(typed('status'))
  expect(askedFor(calls)).toEqual(remotes.map(() => 'acme/demo'))
})

test('a name with dots, dashes and underscores is sent whole', { options: CONNECTED }, async ($, on) => {
  const { calls } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { repo: () => ({ root: '/work/demo', remote: 'git@github.com:Acme-Org/Demo.js_v2.git' }) })
  await start($)
  await $.command.run(typed('doctor'))
  expect(askedFor(calls)).toEqual(['acme-org/demo.js_v2'])
})

test('with no GitHub remote the machine is asked for the folder', { options: CONNECTED }, async ($, on) => {
  let repo: Repo = null
  const { calls } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { repo: () => repo })
  await start($)
  const others: Repo[] = [
    // In no repository, and in one with no remote.
    null,
    { root: '/work/demo', remote: null },
    // Another host, and hosts that only name github.com.
    { root: '/work/demo', remote: 'https://gitlab.com/acme/demo.git' },
    { root: '/work/demo', remote: 'https://example.com/github.com/acme/demo' },
    { root: '/work/demo', remote: 'https://github.com.example.com/acme/demo' },
    { root: '/work/demo', remote: 'git@notgithub.com:acme/demo.git' },
    // No `owner/name`.
    { root: '/work/demo', remote: 'https://github.com/acme' },
    { root: '/work/demo', remote: 'https://github.com/acme/demo/tree/main' },
    { root: '/work/demo', remote: 'https://github.com/acme/..' },
    { root: '/work/demo', remote: 'a hook wrote this' },
  ]
  for (repo of others) await $.command.run(typed('status'))
  expect(askedFor(calls)).toEqual(others.map(() => '/work/demo'))
})

test('a host that does not say its repository leaves the folder', { options: CONNECTED }, async ($, on) => {
  const { calls } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { repo: () => { throw new Error('no git here') } })
  await start($)
  expect((await $.command.run(typed('status'))).text).toMatch(/Repository +acme\/demo: linked/)
  expect(askedFor(calls)).toEqual(['/work/demo'])
})

// MARK: - /luna status

test('/luna status says the link, the model, the context and the cost as last measured', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' })))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('turn.complete', () => ({ text: '' }))
  await start($)
  const before = (await $.command.run(typed('status'))).text ?? ''
  expect(before).toMatch(/Luna +linked, with Mochi/)
  expect(before).toMatch(/Model +not measured yet/)

  await $.turn.complete({ turnId: 't1', answer: 'done', durationMs: 10, isAborted: false, reason: 'answer',
    usage: { model: 'claude-fable-5-2', input_tokens: 4, output_tokens: 233, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 } })
  await $.session.measure({ context: { tokens: 52708, window: 1000000, percent: 5 }, rateLimits: [], cost: { usd: 0.294 }, changed: ['context', 'cost'] })
  const after = (await $.command.run(typed('status'))).text ?? ''
  expect(after).toMatch(/Model +claude-fable-5-2/)
  expect(after).toMatch(/Context +5 %/)
  expect(after).toMatch(/Cost +\$0\.29, an estimate/)
  // No machine: no row for the repository, and nothing asked of one.
  expect(after).not.toMatch(/Repository/)
})

test('/luna status says so when Luna is not running', async ($, on) => {
  stubLuna($, on, () => ({ deny: 'connect ENOENT' }), { sockets: [] })
  await start($)
  expect((await $.command.run(typed('status'))).text).toMatch(/Luna +not running/)
})

test("/luna status has the repository's short row when the machine is connected", { options: CONNECTED }, async ($, on) => {
  let machine: Answer = machineSays(HEALTH)
  stubLuna($, on, lunaAnd(() => machine))
  await start($)
  const out = (await $.command.run(typed('status'))).text ?? ''
  expect(out).toMatch(/Repository +acme\/demo: linked, image ready, 2 checks/)
  expect(out).not.toContain('Last environment stop')
  machine = { deny: 'connect ECONNREFUSED' }
  expect((await $.command.run(typed('status'))).text).toMatch(/Repository +the Luna machine does not answer it: try \/luna doctor/)
})

test('a long report from the machine is cut under the table', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays('acme/demo: linked\n' + 'x'.repeat(50_000))))
  await start($)
  const out = (await $.command.run(typed('doctor'))).text ?? ''
  expect(out).toMatch(/ok +Repository +acme\/demo: linked/)
  expect(out.length).toBeLessThan(9_000)
})

/// The app leaves `bundledMod` out when its build carries no mod: that Luna is not an older one.
test('a Luna that carries no mod is no fault of the mod', async ($, on) => {
  stubLuna($, on, lunaAnd(() => ({ deny: 'unused' }), { buddy: 'Mochi' }), { mod: '1.0.0' })
  await start($)
  expect((await $.command.run(typed('doctor'))).text).toMatch(/ok +Mod +1\.0\.0\. This Luna carries none/)
})

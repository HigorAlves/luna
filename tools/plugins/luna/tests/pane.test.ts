// The pane /luna opens: where the session stands with Luna, drawn from the
// values the mod keeps in `$.state`, with three buttons.

import type { On } from 'claude-code'
import { expect, test, type Engine } from 'claude-code/testing'
import { CONNECTED, answered, kept, lunaAnd, machineSays, sent, start, stubLuna, typed, type Answer, type Call, type Fetched } from './stub'

const PANE = {
  plugin: 'luna',
  component: 'Pane',
  requestId: 'luna',
  props: { title: 'Luna', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 20 }, view: {} },
} as const

const SURFACES = ['terminal', 'desktop'] as const
const HEALTH = 'acme/demo: linked, image ready, 2 checks\nLast environment stop: none.'
const noMachine = () => ({ deny: 'unused' })

/// A surface that places panes, or one that does not. Answers which it opened.
function surface(on: On, isPlaced = true) {
  const opened: string[] = []
  on('ui.open', ($, e) => {
    opened.push(e.id)
    return { value: isPlaced ? { isPlaced: true } : { isPlaced: false, reason: 'no-surface' } }
  })
  return opened
}

/// A Luna with a buddy that sends one fact, and a machine that answers `machine`.
function lunaWithFact(machine: (call: Call) => Answer) {
  let served = false
  const luna = lunaAnd(machine)
  return (c: Call): Answer => {
    if (!c.url.endsWith('/commands') || served) return luna(c)
    served = true
    return { text: JSON.stringify([{ id: 'f', kind: 'facts', facts: [{ id: 'pr_checks', text: 'PR #12: 2 of 9 checks failed.' }] }]) }
  }
}

async function measured($: Engine) {
  await $.turn.complete({ turnId: 't1', answer: 'done', durationMs: 10, isAborted: false, reason: 'answer',
    usage: { model: 'claude-fable-5-2', input_tokens: 4, output_tokens: 233, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 } })
  await $.session.measure({ context: { tokens: 52708, window: 1000000, percent: 5 }, rateLimits: [], cost: { usd: 0.294 }, changed: ['context', 'cost'] })
}

test('/luna opens the pane and prints nothing', async ($, on) => {
  stubLuna($, on)
  const opened = surface(on)
  await start($)
  const out = await $.command.run(typed(''))
  expect(opened).toEqual(['luna'])
  expect(out.text).toBeUndefined()
})

test('where no surface places a pane, /luna prints its usage', async ($, on) => {
  stubLuna($, on)
  surface(on, false)
  await start($)
  expect((await $.command.run(typed(''))).text).toMatch(/^Usage: \/luna/)
})

test('a surface that refuses the pane leaves the usage too', async ($, on) => {
  stubLuna($, on)
  on('ui.open', () => ({ deny: 'another plugin holds it' }))
  await start($)
  expect((await $.command.run(typed(''))).text).toMatch(/^Usage: \/luna/)
})

test('the pane says where the session stands, on every surface', { options: CONNECTED }, async ($, on) => {
  const { clock } = stubLuna($, on, lunaWithFact(() => machineSays(HEALTH)))
  surface(on)
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('turn.complete', () => ({ text: '' }))
  await start($)
  await clock.advance(500)
  await measured($)
  await $.command.run(typed(''))
  // The pane opens at once. The machine's lines come when it answers.
  await clock.settle()

  for (const where of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface: where })
    const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
    expect(await line(/^Luna /)).toMatch(/linked, with Mochi$/)
    expect(await line(/^Model /)).toMatch(/claude-fable-5-2$/)
    expect(await line(/^Context /)).toMatch(/5 %$/)
    expect(await line(/^Cost /)).toMatch(/\$0\.29, an estimate$/)
    expect(await line(/^Facts /)).toMatch(/1 in force$/)
    expect(await line(/PR #12/)).toBe('- PR #12: 2 of 9 checks failed.')
    expect(await line(/^Machine /)).toBe('Machine     http://127.0.0.1:4318')
    expect(await line(/^Repository /)).toMatch(/acme\/demo: linked, image ready, 2 checks$/)
    expect((await ui.findAll({ type: 'Button' })).map((button) => button.key)).toEqual(['focus', 'show', 'doctor'])
    await ui.unmount()
  }
})

test('with no Luna and no machine the pane says so', async ($, on) => {
  stubLuna($, on, () => ({ deny: 'connect ENOENT' }), { sockets: [] })
  surface(on)
  await start($)
  await $.command.run(typed(''))

  for (const where of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface: where })
    const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
    expect(await line(/^Luna /)).toMatch(/not running$/)
    expect(await line(/^Model /)).toMatch(/not measured yet$/)
    expect(await line(/^Facts /)).toMatch(/none$/)
    expect(await line(/^Machine /)).toMatch(/not connected: install the mod from Luna's settings$/)
    expect(await line(/^Repository /)).toBeUndefined()
    await ui.press({ key: 'focus' })
    expect(await line(/Luna is not running/)).toBe('Luna is not running.')
    await ui.unmount()
  }
})

test('Focus and Show in the notch ask Luna, and the pane says what was done', async ($, on) => {
  const { calls } = stubLuna($, on, lunaAnd(noMachine))
  surface(on)
  await start($)
  await $.command.run(typed(''))

  for (const where of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface: where })
    await ui.press({ key: 'focus' })
    expect((await ui.find({ type: 'Text', text: /focus session/ }))?.text).toBe('Started a focus session in Luna.')
    await ui.press({ key: 'show' })
    expect((await ui.find({ type: 'Text', text: /in the notch\.$/ }))?.text).toBe('Opened this session in the notch.')
    await ui.unmount()
  }
  expect(sent(calls, 'LunaAction').map((b) => b.action)).toEqual(['focus', 'show', 'focus', 'show'])
})

test('Doctor runs the checks and the pane lists them', { options: CONNECTED }, async ($, on) => {
  stubLuna($, on, lunaAnd(() => machineSays(HEALTH)), { mod: '1.0.0' })
  surface(on)
  await start($)
  await $.command.run(typed(''))

  for (const where of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface: where })
    await ui.press({ key: 'doctor' })
    const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
    expect(await line(/^ok +Claude Code/)).toMatch(/2\.1\.352$/)
    expect(await line(/^ok +Mod/)).toMatch(/1\.0\.0, the one Luna carries$/)
    expect(await line(/^ok +Repository/)).toMatch(/acme\/demo: linked, image ready, 2 checks$/)
    await ui.unmount()
  }
})

/// The pane's two lines and the Doctor's rows are read as /luna doctor reads
/// them: from how the machine says its report stands.
test('the pane says that the machine reports problems, and Doctor marks what failed', { options: CONNECTED }, async ($, on) => {
  const report = '/work/demo: the machine does not see a repository at this path\nLuna machine: has problems'
  const { clock } = stubLuna($, on, lunaAnd(() => machineSays(report, false, { machine: 'problems', repository: 'unseen' })))
  surface(on)
  await start($)
  await $.command.run(typed(''))
  await clock.settle()

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
  expect(await line(/^Machine /)).toBe('Machine     http://127.0.0.1:4318 reports problems, or has no sandbox: /luna doctor prints its report')
  expect(await line(/^Repository /)).toBe('Repository  /work/demo: the machine does not see a repository at this path')
  await ui.press({ key: 'doctor' })
  expect(await line(/^fail +Machine/)).toMatch(/reports problems/)
  expect(await line(/^fail +Repository/)).toMatch(/does not see a repository at this path$/)
  await ui.unmount()
})

/// An address the token does not go to: the pane says so, and never that it asks.
test('the pane says that a machine at an unsafe address is not asked', { options: { machine_url: 'http://192.168.1.20:4318', machine_token: 'luna_agent_SECRET' } }, async ($, on) => {
  const { calls, clock } = stubLuna($, on, lunaAnd(() => machineSays(HEALTH)))
  const said: string[] = []
  on('state.set', ($, e, next) => {
    if (e.plugin === 'luna' && e.key === 'view') said.push(e.value.value.machine)
    return next(e)
  })
  surface(on)
  await start($)
  await $.command.run(typed(''))
  await clock.settle()

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
  expect(await line(/^Machine /)).toMatch(/http:\/\/192\.168\.1\.20:4318 is not asked: the token goes only to http on this Mac, or to https/)
  expect(await line(/^Repository /)).toBeUndefined()
  await ui.unmount()
  expect(said.filter(text => text.startsWith('asking'))).toEqual([])
  expect(calls.filter(c => !c.url.startsWith('http://luna/'))).toEqual([])
})

/// The view that a mod left in the session before a reload.
const BEFORE = { shape: 'view-1', value: {
  isLinked: true, buddy: 'Mochi', model: 'claude-fable-5-2', percent: 5, usd: 0.294, facts: [], machine: 'http://127.0.0.1:4318', repository: 'acme/demo: linked', note: '',
} }

/// A reload starts the mod's variables over, and the session keeps its
/// values: what was measured is read back from there, not written over.
test('after a reload, the pane and /luna status say what was measured before it', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine))
  surface(on)
  kept(on, 'view', BEFORE)
  await start($)

  const status = (await $.command.run(typed('status'))).text ?? ''
  expect(status).toMatch(/Model +claude-fable-5-2/)
  expect(status).toMatch(/Context +5 %/)
  expect(status).toMatch(/Cost +\$0\.29, an estimate/)

  await $.command.run(typed(''))
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
  expect(await line(/^Model /)).toMatch(/claude-fable-5-2$/)
  expect(await line(/^Context /)).toMatch(/5 %$/)
  expect(await line(/^Cost /)).toMatch(/\$0\.29, an estimate$/)
  await ui.unmount()
})

/// What the session keeps is older than what Claude Code measures next.
test('after a reload, a new measure replaces the one kept', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  kept(on, 'view', BEFORE)
  await start($)
  await $.session.measure({ context: { tokens: 120000, window: 1000000, percent: 12 }, rateLimits: [], cost: { usd: 1.5 }, changed: ['context', 'cost'] })
  const status = (await $.command.run(typed('status'))).text ?? ''
  expect(status).toMatch(/Model +claude-fable-5-2/)
  expect(status).toMatch(/Context +12 %/)
  expect(status).toMatch(/Cost +\$1\.50, an estimate/)
})

/// The desktop app draws a minimized pane small: one line reads at a glance.
test('as a widget the pane is one line', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine))
  surface(on)
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('turn.complete', () => ({ text: '' }))
  await start($)
  await measured($)
  await $.command.run(typed(''))

  const ui = await $.ui.mount({ ...PANE, surface: 'desktop', props: { ...PANE.props, placement: 'widget' } })
  expect((await ui.findAll({ type: 'Text' })).map((text) => text.text)).toEqual(['Luna: linked, with Mochi · context 5 %'])
  expect(await ui.findAll({ type: 'Button' })).toEqual([])
  await ui.unmount()
})

test('a pane drawn before anything is known does not break', async ($) => {
  for (const where of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface: where })
    expect((await ui.find({ type: 'Text', text: /^Luna / }))?.text).toMatch(/not running$/)
    await ui.unmount()
  }
})

test('the pane opens before the machine answers, and says that it asks', { options: CONNECTED }, async ($, on) => {
  let answer: (v: Fetched) => void = () => {}
  const { clock } = stubLuna($, on, lunaAnd(() => ({ held: new Promise((resolve) => { answer = resolve }) })))
  surface(on)
  await start($)
  expect(await $.command.run(typed(''))).toEqual({})
  await clock.settle()

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const line = async (name: RegExp) => (await ui.find({ type: 'Text', text: name }))?.text
  expect(await line(/^Machine /)).toBe('Machine     asking http://127.0.0.1:4318')
  answer(answered(machineSays(HEALTH).text ?? ''))
  await clock.settle()
  expect(await line(/^Machine /)).toBe('Machine     http://127.0.0.1:4318')
  expect(await line(/^Repository /)).toBe('Repository  acme/demo: linked, image ready, 2 checks')
  await ui.unmount()
})

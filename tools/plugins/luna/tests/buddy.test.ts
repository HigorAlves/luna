// The buddy in the terminal: Luna says its buddy's name as it answers a
// start or a hello, and the spinner's tip names it now and then.

import type { UiTipCandidate } from 'claude-code'
import { expect, test } from 'claude-code/testing'
import { lunaAnd, start, stubLuna } from './stub'

const tip = (id: string): UiTipCandidate => ({ id, source: 'shipped', priority: 0, sessionsSinceShown: null })
const THREE = { candidates: [tip('stash'), tip('rewind'), tip('plan-mode')] }
const noMachine = () => ({ deny: 'unused' })

test('the tip names the buddy, as one tip among Claude Code\'s own', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine, { buddy: 'Mochi', bundledMod: '1.0.0' }))
  on('ui.tip', ($, e) => ({ id: e.candidates[0]?.id ?? null }))
  await start($)

  const shown = []
  for (let i = 0; i < 12; i += 1) shown.push(await $.ui.tip(THREE))
  const own = shown.filter((one) => one.id === 'luna-buddy')
  // Never every time: Claude Code's own tips keep their turns.
  expect(own.length).toBe(2)
  expect(shown.filter((one) => one.id === 'stash').length).toBe(10)
  expect(shown[0]?.id).toBe('stash')
  expect(own[0]).toEqual({ id: 'luna-buddy', label: 'Luna', text: 'Mochi watches this session from the notch. Type /luna to see what it sees.' })
})

test('with many tips of its own, Claude Code shows the buddy as often as one of them', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine, { buddy: 'Mochi', bundledMod: '1.0.0' }))
  on('ui.tip', ($, e) => ({ id: e.candidates[0]?.id ?? null }))
  await start($)
  const many = { candidates: Array.from({ length: 19 }, (_, i) => tip('tip-' + i)) }
  const shown = []
  for (let i = 0; i < 40; i += 1) shown.push(await $.ui.tip(many))
  expect(shown.filter((one) => one.id === 'luna-buddy').length).toBe(2)
})

test('an older Luna names no buddy, and the tips are Claude Code\'s own', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine, null))
  on('ui.tip', ($, e) => ({ id: e.candidates[0]?.id ?? null }))
  await start($)
  for (let i = 0; i < 12; i += 1) expect((await $.ui.tip(THREE)).id).toBe('stash')
})

test('with no Luna there is no tip of the buddy', async ($, on) => {
  stubLuna($, on, () => ({ deny: 'connect ENOENT' }), { sockets: [] })
  on('ui.tip', ($, e) => ({ id: e.candidates[0]?.id ?? null }))
  await start($)
  for (let i = 0; i < 12; i += 1) expect((await $.ui.tip(THREE)).id).toBe('stash')
})

/// A tip is plain text: the engine refuses one with a control character.
test('a name is cleaned before the terminal writes it', async ($, on) => {
  stubLuna($, on, lunaAnd(noMachine, { buddy: 'Mo\u001b[31mchi\n\u200b' + 'x'.repeat(100), bundledMod: 7 }))
  on('ui.tip', () => ({ id: null }))
  await start($)
  const shown = []
  for (let i = 0; i < 6; i += 1) shown.push(await $.ui.tip(THREE))
  const text = shown.find((one) => one.id === 'luna-buddy')?.text ?? ''
  expect(text).toMatch(/^Mo31mchix+ watches this session/)
  expect(text.length).toBeLessThan(120)
})

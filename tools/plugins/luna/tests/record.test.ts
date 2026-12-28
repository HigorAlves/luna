// The record in the terminal: one dim line each time the notch acts on the
// session, so the transcript says what was done from there.

import { expect, test } from 'claude-code/testing'
import { lunaAsking, start, stubLuna, terminalLines, type Answer, type Call } from './stub'

test('a prompt sent from the notch leaves a line in the terminal', async ($, on) => {
  const { clock } = stubLuna($, on, lunaAsking({ kind: 'submit', text: 'run the tests' }))
  const lines = terminalLines(on)
  on('prompt.submit', ($, e) => ({ text: e.text }))
  await start($)
  await clock.advance(1000)
  expect(lines).toEqual(['Luna sent a prompt from the notch.'])
})

test('a draft from the notch leaves a line', async ($, on) => {
  const { clock } = stubLuna($, on, lunaAsking({ kind: 'fill', text: 'draft' }))
  const lines = terminalLines(on)
  on('prompt.fill', () => ({ isFilled: true }))
  await start($)
  await clock.advance(1000)
  expect(lines).toEqual(['Luna put a draft in the prompt box.'])
})

test('a stop from the notch leaves a line, and only when a turn was running', async ($, on) => {
  let asked = 0
  const { clock } = stubLuna($, on, (c) => c.url.endsWith('/commands') && asked++ % 20 === 0
    ? { text: JSON.stringify([{ id: String(asked), kind: 'abort' }]) }
    : { text: c.method === 'GET' ? '[]' : '{}' })
  const lines = terminalLines(on)
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.abort', () => ({ value: undefined }))
  await start($)
  await clock.advance(500)
  expect(lines).toEqual([])
  await $.turn.start({ text: 'run the tests', turnId: 't7' })
  await clock.advance(3000)
  expect(lines.length).toBeGreaterThan(0)
  expect(new Set(lines)).toEqual(new Set(['Luna stopped the turn.']))
})

test('a compaction from the notch leaves a line', async ($, on) => {
  const { clock } = stubLuna($, on, lunaAsking({ kind: 'compact' }))
  const lines = terminalLines(on)
  on('session.compact', () => ({ skip: 'a test compacts nothing' }))
  await start($)
  await clock.advance(1000)
  expect(lines).toEqual(['Luna started a compaction.'])
})

const deciding = (decision: object | null) => (c: Call): Answer =>
  ({ text: c.url.endsWith('/v1/permission') && decision ? JSON.stringify({ decision }) : '{}' })
const ASKED = { session_id: 'sess-1', tool_name: 'Bash', tool_input: { command: 'npm test' } }

test('an approval from the notch leaves a line that names the tool', async ($, on) => {
  stubLuna($, on, deciding({ behavior: 'allow' }))
  const lines = terminalLines(on)
  on('classic.PermissionRequest', () => ({}))
  await start($)
  await $.classic.PermissionRequest(ASKED)
  expect(lines).toEqual(['Luna approved Bash from the notch.'])
})

test('a denial from the notch leaves a line', async ($, on) => {
  stubLuna($, on, deciding({ behavior: 'deny', message: 'Not now' }))
  const lines = terminalLines(on)
  on('classic.PermissionRequest', () => ({}))
  await start($)
  await $.classic.PermissionRequest(ASKED)
  expect(lines).toEqual(['Luna denied Bash from the notch.'])
})

test('an answer from the notch leaves a line', async ($, on) => {
  const questions = [{ question: 'Which layout?', header: 'Layout', options: [{ label: 'A' }, { label: 'B' }], multiSelect: false }]
  stubLuna($, on, deciding({ behavior: 'allow', updatedInput: { questions, answers: { 'Which layout?': 'A' } } }))
  const lines = terminalLines(on)
  on('classic.PermissionRequest', () => ({}))
  await start($)
  await $.classic.PermissionRequest({ session_id: 'sess-1', tool_name: 'AskUserQuestion', tool_input: { questions } })
  expect(lines).toEqual(['Luna answered the question from the notch.'])
})

test('a request the terminal answers leaves no line: the notch did nothing', async ($, on) => {
  stubLuna($, on, deciding(null))
  const lines = terminalLines(on)
  on('classic.PermissionRequest', () => ({ decision: { behavior: 'allow' } }))
  await start($)
  await $.classic.PermissionRequest(ASKED)
  expect(lines).toEqual([])
})

/// The line is a courtesy. A terminal that refuses it changes nothing else.
test('a line the terminal refuses does not undo what the notch asked', async ($, on) => {
  stubLuna($, on, deciding({ behavior: 'allow' }))
  on('ui.log', () => ({ deny: 'no room' }))
  on('classic.PermissionRequest', () => ({ decision: { behavior: 'deny', message: 'reached the terminal' } }))
  await start($)
  expect(await $.classic.PermissionRequest(ASKED)).toEqual({ decision: { behavior: 'allow' } })
})

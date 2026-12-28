// /luna: what the user asks of Luna from inside Claude Code.

import type { EngineInterface, On } from 'claude-code'
import type { LunaCheck, LunaView } from '../types'
import { head } from './events'
import { type Health, address, asksMachine, firstLine, repoHealth } from './machine'
import { findLuna } from './poll'
import { deliver, linked, socketFiles, within } from './socket'
import { state } from './state'
import { PANE, change, publish } from './view'

// What /luna can ask of Luna, and what the transcript says once it has.
const ACTIONS: Record<string, string> = {
  focus: 'Started a focus session in Luna.',
  stop: 'Stopped the focus session in Luna.',
  show: 'Opened this session in the notch.',
}
const USAGE = 'Usage: /luna · /luna focus · /luna stop · /luna show · /luna status · /luna doctor — open the Luna pane, '
  + 'start or stop a Pomodoro focus session, open this session in the notch, say where the session stands, or check the setup.'

// The oldest Claude Code the mod runs on: `engines` in the manifest says the
// same. Change both together.
const FLOOR = '2.1.352'
// Claude Code answers its own version at once. The clock is for a host that
// does not.
const VERSION_TIMEOUT_MS = 2_000
// The machine's report goes whole under the doctor's table, up to this much:
// a report can carry the end of a failed step's output.
const REPORT_CAP = 8_000

// One line of /luna doctor. The pane draws the same rows.
type Row = LunaCheck

// Whether version `a` is older than `b`, by their numbers: 1.9.3 is older
// than 1.10.0. A part that is no number counts as 0.
function older(a: string, b: string) {
  const parts = (version: string) => version.split(/[.+-]/).slice(0, 3).map((part) => Number.parseInt(part, 10) || 0)
  const [left, right] = [parts(a), parts(b)]
  for (let i = 0; i < 3; i += 1) {
    if ((left[i] ?? 0) !== (right[i] ?? 0)) return (left[i] ?? 0) < (right[i] ?? 0)
  }
  return false
}

async function claudeCodeRow($: EngineInterface): Promise<Row> {
  const name = 'Claude Code'
  try {
    const running = await within($, VERSION_TIMEOUT_MS, $.session.version())
    if (!running) return { name, mark: 'off', text: 'it did not say its version' }
    // A development build is read by the release it is built from.
    const version = running.base ?? running.version
    return older(version, FLOOR)
      ? { name, mark: 'fail', text: `${version} is older than ${FLOOR}: update Claude Code` }
      : { name, mark: 'ok', text: version }
  } catch {
    return { name, mark: 'off', text: 'it did not say its version' }
  }
}

// A hello to each socket file. A Luna that answers is linked at once: the
// poll would find it only at its next retry.
async function lunaRow($: EngineInterface): Promise<Row> {
  const name = 'Luna'
  try {
    if ((await socketFiles($)).length === 0) return { name, mark: 'fail', text: 'no socket: open Luna' }
    const found = await findLuna($)
    if (!found) return { name, mark: 'fail', text: 'a socket and no answer: open Luna' }
    if (!linked()) {
      state.socketPath = found
      state.lost = false
    }
    return { name, mark: 'ok', text: state.luna?.buddy ? `it answers, with ${state.luna.buddy}` : 'it answers' }
  } catch {
    return { name, mark: 'fail', text: 'a socket and no answer: open Luna' }
  }
}

// The mod's version against the one Luna carries. Read after the hello: its
// answer says which.
function modRow(answers: boolean): Row {
  const name = 'Mod'
  const mine = state.sender.mod_version
  if (!mine) return { name, mark: 'off', text: 'it could not read its own version' }
  if (!answers) return { name, mark: 'off', text: `${mine}. Luna did not say which one it carries` }
  // A Luna that says nothing of itself is from before it did.
  if (!state.luna) return { name, mark: 'fail', text: `${mine}, with an older Luna: update Luna` }
  const carried = state.luna.bundledMod
  // A build of Luna that carries no mod leaves it out.
  if (!carried) return { name, mark: 'ok', text: `${mine}. This Luna carries none` }
  if (older(mine, carried)) return { name, mark: 'fail', text: `${mine} is older than Luna's ${carried}: update the mod in Luna's settings` }
  return { name, mark: 'ok', text: mine === carried ? `${mine}, the one Luna carries` : `${mine}. Luna carries ${carried}` }
}

function machineRow(health: Health): Row {
  const name = 'Machine'
  const url = address()
  switch (health.is) {
    case 'off': return { name, mark: 'off', text: "not connected: install the mod from Luna's settings" }
    case 'barred': return { name, mark: 'fail', text: `${url || 'an empty address'} is not asked: the token goes only to http on this Mac, or to https. Change the address in the plugin's options` }
    case 'silent': return { name, mark: 'fail', text: `no answer at ${url}: start the Luna machine` }
    case 'refused': return { name, mark: 'fail', text: "it refused the token: install the mod again from Luna's settings" }
    case 'older': return { name, mark: 'fail', text: 'it is older than the plugin: update the Luna machine' }
    case 'wrong': return { name, mark: 'fail', text: firstLine(health.text) }
    // The tool answered: the machine is there, whatever it said of the repository.
    case 'failed': return { name, mark: 'ok', text: url }
    // A machine that is there may still say that it cannot do its work.
    case 'ok': return health.stands.machine === 'problems'
      ? { name, mark: 'fail', text: `${url} reports problems, or has no sandbox: /luna doctor prints its report` }
      : { name, mark: 'ok', text: url }
  }
}

function repositoryRow(health: Health): Row {
  const name = 'Repository'
  if (health.is === 'failed') return { name, mark: 'fail', text: firstLine(health.text) }
  if (health.is !== 'ok') return { name, mark: 'off', text: 'needs the Luna machine' }
  // A report is no proof that the repository is well: the machine says which
  // one is a fault, and the first line of its text says what.
  const { repository } = health.stands
  return { name, mark: repository === 'unseen' || repository === 'attention' ? 'fail' : 'ok', text: firstLine(health.text) }
}

// The machine's line and the repository's, as the pane says them. No
// repository line: the machine said nothing of it.
export function machineLines(health: Health) {
  const repository = repositoryRow(health)
  return { machine: machineRow(health).text, repository: repository.mark === 'off' ? '' : repository.text }
}

// Every check of /luna doctor, with no model call. Luna and the machine are
// asked at the same time, each on its own clock.
export async function doctor($: EngineInterface): Promise<{ rows: Row[]; health: Health }> {
  const [claudeCode, luna, health] = await Promise.all([claudeCodeRow($), lunaRow($), repoHealth($)])
  return { rows: [claudeCode, luna, modRow(luna.mark === 'ok'), machineRow(health), repositoryRow(health)], health }
}

// Columns of plain text: a command's answer is drawn in one fixed-width font.
function table(title: string, rows: string[][]) {
  const widths = rows.reduce<number[]>((most, row) => row.map((cell, i) => Math.max(most[i] ?? 0, cell.length)), [])
  const line = (row: string[]) => '  ' + row.map((cell, i) => i === row.length - 1 ? cell : cell.padEnd(widths[i] ?? 0)).join('  ')
  return [title, '', ...rows.map(line)].join('\n')
}

async function doctorText($: EngineInterface) {
  const { rows, health } = await doctor($)
  const checks = table('Luna doctor', rows.map((row) => [row.mark, row.name, row.text]))
  return health.is === 'ok' ? `${checks}\n\nThe repository, as the Luna machine reports it:\n\n${head(health.text, REPORT_CAP)}` : checks
}

const UNMEASURED = 'not measured yet'

// The link to Luna, the model, the context and the cost, as /luna status and
// the pane say them.
export function standing({ isLinked, buddy, model, percent, usd }: Pick<LunaView, 'isLinked' | 'buddy' | 'model' | 'percent' | 'usd'>) {
  return [
    ['Luna', isLinked ? (buddy ? `linked, with ${buddy}` : 'linked') : 'not running'],
    ['Model', model ?? UNMEASURED],
    ['Context', percent === null ? UNMEASURED : `${Math.round(percent)} %`],
    // Claude Code's own figure: an estimate, not the bill.
    ['Cost', usd === null ? UNMEASURED : `$${usd.toFixed(2)}, an estimate`],
  ]
}

// Where the session stands, as the mod knows it: no hello, and one read of
// the machine when the plugin is connected to one.
async function statusText($: EngineInterface) {
  const rows = standing({ isLinked: linked(), buddy: state.luna?.buddy ?? null, ...state.measured })
  const health = await repoHealth($)
  if (health.is === 'ok' || health.is === 'failed') rows.push(['Repository', firstLine(health.text)])
  else if (health.is === 'barred') rows.push(['Repository', 'the Luna machine is not asked: try /luna doctor'])
  else if (health.is !== 'off') rows.push(['Repository', 'the Luna machine does not answer it: try /luna doctor'])
  return table('Luna status', rows)
}

// Called as the session starts.
export async function offerCommand($: EngineInterface) {
  try {
    await $.command.register({
      name: 'luna',
      description: 'Luna in the notch: its pane here, a focus session, this session there, or a check of the setup',
      argumentHint: '[focus | stop | show | status | doctor]',
      immediate: true,
    })
  } catch {}
}

// Asks Luna for one of its actions, and answers what the transcript or the
// pane says of it. A word that is no action gets the usage, and Luna nothing.
export async function ask($: EngineInterface, action: string) {
  // Own keys alone: every object inherits `toString` and `constructor`.
  const done = Object.hasOwn(ACTIONS, action) ? ACTIONS[action] : undefined
  if (done === undefined) return USAGE
  return (await deliver($, { hook_event_name: 'LunaAction', action })) ? done : 'Luna is not running.'
}

// One read of the machine for the pane's two lines. Not awaited by /luna: the
// pane opens at once, and the lines come when the machine answers.
async function askMachine($: EngineInterface) {
  try {
    if (asksMachine()) await change($, { machine: 'asking ' + address(), repository: '' })
    await change($, machineLines(await repoHealth($)))
  } catch {
    // The pane keeps the lines it has.
  }
}

// Opens the pane (pane.tsx draws it), and answers whether a surface shows it.
async function openPane($: EngineInterface) {
  publish($)
  try {
    const opened = await $.ui.open({ id: PANE, title: 'Luna' })
    if (opened.isPlaced) {
      void askMachine($)
      return true
    }
    // An undrawn pane would show up when a surface attaches, long after the command.
    await $.ui.close({ id: PANE })
  } catch {
    // A surface that refused the pane, or has none to close.
  }
  return false
}

export function commandHooks(on: On) {
  on('command.run', { command: 'luna' }, async ($, e) => {
    const action = (e.args ?? '').trim().split(/\s+/)[0] ?? ''
    // Bare /luna is the pane. A surface with none gets the usage.
    if (action === '') return (await openPane($)) ? {} : { text: USAGE }
    if (action === 'doctor') return { text: await doctorText($) }
    if (action === 'status') return { text: await statusText($) }
    return { text: await ask($, action) }
  })
}

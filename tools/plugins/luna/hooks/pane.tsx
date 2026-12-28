// The pane /luna opens: where the session stands with Luna, and three
// buttons. It is drawn from the values view.ts keeps in the session.
// commands.ts opens it.

import type { On } from 'claude-code'
import { ask, doctor, machineLines, standing } from './commands'
import { change, checksNow, keepChecks, viewNow } from './view'

// The width of a row's name: the longest is "Repository".
const NAME_WIDTH = 12

export function paneHooks(on: On) {
  // `luna` is the pane's id (PANE in view.ts), spelled here so that Claude
  // Code can read which pane this hook draws.
  on('ui.render', { component: 'Pane', requestId: 'luna' }, async ($, e) => {
    const { Box, Button, Text } = $.ui.resolve(e)
    const view = await viewNow($)
    const checks = await checksNow($)
    const rows = standing(view)

    // The desktop app's small form: what reads at a glance, and no button.
    if (e.props.placement === 'widget') {
      const context = view.percent === null ? '' : ` · context ${Math.round(view.percent)} %`
      return <Text>{`Luna: ${rows[0]?.[1] ?? ''}${context}`}</Text>
    }

    rows.push(['Facts', view.facts.length === 0 ? 'none' : `${view.facts.length} in force`])
    const after = [['Machine', view.machine || 'not asked yet']]
    if (view.repository) after.push(['Repository', view.repository])
    const line = ([name, text]: string[]) => <Text>{`${(name ?? '').padEnd(NAME_WIDTH)}${text ?? ''}`}</Text>
    const say = (action: string) => async () => { await change($, { note: await ask($, action) }) }

    return (
      <Box flexDirection="column" mono>
        {rows.map(line)}
        {view.facts.map((fact) => <Text dimColor>{`- ${fact}`}</Text>)}
        {after.map(line)}
        <Box gap="sm">
          <Button key="focus" label="Focus" onPress={say('focus')} />
          <Button key="show" label="Show in the notch" onPress={say('show')} />
          <Button
            key="doctor"
            label="Doctor"
            onPress={async () => {
              await change($, { note: 'Checking the setup.' })
              const { rows: found, health } = await doctor($)
              await keepChecks($, found)
              await change($, { ...machineLines(health), note: '' })
            }}
          />
        </Box>
        {view.note !== '' && <Text dimColor>{view.note}</Text>}
        {checks.map((check) => <Text>{`${check.mark.padEnd(6)}${check.name.padEnd(NAME_WIDTH + 1)}${check.text}`}</Text>)}
      </Box>
    )
  })
}

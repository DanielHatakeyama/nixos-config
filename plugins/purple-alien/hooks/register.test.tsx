import { expect, test } from 'claude-code/testing'

test('draws the alien and keeps the header text', async $ => {
  const ui = await $.ui.mount({
    plugin: 'purple-alien',
    component: 'Welcome',
    requestId: 'site:welcome',
    surface: 'terminal',
    props: { version: '2.1.357', model: 'Opus', plan: 'Max', cwd: '~/code', agent: null, isLive: true },
  })
  expect(await ui.find({ type: 'Text', text: /▀/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /v2\.1\.357/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Opus · Max/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /~\/code/ })).toBeDefined()
  await ui.unmount()
})

import { expect, test } from 'claude-code/testing'

import { idOf, isId, sorted, taskOf } from '../hooks/tasks'
import { waitingIn } from '../hooks/waiting'

const TASK = { id: 'fix-it-abc', text: 'Fix the season table', project: 'la-table', who: 'owner', status: 'open', addedAt: 1 }

test('a file that is no task is unknown, never dropped in silence', () => {
  expect(taskOf(JSON.stringify(TASK))?.text).toBe('Fix the season table')
  for (const bad of ['{"id":', '[]', '{}', JSON.stringify({ ...TASK, status: 'closed' }), JSON.stringify({ ...TASK, id: '../x' })]) expect(taskOf(bad)).toBe(undefined)
})

test('an id is safe as a file name, accents and symbols included', () => {
  for (const text of ['Déployer ../../la table !', '日本', '---', 'x'.repeat(400)]) expect(isId(idOf(text, 1_797_000_000_000))).toBe(true)
})

test('the owner comes first, then the dated, then the oldest', () => {
  const t = (id: string, o: object) => ({ ...TASK, id, ...o }) as never
  expect(sorted([t('c', { who: 'claude', addedAt: 0 }), t('new', { addedAt: 9 }), t('old', { addedAt: 2 }), t('due', { due: '2026-12-24', addedAt: 10 }), t('over', { status: 'done' })]).map(x => x.id).join()).toBe('due,old,new,c')
})

// A disk two sessions share.
function disk(on: any) {
  const files = new Map<string, string>()
  on('clock.now', () => ({ value: 1_797_000_000_000 }))
  on('env.get', (_: unknown, e: { name: string }) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('fs.exists', (_: unknown, e: { path: string }) => ({ value: [...files.keys()].some(f => f.startsWith(e.path)) }))
  on('fs.read', (_: unknown, e: { path: string }) => {
    if (!files.has(e.path)) throw new Error('ENOENT')
    return { value: files.get(e.path) }
  })
  on('fs.list', (_: unknown, e: { path: string }) => ({ value: [...files.keys()].filter(f => f.startsWith(`${e.path}/`)).map(f => ({ name: f.split('/').pop(), kind: 'file', size: 1, mtimeMs: 1, isLink: false })) }))
  on('fs.write', (_: unknown, e: { path: string; text: string }) => {
    files.set(e.path, e.text)
    return { value: undefined }
  })

  return files
}
const call = async ($: any, input: object): Promise<any> => $.tool.call({ tool: 'mcp__bivouac__open_tasks', ...input })
const DIR = '/h/.claude/state/tasks'

test('a task added is listed, closed once, and its file stays', async ($, on) => {
  const files = disk(on)
  expect((await call($, { action: 'list' })).result).toBe('No open task.')
  const [a, b] = [await call($, { action: 'add', who: 'owner', text: 'Order the book', project: 'atlas' }), await call($, { action: 'add', who: 'owner', text: 'Order the book', project: 'atlas' })]
  expect(a.result !== b.result && files.size === 2).toBe(true)
  const id = String(a.result).replace('Added ', '')
  expect((await call($, { action: 'done', id })).result).toBe('Done: Order the book')
  expect((await call($, { action: 'done', id })).result).toBe('Already done: Order the book')
  expect(JSON.parse(files.get(`${DIR}/${id}.json`)!).status).toBe('done')
  expect(String((await call($, { action: 'list' })).result).split('\n').length).toBe(1)
})

test('an unreadable file is said, and a bad call writes nothing', async ($, on) => {
  const files = disk(on)
  files.set(`${DIR}/half.json`, '{"id":')
  expect((await call($, { action: 'list' })).result).toBe('1 task file is unreadable: the list is incomplete')
  for (const bad of [{ action: 'add', text: 'x' }, { action: 'add', who: 'owner', text: ' ' }, { action: 'add', who: 'owner', text: 'x', due: 'soon' }, { action: 'done', id: '../../x' }, { action: 'wipe' }]) expect((await call($, bad)).isError).toBe(true)
  expect(files.size).toBe(1)
})

test('a waiting block is found as it is really written, and nothing else is', () => {
  for (const head of ['**Waiting on you**', '## Waiting on you', '## Still waiting on you', '**Ce qui reste de ton côté :**', '**Waiting on you:**', '**Waiting on you** (two items):', 'En attente de toi :', '**Ce qui t’attend**']) expect(waitingIn(`Done.\n\n${head}\n- Order the book`)).toEqual(['- Order the book'])
  expect(waitingIn('**Waiting on you:** play them, then tell me.')).toEqual(['play them, then tell me.'])
  expect(waitingIn('**En attente de toi**\nRien de ce plan. Restent ouverts :\n- Order the book')).toEqual(['- Order the book'])
  for (const none of ['', 'Done.', '**Waiting on you:** nothing for now.', '**Waiting on you**\n(none)', '**Waiting on you:** no action needed.', '**En attente de toi**\n\nRien.', '**Waiting on you**', 'I am waiting on you to choose.', 'Waiting on you is what the block is called.', '```\n**Waiting on you**\n- Order the book\n```']) expect(waitingIn(none)).toBe(undefined)
})

const BLOCK = 'Done.\n\n**Waiting on you**\n- Order the book'
const stop = async ($: any, text: string, active = false): Promise<string | undefined> => (await $.classic.Stop({ stop_hook_active: active, last_assistant_message: text })).block
const turn = ($: any, agentId?: string): Promise<unknown> => $.turn.start({ text: 'go', turnId: 't', ...(agentId !== undefined && { agentId }) })
// What the engine answers beneath the mod.
function engineStart(on: any, stopped: () => object): void {
  on('classic.Stop', stopped)
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  on('turn.start', (_: unknown, e: { turnId: string }) => ({ turnId: e.turnId }))
  on('session.end', (_: unknown, e: { sessionId: string }) => ({ sessionId: e.sessionId }))
  on('command.register', () => ({ value: undefined }))
  on('clock.every', () => ({ value: undefined }))
  on('store.get', () => ({ value: undefined }))
}
const begin = ($: any, isInteractive: boolean): Promise<unknown> => $.session.start({ cwd: '/x', surface: isInteractive ? 'terminal' : null, isInteractive })

test('a turn cannot end on a waiting block the list never heard of, and is asked once', async ($, on) => {
  disk(on)
  engineStart(on, () => ({}))
  await begin($, true)
  await turn($)
  expect(await stop($, 'Done.')).toBe(undefined)
  expect(await stop($, BLOCK)).toMatch(/open_tasks/)
  expect(await stop($, `${BLOCK} again`, true)).toBe(undefined)
  expect(await stop($, BLOCK)).toBe(undefined)
})

test('a turn that touched the list ends freely, the next one is asked again', async ($, on) => {
  disk(on)
  engineStart(on, () => ({}))
  await begin($, true)
  await turn($)
  await call($, { action: 'list' })
  expect(await stop($, BLOCK)).toBe(undefined)
  await turn($)
  expect(await stop($, BLOCK)).toBe(undefined)
  expect(await stop($, `${BLOCK}\n- Call the shop`)).toMatch(/open_tasks/)
})

test("a job's answer is never held back, nor another hook's block replaced", async ($, on) => {
  disk(on)
  let said: object = {}
  engineStart(on, () => said)
  await begin($, false)
  expect(await stop($, BLOCK)).toBe(undefined)
  await begin($, true)
  said = { block: 'tests are red' }
  expect(await stop($, BLOCK)).toBe('tests are red')
})

// Regression: the first version read `stop_hook_active` as its own reminder.
test("another hook's block does not use up the reminder, which still comes once", async ($, on) => {
  disk(on)
  let said: object = { block: 'tests are red' }
  engineStart(on, () => said)
  await begin($, true)
  await turn($)
  expect(await stop($, BLOCK)).toBe('tests are red')
  said = {}
  expect(await stop($, BLOCK, true)).toMatch(/open_tasks/)
  for (let i = 0; i < 4; i++) expect(await stop($, `${BLOCK} v${i}`, true)).toBe(undefined)
})

// Regression: any call counted, a subagent's and a failed one included.
test('only a call of the main turn that worked counts', async ($, on) => {
  disk(on)
  engineStart(on, () => ({}))
  await begin($, true)
  await turn($)
  await call($, { action: 'list', agentId: 'a1' })
  await call($, { action: 'add', text: 'no who' })
  expect(await stop($, BLOCK)).toMatch(/open_tasks/)
  await turn($)
  await call($, { action: 'list' })
  await turn($, 'a1')
  expect(await stop($, `${BLOCK}\n- Call the shop`)).toBe(undefined)
})

test('a block that only lost an item is not asked again, unless the conversation was cleared', async ($, on) => {
  disk(on)
  engineStart(on, () => ({}))
  await begin($, true)
  await turn($)
  await call($, { action: 'list' })
  expect(await stop($, `${BLOCK}\n- Call the shop`)).toBe(undefined)
  await turn($)
  expect(await stop($, BLOCK)).toBe(undefined)
  await $.session.end({ reason: 'clear', sessionId: 's', resume: {} } as never)
  expect(await stop($, BLOCK)).toMatch(/open_tasks/)
})

test('what the hooks beneath said is kept', async ($, on) => {
  disk(on)
  let said: object = { preventContinuation: true }
  engineStart(on, () => said)
  await begin($, true)
  await turn($)
  expect(await stop($, BLOCK)).toBe(undefined)
  said = { additionalContext: ['ctx'] }
  const answer = await $.classic.Stop({ stop_hook_active: false, last_assistant_message: BLOCK })
  expect(answer.additionalContext).toEqual(['ctx'])
  expect(answer.block).toMatch(/open_tasks/)
})

// Regression: everything after the heading was compared, the next section included.
test('only the items of the block count', () => {
  const W = '**Waiting on you**\n'
  expect(waitingIn(`${W}Nothing.\n\n## Files changed\n- a.ts`)).toBe(undefined)
  expect(waitingIn(`${W}- A\n\nTests: 41 pass.`)).toEqual(['- A'])
  expect(waitingIn(`${W}- A\n\n**Files**\n- a.ts`)).toEqual(['- A'])
  expect(waitingIn(`${W}\n**Decisions**\n- A`)).toEqual(['- A'])
  expect(waitingIn(`${W}- Nothing.`)).toBe(undefined)
  expect(waitingIn(`${W}- None of the three drafts is sent: pick one`)).toEqual(['- None of the three drafts is sent: pick one'])
})

// Regression: each block replaced what was settled, and another hook's block hid it.
test('an item once dealt with stays so for the conversation', async ($, on) => {
  disk(on)
  let said: object = { block: 'tests are red' }
  engineStart(on, () => said)
  const item = (x: string): string => `**Waiting on you**\n- ${x}`
  await begin($, true)
  await turn($)
  await call($, { action: 'list' })
  expect(await stop($, item('A'))).toBe('tests are red')
  said = {}
  await turn($)
  await call($, { action: 'list' })
  expect(await stop($, item('B'))).toBe(undefined)
  await turn($)
  expect(await stop($, item('A'))).toBe(undefined)
  expect(await stop($, item('C'))).toMatch(/open_tasks/)
})

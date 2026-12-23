import { expect, test } from 'claude-code/testing'

import { agentFiles, agentOf, endedOf } from '../hooks/agents'
import { age, groupOf, parseLimits, parseSessions } from '../hooks/desk'
import { flagOf, idOf, isId, sorted, taskOf } from '../hooks/tasks'
import { beatsOf, lastAskOf, stampsOf } from '../hooks/transcript'
import { LOOKS, deskLines, verdict, widthOf } from '../hooks/views'
import { waitingIn } from '../hooks/waiting'

const row = (o: object) => ({ sessionId: 's', cwd: '/x/Dev', name: 'n', startedAt: 1, ...o })

test('a waiting or blocked session needs the person, whatever else it says', () => {
  expect(groupOf('waiting', undefined)).toBe('needs')
  expect(groupOf('idle', 'blocked')).toBe('needs')
  expect(groupOf('busy', undefined)).toBe('working')
  expect(groupOf('idle', 'done')).toBe('idle')
})

test('rows are ordered waiting, working, idle, the oldest first', () => {
  const rows = parseSessions(JSON.stringify([row({ name: 'idle', status: 'idle' }), row({ name: 'busy', status: 'busy' }), row({ name: 'new', status: 'waiting', startedAt: 9 }), row({ name: 'old', status: 'waiting', startedAt: 2 })]))
  expect(rows?.map(r => r.name).join()).toBe('old,new,busy,idle')
})

test('only a background session can be opened', () => {
  const rows = parseSessions(JSON.stringify([row({ kind: 'background', id: 'abc', status: 'busy' }), row({ kind: 'interactive', id: 'def', status: 'idle' })]))
  expect(rows?.[0]?.attachId).toBe('abc')
  expect(rows?.[1]?.attachId).toBe(undefined)
})

test('an answer of another shape is unknown, never an empty list', () => {
  expect(parseSessions('oops')).toBe(undefined)
  expect(parseSessions('{}')).toBe(undefined)
  expect(parseSessions('[{"name":"no id"}]')).toBe(undefined)
  expect(parseSessions('[]')?.length).toBe(0)
})

test('a limits file that does not parse is unknown', () => {
  expect(parseLimits('{"at":1,"windows":[{"kind":"five_hour"}]}')).toBe(undefined)
})

const SID = '11111111-2222-3333-4444-555555555555'

test('agents are found under their session, inside a workflow too, and a moved copy counts once', () => {
  const files = agentFiles([`200 100 /p/x/${SID}/subagents/agent-a1.jsonl`, `300 150 /p/x/${SID}/subagents/workflows/wf_1/agent-b2.jsonl`, `250 90 /p/y/${SID.replace('1', '9')}/subagents/agent-a1.jsonl`, 'noise'].join('\n'))
  expect(files.map(f => `${f.id} ${f.sessionId[0]} ${f.startedAt}`).join()).toBe('a1 9 90000,b2 1 150000')
})

test('an agent is done when its note says so, lost after a long silence, unknown when half written', () => {
  const file = { id: 'a', path: '/a', sessionId: SID, startedAt: 0, seenAt: 0 }
  expect(agentOf(file, '{"description":"Check","model":"opus","finished":true}', 40 * 60_000)?.isDone).toBe(true)
  expect(agentOf(file, '{"description":"Check"}', 60_000)?.isDone).toBe(false)
  expect(agentOf(file, '{"description":"Check"}', 40 * 60_000)).toBe(undefined)
  expect(agentOf(file, '{"descr', 0)).toBe(undefined)
})

test('a workflow agent is done once its journal holds its result', () => {
  const ended = endedOf('{"type":"result","key":"v2:9","agentId":"a"\n')
  const file = { id: 'a', path: '/a', sessionId: SID, startedAt: 0, seenAt: 0 }
  expect(agentOf(file, '{"inWorkflowRun":true}', 40 * 60_000, ended)?.isDone).toBe(true)
  expect(agentOf({ ...file, id: 'b' }, '{"inWorkflowRun":true}', 60_000, ended)?.isDone).toBe(false)
})

test('no control character reaches the drawing, whatever holds one', () => {
  const bad = 'a\u001Bb\u0085c\u009Bd'
  const sessions = parseSessions(JSON.stringify([row({ name: bad, status: 'waiting', waitingFor: bad })]))
  const task = taskOf(JSON.stringify({ id: 't', text: bad, project: bad, who: 'owner', status: 'open', addedAt: 1 }))!
  for (const look of LOOKS) {
    const lines = deskLines({ view: { sessions: sessions!.map(r => ({ ...r, ask: bad, note: bad })), tasks: [task], sessionsError: bad }, look, tick: 0, now: 5, columns: 80 })
    expect(/[\u0000-\u001F\u007F-\u009F]/.test(lines.flat().map(s => s.text).join(''))).toBe(false)
  }
})

test('an old reading of the limits says so', () => {
  const view = { readAt: 1, sessions: [], tasks: [], limits: { at: 0, windows: [{ kind: 'seven_day', percent: 20 }] } }
  const drawn = (now: number) => deskLines({ view, look: 'camp', tick: 0, now, columns: 80 }).flat().map(s => s.text).join('')
  expect(drawn(60_000)).not.toContain('limits read')
  expect(drawn(20 * 3_600_000)).toContain('limits read 20 h ago')
})

test('ages', () => {
  expect(age(5 * 60_000)).toBe('5 min')
  expect(age(9 * 86_400_000)).toBe('9 d')
})

const PANE = {
  plugin: 'desk',
  component: 'Pane',
  requestId: 'desk',
  props: { title: 'Desk', isFocused: false, bodyColumns: 80, placement: 'dock', scroll: { offset: 0, bodyRows: 30 }, view: {} },
} as const

// What the engine answers beneath the mod: `ran` is the reply of `claude agents`.
function engine(on: any, ran: { exitCode: number; stdout: string; stderr: string }) {
  on('clock.now', () => ({ value: 10 * 86_400_000 }))
  on('clock.every', () => ({ value: () => {} }))
  on('env.get', (_: unknown, e: { name: string }) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('process.run', () => ({ value: { ...ran, isStdoutTruncated: false, isStderrTruncated: false } }))
  on('fs.stat', () => { throw new Error('absent') })
  on('fs.read', () => { throw new Error('absent') })
  on('fs.exists', () => ({ value: false }))
  on('fs.list', (_: unknown, e: { path: string }) => ({ value: e.path.endsWith('/traitees') ? [] : [{ name: 'proposition-2026-12-20.md', kind: 'file', size: 1, mtimeMs: 1, isLink: false }] }))
  on('session.usage', () => ({ value: { startedAt: 0, context: {}, rateLimits: [{ kind: 'seven_day', percentUsed: 37 }] } }))
  on('store.get', () => ({ value: undefined }))
  on('store.set', () => ({ value: undefined }))
  on('ui.panes', () => ({ value: [] }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
}

const settle = async (ui: any, text: RegExp) => {
  for (let i = 0; i < 50; i++) {
    const hit = await ui.find({ type: 'Text', text })
    if (hit !== undefined) return hit
  }

  return undefined
}

test('/desk 2 draws the sessions, the limits and the propositions', async ($, on) => {
  engine(on, { exitCode: 0, stderr: '', stdout: JSON.stringify([row({ name: 'Token ideas', status: 'waiting', waitingFor: 'input needed' })]) })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await $.command.run({ command: 'desk', args: '2' } as never)
  expect((await settle(ui, /One session is waiting for you/)) !== undefined).toBe(true)
  expect((await settle(ui, /Token ideas/)) !== undefined).toBe(true)
  expect((await settle(ui, /no transcript found/)) !== undefined).toBe(true)
  expect((await settle(ui, /37%/)) !== undefined).toBe(true)
  expect((await settle(ui, /1 portrait proposition/)) !== undefined).toBe(true)
  await ui.unmount()
})

test('a failed read says unknown and never that no session is open', async ($, on) => {
  engine(on, { exitCode: 1, stderr: 'boom', stdout: '' })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await $.command.run({ command: 'desk', args: '' } as never)
  expect((await settle(ui, /Sessions unknown: boom/)) !== undefined).toBe(true)
  expect(await ui.find({ type: 'Text', text: /No session is open/ })).toBe(undefined)
  await ui.unmount()
})

const HOUR = 3_600_000
const said = (text: string) => JSON.stringify({ type: 'assistant', timestamp: '2026-12-21T10:00:00.000Z', message: { content: [{ type: 'text', text }] } })

test('the question is found in the last message, and half a line is skipped', () => {
  expect(lastAskOf(`"cut": 1}\n${said('Done.\n\nIt works. **Shall I push it?** Take your time.')}\n{"type":"assistant","mess`)).toBe('Shall I push it?')
  expect(lastAskOf('')).toBe(undefined)
})

test('beats fall in their quarter of an hour, and older ones nowhere', () => {
  const now = 100 * HOUR
  const beats = beatsOf([now, now - 1, now - 11.9 * HOUR, now - 13 * HOUR], now)
  expect(beats.length).toBe(48)
  expect(beats[47]).toBe(2)
  expect(beats.reduce((a, b) => a + b, 0)).toBe(3)
})

test('an escaped transcript quoted in a tool result is not counted', () => {
  expect(stampsOf('{"timestamp":"2026-12-21T10:00:00Z","x":"{\\"timestamp\\":\\"2026-12-21T11:00:00Z\\"}"}').length).toBe(1)
})

const desk = (o: object[]) => ({ readAt: 1, sessions: o.map((x, i) => ({ sessionId: `s${i}`, cwd: '/d', folder: 'dev', name: `n${i}`, group: 'idle', said: 'idle', ...x })) as never, propositions: 0 })

test('the verdict starts with whoever has waited longest', () => {
  const v = desk([{ group: 'needs', name: 'late', lastAt: 9 * HOUR }, { group: 'needs', name: 'early', lastAt: HOUR }])
  expect(verdict(v.sessions, 10 * HOUR).next).toBe('Start with early, for 9 h.')
  expect(verdict([], 0).lead).toBe('Nothing is running and nobody is waiting.')
})

test('every look fits every width', () => {
  const v = { ...desk([{ group: 'needs', name: 'a very long session name that goes on and on', ask: 'word '.repeat(80), lastAt: 1, beats: beatsOf([HOUR], HOUR) }, { group: 'working', crew: Array.from({ length: 30 }, (_, i) => ({ id: `${i}`, name: 'a long agent name '.repeat(4), type: 't', model: ['opus', 'sonnet', 'haiku', 'fable', ''][i % 5]!, startedAt: 1, seenAt: 1, isDone: i > 20 })) }, {}]), limits: { at: 1, windows: [{ kind: 'five_hour', percent: 120 }] } }
  for (const look of LOOKS) for (const columns of [34, 41, 57, 80, 140]) for (const line of deskLines({ view: v, look, now: HOUR, columns, tick: 3 })) expect(widthOf(line) <= columns).toBe(true)
})

test('/desk alone draws the camp, a stored "factory" too', async ($, on) => {
  engine(on, { exitCode: 0, stderr: '', stdout: JSON.stringify([row({ name: 'Token ideas', status: 'waiting', waitingFor: 'input needed' })]) })
  on('state.get', { plugin: 'desk', key: 'look' }, () => ({ value: { value: 'factory', version: 1 } }) as never)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await $.command.run({ command: 'desk', args: '' } as never)
  expect((await settle(ui, /▀/)) !== undefined).toBe(true)
  expect((await settle(ui, /waiting 9 d/)) !== undefined).toBe(true)
  await ui.unmount()
})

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

test('a late, a due and an old task are flagged', () => {
  const now = Date.parse('2026-12-21T12:00:00')
  const f = (o: object) => flagOf({ ...TASK, addedAt: now, ...o } as never, now)?.text
  expect([f({ due: '2026-12-20' }), f({ due: '2026-12-21' }), f({ due: '2027-01-02' }), f({ addedAt: now - 20 * 86_400_000 }), f({})]).toEqual(['late, 2026-12-20', 'today', '2027-01-02', '20 d old', undefined])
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
const call = async ($: any, input: object): Promise<any> => $.tool.call({ tool: 'mcp__desk__open_tasks', ...input })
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

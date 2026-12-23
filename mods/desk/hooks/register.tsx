import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, SessionRateLimit } from 'claude-code'

import type { Agent, DeskView, Limits, Row, Task } from '../types'
import { SHOWN_MIN, agentFiles, agentOf, endedOf } from './agents'
import { isAwake } from './camp'
import { parseLimits, parseSessions } from './desk'
import { PANE_COLUMNS } from './gfx'
import { askedOf, idOf, listed, taskOf } from './tasks'
import { beatsOf, jobOf, lastAskOf, stampsOf } from './transcript'
import { LOOKS, deskLines } from './views'
import type { Line, Look, Seg } from './views'
import { REMINDER, waitingIn } from './waiting'

const PANE = 'desk'
const TITLE = 'Desk'
// `claude agents` starts a whole CLI (about 3 s on a loaded Mac), so it is
// asked rarely, only while the tab is seen, and never twice at once.
const POLL_MS = 15_000
const TIMEOUT_MS = 20_000
// The panel mod's two answers to /panel (mods/panel/hooks/register.tsx).
const PANEL_OPENED = 'Panel opened.'
const PANEL_CLOSED = 'Panel closed.'
const PROPOSITION = /^proposition-\d{4}-\d{2}-\d{2}\.md$/

const view = atom({ plugin: 'desk', key: 'view' } as const, {} as DeskView, { shape: 'desk-5' })
const tick = atom({ plugin: 'desk', key: 'tick' } as const, 0)
const look = atom({ plugin: 'desk', key: 'look' } as const, 'camp')

let isReading = false

// Whether the main turn read or changed the task list; the waiting
// items dealt with in this conversation, not asked about again; whether this
// stop was already asked about (another hook's block is not ours).
let isListTouched = false
const settled = new Set<string>()
let isAsked = false
let isPersonHere = false

const FRAME_MS = 250
// Two minutes of full motion after a sign of the person, then one frame in
// eight: a session left open, or in the background, must not cost a tenth of a
// core to draw for nobody.
const LIVELY_FRAMES = (2 * 60_000) / FRAME_MS
const SLOW = 8
const CAMP = 2
let frames = 0
let livelyUntil = LIVELY_FRAMES
const wake = (): void => {
  livelyUntil = frames + LIVELY_FRAMES
}
// The other tabs open by themselves at the start, and the last one opened is in
// front: this one waits for them.
const FRONT_MS = 2_000
// The question is near the end of a transcript; reading more costs seconds.
const TAIL_BYTES = 400_000
// Past this much growth between two polls a transcript is scanned again whole.
const GROWTH_BYTES = 3_000_000
const KEPT_MS = 13 * 3_600_000
// What was read of each transcript, and up to which byte: a poll reads only
// what was added since.
type Held = { path: string; size: number; stamps: number[]; ask?: string }
const held = new Map<string, Held>()

// "factory" is what the camp replaced: a stored one reads as the camp.
const lookOf = (x: string): Look => LOOKS.find(l => l === x) ?? 'camp'

// Undefined unless absolute: `$.fs` resolves a relative path against the cwd.
async function configDir($: EngineInterface): Promise<string | undefined> {
  const home = await $.env.get('HOME')
  const dir = (await $.env.get('CLAUDE_CONFIG_DIR')) || (home ? `${home}/.claude` : '')

  return dir.startsWith('/') ? dir : undefined
}

const limitsOf = (at: number, limits: readonly SessionRateLimit[]): Limits | undefined =>
  limits.length === 0
    ? undefined
    : {
        at,
        windows: limits.map(l => ({
          kind: l.kind,
          percent: l.percentUsed,
          ...(l.resetsAt !== undefined && { resetsAt: Date.parse(l.resetsAt) }),
        })),
      }

// Every open Desk needs the same answer: the first to ask leaves it for the
// others, so four sessions do not start four CLIs every fifteen seconds.
async function readSessions($: EngineInterface, config: string | undefined): Promise<Pick<DeskView, 'sessions' | 'sessionsError'>> {
  const cache = config === undefined ? undefined : `${config}/state/session-watch/sessions.json`
  if (cache !== undefined) {
    const age = await $.fs.stat(cache).then(async s => (await $.clock.now()) - s.mtimeMs, () => Infinity)
    const sessions = age >= 0 && age < POLL_MS - 2_000 ? parseSessions(await $.fs.read(cache).then(String, () => '')) : undefined
    if (sessions !== undefined) return { sessions }
  }
  const ran = await $.process.run(['claude', 'agents', '--json', '--all'], { timeoutMs: TIMEOUT_MS }).catch((err: unknown) => String(err))
  if (typeof ran === 'string') return { sessionsError: ran }
  if (ran.exitCode !== 0) return { sessionsError: ran.stderr.trim().split('\n')[0] || `exit ${ran.exitCode}` }
  const sessions = parseSessions(ran.stdout)
  if (sessions !== undefined && cache !== undefined) await $.fs.write(cache, ran.stdout).catch(() => undefined)

  return sessions === undefined ? { sessionsError: 'unexpected answer from claude agents' } : { sessions }
}

// A folder that does not exist yet is an empty list; one that cannot be read is
// unknown, and a file that is no task is counted, never skipped in silence.
async function readTasks($: EngineInterface, dir: string): Promise<{ tasks?: Task[]; unreadableTasks: number }> {
  if (!(await $.fs.exists(dir).catch(() => true))) return { tasks: [], unreadableTasks: 0 }
  const entries = await $.fs.list(dir).catch(() => undefined)
  if (entries === undefined) return { unreadableTasks: 0 }
  const tasks: Task[] = []
  let unreadableTasks = 0
  for (const e of entries) {
    if (e.kind !== 'file' || !e.name.endsWith('.json')) continue
    const task = await $.fs.read(`${dir}/${e.name}`).then(t => taskOf(String(t)), () => undefined)
    if (task === undefined || `${task.id}.json` !== e.name) unreadableTasks += 1
    else tasks.push(task)
  }

  return { tasks, unreadableTasks }
}

const tasksDir = async ($: EngineInterface): Promise<string | undefined> => {
  const config = await configDir($)

  return config === undefined ? undefined : `${config}/state/tasks`
}

async function endTask($: EngineInterface, id: string, as: 'done' | 'dropped'): Promise<string> {
  const dir = await tasksDir($)
  const path = `${dir}/${id}.json`
  const task = dir === undefined ? undefined : await $.fs.read(path).then(t => taskOf(String(t)), () => undefined)
  if (task === undefined) return `No readable task "${id}".`
  if (task.status !== 'open') return `Already ${task.status}: ${task.text}`
  await $.fs.write(path, `${JSON.stringify({ ...task, status: as, endedAt: await $.clock.now() }, null, 2)}\n`)

  return `${as === 'done' ? 'Done' : 'Dropped'}: ${task.text}`
}

// Redraws the board alone; the sessions keep their own pace.
async function reboard($: EngineInterface): Promise<void> {
  const dir = await tasksDir($)
  if (dir === undefined) return
  const next = await readTasks($, dir)
  await update($, view, v => ({ ...v, tasks: next.tasks, unreadableTasks: next.unreadableTasks }))
}

async function serve($: EngineInterface, input: Record<string, unknown>): Promise<{ result: string } | { result: string; isError: true }> {
  const asked = askedOf(input)
  if (typeof asked === 'string') return { result: asked, isError: true }
  const dir = await tasksDir($)
  if (dir === undefined) return { result: 'The task folder is unknown: no HOME.', isError: true }
  if (asked.action === 'list') {
    const { tasks, unreadableTasks } = await readTasks($, dir)

    return tasks === undefined ? { result: 'Tasks unknown: their folder could not be read.', isError: true as const } : { result: listed(tasks, unreadableTasks, asked.project) }
  }
  if (asked.action !== 'add') {
    const said = await endTask($, asked.id!, asked.action === 'done' ? 'done' : 'dropped')
    await reboard($)

    return said.startsWith('No readable') ? { result: said, isError: true } : { result: said }
  }
  const now = await $.clock.now()
  const session = await Promise.resolve().then(() => $.session.id()).catch(() => undefined)
  // Two tasks added in one breath must not share a file.
  let id = idOf(asked.text!, now)
  for (let i = 1; await $.fs.exists(`${dir}/${id}.json`); i++) id = idOf(asked.text!, now + i)
  const task: Task = { id, text: asked.text!, project: asked.project!, who: asked.who!, status: 'open', addedAt: now, ...(asked.due !== undefined && { due: asked.due }), ...(session !== undefined && { session: String(session) }) }
  await $.fs.write(`${dir}/${id}.json`, `${JSON.stringify(task, null, 2)}\n`)
  await reboard($)

  return { result: `Added ${id}` }
}

// A finished agent's note never changes again.
const finished = new Map<string, Agent>()

// Every session's agents in one listing; undefined when it could not run.
async function crews($: EngineInterface, projects: string, now: number): Promise<Map<string, Agent[]> | undefined> {
  const listed = await out($, ['/usr/bin/find', projects, '-path', '*/subagents/*', '-name', 'agent-*.jsonl', '-mmin', `-${SHOWN_MIN}`, '-exec', '/usr/bin/stat', '-f', '%m %B %N', '{}', '+'])
  if (listed === undefined) return undefined
  const journals = await out($, ['/usr/bin/find', projects, '-path', '*/subagents/workflows/*', '-name', 'journal.jsonl', '-mmin', `-${SHOWN_MIN}`, '-exec', '/usr/bin/grep', '-ohE', '^."type":"result","key":"[^"]*","agentId":"[^"]*"', '{}', '+'], true)
  const ended = endedOf(journals ?? '')
  const found = new Map<string, Agent[]>()
  for (const file of agentFiles(listed)) {
    const agent = finished.get(file.id) ?? (await $.fs.read(file.path.replace(/\.jsonl$/, '.meta.json')).then(t => agentOf(file, String(t), now, ended), () => undefined))
    if (agent === undefined) continue
    if (agent.isDone) finished.set(agent.id, agent)
    found.set(file.sessionId, [...(found.get(file.sessionId) ?? []), agent])
  }

  return found
}

// The transcript sits in the project folder named after the session's cwd; one
// that moved to a worktree keeps its first folder, so the others are tried.
async function transcriptOf($: EngineInterface, projects: string, id: string, cwd: string): Promise<string | undefined> {
  const file = `${id}.jsonl`
  const direct = `${projects}/${cwd.replace(/[^a-zA-Z0-9]/g, '-')}/${file}`
  if (await $.fs.exists(direct).catch(() => false)) return direct
  for (const dir of await $.fs.list(projects).catch(() => [])) {
    if (dir.kind === 'dir' && (await $.fs.exists(`${projects}/${dir.name}/${file}`).catch(() => false))) return `${projects}/${dir.name}/${file}`
  }

  return undefined
}

const out = async ($: EngineInterface, argv: string[], isNoneFine = false): Promise<string | undefined> => {
  const ran = await $.process.run(argv, { env: { LC_ALL: 'C' }, timeoutMs: TIMEOUT_MS }).catch(() => undefined)
  if (ran === undefined || ran.isStdoutTruncated || ran.exitCode > 1) return undefined
  // grep answers 1 for "no match", which is an answer; find answers 1 when it
  // could not read everything, which is one only if it still found something.
  return ran.exitCode === 1 && ran.stdout === '' && !isNoneFine ? undefined : ran.stdout
}

async function readTranscript($: EngineInterface, projects: string, id: string, cwd: string, now: number): Promise<Held | undefined> {
  const was = held.get(id)
  const path = was?.path ?? (await transcriptOf($, projects, id, cwd))
  const stat = path === undefined ? undefined : await $.fs.stat(path).catch(() => undefined)
  if (path === undefined || stat === undefined) return undefined
  if (was?.size === stat.size) return was
  let next: Held
  if (was !== undefined && stat.size > was.size && stat.size - was.size <= GROWTH_BYTES) {
    const added = await out($, ['/usr/bin/tail', '-c', `+${was.size + 1}`, path])
    if (added === undefined) return was
    next = { path, size: stat.size, stamps: [...was.stamps, ...stampsOf(added)], ask: lastAskOf(added) ?? was.ask }
  } else {
    const stamps = await out($, ['/usr/bin/grep', '-oE', '"timestamp":"[^"]*"', path], true)
    const end = await out($, ['/usr/bin/tail', '-c', String(TAIL_BYTES), path])
    if (stamps === undefined || end === undefined) return was
    next = { path, size: stat.size, stamps: stampsOf(stamps), ask: lastAskOf(end) }
  }
  // The last record's time is kept however old: it dates the wait.
  const last = next.stamps.reduce((m, s) => Math.max(m, s), 0)
  next.stamps = next.stamps.filter(s => s === last || now - s <= KEPT_MS)
  held.set(id, next)

  return next
}

// A session moved to the background starts a new transcript: its earlier one
// is read too, or its day and its wait would start at the move.
async function withTrace($: EngineInterface, config: string, row: Row, now: number): Promise<Row> {
  const job = row.attachId === undefined ? {} : await $.fs.read(`${config}/jobs/${row.attachId}/state.json`).then(t => jobOf(String(t)), () => ({}) as ReturnType<typeof jobOf>)
  const mine = await readTranscript($, `${config}/projects`, row.sessionId, row.cwd, now)
  const before = job.movedFrom === undefined ? undefined : await readTranscript($, `${config}/projects`, job.movedFrom, row.cwd, now)
  if (mine === undefined && before === undefined) return { ...row, beats: [], note: job.detail, movedFrom: job.movedFrom }
  const stamps = [...(before?.stamps ?? []), ...(mine?.stamps ?? [])]

  return {
    ...row,
    beats: beatsOf(stamps, now),
    lastAt: stamps.length === 0 ? undefined : stamps.reduce((m, s) => Math.max(m, s), 0),
    ask: mine?.ask ?? before?.ask,
    note: job.detail,
    movedFrom: job.movedFrom,
  }
}

async function refresh($: EngineInterface): Promise<void> {
  if (isReading) return
  isReading = true
  try {
    const config = await configDir($)
    const found = await readSessions($, config)
    const now = await $.clock.now()
    const shared = config === undefined ? undefined : await $.fs.read(`${config}/state/session-watch/limits.json`).then(t => parseLimits(String(t)), () => undefined)
    const entries = config === undefined ? undefined : await $.fs.list(`${config}/state/portrait`).catch(() => undefined)
    // This session's own reading has no date, so it only fills a gap.
    const own = shared === undefined ? limitsOf(now, (await $.session.usage()).rateLimits) : undefined
    const treated = config === undefined ? [] : await $.fs.list(`${config}/state/portrait/traitees`).catch(() => [])
    const base: DeskView = {
      readAt: now,
      ...found,
      limits: shared ?? own,
      propositions: entries?.filter(e => e.kind === 'file' && PROPOSITION.test(e.name) && !treated.some(t => t.name === e.name)).length,
    }
    // Who is there first, with what was known of them; their day follows, one
    // transcript at a time, since a first reading of a long one takes seconds.
    const known = new Map(((await read($, view)).sessions ?? []).map(r => [r.sessionId, r]))
    let rows: Row[] = (found.sessions ?? []).map(r => {
      const k = known.get(r.sessionId)

      return { ...r, beats: k?.beats, lastAt: k?.lastAt, ask: k?.ask, note: k?.note }
    })
    const crew = config === undefined ? undefined : await crews($, `${config}/projects`, now)
    if (crew === undefined) base.agentsError = true
    rows = rows.map(r => ({ ...r, crew: crew?.get(r.sessionId) }))
    // The tasks are read last: one closed while the transcripts were being read
    // must not come back.
    const show = async (): Promise<void> => {
      const board = config === undefined ? { unreadableTasks: 0 } : await readTasks($, `${config}/state/tasks`)
      await update($, view, () => ({ ...base, ...board, ...(found.sessions !== undefined && { sessions: rows }) }))
    }
    await show()
    if (config === undefined) return
    for (const row of [...rows]) {
      const traced = await withTrace($, config, row, now).catch(() => row)
      // Agents started before a move to the background stay under the old id.
      const before = traced.movedFrom === undefined ? undefined : crew?.get(traced.movedFrom)
      if (before !== undefined) traced.crew = [...(row.crew ?? []), ...before.filter(a => row.crew?.some(b => b.id === a.id) !== true)]
      rows = rows.map(r => (r.sessionId === row.sessionId ? traced : r))
    }
    await show()
  } finally {
    isReading = false
  }
}

const isShown = ($: EngineInterface): Promise<boolean> =>
  $.ui.panes().then(
    panes => panes.some(p => p.id === PANE && p.isShown),
    () => false,
  )

// A pane that is already open keeps its place when it is opened again: behind
// another tab, only closing it first brings it to the front.
async function show($: EngineInterface): Promise<void> {
  wake()
  if ((await $.ui.panes().catch(() => [])).some(p => p.id === PANE && !p.isShown)) await $.ui.close({ id: PANE })
  const { isPlaced } = await $.ui.open({ id: PANE, title: TITLE, columns: PANE_COLUMNS })
  if (isPlaced) void refresh($).catch(() => undefined)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    isPersonHere = e.isInteractive
    await $.tool
      .register({
        name: 'open_tasks',
        title: 'Open tasks',
        description:
          "The owner's list of open tasks, shared by all sessions. add: what this session leaves open (text, who acts: owner or claude, project, optional due date). done / drop: close one by id. list: the open ones. One task per real loose end; list first, so that none is added twice.",
        inputSchema: {
          type: 'object',
          properties: {
            action: { type: 'string', enum: ['add', 'done', 'drop', 'list'] },
            text: { type: 'string', description: 'add: what is left to do, one self-contained sentence' },
            who: { type: 'string', enum: ['owner', 'claude'], description: 'add: who has to act' },
            project: { type: 'string', description: 'add, list: the folder name, such as la-table' },
            due: { type: 'string', description: 'add: YYYY-MM-DD, only for a real date' },
            id: { type: 'string', description: 'done, drop: as list gives it' },
          },
          required: ['action'],
        },
        searchHint: 'open tasks, to-do list, follow up across sessions',
        whenToUse: 'When a session ends with something left open, or finishes something on the list',
      })
      .catch(() => undefined)
    await $.command.register({ name: 'desk', description: 'Every session in one tab. /desk 1 the camp, 2 the day', argumentHint: '[1|2]' })
    if (!e.isInteractive) return next(e)
    $.clock.every(POLL_MS, () => {
      void (async () => {
        if (await isShown($)) await refresh($)
      })().catch(() => undefined)
    })
    $.clock.every(FRAME_MS, () => {
      frames += 1
      if (frames > livelyUntil && frames % SLOW !== 0) return
      void (async () => {
        if (!(await isShown($))) return
        // The camp only breathes, and only while a session works.
        if (lookOf(await read($, look)) === 'camp' && (frames % CAMP !== 0 || !isAwake(await read($, view)))) return
        await update($, tick, n => n + 1)
      })().catch(() => undefined)
    })
    const kept = await $.store.get('look').catch(() => undefined)
    if (typeof kept === 'string') await update($, look, () => lookOf(kept))
    // Never set: the mod is new here, and the panel may already be open.
    if ((await $.store.get('paneOpen').catch(() => false)) !== false) void $.clock.sleep(FRONT_MS).then(() => show($)).catch(() => undefined)

    return next(e)
  })

  // The panel's answer, at the bottom of the chain, says whether it opens or
  // closes; this tab follows, and a failure here never changes that answer.
  on('command.run', { command: 'panel' }, async ($, e, next) => {
    const answer = await next(e)
    try {
      if (answer.text === PANEL_OPENED) {
        await show($)
        await $.store.set('paneOpen', true)
      } else if (answer.text === PANEL_CLOSED) {
        await $.ui.close({ id: PANE })
        await $.store.set('paneOpen', false)
      }
    } catch {
      // The tab is this mod's affair.
    }

    return answer
  })

  on('prompt.edit', ($, e, next) => {
    wake()

    return next(e)
  })

  on('ui.close', async ($, e, next) => {
    if (e.id === PANE && e.origin.kind === 'person') await $.store.set('paneOpen', false).catch(() => undefined)

    return next(e)
  })

  on('command.run', { command: 'desk' }, async ($, e) => {
    const asked = LOOKS[Number(e.args.trim()) - 1] ?? (e.args.trim() === 'factory' ? 'camp' : LOOKS.find(l => l === e.args.trim()))
    if (asked !== undefined) {
      await update($, look, () => asked)
      await $.store.set('look', asked).catch(() => undefined)
      if (!(await isShown($))) await show($)

      return { text: `Desk: ${asked}.` }
    }
    if (await isShown($)) {
      await $.ui.close({ id: PANE })

      return { text: 'Desk closed.' }
    }
    await show($)

    return { text: 'Desk opened.' }
  })

  on('turn.start', async ($, e, next) => {
    if (e.agentId === undefined) isListTouched = false

    return next(e)
  })

  // A turn may not end on a "Waiting on you" block the task list never heard
  // of. Asked once, never in a loop; and never in a `-p` run, where the answer
  // is a job's output and a second message would replace it.
  on('classic.Stop', async ($, e, next) => {
    if (!e.stop_hook_active) isAsked = false
    const below = await next(e)
    const left = isPersonHere ? waitingIn(e.last_assistant_message ?? '') : undefined
    if (left === undefined || left.every(l => settled.has(l))) return below
    const isHeld = below.block !== undefined || below.preventContinuation === true
    if (!isListTouched && (isHeld || isAsked)) return below
    for (const l of left) settled.add(l)
    if (isListTouched) return below
    isAsked = true

    return { ...below, block: REMINDER }
  })

  on('tool.call', { tool: 'mcp__desk__open_tasks' }, async ($, e) => {
    const input: unknown = e
    const said = await serve($, input as Record<string, unknown>).catch((err: unknown) => ({ result: `The task list failed: ${String(err)}`, isError: true as const }))
    if (e.agentId === undefined && !('isError' in said)) isListTouched = true

    return said
  })

  on('session.end', ($, e, next) => {
    settled.clear()

    return next(e)
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const lines = deskLines({
      view: await read($, view),
      look: lookOf(await read($, look)),
      tick: await read($, tick),
      now: await $.clock.now(),
      columns: e.props.bodyColumns,
    })

    const open = async (id: string): Promise<void> => {
      const ran = await $.process.run(['claude', 'attach', id], { terminal: true }).catch((err: unknown) => String(err))
      if (typeof ran === 'string') $.ui.toast(`Cannot open it here: ${ran}`)
      else if (ran.exitCode !== 0) $.ui.toast(`claude attach ended with ${ran.exitCode}`)
      await refresh($).catch(() => undefined)
    }

    const close = async (id: string, as: 'done' | 'dropped'): Promise<void> => {
      $.ui.toast(await endTask($, id, as).catch((err: unknown) => `Not saved: ${String(err)}`))
      await reboard($).catch(() => undefined)
    }

    const text = (s: Seg, key: string) => (
      <Text key={key} color={s.tone ?? s.color} backgroundColor={s.bg} dimColor={s.dim === true} bold={s.bold === true}>
        {s.text}
      </Text>
    )
    const draw = (line: Line, i: number) =>
      line.some(s => s.press !== undefined || s.end !== undefined) ? (
        <Box key={`l:${i}`} flexDirection="row">
          {line.map((s, j) => {
            const id = s.press
            const end = s.end
            if (end !== undefined) {
              return (
                <Button key={`${end.as}:${end.id}`} plain onPress={() => close(end.id, end.as)}>
                  {text(s, `${i}:${j}`)}
                </Button>
              )
            }

            return id === undefined ? text(s, `${i}:${j}`) : (
              <Button key={`open:${i}:${id}`} plain onPress={() => open(id)}>
                {text(s, `${i}:${j}`)}
              </Button>
            )
          })}
        </Box>
      ) : (
        <Text key={`l:${i}`}>{line.map((s, j) => text(s, `${i}:${j}`))}</Text>
      )

    return <Box flexDirection="column">{lines.map(draw)}</Box>
  })
}

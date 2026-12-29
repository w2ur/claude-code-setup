import type { EngineInterface, Register } from 'claude-code'

import type { Task } from '../types'
import { askedOf, idOf, listed, taskOf } from './tasks'
import { REMINDER, waitingIn } from './waiting'

// The open_tasks tool: one list shared by every session, which the Bivouac app
// draws. This mod shows nothing by itself.

// Whether the main turn read or changed the task list; the waiting
// items dealt with in this conversation, not asked about again; whether this
// stop was already asked about (another hook's block is not ours).
let isListTouched = false
const settled = new Set<string>()
let isAsked = false
let isPersonHere = false

// Undefined unless absolute: `$.fs` resolves a relative path against the cwd.
async function configDir($: EngineInterface): Promise<string | undefined> {
  const home = await $.env.get('HOME')
  const dir = (await $.env.get('CLAUDE_CONFIG_DIR')) || (home ? `${home}/.claude` : '')

  return dir.startsWith('/') ? dir : undefined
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

    return said.startsWith('No readable') ? { result: said, isError: true } : { result: said }
  }
  const now = await $.clock.now()
  const session = await Promise.resolve().then(() => $.session.id()).catch(() => undefined)
  // Two tasks added in one breath must not share a file.
  let id = idOf(asked.text!, now)
  for (let i = 1; await $.fs.exists(`${dir}/${id}.json`); i++) id = idOf(asked.text!, now + i)
  const task: Task = { id, text: asked.text!, project: asked.project!, who: asked.who!, status: 'open', addedAt: now, ...(asked.due !== undefined && { due: asked.due }), ...(session !== undefined && { session: String(session) }) }
  await $.fs.write(`${dir}/${id}.json`, `${JSON.stringify(task, null, 2)}\n`)

  return { result: `Added ${id}` }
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

    return next(e)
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

  on('tool.call', { tool: 'mcp__bivouac__open_tasks' }, async ($, e) => {
    const input: unknown = e
    const said = await serve($, input as Record<string, unknown>).catch((err: unknown) => ({ result: `The task list failed: ${String(err)}`, isError: true as const }))
    if (e.agentId === undefined && !('isError' in said)) isListTouched = true

    return said
  })

  on('session.end', ($, e, next) => {
    settled.clear()

    return next(e)
  })
}

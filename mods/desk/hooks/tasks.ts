import type { Task } from '../types'
import { plainOf } from './desk'

// The open tasks of every session: one small JSON file per task, so parallel
// sessions never overwrite each other. Nothing is deleted: a task that is over
// keeps its file, with how it ended.

export const WHO = ['owner', 'claude'] as const
const DAY = 86_400_000
// An open task untouched this long is probably stale: said, never closed alone.
export const OLD_DAYS = 14

const clean = (x: unknown, max: number): string => (typeof x === 'string' ? plainOf(x).replace(/\s+/g, ' ').trim().slice(0, max) : '')
const DATE = /^\d{4}-\d{2}-\d{2}$/

export const idOf = (text: string, now: number): string => {
  const slug = text.normalize('NFD').replace(/[^\x20-\x7E]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 32).replace(/-$/, '')

  return `${slug || 'task'}-${now.toString(36)}`
}
export const isId = (x: string): boolean => /^[a-z0-9][a-z0-9-]{0,63}$/.test(x)

// Undefined when the file is not a task: shown as unreadable, never dropped.
export function taskOf(text: string): Task | undefined {
  try {
    const t = JSON.parse(text) as Record<string, unknown>
    const what = clean(t.text, 300)
    const id = clean(t.id, 64)
    if (what === '' || !isId(id) || typeof t.addedAt !== 'number') return undefined
    const status = t.status === 'done' || t.status === 'dropped' ? t.status : t.status === 'open' ? 'open' : undefined
    if (status === undefined) return undefined
    const due = clean(t.due, 10)

    return {
      id,
      text: what,
      project: clean(t.project, 60) || 'general',
      who: t.who === 'claude' ? 'claude' : 'owner',
      status,
      addedAt: t.addedAt,
      ...(DATE.test(due) && { due }),
      ...(clean(t.session, 64) !== '' && { session: clean(t.session, 64) }),
      ...(typeof t.endedAt === 'number' && { endedAt: t.endedAt }),
    }
  } catch {
    return undefined
  }
}

// The day in local time: a due date is a day on the owner's calendar.
export const dayOf = (ms: number): string => {
  const d = new Date(ms)

  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

// The owner's before Claude's; in each, dated ones by date, then the oldest.
export const sorted = (tasks: readonly Task[]): Task[] =>
  tasks
    .filter(t => t.status === 'open')
    .sort((a, b) => Number(a.who === 'claude') - Number(b.who === 'claude') || (a.due ?? '9').localeCompare(b.due ?? '9') || a.addedAt - b.addedAt)

// The same list as it is read on the tab: whatever is late or due within
// three days first, whoever acts, then the owner's, then Claude's.
const SOON_DAYS = 3
export function soonFirst(tasks: readonly Task[], now: number): { soon: Task[]; mine: Task[]; claude: Task[] } {
  const until = dayOf(now + SOON_DAYS * DAY)
  const all = sorted(tasks)
  const isSoon = (t: Task): boolean => t.due !== undefined && t.due <= until
  const rest = all.filter(t => !isSoon(t))

  return { soon: all.filter(isSoon), mine: rest.filter(t => t.who === 'owner'), claude: rest.filter(t => t.who === 'claude') }
}

export type Flag = { text: string; isLate: boolean }
export function flagOf(t: Task, now: number): Flag | undefined {
  const today = dayOf(now)
  if (t.due !== undefined) return t.due < today ? { text: `late, ${t.due}`, isLate: true } : t.due === today ? { text: 'today', isLate: true } : { text: t.due, isLate: false }
  const days = Math.floor((now - t.addedAt) / DAY)

  return days >= OLD_DAYS ? { text: `${days} d old`, isLate: false } : undefined
}

export type Asked = { action: 'add' | 'done' | 'drop' | 'list'; id?: string; text?: string; project?: string; who?: 'owner' | 'claude'; due?: string }

// What the model sent, checked by hand: the engine hands it over as written.
export function askedOf(input: Record<string, unknown>): Asked | string {
  const { action } = input
  if (action === 'list') return { action, ...(clean(input.project, 60) !== '' && { project: clean(input.project, 60) }) }
  if (action === 'done' || action === 'drop') {
    const id = clean(input.id, 64)

    return isId(id) ? { action, id } : `"${action}" needs the task's id, as "list" gives it`
  }
  if (action !== 'add') return 'action is one of add, done, drop, list'
  const text = clean(input.text, 300)
  if (text === '') return '"add" needs text: what is left to do, in one sentence'
  if (input.who !== 'owner' && input.who !== 'claude') return '"add" needs who: owner or claude'
  const due = clean(input.due, 10)
  if (due !== '' && !DATE.test(due)) return 'due is a date: YYYY-MM-DD'

  return { action, text, who: input.who, project: clean(input.project, 60) || 'general', ...(due !== '' && { due }) }
}

export function listed(tasks: readonly Task[], unreadable: number, project: string | undefined): string {
  const open = sorted(tasks).filter(t => project === undefined || t.project === project)
  const lines = open.map(t => `${t.id} | ${t.who} | ${t.project} | ${t.text}${t.due === undefined ? '' : ` | due ${t.due}`}`)
  if (unreadable > 0) lines.push(`${unreadable} task file${unreadable === 1 ? ' is' : 's are'} unreadable: the list is incomplete`)

  return lines.length === 0 ? 'No open task.' : lines.join('\n')
}

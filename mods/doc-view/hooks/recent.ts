import type { Recent } from '../types'

// The markdown files of every session: found on disk, not remembered, so one
// written by another session, a job or a shell command is there too.

export const DAYS = 60
export const SHOWN = 8
const ROOTS = ['Dev', '.claude/plans', '.claude/state']
const SKIPPED = ['node_modules', '.git', '.venv', 'dist', 'scratch', 'wt', 'worktrees', '.superpowers', 'agent-memory']
// This many files written in the same second are a checkout or a copy, not
// documents someone just wrote: searchable, but kept out of the recent list.
const BULK = 4

export const findArgs = (home: string): string[] => [
  '/usr/bin/find',
  ...ROOTS.map(r => `${home}/${r}`),
  '(', ...SKIPPED.flatMap((n, i) => (i === 0 ? ['-name', n] : ['-o', '-name', n])), ')', '-prune',
  '-o', '-type', 'f', '-name', '*.md', '-mtime', `-${DAYS}`, '-exec', '/usr/bin/stat', '-f', '%m %N', '{}', '+',
]

// The lines of `stat -f '%m %N'`, newest first.
export function parseFound(text: string): Recent[] {
  const out: Recent[] = []
  for (const line of text.split('\n')) {
    const m = /^(\d+) (\/.*)$/.exec(line)
    if (m !== null) out.push({ path: m[2]!, at: Number(m[1]) * 1000 })
  }

  return out.sort((a, b) => b.at - a.at)
}

export function latest(all: readonly Recent[]): Recent[] {
  const perSecond = new Map<number, number>()
  for (const r of all) perSecond.set(r.at, (perSecond.get(r.at) ?? 0) + 1)

  return all.filter(r => perSecond.get(r.at)! < BULK).slice(0, SHOWN)
}

const plain = (x: string): string => x.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()

// Every word must be in the path; the file's own name counts before its folders.
export function search(all: readonly Recent[], query: string): Recent[] {
  const words = plain(query).split(/\s+/).filter(w => w !== '')
  if (words.length === 0) return []
  const hits = all.filter(r => words.every(w => plain(r.path).includes(w)))
  const inName = (r: Recent): boolean => words.every(w => plain(r.path.split('/').pop() ?? '').includes(w))

  return [...hits.filter(inName), ...hits.filter(r => !inName(r))]
}

export function ago(ms: number): string {
  const min = Math.max(0, Math.round(ms / 60_000))
  if (min < 60) return `${min} min`
  if (min < 48 * 60) return `${Math.round(min / 60)} h`

  return `${Math.round(min / 1440)} d`
}

// Where it lives, short: the project, or what kind of note it is.
export const drawable = (x: string): string => x.replace(/[\u0000-\u001F\u007F-\u009F]+/g, ' ')

export function place(path: string, home: string | undefined): string {
  const parts = (home !== undefined && path.startsWith(`${home}/`) ? path.slice(home.length + 1) : path).split('/')
  if (parts[0] === '.claude') return parts[1] === 'plans' ? 'plan' : (parts[2] ?? 'state')

  return parts[0] === 'Dev' && parts.length > 2 ? parts[1]! : parts.slice(-2, -1)[0] ?? ''
}

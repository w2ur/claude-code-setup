import type { Group, Limit, Limits, Row } from '../types'

// The engine refuses a whole drawing that holds one control character, C1
// included, so every text from outside loses them here.
export const plainOf = (x: string): string => x.replace(/[\u0000-\u001F\u007F-\u009F]+/g, ' ')

const str = (x: unknown): string | undefined => (typeof x === 'string' && x !== '' ? x : undefined)
const num = (x: unknown): number | undefined => (typeof x === 'number' && Number.isFinite(x) ? x : undefined)

// A session waits for the person when either field says so: `status` for a
// terminal session ("waiting"), `state` for a background one ("blocked").
export function groupOf(status: string | undefined, state: string | undefined): Group {
  if (status === 'waiting' || state === 'blocked') return 'needs'
  if (status === 'busy' || state === 'working') return 'working'

  return 'idle'
}

const folderOf = (cwd: string): string => cwd.split('/').filter(Boolean).pop() ?? cwd
const ORDER: Record<Group, number> = { needs: 0, working: 1, idle: 2 }

// The rows of `claude agents --json --all`, or undefined when the answer is not
// the list this reads: an unknown shape must not look like "no session".
export function parseSessions(text: string): Row[] | undefined {
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch {
    return undefined
  }
  if (!Array.isArray(raw)) return undefined
  const rows: Row[] = []
  for (const one of raw) {
    if (typeof one !== 'object' || one === null) return undefined
    const s = one as Record<string, unknown>
    const sessionId = str(s.sessionId)
    if (sessionId === undefined) return undefined
    const status = str(s.status)
    const state = str(s.state)
    rows.push({
      sessionId,
      attachId: s.kind === 'background' ? str(s.id) : undefined,
      name: plainOf(str(s.name) ?? sessionId.slice(0, 8)),
      cwd: str(s.cwd) ?? '',
      folder: plainOf(folderOf(str(s.cwd) ?? '?')),
      group: groupOf(status, state),
      said: plainOf(str(s.waitingFor) ?? state ?? status ?? 'unknown'),
      startedAt: num(s.startedAt),
    })
  }

  return rows.sort((a, b) => ORDER[a.group] - ORDER[b.group] || (a.startedAt ?? 0) - (b.startedAt ?? 0))
}

export function parseLimits(text: string): Limits | undefined {
  try {
    const p = JSON.parse(text) as { at?: unknown; windows?: unknown }
    const at = num(p.at)
    if (at === undefined || !Array.isArray(p.windows)) return undefined
    const windows: Limit[] = []
    for (const w of p.windows as Record<string, unknown>[]) {
      const kind = str(w.kind)
      const percent = num(w.percent)
      if (kind === undefined || percent === undefined) return undefined
      windows.push({ kind, percent, resetsAt: num(w.resetsAt), ratePerHour: num(w.ratePerHour), lastRiseAt: num(w.lastRiseAt) })
    }

    return { at, windows }
  } catch {
    return undefined
  }
}

export function age(ms: number): string {
  const min = Math.max(0, Math.floor(ms / 60_000))
  if (min < 60) return `${min} min`
  if (min < 48 * 60) return `${Math.floor(min / 60)} h`

  return `${Math.floor(min / 1440)} d`
}

export const limitLabel = (kind: string): string => (kind === 'five_hour' ? '5 h' : kind === 'seven_day' ? '7 d' : kind.replace(/_/g, ' '))

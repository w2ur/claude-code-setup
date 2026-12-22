import type { Agent } from '../types'
import { plainOf } from './desk'

// The subagents of every session, from the files the engine keeps beside each
// transcript: `<session>/subagents/**/agent-<id>.jsonl`, and a `.meta.json`
// naming its task and model and, once it is over, `finished`. An agent of a
// workflow never gets that mark: its run's `journal.jsonl` holds its result.

export const SHOWN_MIN = 60
// An unfinished agent silent this long was cut off with its session.
const LOST_MS = 30 * 60_000

export type AgentFile = { id: string; path: string; sessionId: string; startedAt: number; seenAt: number }

// The lines of `stat -f '%m %B %N'`: modified, born (seconds), path.
export function agentFiles(text: string): AgentFile[] {
  const out = new Map<string, AgentFile>()
  for (const line of text.split('\n')) {
    const found = /^(\d+) (\d+) (.*\/([0-9a-f-]{36})\/subagents\/(?:.*\/)?agent-([^/]+)\.jsonl)$/.exec(line)
    if (found === null) continue
    const one = { id: found[5]!, path: found[3]!, sessionId: found[4]!, startedAt: Number(found[2]) * 1000, seenAt: Number(found[1]) * 1000 }
    // A session moved to the background keeps a copy of its agents' files.
    const held = out.get(one.id)
    if (held === undefined || held.seenAt < one.seenAt) out.set(one.id, { ...one, startedAt: Math.min(one.startedAt, held?.startedAt ?? one.startedAt) })
  }

  return [...out.values()]
}

// Undefined when the note is missing or half written: not drawn this time.
export function agentOf(file: AgentFile, meta: string, now: number, ended: ReadonlySet<string> = new Set()): Agent | undefined {
  try {
    const m = JSON.parse(meta) as Record<string, unknown>
    const str = (x: unknown): string => (typeof x === 'string' ? plainOf(x).trim() : '')
    const isDone = m.finished === true || ended.has(file.id)
    if (!isDone && now - file.seenAt > LOST_MS) return undefined

    return { id: file.id, name: str(m.description) || str(m.agentType) || 'agent', type: str(m.agentType), model: str(m.model), startedAt: file.startedAt, seenAt: file.seenAt, isDone }
  } catch {
    return undefined
  }
}

// The agents whose end a journal records: the head of each `result` line, as
// grep cuts it, since the line itself carries the whole answer.
export const endedOf = (text: string): Set<string> => new Set([...text.matchAll(/"agentId":"([^"]+)"/g)].map(m => m[1]!))

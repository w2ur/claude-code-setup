import type { AgentInfo } from 'claude-code'

import type { Action, Boat, Rig, State } from '../types'
import { MOST } from './sea'

// Home boats stay in sight this long after the last one is in, then the tab closes.
export const LINGER_MS = 2 * 60_000

const stateOf = (s: AgentInfo['status']): State => (s === 'completed' ? 'home' : s === 'failed' || s === 'killed' ? 'lost' : s === 'waiting' || s === 'idle' ? 'waiting' : 'sailing')
export const isOut = (b: Boat): boolean => b.state === 'sailing' || b.state === 'waiting'

const rigOf = (model = ''): Rig => (/haiku/.test(model) ? 'haiku' : /sonnet/.test(model) ? 'sonnet' : /fable/.test(model) ? 'fable' : 'opus')
// A tool often lasts less than a frame: what it did stays in sight this long,
// then the agent is thinking.
export const HOLD_MS = 6_000

type Seen = Pick<AgentInfo, 'id' | 'description' | 'type' | 'status' | 'startTime' | 'model' | 'tokenCount'>

// The boats after one look at the engine's list. An ended boat stays in the
// picture until a new crew sets out; one ended before it was ever seen out, and
// one that leaves the list with no word of its end, are not drawn.
export function look(held: readonly Boat[], list: readonly Seen[], now: number): Boat[] {
  const isNewCrew = !held.some(isOut) && list.some(a => !['home', 'lost'].includes(stateOf(a.status)) && !held.some(b => b.id === a.id))
  const kept = isNewCrew ? [] : held.filter(b => !isOut(b) && !list.some(a => a.id === b.id))
  const seen = list.flatMap((a): Boat[] => {
    const was = isNewCrew ? undefined : held.find(b => b.id === a.id)
    const state = stateOf(a.status)
    const isEnded = state === 'home' || state === 'lost'
    if (isEnded && was === undefined) return []

    const isThinking = was?.isBusy !== true && now - (was?.actedAt ?? 0) > HOLD_MS

    return [
      {
        action: 'think',
        ...was,
        ...(isThinking && { action: 'think' as const, doing: undefined }),
        id: a.id,
        name: a.description.replace(/\s+/g, ' ').trim() || a.type || 'agent',
        type: a.type,
        model: a.model ?? '',
        rig: rigOf(a.model),
        state,
        startedAt: a.startTime,
        tokens: a.tokenCount,
        ...(isEnded ? { endedAt: was?.endedAt ?? now } : { endedAt: undefined }),
      },
    ]
  })

  return [...kept, ...seen].sort((a, b) => a.startedAt - b.startedAt || (a.id < b.id ? -1 : 1))
}

// Those drawn when the lake is full: the ones still out, then the last in.
export function drawn(boats: readonly Boat[]): Boat[] {
  if (boats.length <= MOST) return [...boats]
  const first = [...boats].sort((a, b) => Number(isOut(b)) - Number(isOut(a)) || (b.endedAt ?? 0) - (a.endedAt ?? 0)).slice(0, MOST)

  return boats.filter(b => first.includes(b))
}

// Every boat is in, and has been for a while.
export const isOver = (boats: readonly Boat[], now: number): boolean => !boats.some(isOut) && boats.every(b => now - (b.endedAt ?? 0) > LINGER_MS)

// A tool call begins or ends aboard; a boat not in sight is left alone.
export const acted = (boats: readonly Boat[], id: string, now: number, begun: { action: Action; doing: string } | undefined): Boat[] =>
  boats.map(b => (b.id !== id ? b : begun === undefined ? { ...b, actedAt: now, isBusy: false } : { ...b, ...begun, actedAt: now, isBusy: true }))

const tokensOf = (n: number): string => (n >= 1_000_000 ? `${(n / 1_000_000).toFixed(1)}M` : n >= 1_000 ? `${Math.round(n / 1_000)}k` : String(n))
const modelOf = (id: string): string => id.replace(/^claude-/, '').replace(/-\d{8}$/, '').replace(/^([a-z]+)-(\d+)-(\d+)$/, '$1 $2.$3').replace(/^./, c => c.toUpperCase()) || 'model unknown'

// The card the pointer opens, cut to `width`.
export function cardOf(b: Boat, now: number, width: number): string[] {
  const minutes = Math.floor(Math.max(0, (b.endedAt ?? now) - b.startedAt) / 60_000)
  const lasted = minutes < 1 ? 'under a minute' : minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${String(minutes % 60).padStart(2, '0')}`
  const now_ = b.state === 'home' ? `home after ${lasted}` : b.state === 'lost' ? `lost after ${lasted}` : b.state === 'waiting' ? 'waits' : b.doing === undefined ? 'thinks' : b.doing
  const fit = (x: string): string => (x.length <= width ? x : `${x.slice(0, width - 1).trimEnd()}…`)

  return [b.name, `${modelOf(b.model)} · ${b.type}`, now_, `${isOut(b) ? `out for ${lasted} · ` : ''}${tokensOf(b.tokens)} tokens`].map(fit)
}

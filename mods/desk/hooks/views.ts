import type { DeskView, Limit, Row } from '../types'
import { board, camp, STALE_MS } from './camp'
import { age, limitLabel } from './desk'
import { HUE, cut } from './gfx'
import { count, fit, gap, ordered, padded, queue, running, seg, sinceWhen, title, wrap } from './lines'
import type { Line, Seg } from './lines'
import { WINDOW, canRace, projection, raceLines, span } from './race'
import { BUCKETS } from './transcript'

export { widthOf } from './lines'
export type { Line, Seg } from './lines'

export type Look = 'camp' | 'day'
export const LOOKS: readonly Look[] = ['camp', 'day']
const at = <T>(list: readonly T[], i: number): T => list[((i % list.length) + list.length) % list.length]!

// The supervisor's sentence: what matters now, and where to start.
export function verdict(rows: readonly Row[], now: number): { lead: string; next?: string } {
  const waiting = queue(rows)
  const working = rows.filter(r => r.group === 'working').length
  const crew = rows.reduce((n, r) => n + running(r).length, 0)
  const helped = crew === 0 ? '' : ` with ${crew} agent${crew === 1 ? '' : 's'}`
  const first = waiting[0]
  if (first === undefined) {
    if (working === 0) return { lead: 'Nothing is running and nobody is waiting.' }
    return { lead: 'Nobody is waiting for you.', next: `${count(working)} session${working === 1 ? ' is' : 's are'} working${helped}.` }
  }
  if (waiting.length === 1) return { lead: 'One session is waiting for you.', next: `${first.name}, ${sinceWhen(first, now)}.` }

  return { lead: `${count(waiting.length)} sessions are waiting for you.`, next: `Start with ${first.name}, ${sinceWhen(first, now)}.` }
}

// ---------------------------------------------------------------------------
// The people
// ---------------------------------------------------------------------------

function foreman(r: Row, tick: number, place: number): Seg {
  if (r.group === 'needs') return seg(tick % 6 < 3 ? '\\(•o•)/' : '_(•o•)_', { color: HUE.hot, bold: true })
  const beat = (tick + place * 7) % 24
  if (r.group === 'working') return seg(beat >= 22 ? ' (-ᴗ-) ' : beat % 2 === 0 ? ' (•ᴗ•)┘' : '└(•ᴗ•) ', { color: HUE.calm })

  return seg(tick % 12 < 6 ? ' (-.-)z' : ' (-.-)Z', { dim: true })
}

// ---------------------------------------------------------------------------
// The day: twelve hours of each session, and the time it has spent waiting.
// ---------------------------------------------------------------------------

const LEVELS = ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█']

// Buckets folded onto `width` cells.
export function resample(beats: readonly number[], width: number): number[] {
  return Array.from({ length: width }, (_, i) => {
    const from = Math.floor((i * beats.length) / width)
    const to = Math.max(from + 1, Math.floor(((i + 1) * beats.length) / width))

    return Math.max(...beats.slice(from, to))
  })
}

const FACE = 9

function day(rows: readonly Row[], now: number, cols: number, tick: number): Line[] {
  const strip = Math.min(BUCKETS, cols - FACE - 2)
  const room = cols - FACE
  const top = Math.max(1, ...rows.flatMap(r => r.beats ?? []))
  const v = verdict(rows, now)
  const out: Line[] = [[seg(v.lead, { bold: true, color: queue(rows).length > 0 ? HUE.hot : HUE.calm })], ...(v.next === undefined ? [] : wrap(v.next, cols, 2).map(l => [seg(l)])), gap]
  ordered(rows).forEach((r, place) => {
    const isNeeded = r.group === 'needs'
    const hue = isNeeded ? HUE.hot : HUE.calm
    out.push([foreman(r, tick, place), seg('  '), ...title(r, now, room, { bold: r.group !== 'idle', color: isNeeded ? hue : undefined })])
    const strips: Line = [seg(' '.repeat(FACE))]
    const push = (text: string, style: Omit<Seg, 'text'>): void => {
      const l = strips.at(-1)!
      if (strips.length > 1 && l.color === style.color && l.dim === style.dim) l.text += text
      else strips.push(seg(text, style))
    }
    if (r.beats === undefined) push('reading its day…', { dim: true })
    else if (r.beats.length === 0) push('no transcript found', { dim: true })
    else {
      const cells = resample(r.beats, strip)
      const lastCell = cells.findLastIndex(n => n > 0)
      cells.forEach((n, i) => {
        if (n > 0) push(LEVELS[Math.min(7, Math.round((Math.log1p(n) / Math.log1p(top)) * 7))]!, { color: r.group === 'idle' ? HUE.free : HUE.cold })
        else if (isNeeded && i > lastCell) push('┈', { color: hue })
        else push('·', { dim: true })
      })
      if (isNeeded) strips.push(seg(tick % 6 < 4 ? '◀' : ' ', { color: hue, bold: true }))
      else if (r.group === 'working') strips.push(seg(at(['◐', '◓', '◑', '◒'], Math.floor(tick / 2)), { color: hue }))
    }
    out.push(strips)
    if (isNeeded) for (const l of wrap(r.ask ?? r.note ?? r.said, room, 3)) out.push([seg(' '.repeat(FACE)), seg(l)])
    else if (r.note !== undefined) out.push([seg(' '.repeat(FACE)), seg(cut(r.note, room), { dim: true })])
    out.push(gap)
  })
  const hour = (h: number): string => `${String(new Date(now - h * 3_600_000).getHours()).padStart(2, '0')}h`
  const axis = Array.from({ length: strip + 1 }, () => ' ')
  const mark = (col: number, text: string): void => [...text].forEach((ch, i) => (axis[col + i] = ch))
  for (const h of [12, 9, 6, 3]) mark(Math.round(((12 - h) / 12) * strip), hour(h))
  mark(strip - 2, 'now')
  if (rows.length > 0) out.push([seg(' '.repeat(FACE) + axis.join(''), { dim: true })], gap)

  return out
}

// ---------------------------------------------------------------------------
// The limits: the race of the Limits tab, two windows side by side.
// ---------------------------------------------------------------------------

function outcome(w: Limit, now: number): Line {
  const used = seg(`${Math.round(w.percent)}%`, { bold: true })
  if (w.resetsAt === undefined) return [used, seg(' used')]
  const p = projection(w.kind, w.percent, now, w.resetsAt, w.ratePerHour)
  if (p === undefined) return [used, seg(' used · measuring the pace', { dim: true })]
  if (p.fullAt !== undefined) return [used, seg(` · full ${span(w.resetsAt - p.fullAt)} too early`, { tone: 'error', bold: true })]

  return [used, seg(' · you camp at '), seg(`${Math.min(99, Math.round(Math.max(p.landing, w.percent)))}%`, { tone: 'success', bold: true })]
}

function scene(w: Limit, now: number, width: number, tick: number): Line[] {
  if (w.resetsAt !== undefined && w.resetsAt <= now) return [[seg(`${limitLabel(w.kind)}: reset since the last reading`, { dim: true })]]
  if (w.resetsAt === undefined || !canRace(w.kind, width)) return [[seg(`${limitLabel(w.kind)}  `), ...outcome(w, now)]]
  const drawn = raceLines({ kind: w.kind, pct: w.percent, resetsAt: w.resetsAt, now, ratePerHour: w.ratePerHour, lastRiseAt: w.lastRiseAt, tick, width })

  return [[seg(cut(`${WINDOW[w.kind]?.name ?? w.kind} · resets in ${span(w.resetsAt - now)}`, width), { dim: true })], ...drawn.slice(1, 5), outcome(w, now)]
}

function limits(v: DeskView, now: number, cols: number, tick: number): Line[] {
  if (v.limits === undefined) return [[seg('Limits unknown', { dim: true })]]
  const windows = v.limits.windows
  // An old reading says so: its projection runs from now.
  const old = now - v.limits.at
  const stale: Line[] = old > STALE_MS ? [[seg(`limits read ${age(old)} ago`, { dim: true })]] : []
  const half = Math.floor((cols - 3) / 2)
  if (windows.length === 2 && windows.every(w => canRace(w.kind, half))) {
    const [a, b] = windows.map(w => scene(w, now, half, tick))

    return [...stale, ...Array.from({ length: Math.max(a!.length, b!.length) }, (_, i) => [...padded(a![i] ?? [], half), seg('   '), ...(b![i] ?? [])])]
  }

  return [...stale, ...windows.flatMap((w, i) => (i === 0 ? scene(w, now, cols, tick) : [gap, ...scene(w, now, cols, tick)]))]
}

export type DrawInput = { view: DeskView; look: Look; now: number; columns: number; tick: number }

function portrait(n: number | undefined): Line[] {
  if (n === undefined) return [gap, [seg('Portrait unknown', { tone: 'error' })]]
  if (n === 0) return []

  return [gap, [seg(`${n} portrait proposition${n > 1 ? 's' : ''}`), seg('  /portrait', { dim: true })]]
}

export function deskLines({ view: v, look, now, columns, tick }: DrawInput): Line[] {
  const cols = Math.max(34, columns)
  if (v.readAt === undefined) return [[seg('Reading the sessions…', { dim: true })]]
  const out: Line[] = []
  if (look === 'camp') out.push(...camp(v, now, cols, columns >= 34))
  else {
    if (v.agentsError === true) out.push([seg('Agents unknown: their files could not be listed.', { tone: 'error' })], gap)
    if (v.sessions === undefined) out.push([seg(`Sessions unknown: ${v.sessionsError ?? 'no answer'}`, { tone: 'error' })], gap)
    else out.push(...day(v.sessions, now, cols, tick))
    out.push(...board(v, now, cols), ...limits(v, now, cols, tick))
  }
  out.push(...portrait(v.propositions))
  // One blank line between two parts, however many each one brings.
  const isBlank = (l: Line | undefined): boolean => l !== undefined && l.every(s => s.bg === undefined && s.text.trim() === '')

  return out.filter((l, i) => !(isBlank(l) && isBlank(out[i - 1]))).map(l => fit(l, cols))
}

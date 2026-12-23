import type { DeskView, Limit, Limits, Row, Task } from '../types'
import { age, limitLabel } from './desk'
import { cut } from './gfx'
import { FAINT, count, gap, ordered, padded, queue, running, seg, title, waited, wrap } from './lines'
import type { Line, Style } from './lines'
import { INK, picture, places, roomIn } from './picture'
import type { Climb, Tent, Word } from './picture'
import { RISE_MS, WINDOW, evenPace, projection, span } from './race'
import { flagOf, soonFirst } from './tasks'

// The camp: every session is a tent at the foot of the peak, the two limits
// climb its two ridges, and what there is to do is written underneath.
// Gold says alive, or calling; red says unreadable, or full too early.

// Gold that reads on a light and on a dark terminal, for marks on its ground.
const LAMP: Style = { color: '#b98a3e' }
const RED: Style = { tone: 'error' }
const DOZE_MS = 5 * 60_000
export const STALE_MS = 30 * 60_000

// The words of a session at rest seen so far; any other is not one.
const RESTS = new Set(['idle', 'done', 'stopped', 'failed'])
// What could not be read is never cut short.
const bad = (text: string, cols: number): Line[] => wrap(text, cols, 3).map(l => [seg(l, RED)])

type State = 'wait' | 'work' | 'rest' | 'unknown'
// An idle session whose agents still run is awake.
const stateOf = (r: Row): State => (r.group === 'needs' ? 'wait' : r.group === 'working' || running(r).length > 0 ? 'work' : RESTS.has(r.said) ? 'rest' : 'unknown')

// Whether anything in the picture moves: a calm camp is drawn once.
export const isAwake = (v: DeskView): boolean => (v.sessions ?? []).some(r => stateOf(r) === 'work')

// Slow enough to be a breath, in few steps so that many frames are the same.
const BREATH_MS = 12_000
const breathAt = (now: number): number => Math.round((0.5 - 0.5 * Math.cos((now / BREATH_MS) * 2 * Math.PI)) * 6) / 6

// ---------------------------------------------------------------------------
// The limits
// ---------------------------------------------------------------------------

const SIDES = [
  ['five_hour', 'left'],
  ['seven_day', 'right'],
] as const

type Said = { text: string; as: 'name' | 'figure' | 'plain' | 'quiet' | 'bad' }

// One window in words, a line each, and its climb where it can be drawn.
function reading(w: Limit, now: number): { said: Said[]; climb?: Omit<Climb, 'side'> } {
  const name: Said = { text: WINDOW[w.kind]?.name ?? limitLabel(w.kind), as: 'name' }
  if (w.resetsAt !== undefined && w.resetsAt <= now) return { said: [name, { text: 'reset since the', as: 'quiet' }, { text: 'last reading', as: 'quiet' }] }
  const used: Said = { text: `${Math.round(w.percent)}%`, as: 'figure' }
  const isRising = w.lastRiseAt !== undefined && now - w.lastRiseAt <= RISE_MS
  const climb = { used: w.percent, isTooFast: false, isRising }
  if (w.resetsAt === undefined) return { said: [name, used, { text: 'reset unknown', as: 'quiet' }], climb }
  const left: Said = { text: `resets in ${span(w.resetsAt - now)}`, as: 'quiet' }
  const p = projection(w.kind, w.percent, now, w.resetsAt, w.ratePerHour)
  if (WINDOW[w.kind] === undefined) return { said: [name, used, left], climb }
  const even = evenPace(w.kind, now, w.resetsAt)
  const pace: Said = { text: `even pace ${Math.round(even)}%`, as: 'quiet' }
  if (p === undefined) return { said: [name, used, { text: 'measuring the pace', as: 'plain' }, pace, left], climb }
  if (p.fullAt !== undefined) return { said: [name, used, { text: `full ${span(w.resetsAt - p.fullAt)} too early`, as: 'bad' }, pace, left], climb: { ...climb, isTooFast: true } }
  const camp = Math.min(99, Math.round(Math.max(p.landing, w.percent)))

  return { said: [name, used, { text: `you camp at ${camp}%`, as: 'plain' }, pace, left], climb: { ...climb, camp } }
}

const ON_SKY: Record<Said['as'], Style> = {
  name: { color: INK.pale },
  figure: { color: INK.pale, bold: true },
  plain: { color: INK.pale },
  quiet: { color: INK.soft },
  bad: { color: INK.red, bold: true },
}
const UNDER: Record<Said['as'], Style> = { name: {}, figure: { bold: true }, plain: {}, quiet: FAINT, bad: { ...RED, bold: true } }

// "5-hour  34%, you camp at 86%"
const joined = (said: readonly Said[]): Line => said.flatMap((x, i) => [...(i === 0 ? [] : [seg(said[i - 1]!.as === 'name' ? '  ' : ', ', FAINT)]), seg(x.text, UNDER[x.as])])

function limitsIn(l: Limits | undefined, now: number, cols: number): { climbs: Climb[]; words: Word[]; under: Line[] } {
  if (l === undefined) {
    const isWide = roomIn(cols, 2, 'left') >= 16

    return { climbs: [], words: isWide ? [{ row: 1, text: 'Limits unknown', style: ON_SKY.bad, side: 'left' }] : [], under: isWide ? [] : [[seg('Limits unknown', RED)]] }
  }
  const climbs: Climb[] = []
  const words: Word[] = []
  const under: Line[] = []
  const sides = SIDES.map(([kind, side]) => {
    const w = l.windows.find(x => x.kind === kind)
    const r: ReturnType<typeof reading> = w === undefined ? { said: [{ text: WINDOW[kind]!.name, as: 'name' }, { text: 'no reading', as: 'quiet' }] } : reading(w, now)
    if (r.climb !== undefined) climbs.push({ ...r.climb, side })

    return { side, said: r.said }
  })
  if (sides.every(s => s.said.every((x, i) => x.text.length <= roomIn(cols, i + 1, s.side)))) {
    for (const s of sides) s.said.forEach((x, i) => words.push({ row: i + 1, text: x.text, style: ON_SKY[x.as], side: s.side }))
  } else {
    // No room in the sky: each window is said in two lines under the picture.
    for (const { said } of sides) under.push(joined(said.slice(0, 3)), ...(said.length > 3 ? [joined(said.slice(3))] : []))
  }
  // A window without a ridge of its own is said in one line.
  for (const w of l.windows) {
    if (SIDES.some(([kind]) => kind === w.kind)) continue
    under.push(joined(reading(w, now).said))
  }
  // An old reading says so: its projection runs from now.
  if (now - l.at > STALE_MS) under.push([seg(`limits read ${age(now - l.at)} ago`, FAINT)])

  return { climbs, words, under }
}

// ---------------------------------------------------------------------------
// The sessions
// ---------------------------------------------------------------------------

const RANK: Record<State, number> = { wait: 0, unknown: 1, work: 2, rest: 3 }

// Each tent keeps its place while its lamp changes: they stand in the order the
// sessions were opened. When there is no room for all, the ones that call stay.
function tentsOf(v: DeskView, cols: number): Tent[] {
  if (v.sessions === undefined) return Array.from({ length: 3 }, () => ({ state: 'unknown', lamps: 0 }))
  const room = places(cols, v.sessions.length).length
  const first = [...v.sessions].sort((a, b) => RANK[stateOf(a)] - RANK[stateOf(b)])
  const byAge = (a: Row, b: Row): number => (a.startedAt ?? 0) - (b.startedAt ?? 0) || (a.sessionId < b.sessionId ? -1 : 1)

  return [...first.slice(0, room).sort(byAge), ...first.slice(room)].map(r => ({
    state: stateOf(r),
    lamps: v.agentsError === true && r.crew === undefined ? undefined : running(r).length,
    name: r.name,
    ...(r.attachId !== undefined && { press: r.attachId }),
  }))
}

// The question stands on the dark ground the photograph ends in, so that the
// lamp's gold is the same on every terminal.
function calls(rows: readonly Row[], now: number, cols: number): Line[] {
  const night = (text: string, style: Style = {}) => seg(text, { ...style, bg: INK.ground })
  const line = (...segs: Line): Line => padded(segs, cols, { bg: INK.ground })
  const waiting = queue(rows)
  if (waiting.length === 0) return []
  const out: Line[] = [line()]
  if (waiting.length > 1) out.push(...wrap(`${count(waiting.length)} sessions are waiting for you, the longest first.`, cols - 4, 2).map(l => line(night('  '), night(l, { color: INK.soft }))), line())
  for (const r of waiting) {
    const when = waited(r, now)
    const right = `waiting ${when === '' || when === 'now' ? 'since just now' : when}`
    const name = cut(r.name, Math.max(6, cols - 6 - right.length))
    const isOneLine = name.length + right.length + r.folder.length + 9 <= cols
    out.push(line(night('  '), night(name, { color: INK.gold, bold: true, press: r.attachId }), night('  '), night(right, { color: INK.gold }), night(isOneLine ? ` · ${r.folder}` : '', { color: INK.soft })))
    if (!isOneLine) out.push(line(night('  '), night(cut(r.folder, cols - 4), { color: INK.soft })))
    for (const l of wrap(r.ask ?? r.note ?? r.said, cols - 4, 24)) out.push(line(night('  '), night(l, { color: INK.pale })))
    out.push(line())
  }

  return out
}

const NAMED = 5
function agentsOf(r: Row, now: number, cols: number): Line[] {
  const crew = running(r)
  const made = (r.crew ?? []).length - crew.length
  const out: Line[] = crew.slice(0, crew.length > NAMED ? NAMED - 1 : NAMED).map(a => {
    const isQuiet = now - a.seenAt > DOZE_MS
    const right = `  ${a.model || 'model unknown'} · ${age(now - a.startedAt)}${isQuiet ? `, quiet ${age(now - a.seenAt)}` : ''}`
    const name = cut(a.name, Math.max(4, cols - 4 - right.length))

    return [seg('  '), seg('• ', isQuiet ? FAINT : { ...LAMP, bold: true }), seg(name), seg(' '.repeat(Math.max(0, cols - 4 - name.length - right.length))), seg(right, FAINT)]
  })
  const more = [...(crew.length > NAMED ? [`and ${crew.length - NAMED + 1} more agents`] : []), ...(made > 0 ? [`${made} agent${made === 1 ? '' : 's'} done`] : [])]
  if (more.length > 0) out.push([seg(`    ${more.join(', ')}`, FAINT)])

  return out
}

const head = (text: string, right = ''): Line => [seg(text, { bold: true }), ...(right === '' ? [] : [seg(`  ${right}`, FAINT)])]

function others(rows: readonly Row[], now: number, cols: number): Line[] {
  const all = ordered(rows)
  const of = (s: State): Row[] => all.filter(r => stateOf(r) === s)
  const out: Line[] = []
  const [working, unknown, resting] = [of('work'), of('unknown'), of('rest')]
  // Those who wait may have agents at work too.
  const helped = of('wait').filter(r => running(r).length > 0)
  if (working.length + helped.length > 0) {
    const n = [...working, ...helped].reduce((k, r) => k + running(r).length, 0)
    out.push(head('Working', n === 0 ? '' : `${n} agent${n === 1 ? '' : 's'}`))
    for (const r of [...working, ...helped]) {
      out.push(title(r, now, cols, {}), ...agentsOf(r, now, cols))
      if (r.note !== undefined && r.group !== 'needs' && running(r).length === 0) out.push([seg(`  ${cut(r.note, cols - 2)}`, FAINT)])
    }
    out.push(gap)
  }
  if (unknown.length > 0) {
    out.push([seg('State unknown', { ...RED, bold: true })])
    for (const r of unknown) out.push(title({ ...r, folder: `“${r.said}” · ${r.folder}` }, now, cols, {}))
    out.push(gap)
  }
  if (resting.length > 0) {
    out.push(head('At rest'))
    for (const r of resting) {
      out.push(title(r, now, cols, FAINT))
      if (r.note !== undefined) out.push([seg(`  ${cut(r.note, cols - 2)}`, FAINT)])
      const made = (r.crew ?? []).length
      if (made > 0) out.push([seg(`  ${made} agent${made === 1 ? '' : 's'} done`, FAINT)])
    }
    out.push(gap)
  }

  return out
}

// What is happening when nobody calls.
// Nothing is said when a state is unknown or the agents were not read: the red line below stands alone.
function sentence(rows: readonly Row[], isPartial: boolean, cols: number): Line[] {
  if (isPartial || rows.some(r => stateOf(r) === 'unknown')) return []
  const working = rows.filter(r => stateOf(r) === 'work').length
  const lead = working === 0 ? 'Nothing is running and nobody is waiting.' : `Nobody is waiting for you. ${count(working)} session${working === 1 ? ' is' : 's are'} working.`

  return wrap(lead, cols, 2).map(l => [seg(l)])
}

// ---------------------------------------------------------------------------
// The open tasks: what is left to do, whoever left it.
// ---------------------------------------------------------------------------

const PINNED = 12
export function board(v: DeskView, now: number, cols: number): Line[] {
  if (v.tasks === undefined) return [...bad('Tasks unknown: their folder could not be read.', cols), gap]
  const { soon, mine, claude } = soonFirst(v.tasks, now)
  const all = [...soon, ...mine, ...claude]
  const broken = v.unreadableTasks ?? 0
  if (all.length === 0 && broken === 0) return []
  const forYou = all.filter(t => t.who === 'owner').length
  const out: Line[] = [head('Open tasks', `${forYou} for you, ${all.length - forYou} for Claude`)]
  const shown = all.slice(0, all.length > PINNED ? PINNED - 1 : PINNED)
  const put = (label: string, tasks: readonly Task[], isMixed = false): void => {
    const some = tasks.filter(t => shown.includes(t))
    if (some.length === 0) return
    out.push([seg(label, FAINT)])
    for (const t of some) out.push(...task(t, now, cols, isMixed && t.who === 'claude'))
  }
  put('Late or due soon', soon, true)
  put('For you', mine)
  put('For Claude', claude)
  if (all.length > shown.length) {
    const left = all.slice(shown.length)
    const yours = left.filter(t => t.who === 'owner').length
    out.push([seg(`  and ${left.length} more: ${yours} for you, ${left.length - yours} for Claude`, FAINT)])
  }
  if (broken > 0) out.push(...bad(`${broken} task file${broken === 1 ? '' : 's'} unreadable: this list is incomplete`, cols))
  out.push(gap)

  return out
}

function task(t: Task, now: number, cols: number, isClaude: boolean): Line[] {
  const flag = flagOf(t, now)
  const tail = `  ${isClaude ? 'Claude · ' : ''}${cut(t.project, 18)}`
  const when = flag === undefined ? '' : ` · ${flag.text}`
  const beside = cols - 4 - tail.length - when.length
  // Where the text would be squeezed, what is said of the task goes under it.
  const isUnder = beside < 24
  const room = isUnder ? cols - 4 : beside
  const [first = '', ...rest] = wrap(t.text, room, 2)
  const about: Line = [seg(tail, FAINT), seg(when, flag?.isLate === true ? { bold: true } : FAINT)]

  return [
    [
      seg('□ ', { bold: true, end: { id: t.id, as: 'done' } }),
      seg(first.padEnd(room)),
      ...(isUnder ? [] : about),
      seg(' ×', { dim: true, end: { id: t.id, as: 'dropped' } }),
    ],
    ...rest.map(l => [seg(`  ${l}`)]),
    ...(isUnder ? [about] : []),
  ]
}

// A pane too narrow for the picture would fold each of its rows: the words alone, then.
export function camp(v: DeskView, now: number, cols: number, isDrawn = true): Line[] {
  const { climbs, words, under } = limitsIn(v.limits, now, cols)
  const rows = v.sessions
  const out: Line[] = isDrawn ? [...picture({ cols, tents: tentsOf(v, cols), climbs, words, breath: isAwake(v) ? breathAt(now) : 0 })] : []
  if (rows !== undefined) out.push(...calls(rows, now, cols))
  if (under.length > 0) out.push(gap, ...under)
  out.push(gap)
  const news: Line[] = []
  if (rows === undefined) news.push(...bad(`Sessions unknown: ${v.sessionsError ?? 'no answer'}`, cols))
  else if (queue(rows).length === 0) news.push(...sentence(rows, v.agentsError === true, cols))
  if (v.agentsError === true) news.push(...bad('Agents unknown: their files could not be listed.', cols))
  if (news.length > 0) out.push(...news, gap)
  out.push(...board(v, now, cols))
  if (rows !== undefined) out.push(...others(rows, now, cols))

  return out
}

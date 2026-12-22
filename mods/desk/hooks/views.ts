import type { Agent, DeskView, Limit, Row } from '../types'
import { age, limitLabel, plainOf } from './desk'
import { HUE, cut } from './gfx'
import { WINDOW, canRace, projection, raceLines, span } from './race'
import { flagOf, sorted } from './tasks'
import { BUCKETS } from './transcript'

// The desk as data: lines of styled segments already cut to the pane's width.
// A `press` opens that session; an `end` closes that task.
export type Seg = { text: string; tone?: 'success' | 'error'; color?: string; dim?: boolean; bold?: boolean; press?: string; end?: { id: string; as: 'done' | 'dropped' } }
export type Line = Seg[]
export type Look = 'factory' | 'day'
export const LOOKS: readonly Look[] = ['factory', 'day']

const seg = (text: string, style: Omit<Seg, 'text'> = {}): Seg => ({ text, ...style })
const gap: Line = [seg(' ')]
const WORDS = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine']
const count = (n: number): string => WORDS[n] ?? String(n)
const at = <T>(list: readonly T[], i: number): T => list[((i % list.length) + list.length) % list.length]!

export const widthOf = (line: Line): number => line.reduce((n, s) => n + s.text.length, 0)

export function fit(line: Line, cols: number): Line {
  const out: Line = []
  let used = 0
  for (const one of line) {
    const room = cols - used
    if (room <= 0) break
    const s = { ...one, text: plainOf(one.text) }
    out.push(s.text.length <= room ? s : { ...s, text: cut(s.text, room) })
    used += Math.min(room, s.text.length)
  }

  return out
}

const padded = (line: Line, width: number): Line => {
  const cutLine = fit(line, width)

  return [...cutLine, seg(' '.repeat(Math.max(0, width - widthOf(cutLine))))]
}

export function wrap(text: string, width: number, max: number): string[] {
  const out: string[] = []
  let line = ''
  for (const word of text.split(' ')) {
    if (line === '') line = word
    else if (line.length + 1 + word.length <= width) line += ` ${word}`
    else {
      out.push(line)
      line = word
    }
  }
  if (line !== '') out.push(line)
  const kept = out.slice(0, max).map(l => cut(l, width))
  if (out.length > max && kept.length > 0) kept[kept.length - 1] = `${kept[kept.length - 1]!.slice(0, width - 1)}…`

  return kept
}

const since = (r: Row): number | undefined => r.lastAt ?? r.startedAt
const waited = (r: Row, now: number): string => {
  const t = since(r)
  if (t === undefined) return ''

  return now - t < 60_000 ? 'now' : age(now - t)
}

const sinceWhen = (r: Row, now: number): string => {
  const t = waited(r, now)

  return t === '' || t === 'now' ? 'since just now' : `for ${t}`
}

// Those who wait, the longest first: the order to answer them in.
export const queue = (rows: readonly Row[]): Row[] => rows.filter(r => r.group === 'needs').sort((a, b) => (since(a) ?? 0) - (since(b) ?? 0))
const running = (r: Row): Agent[] => (r.crew ?? []).filter(a => !a.isDone)
const ordered = (rows: readonly Row[]): Row[] => [...queue(rows), ...rows.filter(r => r.group === 'working'), ...rows.filter(r => r.group === 'idle')]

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

const title = (r: Row, now: number, room: number, style: Omit<Seg, 'text'>): Line => {
  const right = `${r.folder} · ${waited(r, now)}`
  const name = cut(r.name, Math.max(6, room - right.length - 2))

  return [seg(name, { ...style, press: r.attachId }), seg(' '.repeat(Math.max(1, room - name.length - right.length))), seg(right, { dim: true })]
}

// ---------------------------------------------------------------------------
// The factory: a production line per session, its subagents standing along the
// belt, their finished work in the lorry; sessions at rest sleep in tents.
// ---------------------------------------------------------------------------

type Style = Omit<Seg, 'text'>

// A grid to draw on: later marks cover earlier ones, a space covers nothing.
class Canvas {
  private readonly cells: ({ ch: string; style: Style } | undefined)[][]
  constructor(private readonly width: number, height: number) {
    this.cells = Array.from({ length: height }, () => Array.from({ length: width }, () => undefined))
  }
  put(x: number, y: number, text: string, style: Style = {}): void {
    ;[...text].forEach((ch, i) => {
      const line = this.cells[y]
      if (ch !== ' ' && line !== undefined && x + i >= 0 && x + i < this.width) line[x + i] = { ch, style }
    })
  }
  lines(): Line[] {
    return this.cells.map(cells => {
      const out: Line = []
      let held: Style | undefined
      for (const cell of cells) {
        const last = out.at(-1)
        if (last !== undefined && (cell === undefined ? held === undefined : held === cell.style)) last.text += cell?.ch ?? ' '
        else out.push(seg(cell?.ch ?? ' ', cell?.style))
        held = cell?.style
      }
      return out
    })
  }
}

const STEEL: Style = { color: '#7d8794' }
const BOX: Style = { color: '#d9a521' }
const FAINT: Style = { dim: true }
const DOZE_MS = 5 * 60_000

const TIERS: readonly { name: string; color: string }[] = [
  { name: 'fable', color: '#c58fe8' },
  { name: 'opus', color: '#5b9bd5' },
  { name: 'sonnet', color: '#3fb8af' },
  { name: 'haiku', color: '#d8dee6' },
]
const tierOf = (model: string) => TIERS.find(t => model.toLowerCase().includes(t.name)) ?? { name: model || 'agent', color: HUE.free }

// Head and body, five cells wide, feet on the belt below.
const WORK: readonly (readonly [string, string])[] = [
  ['  o  ', ' /|\\ '],
  ['  o/ ', ' /|  '],
  ['  o ┬', ' /|/ '],
  ['  o_┬', ' /|  '],
]
const WAVE: readonly (readonly [string, string])[] = [
  [' \\o/ ', '  |  '],
  ['  o/ ', ' /|  '],
]

const STATION = 7
const NAMED = 5
const LORRY = 10

function lorry(c: Canvas, x: number, made: number, tick: number, isMoving: boolean): void {
  const load = made === 0 ? '' : made <= 4 ? '▣'.repeat(made) : `▣${String(made).padStart(3)}`
  const shake = isMoving && tick % 8 === 0
  c.put(x, 1, '┌────┐', STEEL)
  c.put(x, 2, '│    ├─┐', STEEL)
  c.put(x + 1, 2, load, BOX)
  c.put(x, 3, '└◉──◉┴◉┘', shake ? FAINT : STEEL)
}

function line(r: Row, now: number, cols: number, tick: number, place: number): Line[] {
  const isNeeded = r.group === 'needs'
  const hot: Style = { color: HUE.hot, bold: true }
  const crew = running(r)
  const made = (r.crew ?? []).filter(a => a.isDone).length
  const c = new Canvas(cols, 4)
  const head: Line = title(r, now, cols - 2, { bold: true, color: isNeeded ? HUE.hot : undefined })

  // The machine that feeds the belt, its lamp red while the line is stopped.
  c.put(0, 1, '┌──┐', STEEL)
  c.put(1, 1, '●', isNeeded ? (tick % 4 < 2 ? hot : FAINT) : { color: HUE.calm })
  c.put(0, 2, '│  │', STEEL)
  c.put(1, 2, isNeeded ? '░░' : at(['▓▒', '▒░', '░▒', '▒▓'], tick), isNeeded ? { color: HUE.hot } : { color: HUE.warm })
  c.put(0, 3, '└──╞', STEEL)

  // The belt: a box every eight cells, one cell a frame.
  const end = cols - LORRY
  for (let x = 4; x < end; x++) {
    const isBox = (((x - (isNeeded ? 0 : tick)) % 8) + 8) % 8 === 3
    c.put(x, 3, isBox ? '▣' : '═', isBox ? BOX : isNeeded ? { color: HUE.hot } : STEEL)
  }
  lorry(c, end + 1, made, tick, !isNeeded)

  // The session itself, then its agents, as many as the belt can seat.
  const [h, b] = isNeeded ? at(WAVE, Math.floor(tick / 2)) : at(WORK, Math.floor(tick / 2) + place)
  const boss: Style = isNeeded ? hot : { color: HUE.calm, bold: true }
  c.put(5, 1, h, boss)
  c.put(5, 2, b, boss)
  const seats = Math.max(0, Math.floor((end - 12) / STATION))
  const seated = crew.length > seats ? crew.slice(0, Math.max(0, seats - 1)) : crew
  seated.forEach((a, i) => {
    const x = 12 + i * STATION
    const style: Style = { color: tierOf(a.model).color, bold: true }
    if (now - a.seenAt > DOZE_MS) {
      c.put(x, 1, tick % 8 < 4 ? '    z' : '   Z ', FAINT)
      c.put(x, 2, ' o/\\_', style)
      return
    }
    const [head, body] = at(WORK, Math.floor((tick + i * 3) / 2) + i)
    c.put(x, 1, head, style)
    c.put(x, 2, body, style)
  })
  if (crew.length > seated.length) c.put(12 + seated.length * STATION + 1, 2, `+${crew.length - seated.length}`, FAINT)

  const out: Line[] = [head, ...c.lines().slice(1)]
  if (isNeeded) {
    const words = wrap(r.ask ?? r.note ?? r.said, cols - 8, 4)
    const wide = Math.max(12, ...words.map(l => l.length))
    const edge: Style = { color: HUE.hot }
    out.push([seg('   '), seg(`╭──┴${'─'.repeat(wide - 1)}╮`, edge)])
    for (const l of words) out.push([seg('   '), seg('│ ', edge), seg(l.padEnd(wide), { bold: true }), seg(' │', edge)])
    out.push([seg('   '), seg(`╰${'─'.repeat(wide + 2)}╯`, edge)])
  } else if (r.note !== undefined && crew.length === 0) out.push([seg('     '), seg(cut(r.note, cols - 5), FAINT)])
  for (const a of crew.slice(0, crew.length > NAMED ? NAMED - 1 : NAMED)) {
    const t = tierOf(a.model)
    const quiet = now - a.seenAt > DOZE_MS ? `, quiet ${age(now - a.seenAt)}` : ''
    const right = `  ${t.name} · ${age(now - a.startedAt)}${quiet}`
    out.push([seg('     '), seg('o ', { color: t.color, bold: true }), seg(cut(a.name, Math.max(4, cols - 7 - right.length))), seg(right, FAINT)])
  }
  if (crew.length > NAMED) out.push([seg('     '), seg(`and ${crew.length - NAMED + 1} more agents`, FAINT)])
  out.push(gap)

  return out
}

// The works under the sky of the hour: a lit window per session at work.
const WORKS = 24
function works(rows: readonly Row[], now: number, cols: number, tick: number): Line[] {
  const v = verdict(rows, now)
  const busy = rows.filter(r => r.group === 'working').length
  const isWide = cols >= 60
  const c = new Canvas(cols, 7)
  const hour = new Date(now).getHours()
  const isNight = hour >= 20 || hour < 7
  if (isNight) {
    for (let i = 0; i < Math.floor(cols / 6); i++) {
      const isBright = (tick + i * 5) % 23 < 2
      c.put((i * 17 + 5) % cols, (i * 7) % 2, isBright ? '✦' : '·', isBright ? BOX : FAINT)
    }
    c.put(cols - 4, 0, '☾', BOX)
  } else c.put(cols - 4, 0, tick % 8 < 4 ? '☼' : '☀', BOX)
  if (busy > 0) {
    for (const [stack, from] of [[15, 0], [19, 5]] as const) {
      for (let k = 0; k < 4; k++) {
        const t = (tick / 2 + from + k * 4) % 16
        const x = stack + Math.floor(t * 0.9)
        c.put(x, t < 5 ? 1 : 0, t < 4 ? '°' : t < 9 ? 'o' : 'O', t < 10 ? { color: '#a3acb9' } : FAINT)
      }
    }
  }
  c.put(0, 2, '    ╱│  ╱│  ╱│ ┃┃  ┃┃', STEEL)
  c.put(0, 3, '  ╱  │╱  │╱  │ ┃┃  ┃┃', STEEL)
  c.put(0, 4, ' ┌───┴───┴───┴─┸┸──┸┸─┐', STEEL)
  c.put(0, 5, ' │                    │', STEEL)
  for (let i = 0; i < 6; i++) c.put(3 + i * 3, 5, '▆▆', i < busy ? { color: (tick + i * 5) % 31 === 0 ? '#8a6a1a' : HUE.warm } : { color: '#3a404a' })
  c.put(0, 6, '▔'.repeat(cols), STEEL)
  const color = queue(rows).length > 0 ? HUE.hot : HUE.calm
  const room = isWide ? cols - WORKS - 3 : cols
  const said: Line[] = [...wrap(v.lead, room, 1).map(l => [seg(l, { bold: true, color })]), ...(v.next === undefined ? [] : wrap(v.next, room, 2).map(l => [seg(l)]))]
  if (!isWide) return [...c.lines(), ...said, gap]
  said.forEach((l, i) => c.put(WORKS + 2, 3 + i, l[0]!.text.replaceAll(' ', '\u00a0'), { color: l[0]!.color, bold: l[0]!.bold }))

  return [...c.lines(), gap]
}

// Sessions at rest, two tents to a row where there is room.
function camp(rows: readonly Row[], now: number, cols: number, tick: number): Line[] {
  const across = cols >= 60 ? 2 : 1
  const wide = Math.floor((cols - (across - 1) * 2) / across)
  const tent = (r: Row, i: number): Line[] => {
    const isLit = (tick + i * 9) % 40 < 34
    return [
      [seg('   /\\ ', { bold: true }), seg(at(['   ', 'z  ', 'zZ ', ' Z '], Math.floor(tick / 3) + i), FAINT)],
      [seg('  /', { bold: true }), seg('··', isLit ? BOX : FAINT), seg('\\   ', { bold: true }), seg(cut(r.name, wide - 9), { press: r.attachId })],
      [seg(' /____\\  ', { bold: true }), seg(cut(`${r.folder} · ${waited(r, now)}`, wide - 9), FAINT)],
    ]
  }
  const out: Line[] = []
  for (let i = 0; i < rows.length; i += across) {
    const pair = rows.slice(i, i + across).map((r, k) => tent(r, i + k))
    for (let y = 0; y < 3; y++) out.push(pair.flatMap((t, k) => (k === 0 ? padded(t[y]!, wide) : [seg('  '), ...padded(t[y]!, wide)])))
    out.push(gap)
  }

  return out
}

// The limits sit right under the sky: they are what is looked at most.
function factory(rows: readonly Row[], now: number, cols: number, tick: number, middle: Line[], tasks: Line[]): Line[] {
  const all = ordered(rows)
  // An idle session whose agents still run has a line of its own.
  const isOn = (r: Row): boolean => r.group !== 'idle' || running(r).length > 0

  return [...works(rows, now, cols, tick), ...middle, gap, ...all.filter(isOn).flatMap((r, i) => line(r, now, cols, tick, i)), ...tasks, ...camp(all.filter(r => !isOn(r)), now, cols, tick)]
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

const STALE_MS = 30 * 60_000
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

// The job board: what is left to do, whoever left it.
const PINNED = 12
function board(v: DeskView, now: number, cols: number): Line[] {
  if (v.tasks === undefined) return [[seg('Tasks unknown: their folder could not be read.', { color: HUE.hot })], gap]
  const open = sorted(v.tasks)
  const broken = v.unreadableTasks ?? 0
  if (open.length === 0 && broken === 0) return []
  const mine = open.filter(t => t.who === 'owner').length
  const out: Line[] = [[seg('Open tasks', { bold: true }), seg(`  ${mine} for you, ${open.length - mine} for Claude`, FAINT)]]
  let who: string | undefined
  for (const t of open.slice(0, open.length > PINNED ? PINNED - 1 : PINNED)) {
    if (who !== undefined && who !== t.who) out.push([seg('┄'.repeat(cols), FAINT)])
    who = t.who
    const flag = flagOf(t, now)
    const tail = ` ${cut(t.project, 18)}${flag === undefined ? '' : ` · ${flag.text}`}`
    const [first = '', ...rest] = wrap(t.text, Math.max(12, cols - 4 - tail.length), 2)
    out.push([
      seg('□ ', { color: t.who === 'owner' ? HUE.warm : HUE.cold, bold: true, end: { id: t.id, as: 'done' } }),
      seg(first.padEnd(Math.max(0, cols - 4 - tail.length))),
      seg(tail, flag?.isLate === true ? { color: HUE.hot } : FAINT),
      seg(' ×', { dim: true, end: { id: t.id, as: 'dropped' } }),
    ])
    for (const l of rest) out.push([seg(`  ${l}`)])
  }
  if (open.length > PINNED) out.push([seg(`  and ${open.length - PINNED + 1} more`, FAINT)])
  if (broken > 0) out.push([seg(`  ${broken} task file${broken === 1 ? '' : 's'} unreadable: this list is incomplete`, { color: HUE.hot })])
  out.push(gap)

  return out
}

function portrait(n: number | undefined): Line[] {
  if (n === undefined) return [gap, [seg('Portrait unknown', { dim: true })]]
  if (n === 0) return []

  return [gap, [seg('□'.repeat(Math.min(n, 9)), { color: HUE.warm }), seg(` ${n} portrait proposition${n > 1 ? 's' : ''}`), seg('  /portrait', { dim: true })]]
}

export type DrawInput = { view: DeskView; look: Look; now: number; columns: number; tick: number }

export function deskLines({ view: v, look, now, columns, tick }: DrawInput): Line[] {
  const cols = Math.max(34, columns)
  if (v.readAt === undefined) return [[seg('Reading the sessions…', { dim: true })]]
  const race = limits(v, now, cols, tick)
  const tasks = board(v, now, cols)
  const out: Line[] = []
  if (v.agentsError === true) out.push([seg('Agents unknown: their files could not be listed.', { color: HUE.hot })], gap)
  if (v.sessions === undefined) out.push([seg(`Sessions unknown: ${v.sessionsError ?? 'no answer'}`, { color: HUE.hot })], gap, ...tasks, ...race)
  else if (look === 'factory') out.push(...factory(v.sessions, now, cols, tick, race, tasks))
  else out.push(...day(v.sessions, now, cols, tick), ...tasks, ...race)
  out.push(...portrait(v.propositions))

  return out.map(l => fit(l, cols))
}

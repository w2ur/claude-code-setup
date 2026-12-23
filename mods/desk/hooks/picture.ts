import { ALPHABET, PLATE, TENT } from './photo'
import type { Line, Seg, Style } from './lines'

// The photograph as terminal cells, with the camp on its plain and the limits
// on its ridges. A cell holds four points, two across and two down, in two
// colours: the picture itself keeps to half blocks, and the finer points serve
// the outline of the rock, the ropes and the tents.

export type Tent = {
  state: 'rest' | 'work' | 'wait' | 'unknown'
  // Its agents at work; undefined when they could not be read.
  lamps: number | undefined
  name?: string
  press?: string
}
export type Climb = {
  side: 'left' | 'right'
  used: number
  // Where the window ends at this pace; absent when the pace is unknown.
  camp?: number
  isTooFast: boolean
  isRising: boolean
}
export type Word = { row: number; text: string; style: Style; side: 'left' | 'right' }

export const INK = { pale: '#f3f2ef', soft: '#b4b2ad', gold: '#ecc68b', red: '#ff8a70', ground: '#0f0f0f' } as const
const GROUND = 15
const LEVELS = 10

const VALUE = new Map([...ALPHABET].map((c, i) => [c, i / 63]))
const decode = (rows: string): Float32Array => Float32Array.from(rows, c => VALUE.get(c) ?? 0)

// The mean of a map over a box, its edges held.
function mean(map: Float32Array, w: number, h: number, x0: number, x1: number, y0: number, y1: number): number {
  const a = Math.max(0, Math.min(w - 1, Math.floor(x0)))
  const b = Math.max(a + 1, Math.min(w, Math.ceil(x1 - 0.25)))
  const c = Math.max(0, Math.min(h - 1, Math.floor(y0)))
  const d = Math.max(c + 1, Math.min(h, Math.ceil(y1 - 0.25)))
  let sum = 0
  for (let y = c; y < d; y++) for (let x = a; x < b; x++) sum += map[y * w + x]!

  return sum / ((b - a) * (d - c))
}

// ---------------------------------------------------------------------------
// The frame: how the plate falls on the cells. One scale for the peak; the
// plain and the far sides of the plate, which are flat, stretch to the pane.
// ---------------------------------------------------------------------------

// The night: deep shadows, and flanks that catch the moon.
const shade = (v: number): number => 6 + 205 * v ** 1.45

export const rowsOf = (cols: number): number => Math.max(12, Math.min(18, Math.round(8 + cols / 10)))

// `floor` is where the picture ends and the plain dark ground of the names begins.
type Frame = { cols: number; rows: number; floor: number; across: (altitude: number, side: 'left' | 'right') => number; down: (altitude: number) => number; base: Float32Array; cells: (Cell | undefined)[] }
const CENTRE = 134.5
const INNER = 94

const frames = new Map<number, Frame>()
let plate: Float32Array | undefined

function frameOf(cols: number): Frame {
  const held = frames.get(cols)
  if (held !== undefined) return held
  plate ??= decode(PLATE.data)
  const rows = rowsOf(cols)
  const high = rows * 2
  const plain = cols < 60 ? 9 : 11
  const above = 1.5
  const floor = high - (cols < 60 ? 0 : 2)
  const foot = high - plain
  const step = (PLATE.foot - PLATE.summit) / (foot - above)
  const edge = (cols * step) / 2
  const reach = CENTRE - 1
  const outer = edge > reach ? (reach - INNER) / (edge - INNER) : 1
  const xOf = (d: number): number => CENTRE + (Math.abs(d) <= INNER ? d : Math.sign(d) * (INNER + (Math.abs(d) - INNER) * outer))
  const yOf = (y: number): number => (y <= foot ? PLATE.foot - (foot - y) * step : PLATE.foot + ((y - foot) / plain) * (PLATE.h - PLATE.foot))
  const base = new Float32Array(cols * 2 * high)
  for (let y = 0; y < high; y++) {
    // The plain goes dark towards the text under it.
    const fade = Math.max(0, Math.min(1, (floor - y) / (plain - 2)))
    // Beside the peak the sky is one tone per row of cells: it costs one run,
    // and the words written on it leave no mark around them.
    const sky = mean(plate, PLATE.w, PLATE.h, 0, 1, yOf(y), yOf(y + 1))
    const even = mean(plate, PLATE.w, PLATE.h, 0, 1, yOf(y - (y % 2)), yOf(y - (y % 2) + 2))
    for (let x = 0; x < cols; x++) {
      const at = (k: number): number => xOf((x + k - cols / 2) * step)
      const l = mean(plate, PLATE.w, PLATE.h, at(0), at(0.5), yOf(y), yOf(y + 1))
      const r = mean(plate, PLATE.w, PLATE.h, at(0.5), at(1), yOf(y), yOf(y + 1))
      // Half blocks, except where the outline of the rock crosses the cell.
      const isEdge = Math.abs(l - r) > 0.1
      const tone = (v: number): number => (y >= floor ? GROUND : Math.abs(v - sky) < 0.004 ? shade(even) : Math.round((GROUND + (shade(v) - GROUND) * fade) / LEVELS) * LEVELS)
      base[(y * cols + x) * 2] = tone(isEdge ? l : (l + r) / 2)
      base[(y * cols + x) * 2 + 1] = tone(isEdge ? r : (l + r) / 2)
    }
  }
  const frame: Frame = {
    cols,
    rows,
    floor,
    base,
    cells: [],
    down: a => foot - (a / 100) * (foot - above),
    across: (a, side) => {
      const line = PLATE[side]
      const i = Math.max(0, Math.min(60, (a / 100) * 60))
      const k = Math.min(59, Math.floor(i))
      const x = line[k]! + (line[k + 1]! - line[k]!) * (i - k)

      return cols / 2 + (x - CENTRE) / step
    },
  }
  if (frames.size > 6) frames.clear()
  frames.set(cols, frame)

  return frame
}

// How many cells the sky leaves free beside the peak on that row.
export function roomIn(cols: number, row: number, side: 'left' | 'right'): number {
  const f = frameOf(cols)
  let edge = f.cols / 2
  for (let a = 0; a <= 100; a += 2) if (f.down(a) >= row * 2 && f.down(a) < row * 2 + 2) edge = Math.min(edge, side === 'left' ? f.across(a, side) : cols - f.across(a, side))
  if (row * 2 + 2 > f.down(0)) return 0

  return Math.floor(edge) - 2
}

// ---------------------------------------------------------------------------
// The points
// ---------------------------------------------------------------------------

type Rgb = readonly [number, number, number]
const SHADE: Rgb = [GROUND, GROUND, GROUND]
const BLUR: Rgb = [104, 104, 104]

class Points {
  readonly w: number
  readonly h: number
  readonly r: Float32Array
  readonly g: Float32Array
  readonly b: Float32Array
  // The cells something was drawn on; the others are the photograph's own.
  readonly touched = new Set<number>()
  constructor(readonly frame: Frame) {
    this.w = frame.cols * 2
    this.h = frame.rows * 2
    this.r = frame.base.slice()
    this.g = frame.base.slice()
    this.b = frame.base.slice()
  }
  set(x: number, y: number, c: Rgb, k = 1): void {
    if (k <= 0 || x < 0 || y < 0 || x >= this.w || y >= this.h) return
    this.touched.add((y >> 1) * this.frame.cols + (x >> 1))
    const i = y * this.w + x
    this.r[i] = this.r[i]! * (1 - k) + c[0] * k
    this.g[i] = this.g[i]! * (1 - k) + c[1] * k
    this.b[i] = this.b[i]! * (1 - k) + c[2] * k
  }
  // Lamplight on whatever is there: amber where it is faint, gold where it is
  // full, nearly white only at the flame.
  light(x: number, y: number, k: number): void {
    if (k <= 0.03 || y >= this.frame.floor) return
    const t = Math.min(1, k * Math.min(1, (this.frame.floor + (this.frame.floor === this.h ? 3 : 0) - y) / 4))
    this.set(x, y, [150 + 100 * t, 98 + 122 * t, 44 + 122 * t], Math.min(1, t * 1.25))
  }
}

// The ropes are finer than the points: braille dots, two across and four down
// in each cell, over the colour that fills most of it.
type Mark = { ch: string; color: string; bold?: boolean }
const DOTS = [
  [1, 2, 4, 64],
  [8, 16, 32, 128],
] as const

function rope(marks: Map<number, Mark>, f: Frame, c: Climb): void {
  const out = c.side === 'left' ? -0.3 : 0.3
  const spot = (a: number): [number, number] => [(f.across(a, c.side) + out) * 2, f.down(a) * 2]
  const used = Math.max(0, Math.min(100, c.used))
  const end = c.isTooFast ? 100 : Math.max(used, Math.min(100, c.camp ?? used))
  const cell = (a: number): number => {
    const [x, y] = spot(a)

    return Math.floor(y / 4) * f.cols + Math.floor(x / 2)
  }
  const dots = new Map<number, number>()
  let walked = 0
  let [lx, ly] = [NaN, NaN]
  for (let a = 0; a <= end; a += 0.125) {
    const [x, y] = spot(a).map(Math.floor) as [number, number]
    if (x === lx && y === ly) continue
    walked += 1
    ;[lx, ly] = [x, y]
    if (a > used && walked % 4 > 1) continue
    const at = cell(a)
    dots.set(at, (dots.get(at) ?? 0) | DOTS[(x & 1) as 0 | 1][(y & 3) as 0 | 1 | 2 | 3])
    marks.set(at, { ch: String.fromCharCode(0x2800 + dots.get(at)!), color: a <= used ? INK.pale : c.isTooFast ? INK.red : INK.soft })
  }
  // The camp it would stop at, then where it stands. Both are letters every
  // font draws one cell wide: Iosevka's filled circle and triangle take two.
  if (!c.isTooFast && end > used + 3) marks.set(cell(end), { ch: 'Λ', color: INK.pale, bold: true })
  marks.set(cell(used), { ch: '•', color: c.isRising ? INK.gold : '#ffffff', bold: true })
}

// The photographed tent at one width, reduced once: for each point, how much it
// hides the ground, its grey, the two lights, and the shade around the cloth.
type Sprite = { points: { x: number; y: number; cover: number; grey: number; work: number; wait: number; shade: number }[] }
let cloth: undefined | { alpha: Float32Array; grey: Float32Array; work: Float32Array; wait: Float32Array }
const sprites = new Map<string, Sprite>()

function spriteOf(width: number, isTurned: boolean, isBlurred: boolean): Sprite {
  const key = `${width}${isTurned}${isBlurred}`
  const held = sprites.get(key)
  if (held !== undefined) return held
  const t = TENT
  cloth ??= { alpha: decode(t.alpha), grey: decode(t.grey), work: decode(t.work), wait: decode(t.wait) }
  const scale = (t.w * t.inner) / width // tent points per picture point
  const pad = isBlurred ? scale * 0.8 : 0
  const left = -(t.w / scale) / 2
  const top = -(t.h * t.foot) / scale
  const points: Sprite['points'] = []
  for (let y = Math.floor(top) - 1; y < top + t.h / scale; y++) {
    for (let x = Math.floor(left * 2); x < -left * 2; x++) {
      const across = (x / 2 - left) * scale
      const x0 = isTurned ? t.w - across - scale / 2 : across
      const y0 = (y - top) * scale
      const over = (m: Float32Array): number => mean(m, t.w, t.h, x0 - pad, x0 + scale / 2 + pad, y0 - pad, y0 + scale + pad)
      const away = Math.hypot(x / 2 / (width * 0.75), (y + width * 0.25) / (width * 0.5))
      points.push({ x, y, cover: y0 < -scale / 2 ? 0 : over(cloth.alpha), grey: over(cloth.grey), work: over(cloth.work) ** 1.15, wait: over(cloth.wait) ** 1.15, shade: 0.6 * Math.max(0, Math.min(1, 1.6 - away * 1.2)) })
    }
  }
  const made = { points }
  if (sprites.size > 40) sprites.clear()
  sprites.set(key, made)

  return made
}

// One tent, its foot at y; every other one is seen from the other side.
function pitch(p: Points, marks: Map<number, Mark>, tent: Tent, isTurned: boolean, x: number, y: number, width: number, breath: number): void {
  const isBlurred = tent.state === 'unknown'
  const [ox, oy] = [Math.round(x * 2), Math.round(y)]
  const isLit = tent.state === 'wait' || tent.state === 'work'
  const gain = tent.state === 'wait' ? 1.2 : 0.8 + 0.35 * breath
  // A working tent's cloth is warm all over, not only at the lamp.
  const warm = tent.state === 'work' ? 0.55 + 0.2 * breath : 0
  const dim = isLit ? 0.6 + 0.35 * warm : 0.7
  for (const s of spriteOf(width, isTurned, isBlurred).points) {
    const [px, py] = [ox + s.x, oy + s.y]
    if (px < 0 || px >= p.w || py < 0 || py >= p.frame.floor) continue
    const isCloth = !isBlurred && s.cover > 0.45
    if (isCloth) {
      // What is behind the cloth, rope or lamp, is hidden by it.
      marks.delete((py >> 1) * p.frame.cols + (px >> 1))
      const g = 24 + Math.max(0, s.grey - 0.12) * 260 * dim
      p.set(px, py, [g * (1 + 0.25 * warm), g * (1 - 0.1 * warm), g * (1 - 0.5 * warm)])
    } else {
      p.set(px, py, SHADE, s.shade)
      if (isBlurred) p.set(px, py, BLUR, s.cover * 0.7)
    }
    if (isLit) p.light(px, py, (tent.state === 'wait' ? s.wait : s.work) * gain * (isCloth ? 1 : 0.4))
  }
}

function lamps(p: Points, marks: Map<number, Mark>, n: number, x: number, y: number, width: number, room: number): void {
  for (let i = 0; i < n; i++) {
    const side = i % 2 === 0 ? 1 : -1
    const away = width / 2 + 1 + Math.floor(i / 2) * 2
    if (away > room / 2) return
    const cx = Math.floor(x + side * away)
    const cy = Math.floor((y - 2) / 2)
    if (cx < 0 || cx >= p.frame.cols) continue
    for (let py = cy * 2 - 1; py < cy * 2 + 3; py++) for (let px = cx * 2 - 1; px < cx * 2 + 3; px++) p.light(px, py, py >= cy * 2 && py < cy * 2 + 2 && px >= cx * 2 && px < cx * 2 + 2 ? 0.24 : 0.1)
    marks.set(cy * p.frame.cols + cx, { ch: '•', color: INK.gold })
  }
}

// ---------------------------------------------------------------------------
// The cells
// ---------------------------------------------------------------------------

// Which of the four points the glyph paints: top left 1, top right 2, bottom
// left 4, bottom right 8. The other seven are these with the colours swapped.
const GLYPH = ' ▘▝▀▖▌▞▛▗▚▐▜▄▙▟█'
const hexes = new Map<number, string>()
const hex = (c: number): string => {
  let h = hexes.get(c)
  if (h === undefined) hexes.set(c, (h = `#${c.toString(16).padStart(6, '0')}`))

  return h
}
const level = (v: number): number => Math.max(0, Math.min(255, Math.round(v / 3) * 3))

type Cell = { mask: number; fore: number; back: number }

// The split of four values that leaves the least out, chosen on their light
// alone; half blocks unless another does clearly better.
function splitOf(a: number, b: number, c: number, d: number): number {
  const all = a + b + c + d
  const miss = (one: number, n: number): number => -(one * one) / n - ((all - one) * (all - one)) / (4 - n)
  const half = miss(a + b, 2)
  if (half + a * a + b * b + c * c + d * d < 80) return 3
  let best = 3
  let least = half - 20
  const tryOne = (mask: number, one: number, n: number): void => {
    const m = miss(one, n)
    if (m < least) [best, least] = [mask, m]
  }
  tryOne(5, a + c, 2)
  tryOne(6, b + c, 2)
  tryOne(1, a, 1)
  tryOne(2, b, 1)
  tryOne(4, c, 1)
  tryOne(8, d, 1)

  return best
}

function cellAt(p: Points, x: number, y: number): Cell {
  const { r, g, b } = p
  const i = y * 2 * p.w + x * 2
  const j = i + p.w
  const mask = splitOf(g[i]!, g[i + 1]!, g[j]!, g[j + 1]!)
  let [fr, fg, fb, n, br, bg, bb] = [0, 0, 0, 0, 0, 0, 0]
  for (let k = 0; k < 4; k++) {
    const at = (k < 2 ? i : j) + (k & 1)
    if ((mask & (1 << k)) !== 0) {
      fr += r[at]!
      fg += g[at]!
      fb += b[at]!
      n += 1
    } else {
      br += r[at]!
      bg += g[at]!
      bb += b[at]!
    }
  }
  const m = 4 - n
  const fore = (level(fr / n) << 16) | (level(fg / n) << 8) | level(fb / n)
  const back = (level(br / m) << 16) | (level(bg / m) << 8) | level(bb / m)

  return fore === back ? { mask: 0, fore, back } : { mask, fore, back }
}

export type PictureInput = { cols: number; tents: readonly Tent[]; climbs: readonly Climb[]; words: readonly Word[]; breath: number }

// Where each tent stands: one row of the plain, two when it is crowded.
export function places(cols: number, n: number): { x: number; row: number; width: number; room: number }[] {
  const across = Math.max(1, Math.floor(cols / 7))
  const front = n <= across ? n : Math.ceil(Math.min(n, across * 2) / 2)
  const back = Math.min(n, across * 2) - front
  const line = (k: number, row: number, shift: number) =>
    Array.from({ length: k }, (_, i) => {
      const room = cols / (k + shift)
      const near = row === 0 && (n < 3 || n > across || i % 2 === 0)

      return { x: room * (i + 0.5 + shift / 2), row: row === 1 ? 2 : near ? 0 : 1, width: Math.round(Math.max(4, Math.min(cols < 60 ? 9 : 12, room * (cols < 60 ? 0.85 : 0.66)) * (near ? 1 : 0.8)) * 2) / 2, room }
    })

  return [...line(front, 0, 0), ...(back > 0 ? line(back, 1, 0.5) : [])]
}

// The scenes drawn lately: a breath goes through the same few, over and over.
const drawn = new Map<string, Line[]>()
const KEPT = 16

export function picture(input: PictureInput): Line[] {
  const key = JSON.stringify(input)
  const held = drawn.get(key)
  if (held !== undefined) return held
  const { cols, tents, climbs, words, breath } = input
  const f = frameOf(cols)
  const p = new Points(f)
  const marks = new Map<number, Mark>()
  for (const c of climbs) rope(marks, f, c)
  const spots = places(cols, tents.length)
  const hasNames = spots.length === tents.length && spots.every(s => s.row < 2 && s.room >= 13)
  const ground = f.floor - 1
  const texts: { x: number; row: number; text: string; style: Style }[] = []
  const placed = tents.slice(0, spots.length).map((t, i) => ({ t, i, s: spots[i]!, y: ground - spots[i]!.row * (spots[i]!.row === 2 ? 1.5 : 1) }))
  for (const { t, i, s, y } of [...placed].sort((a, b) => b.s.row - a.s.row)) {
    pitch(p, marks, t, i % 2 === 1, s.x, y, s.width, breath)
    lamps(p, marks, t.lamps ?? 0, s.x, y, s.width, s.room)
    const middle = Math.floor(s.x)
    if (t.state === 'unknown') texts.push({ x: middle, row: Math.floor((y - s.width * 0.35) / 2), text: '?', style: { color: INK.pale, bold: true } })
    if (t.lamps === undefined) texts.push({ x: Math.min(cols - 2, Math.ceil(s.x + s.width / 2 + 1)), row: Math.floor((y - 2) / 2), text: '?', style: { color: INK.soft } })
    if (hasNames && t.name !== undefined) {
      const room = Math.floor(s.room) - 2
      const text = t.name.length <= room ? t.name : `${t.name.slice(0, room - 1).trimEnd()}…`
      texts.push({ x: Math.round(s.x - text.length / 2), row: f.rows - 1, text, style: { color: t.state === 'wait' ? INK.gold : t.state === 'work' ? INK.pale : INK.soft, press: t.press } })
    }
  }
  if (tents.length > spots.length) {
    const text = `+${tents.length - spots.length}`
    texts.push({ x: cols - text.length - 1, row: f.rows - 1, text, style: { color: INK.pale } })
  }
  for (const w of words) texts.push({ x: w.side === 'left' ? 2 : cols - 2 - w.text.length, row: w.row, text: w.text, style: w.style })

  const lines: Line[] = []
  for (let y = 0; y < f.rows; y++) {
    const over = new Map<number, { ch: string; style: Style }>()
    for (let x = 0; x < cols; x++) {
      const m = marks.get(y * cols + x)
      if (m !== undefined) over.set(x, { ch: m.ch, style: { color: m.color, ...(m.bold === true && { bold: true }) } })
    }
    for (const t of texts) if (t.row === y) [...t.text].forEach((ch, i) => over.set(t.x + i, { ch, style: t.style }))
    lines.push(row(p, y, cols, over))
  }
  if (drawn.size >= KEPT) drawn.delete(drawn.keys().next().value!)
  drawn.set(key, lines)

  return lines
}

// One row of cells as the fewest runs: a plain cell takes either colour of the
// run it follows, and a split one may be drawn with its colours swapped.
function row(p: Points, y: number, cols: number, over: ReadonlyMap<number, { ch: string; style: Style }>): Line {
  const out: Seg[] = []
  let [fore, back]: [number | undefined, number | undefined] = [undefined, undefined]
  let style: Style | undefined
  for (let x = 0; x < cols; x++) {
    const at = y * cols + x
    const c = p.touched.has(at) ? cellAt(p, x, y) : (p.frame.cells[at] ??= cellAt(p, x, y))
    const prev = out.at(-1)
    const word = over.get(x)
    if (word !== undefined) {
      const bg = under(c)
      if (prev !== undefined && style === word.style) prev.text += word.ch
      else out.push({ ...word.style, text: word.ch, bg: hex(bg) })
      style = word.style
      ;[fore, back] = [undefined, undefined]
      continue
    }
    style = undefined
    if (c.mask === 0) {
      if (prev !== undefined && back === c.back) prev.text += ' '
      else if (prev !== undefined && fore === c.back) prev.text += '█'
      else {
        out.push({ text: ' ', bg: hex(c.back) })
        ;[fore, back] = [undefined, c.back]
      }
    } else if (prev !== undefined && back === c.back && (fore === undefined || fore === c.fore)) {
      prev.text += GLYPH[c.mask]!
      if (fore === undefined) prev.color = hex((fore = c.fore))
    } else if (prev !== undefined && back === c.fore && (fore === undefined || fore === c.back)) {
      prev.text += GLYPH[15 - c.mask]!
      if (fore === undefined) prev.color = hex((fore = c.back))
    } else {
      out.push({ text: GLYPH[c.mask]!, color: hex(c.fore), bg: hex(c.back) })
      ;[fore, back] = [c.fore, c.back]
    }
  }

  return out
}

// The colour that fills most of a cell, for what is written on it.
const under = (c: Cell): number => ([1, 2, 4, 8].filter(k => (c.mask & k) !== 0).length > 2 ? c.fore : c.back)

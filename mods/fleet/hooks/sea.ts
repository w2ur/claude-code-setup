// The fleet: every subagent of this session is a boat on a lake at night, under
// the ridge of the camp. A picture first: no token, model or cost is written.
// Pure: boats in, coloured cells out. A cell holds four points, two across and
// two down, in two colours; `x` counts cells and `y` half cells.

import type { Action, Boat, Rig, State } from '../types'

// The cells a boat takes, for the pointer: a little more than its hull and masts.
export function hitOf(b: Boat, at: Place, cols: number): { left: number; top: number; width: number; height: number } {
  const half = Math.ceil(halfOf(b.rig) * at.scale) + 1
  const tall = b.state === 'lost' ? 4 : Math.max(...RIGS[b.rig].masts.map(m => m.tall)) * at.scale
  const left = Math.max(0, Math.floor(at.x) - half)
  const top = Math.max(0, Math.floor((at.y - tall - 1) / 2))

  return { left, top, width: Math.min(cols, Math.floor(at.x) + half + 2) - left, height: Math.min(rowsOf(cols), Math.ceil((at.y + 1) / 2)) - top }
}

export type Seg = { text: string; color?: string; bg?: string; dim?: boolean; bold?: boolean }
export type Line = Seg[]
type Rgb = readonly [number, number, number]

// Cloth dyes, apart enough to tell two boats from one another in the list.
export const SAILS: readonly Rgb[] = [
  [236, 198, 139],
  [196, 88, 62],
  [118, 168, 188],
  [226, 222, 208],
  [142, 160, 96],
  [206, 134, 150],
  [214, 150, 58],
  [150, 134, 190],
]
export const MOST = 9
const SKY_TOP: Rgb = [9, 13, 24]
const SKY_LOW: Rgb = [48, 60, 78]
const WATER_FAR: Rgb = [38, 52, 68]
const WATER_NEAR: Rgb = [8, 14, 24]
const ROCK: Rgb = [20, 24, 33]
const SNOW: Rgb = [120, 130, 144]
const MOON: Rgb = [238, 232, 214]
const FLAME: Rgb = [255, 214, 140]
const RED: Rgb = [224, 89, 47]

const mix = (a: Rgb, b: Rgb, k: number): Rgb => {
  const t = Math.max(0, Math.min(1, k))

  return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
}
export const hex = (c: Rgb): string => `#${c.map(v => Math.max(0, Math.min(255, Math.round(v / 4) * 4)).toString(16).padStart(2, '0')).join('').replace(/100/g, 'ff')}`
// The same number for the same place, always: stars and glints do not jump.
const noise = (x: number, y: number): number => {
  const s = Math.sin(x * 127.1 + y * 311.7) * 43758.5453

  return s - Math.floor(s)
}

export const rowsOf = (cols: number): number => Math.max(12, Math.min(20, Math.round(cols / 4)))

// The height of the ridge above the water, in points: three peaks of fixed shape.
function ridge(u: number, high: number): number {
  const peak = (at: number, wide: number, tall: number): number => Math.max(0, 1 - Math.abs(u - at) / wide) ** 1.25 * tall
  const rough = 0.03 * Math.sin(u * 37) + 0.02 * Math.sin(u * 83 + 1)

  return Math.max(0.1, Math.max(peak(0.3, 0.3, 0.92), peak(0.52, 0.22, 0.6), peak(0.86, 0.34, 0.72), peak(0.02, 0.2, 0.5)) + rough) * high
}

export type Place = { x: number; y: number; scale: number }

// Near and far by turns, so that a neighbour's lamp, crane or kite has room.
const DEPTHS = [0.55, 0.05, 0.95, 0.3, 0.8, 0.15, 1, 0.42, 0.68] as const
const DRIFT_MS = 10 * 60_000

// Every boat that is out keeps a stretch of the lake to itself, in the order
// they left, and drifts a little within it; the others are moored on the right.
export function placesOf(boats: readonly Boat[], now: number, cols: number): Place[] {
  const high = rowsOf(cols) * 2
  const shore = Math.round(high * 0.46)
  const isIn = (b: Boat): boolean => b.state === 'home'
  const docked = boats.filter(isIn).length
  const n = Math.max(1, boats.length - docked)
  const quay = docked === 0 ? 0 : Math.min(cols * 0.22, 7 + docked * 4)
  const wide = (cols - quay) / n
  let [out, home] = [0, 0]

  return boats.map((b): Place => {
    if (isIn(b)) {
      const k = home++

      return { x: cols - quay + 3 + ((k * 4) % Math.max(1, quay - 6)), y: shore + 4 + (k % 4) * 3, scale: 0.5 }
    }
    const k = out++
    const near = n === 1 ? 0.7 : DEPTHS[k % DEPTHS.length]!
    // A hull may use its stretch and half of the next one, at another depth.
    const scale = Math.max(0.5, Math.min(0.72 + 0.5 * near, (wide * 1.5) / (2 * halfOf(b.rig) + 3)))
    const half = halfOf(b.rig) * scale + 1
    const drift = (Math.min(1, Math.max(0, now - b.startedAt) / DRIFT_MS) - 0.5) * wide * 0.25
    const x = wide * (k + (n === 1 ? 0.4 : 0.45)) + drift

    return { x: Math.min(cols - quay - half, Math.max(half, x)), y: shore + 5 + near * (high - shore - 8), scale }
  })
}

export function sea(boats: readonly Boat[], now: number, cols: number, tick: number): Line[] {
  const rows = rowsOf(cols)
  const high = rows * 2
  const shore = Math.round(high * 0.46)
  const px: Rgb[] = Array.from({ length: cols * 2 * high }, () => SKY_TOP)
  const get = (x: number, y: number): Rgb => px[y * cols * 2 + x]!
  const put = (x: number, y: number, c: Rgb, k = 1): void => {
    const [i, j] = [Math.round(x * 2), Math.round(y)]
    if (i < 0 || j < 0 || i >= cols * 2 || j >= high) return
    px[j * cols * 2 + i] = mix(get(i, j), c, k)
  }
  const t = tick / 3

  const [mx, my, mr] = [Math.round(cols * 0.7), Math.round(shore * 0.3), Math.max(1.8, cols / 32)]
  for (let y = 0; y < shore; y++) {
    for (let x = 0; x < cols; x += 0.5) {
      let c = mix(SKY_TOP, SKY_LOW, (y / shore) ** 1.6)
      if (x % 1 === 0 && noise(x, y) > 0.985 && y < shore * 0.7) c = mix(c, MOON, 0.25 + 0.3 * noise(y, x))
      const away = Math.hypot(x - mx, y - my)
      c = mix(c, MOON, away <= mr ? 0.95 : 0.28 * Math.exp(-(away - mr) / 3.2))
      const top = shore - ridge(x / cols, shore * 0.82)
      if (y >= top) {
        const slope = ridge((x + 1) / cols, 1) - ridge((x - 1) / cols, 1)
        const isCap = shore - y > shore * 0.36 && y - top < 3 + 1.6 * Math.sin(x * 1.7)
        c = mix(ROCK, SNOW, isCap ? (slope < 0 ? 0.7 : 0.3) : slope < 0 ? 0.12 : 0.03)
      }
      put(x, y, c)
    }
  }
  for (let y = shore; y < high; y++) {
    const near = (y - shore) / (high - shore)
    for (let x = 0; x < cols; x += 0.5) {
      const swell = Math.sin(x * (0.55 - 0.25 * near) + y * 2.1 + t * 0.9) * Math.sin(y * 1.3 - t * 0.5)
      let c = mix(WATER_FAR, WATER_NEAR, near ** 0.7)
      c = mix(c, SNOW, swell > 0.72 ? 0.13 : 0)
      const wide = mr * (0.7 + near * 1.6)
      const glint = Math.abs(x - mx + Math.sin(y * 1.7 + t) * 1.2) / wide
      if (glint < 1 && noise(Math.floor(x) + Math.floor(t * 0.7), y) > 0.3 + glint * 0.55) c = mix(c, MOON, 0.55 * (1 - glint * 0.7))
      put(x, y, c)
    }
  }

  const spots = placesOf(boats, now, cols)
  // The far ones first: a near boat hides them, never the reverse.
  const order = boats.map((_, i) => i).sort((a, b) => spots[a]!.y - spots[b]!.y)
  for (const i of order) drawBoat(put, boats[i]!, spots[i]!, SAILS[i % SAILS.length]!, t + i * 1.9, high)

  const out: Line[] = []
  for (let r = 0; r < rows; r++) {
    const line: Line = []
    for (let x = 0; x < cols; x++) {
      const c = cellOf(get(x * 2, r * 2), get(x * 2 + 1, r * 2), get(x * 2, r * 2 + 1), get(x * 2 + 1, r * 2 + 1))
      const last = line.at(-1)
      if (last !== undefined && last.bg === c.bg && (c.color === last.color || c.text === ' ')) last.text += c.text
      else line.push(c)
    }
    out.push(line)
  }

  return out
}

// Which points each glyph paints: top left 1, top right 2, bottom left 4,
// bottom right 8. The other seven splits are these with the colours swapped.
const GLYPHS: readonly (readonly [number, string])[] = [[3, '▀'], [5, '▌'], [6, '▞'], [1, '▘'], [2, '▝'], [4, '▖'], [8, '▗']]

// Four points as the two colours that leave the least out.
function cellOf(...four: [Rgb, Rgb, Rgb, Rgb]): Seg {
  let best: { miss: number; ch: string; a: Rgb; b: Rgb } | undefined
  for (const [mask, ch] of GLYPHS) {
    const mean = (isIn: boolean): Rgb => {
      const some = four.filter((_, i) => ((mask >> i) & 1) === (isIn ? 1 : 0))

      return [0, 1, 2].map(k => some.reduce((n, c) => n + c[k as 0 | 1 | 2], 0) / some.length) as unknown as Rgb
    }
    const [a, b] = [mean(true), mean(false)]
    const miss = four.reduce((n, c, i) => n + [0, 1, 2].reduce((m, k) => m + (c[k as 0]! - (((mask >> i) & 1) === 1 ? a : b)[k as 0]!) ** 2, 0), 0)
    if (best === undefined || miss < best.miss - 40) best = { miss, ch, a, b }
    if (miss < 60) break
  }
  const [color, bg] = [hex(best!.a), hex(best!.b)]

  return color === bg ? { text: ' ', color, bg } : { text: best!.ch, color, bg }
}

type Put = (x: number, y: number, c: Rgb, k?: number) => void

// The rigs, in points at full scale: half the hull, and each mast's place
// (ahead of the middle is positive), height and sails.
type Mast = { at: number; tall: number; aft: number; fore: number }
const RIGS: Record<Rig, { long: number; isSquare?: true; masts: readonly Mast[] }> = {
  haiku: { long: 3, masts: [{ at: 0.5, tall: 6.5, aft: 3.2, fore: 0 }] },
  sonnet: { long: 4.6, masts: [{ at: 0.5, tall: 10, aft: 4.4, fore: 3.8 }] },
  opus: { long: 7.4, masts: [{ at: -3.6, tall: 8.6, aft: 3.4, fore: 0 }, { at: 1.8, tall: 11.5, aft: 4.4, fore: 5 }] },
  fable: { long: 10, isSquare: true, masts: [{ at: -6, tall: 10, aft: 2, fore: 2 }, { at: 0, tall: 13.5, aft: 2.6, fore: 2.6 }, { at: 5.8, tall: 11, aft: 2.2, fore: 2.2 }] },
}
export const halfOf = (r: Rig): number => RIGS[r].long
const WOOD: Rgb = [104, 84, 66]
const HULL: Rgb = [58, 41, 32]
const CRATE: Rgb = [214, 164, 92]
const NIGHT: Rgb = [26, 28, 36]

// Foot at `y`. The hull and masts say the model; what goes on aboard says what
// the agent is doing. Sails: full on a command, slack in thought, furled at rest.
function drawBoat(put: Put, b: Boat, at: Place, dye: Rgb, t: number, high: number): void {
  const isOut = b.state === 'sailing' || b.state === 'waiting'
  const act: Action = b.state === 'waiting' ? 'wait' : b.state === 'sailing' ? b.action : 'wait'
  const s = at.scale
  const rig = RIGS[b.rig]
  const x0 = Math.round(at.x * 2) / 2
  const y0 = Math.round(at.y + (isOut ? Math.sin(t * 1.1) * 0.6 : 0))
  const long = rig.long * s
  const top = Math.max(...rig.masts.map(m => m.tall)) * s

  if (b.state === 'lost') {
    // Heeled over, half under, its mast on the water and a red lamp.
    for (let i = -long; i <= long; i += 0.5) put(x0 + i, y0 + (i > 0 ? 0 : 1), [70, 34, 26])
    for (let i = 0.5; i <= top * 0.7; i += 0.5) put(x0 + i, y0 - Math.round(i * 0.45), [120, 96, 84])
    for (let i = 0; i < 1; i += 0.5) put(x0 + top * 0.7 + i, y0 - Math.round(top * 0.32), RED)

    return
  }
  const isFurled = act === 'wait'
  const lit = b.state === 'home' ? 0 : { look: 0.72, make: 0.8, run: 1, web: 0.8, think: 0.5, wait: 0.25 }[act] + 0.05 * Math.sin(t * 2.3)
  const full = act === 'run' ? 1.22 : act === 'think' ? 0.72 : 1
  const cloth = (up: number, side: number, isFore: boolean): Rgb => mix(mix(mix(NIGHT, dye, 0.35 + 0.6 * lit), FLAME, lit * 0.4 * Math.max(0, 1 - up * 1.3) * (1 - side * 0.5)), NIGHT, isFore ? 0.28 : 0)

  // Astern, foam that parts and fades: long only when it runs.
  if (isOut && !isFurled && act !== 'think') {
    const far = (act === 'run' ? 15 : 6) * s
    for (let i = 0.5; i < far; i += 0.5) if (Math.sin(i * 1.4 + t * 3) > -0.3) put(x0 - long - i, y0 + (i > far * 0.45 ? 1 : 0), [200, 210, 220], (act === 'run' ? 0.75 : 0.35) * (1 - i / far))
  }

  for (const m of rig.masts) {
    const mx = x0 + Math.round(m.at * s * 2) / 2
    const tall = Math.max(4, Math.round(m.tall * s * (act === 'think' && !rig.isSquare ? 0.6 : 1)))
    const lean = (up: number): number => (act === 'run' ? up * 1.8 * s : 0)
    if (isFurled) {
      for (let j = 1; j <= tall * 0.85; j++) put(mx, y0 - 1 - j, WOOD)
      if (rig.isSquare) for (const h of [0.4, 0.75]) for (let i = -m.aft * s; i <= m.fore * s; i += 0.5) put(mx + i, y0 - 1 - Math.round(tall * h), mix(NIGHT, dye, 0.55))
      else for (let i = 0.5; i <= m.aft * s; i += 0.5) put(mx - i, y0 - 3, mix(NIGHT, dye, 0.6))
      continue
    }
    if (act === 'think') for (let j = 1; j <= m.tall * s; j++) put(mx, y0 - 1 - j, WOOD)
    for (let j = 1; j <= tall; j++) {
      const up = j / tall
      if (rig.isSquare) {
        // Two square sails a mast, a gap between them, bellied ahead.
        const k = up < 0.52 ? up / 0.52 : (up - 0.52) / 0.42
        if (up > 0.08 && up < 0.94 && k > 0.12) {
          const wide = (up < 0.52 ? 1 : 0.72) * m.aft * s * (0.8 + 0.2 * full)
          const belly = Math.sin(Math.min(1, k) * Math.PI) * full * 1.1
          for (let i = -wide; i <= wide + belly; i += 0.5) put(mx + i + lean(up), y0 - 1 - j, cloth(up, Math.abs(i) / (wide + 1), i > wide * 0.5))
        } else put(mx, y0 - 1 - j, WOOD)
        continue
      }
      const main = (1 - up) ** (act === 'run' ? 0.6 : 0.85) * m.aft * s * full
      const jib = m.fore === 0 ? 0 : Math.max(0, 1 - up * 1.2) ** (act === 'run' ? 0.65 : 1) * m.fore * s * full
      for (let i = 0.5; i <= main; i += 0.5) put(mx - i + lean(up), y0 - 1 - j, cloth(up, i / (m.aft * s), false))
      for (let i = 0.5; i <= jib; i += 0.5) put(mx + i + lean(up), y0 - 1 - j, cloth(up, i / (m.fore * s), true))
      put(mx + lean(up), y0 - 1 - j, up > 0.9 ? WOOD : mix(cloth(up, 0, false), [40, 30, 26], 0.55))
    }
  }
  for (let i = -long; i <= long + 1; i += 0.5) put(x0 + i, y0 - 1, mix(HULL, FLAME, 0.08 + lit * 0.3))
  if (rig.isSquare) for (let i = -long; i <= -long + 3 * s; i += 0.5) put(x0 + i, y0 - 2, mix(HULL, FLAME, 0.1 + lit * 0.25))
  for (let i = -long + 1; i <= long - 0.5; i += 0.5) put(x0 + i, y0, HULL)

  // The lamp under the boat: broken strokes that sway with the water.
  if (isOut) {
    for (let j = 1; j <= top * 0.7 && y0 + j < high; j++) {
      const wide = Math.max(0, long * 0.8 * (1 - j / top) - 0.5)
      const sway = Math.sin(j * 1.5 - t * 1.6) * 1.1
      if ((j + Math.floor(t)) % 3 !== 0) for (let i = -wide; i <= wide; i += 0.5) put(x0 + i + sway, y0 + j, mix(dye, FLAME, 0.35), (0.08 + 0.34 * lit) * (1 - j / top))
    }
  }
  if (!isOut) return
  const bow = x0 + long + 1

  if (act === 'look') {
    // A lamp at the bow sweeps the water before it.
    const down = 0.24 + 0.2 * Math.sin(t * 0.8)
    const far = 13 * Math.max(0.85, s)
    for (let i = 0.5; i <= far; i += 0.5) {
      const mid = -3 + i * down
      const half = 0.3 + i * 0.17
      for (let j = Math.ceil(mid - half); j <= mid + half; j++) put(bow + i, y0 + j, FLAME, 0.85 * (1 - i / far) ** 0.6 * (1 - 0.5 * Math.abs(j - mid) / (half + 0.5)))
    }
    for (let i = -0.5; i <= 0.5; i += 0.5) put(bow + i, y0 - 3, [255, 244, 214])
    put(bow, y0 - 2, WOOD)
  } else if (act === 'make') {
    // A boom over the bow lowers crates onto a barge that fills up.
    const step = (t * 0.35) % 4
    const [arm, height] = [5.5, Math.round(8 * Math.max(0.85, s))]
    for (let i = 0; i <= arm; i += 0.5) for (const w of [0, 1]) put(bow - 1.5 + i, y0 - 2 - Math.round((i / arm) * height) + w, [176, 140, 98])
    const hx = bow - 1.5 + arm
    const drop = 1 + Math.round((step % 1) * (height - 3))
    for (let j = 1; j <= drop; j++) put(hx, y0 - 2 - height + j, [196, 200, 206], 0.9)
    for (let i = -1; i <= 1; i += 0.5) for (let j = 0; j < 2; j++) put(hx + i, y0 - 1 - height + drop + j, CRATE)
    for (let i = -3; i <= 3; i += 0.5) put(hx + i, y0 + 1, mix(HULL, FLAME, 0.3))
    for (let k = 0; k < Math.floor(step); k++) for (let i = 0; i < 1.5; i += 0.5) put(hx - 2.5 + k * 2 + i, y0, CRATE)
  } else if (act === 'run') {
    // A great round sail pulls it along, striped, over a bow wave.
    const [rx, ry] = [3.4 * Math.max(0.8, s) + 0.3 * Math.sin(t * 2), Math.max(3, top * 0.36)]
    const [cx, cy] = [bow + 1.2 + rx * 0.5, y0 - 3 - ry]
    for (let j = -Math.floor(ry); j <= ry; j++) {
      const w = rx * Math.sqrt(Math.max(0, 1 - (j / ry) ** 2))
      for (let i = -w * 0.55; i <= w; i += 0.5) put(cx + i, cy + j, mix(Math.abs(j) < ry * 0.34 ? [246, 240, 226] : mix(dye, [255, 255, 255], 0.12), NIGHT, i > w * 0.55 ? 0.22 : 0))
    }
    for (let k = 0; k <= 1; k += 0.1) put(cx - rx * 0.3 + (bow - 0.5 - cx + rx * 0.3) * k, cy + ry + (y0 - 1 - cy - ry) * k, [170, 176, 188], 0.8)
    for (let i = 0; i < 4; i += 0.5) put(bow + i, y0 - (i < 1.5 ? 1 : 0), [226, 232, 238], Math.sin(t * 4 + i * 2) > -0.4 ? 0.95 : 0.4)
  } else if (act === 'think') {
    // Three dots over the mast, one more at each beat.
    const main = rig.masts.reduce((a, b) => (b.tall > a.tall ? b : a))
    const lit3 = Math.floor(t * 1.2) % 4
    for (let k = 0; k < 3; k++) for (const w of [0, 0.5, 1]) put(x0 + main.at * s - 3 + k * 2.5 + w, y0 - top - 3, [243, 242, 239], k < lit3 || lit3 === 3 ? 0.95 : 0.22)
  } else if (act === 'web') {
    // A kite far out on its line, high enough to hide no other boat.
    const [kx, ky] = [bow + 8 * s + Math.sin(t * 0.7) * 1.2, Math.min(y0 - top - 3, high * 0.24) + Math.sin(t * 1.1)]
    const [sx, sy] = [x0 + long * 0.6, y0 - 2]
    for (let k = 0; k <= 1; k += 0.03) put(sx + (kx - sx) * k, sy + (ky - sy) * k + Math.sin(k * Math.PI) * 2, [170, 176, 188], 0.75)
    for (let j = -2; j <= 2; j++) for (let i = -(2 - Math.abs(j)); i <= 2 - Math.abs(j); i += 0.5) put(kx + i, ky + j, i < 0 ? [240, 120, 84] : [255, 206, 120])
    for (let k = 1; k <= 4; k++) put(kx - k * 0.9, ky + 2 + k * 0.6 + Math.sin(k + t * 2) * 0.5, [240, 120, 84], 0.8)
  } else if (act === 'wait') {
    // At anchor: the chain goes down from the bow, one small lamp.
    for (let j = 0; j <= 5; j++) put(bow + 0.5 + j * 0.5, y0 - 1 + j, [164, 170, 180], 0.9 - j * 0.12)
    put(x0 - long + 0.5, y0 - 3, FLAME)
    put(x0 - long + 0.5, y0 - 2, WOOD)
  }
}

const age = (ms: number): string => {
  const m = Math.floor(Math.max(0, ms) / 60_000)

  return m < 1 ? 'just left' : m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')}`
}
const SAID: Record<State, (ms: number) => string> = { sailing: age, waiting: () => 'waiting', home: () => 'home', lost: () => 'lost' }

// Who is who, one line each: its own sail, its name, and how long it is out.
export function crew(boats: readonly Boat[], now: number, cols: number): Line[] {
  return boats.map((b, i) => {
    const right = SAID[b.state](now - b.startedAt)
    const room = Math.max(4, cols - 4 - right.length)
    const name = b.name.length <= room ? b.name : `${b.name.slice(0, room - 1).trimEnd()}…`
    const isOut = b.state === 'sailing'

    return [
      { text: b.state === 'home' ? ' ▁ ' : ' ◢ ', color: hex(SAILS[i % SAILS.length]!) },
      { text: name.padEnd(room), dim: b.state === 'home' },
      { text: ` ${right}`, dim: b.state !== 'lost', ...(b.state === 'lost' && { color: hex(RED) }) },
    ] satisfies Line
  })
}

import type { Agent, Row } from '../types'
import { age, plainOf } from './desk'
import { cut } from './gfx'

// What the looks share: the desk as data, lines of styled segments already cut
// to the pane's width, and the words said of a session.
// A `press` opens that session; an `end` closes that task.
export type Seg = { text: string; tone?: 'success' | 'error'; color?: string; bg?: string; dim?: boolean; bold?: boolean; press?: string; end?: { id: string; as: 'done' | 'dropped' } }
export type Line = Seg[]
export type Style = Omit<Seg, 'text'>

export const seg = (text: string, style: Style = {}): Seg => ({ text, ...style })
export const gap: Line = [seg(' ')]
export const FAINT: Style = { dim: true }
const WORDS = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine']
export const count = (n: number): string => WORDS[n] ?? String(n)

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

export const padded = (line: Line, width: number, style: Style = {}): Line => {
  const cutLine = fit(line, width)

  return [...cutLine, seg(' '.repeat(Math.max(0, width - widthOf(cutLine))), style)]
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
export const waited = (r: Row, now: number): string => {
  const t = since(r)
  if (t === undefined) return ''

  return now - t < 60_000 ? 'now' : age(now - t)
}

export const sinceWhen = (r: Row, now: number): string => {
  const t = waited(r, now)

  return t === '' || t === 'now' ? 'since just now' : `for ${t}`
}

// Those who wait, the longest first: the order to answer them in.
export const queue = (rows: readonly Row[]): Row[] => rows.filter(r => r.group === 'needs').sort((a, b) => (since(a) ?? 0) - (since(b) ?? 0))
export const running = (r: Row): Agent[] => (r.crew ?? []).filter(a => !a.isDone)
export const ordered = (rows: readonly Row[]): Row[] => [...queue(rows), ...rows.filter(r => r.group === 'working'), ...rows.filter(r => r.group === 'idle')]

export const title = (r: Row, now: number, room: number, style: Style): Line => {
  const right = `${r.folder} · ${waited(r, now)}`
  const name = cut(r.name, Math.max(6, room - right.length - 2))

  return [seg(name, { ...style, press: r.attachId }), seg(' '.repeat(Math.max(1, room - name.length - right.length))), seg(right, FAINT)]
}

// What a session's transcript says without a model: when it was active, when
// it last moved, and the last thing it asked.

import { plainOf } from './desk'

export const BUCKET_MS = 15 * 60_000
export const BUCKETS = 48

const ASK_MAX = 400

const plain = (text: string): string =>
  plainOf(text.replace(/```[\s\S]*?```/g, ' '))
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/[*_`#>]+/g, '')
    .replace(/\s+/g, ' ')
    .trim()

// The question to answer: the last sentence that asks one, else the last paragraph.
export function askOf(text: string): string | undefined {
  const paragraphs = text.split(/\n\s*\n/).map(plain).filter(p => p !== '')
  const asking = paragraphs.findLast(p => p.includes('?'))
  if (asking !== undefined) {
    const sentences = asking.match(/[^.!?]+[.!?]+/g) ?? [asking]
    const question = sentences.findLast(s => s.trim().endsWith('?')) ?? asking

    return question.trim().slice(0, ASK_MAX)
  }

  return paragraphs.at(-1)?.slice(0, ASK_MAX)
}

type Block = { type?: unknown; text?: unknown; name?: unknown; input?: { questions?: { question?: unknown }[] } }

// Every record's time, from the raw text. A quoted transcript inside a tool
// result is escaped (`\\"timestamp\\"`), so it never matches.
export const stampsOf = (text: string): number[] =>
  [...text.matchAll(/"timestamp":"([^"]+)"/g)].map(m => Date.parse(m[1]!)).filter(Number.isFinite)

// The last thing the session asked or said, from whole JSON lines; half a line
// at either end of a cut is skipped.
export function lastAskOf(text: string): string | undefined {
  let ask: string | undefined
  for (const line of text.split('\n')) {
    if (!line.startsWith('{') || !line.includes('"assistant"')) continue
    let d: { type?: unknown; isSidechain?: unknown; message?: { content?: unknown } }
    try {
      d = JSON.parse(line)
    } catch {
      continue
    }
    if (d.type !== 'assistant' || d.isSidechain === true || !Array.isArray(d.message?.content)) continue
    for (const b of d.message.content as Block[]) {
      if (b.type === 'text' && typeof b.text === 'string') ask = askOf(b.text) ?? ask
      const question = b.type === 'tool_use' && b.name === 'AskUserQuestion' ? b.input?.questions?.[0]?.question : undefined
      if (typeof question === 'string') ask = plain(question).slice(0, ASK_MAX)
    }
  }

  return ask
}

// Records per quarter of an hour over the last twelve hours, now last.
export function beatsOf(stamps: readonly number[], now: number): number[] {
  const beats = Array.from({ length: BUCKETS }, () => 0)
  const start = now - BUCKETS * BUCKET_MS
  for (const at of stamps) {
    const bucket = Math.min(BUCKETS - 1, Math.floor((at - start) / BUCKET_MS))
    if (bucket >= 0) beats[bucket]! += 1
  }

  return beats
}

export type Job = { movedFrom?: string; detail?: string }

// `jobs/<id>/state.json`, the engine's own note on a background session. It is
// not a documented file: whatever is missing is simply not shown.
export function jobOf(text: string): Job {
  try {
    const j = JSON.parse(text) as Record<string, unknown>
    const str = (x: unknown): string | undefined => (typeof x === 'string' && x !== '' ? x : undefined)
    const detail = str(j.detail)

    return { movedFrom: str(j.movedFromSessionId), detail: detail === undefined ? undefined : plain(detail) }
  } catch {
    return {}
  }
}

import { describe, expect, test } from 'claude-code/testing'

import { isAwake } from '../hooks/camp'
import { places, rowsOf } from '../hooks/picture'
import { soonFirst } from '../hooks/tasks'
import { deskLines, widthOf } from '../hooks/views'
import type { DeskView, Limit, Row, Task } from '../types'

const HOUR = 3_600_000
const NOW = Date.parse('2026-12-22T12:00:00')
const row = (i: number, o: Partial<Row> = {}): Row => ({ sessionId: `s${i}`, attachId: `b${i}`, cwd: '/d', folder: 'atlas', name: `Sheet ${i}`, group: 'idle', said: 'idle', startedAt: NOW - HOUR + i, lastAt: NOW - HOUR, crew: [], ...o })
const agent = (i: number, o = {}) => ({ id: `a${i}`, name: `Agent ${i}`, type: '', model: 'opus', startedAt: NOW - 60_000, seenAt: NOW, isDone: false, ...o })
const task = (id: string, o: Partial<Task> = {}): Task => ({ id, text: `Do ${id}`, project: 'atlas', who: 'owner', status: 'open', addedAt: NOW, ...o })
const five = (percent: number, o: Partial<Limit> = {}): Limit => ({ kind: 'five_hour', percent, resetsAt: NOW + 2 * HOUR, ratePerHour: 10, ...o })
const draw = (v: Partial<DeskView>, columns = 80, now = NOW) => deskLines({ view: { readAt: NOW, sessions: [], tasks: [], limits: { at: NOW, windows: [] }, propositions: 0, ...v }, look: 'camp', now, columns, tick: 0 })
const text = (lines: ReturnType<typeof draw>): string => lines.map(l => l.map(s => s.text).join('')).join('\n')
const picture = (lines: ReturnType<typeof draw>, columns = 80) => lines.slice(0, rowsOf(columns))
// Whether anything in the picture is lit: gold has more red than blue.
const warmth = (lines: ReturnType<typeof draw>): number => {
  let most = 0
  for (const s of lines.flat()) for (const c of [s.color, s.bg]) if (c !== undefined) most = Math.max(most, parseInt(c.slice(1, 3), 16) - parseInt(c.slice(5, 7), 16))

  return most
}

describe('the picture', () => {
  test('fills exactly the width, every cell on a ground of its own', () => {
    for (const columns of [34, 40, 57, 80, 120, 200]) {
      for (const line of picture(draw({ sessions: [row(1), row(2, { group: 'needs' })] }, columns), columns)) {
        expect(widthOf(line)).toBe(columns)
        expect(line.every(s => s.bg !== undefined)).toBe(true)
      }
    }
  })

  test('stays light enough to draw', () => {
    const v = { sessions: [row(1, { group: 'needs', ask: 'Keep it?' }), row(2, { group: 'working', crew: [1, 2, 3].map(i => agent(i)) }), row(3), row(4), row(5)], limits: { at: NOW, windows: [five(40), { kind: 'seven_day', percent: 60, resetsAt: NOW + 70 * HOUR }] } }
    expect(draw(v as never).flat().length < 900).toBe(true)
  })

  test('is grey when all rest, lit when one works, and brighter when one waits', () => {
    const at = (o: Partial<Row>): number => warmth(picture(draw({ sessions: [row(1, o)] })))
    const [rest, work, wait] = [at({}), at({ group: 'working' }), at({ group: 'needs' })]
    expect(rest).toBeLessThan(12)
    expect(work).toBeGreaterThan(30)
    expect(wait).toBeGreaterThan(work)
  })

  test('has a lamp for each agent at work, none for one that is done', () => {
    const n = (crew: object[]): number => (text(picture(draw({ sessions: [row(1, { group: 'working', crew: crew as never })] }))).match(/•/g) ?? []).length
    expect(n([agent(1), agent(2), agent(3, { isDone: true })])).toBe(2)
    expect(n([])).toBe(0)
  })

  test('a tent keeps its place when its state changes', () => {
    const names = (o: Partial<Row>): string => /Sheet.*/.exec(text(picture(draw({ sessions: [row(1), row(2, o), row(3)] }))))![0]
    expect(names({ group: 'needs' })).toBe(names({}))
  })

  test('the ones that call are drawn even where there is no room for all', () => {
    const many = Array.from({ length: 40 }, (_, i) => row(i, i === 39 ? { group: 'needs' } : {}))
    const seen = picture(draw({ sessions: many }))
    expect(places(80, 40).length).toBeLessThan(40)
    expect(warmth(seen)).toBeGreaterThan(60)
    expect(text(seen)).toContain(`+${40 - places(80, 40).length}`)
  })
})

describe('the limits', () => {
  const reds = (v: Partial<DeskView>) => draw(v).flat().filter(s => s.color === '#ff8a70' || s.tone === 'error').map(s => s.text)
  test('climb with usage, and turn red only when full before the reset', () => {
    const high = (percent: number): number => picture(draw({ limits: { at: NOW, windows: [five(percent, { ratePerHour: 0 })] } })).findIndex(l => l.some(s => s.text.includes('•')))
    expect(high(90)).toBeLessThan(high(50))
    expect(high(50)).toBeLessThan(high(5))
    expect(reds({ limits: { at: NOW, windows: [five(40)] } })).toEqual([])
    expect(reds({ limits: { at: NOW, windows: [five(90)] } }).join('')).toContain('full 1 h 00 too early')
  })

  test('say where it camps, the even pace and the reset, at every width', () => {
    for (const columns of [34, 40, 80, 120]) {
      const said = text(draw({ limits: { at: NOW, windows: [five(40), { kind: 'seven_day', percent: 37 }, { kind: 'seven_day_opus', percent: 12, resetsAt: NOW + 9 * HOUR }] } }, columns))
      for (const x of ['40%', 'you camp at 60%', 'even pace 60%', 'resets in 2 h 00', '37%', 'reset unknown', 'seven day opus', '12%']) expect(said).toContain(x)
    }
  })

  test('a missing window, a past reset and an unmeasured pace are said', () => {
    expect(text(draw({ limits: { at: NOW, windows: [] } }))).toContain('no reading')
    expect(text(draw({ limits: { at: NOW, windows: [five(40, { resetsAt: NOW - 1 })] } }))).toContain('reset since the')
    expect(text(draw({ limits: { at: NOW, windows: [five(40, { ratePerHour: undefined })] } }))).toContain('measuring the pace')
  })
})

test('everything unknown is said, at every width', () => {
  for (const columns of [34, 40, 80, 120]) {
    const said = text(draw({ sessions: undefined, sessionsError: 'boom', agentsError: true, tasks: undefined, limits: undefined, propositions: undefined }, columns)).replace(/\s+/g, ' ')
    for (const x of ['Limits unknown', 'Sessions unknown: boom', 'Agents unknown: their files could not be listed.', 'Tasks unknown: their folder could not be read.', 'Portrait unknown', '?']) expect(said).toContain(x)
    expect(said).not.toContain('Nobody is waiting')
  }
})

test('a state never seen before is unknown, not at rest', () => {
  const said = text(draw({ sessions: [row(1, { said: 'paused' })] }))
  expect(said).toContain('State unknown')
  expect(said).toContain('“paused”')
  expect(said).not.toContain('At rest')
})

test('the question is said in full under its pressable name, the longest wait first', () => {
  const ask = `${'Shall I keep the seven or start again from this morning? '.repeat(6)}Yes?`
  const lines = draw({ sessions: [row(1, { group: 'needs', ask, lastAt: NOW - HOUR }), row(2, { group: 'needs', ask: 'Push?', lastAt: NOW - 5 * HOUR })] }, 40)
  const under = lines.slice(rowsOf(40))
  expect(text(under).replace(/\s+/g, ' ')).toContain(ask)
  expect(under.flat().filter(s => s.press !== undefined).map(s => s.press)).toEqual(['b2', 'b1'])
})

test('the page reads: who waits, the tasks, who works, who rests', () => {
  const said = text(draw({ sessions: [row(1), row(2, { group: 'needs', ask: 'Push?' }), row(3, { group: 'working', crew: [agent(1), agent(2, { isDone: true }), agent(3, { seenAt: NOW - 7 * 60_000 })] })], tasks: [task('t')] }))
  const at = ['Push?', 'Open tasks', 'Working', 'At rest'].map(x => said.indexOf(x))
  expect(at.every((x, i) => x > (at[i - 1] ?? 0))).toBe(true)
  for (const x of ['opus · 1 min', 'quiet 7 min', '1 agent done']) expect(said).toContain(x)
})

test('late and due soon come first, whoever acts, then the owner, then Claude', () => {
  const list = [task('c', { who: 'claude' }), task('later', { due: '2027-02-01' }), task('cdue', { who: 'claude', due: '2026-12-23' }), task('late', { due: '2026-12-01' }), task('me'), task('over', { status: 'done' })]
  const { soon, mine, claude } = soonFirst(list, NOW)
  expect([soon, mine, claude].map(l => l.map(t => t.id).join())).toEqual(['late,cdue', 'later,me', 'c'])
})

// Regression: a long project and a late date pushed the × out of a narrow tab.
test('every task shown keeps its tick and its ×, at every width', () => {
  const tasks = Array.from({ length: 46 }, (_, i) => task(`t${i}`, { text: 'Tell the printer which edition is final '.repeat(3), project: 'a-very-long-project-name', due: i % 2 ? '2026-12-01' : undefined, who: i % 3 ? 'owner' : 'claude' }))
  for (const columns of [34, 40, 80, 120]) {
    const ends = draw({ tasks, unreadableTasks: 2 }, columns).flat().filter(s => s.end !== undefined)
    expect(ends.filter(s => s.end!.as === 'done' && s.text === '□ ').length).toBe(11)
    expect(ends.filter(s => s.end!.as === 'dropped' && s.text === ' ×').length).toBe(11)
  }
  const said = text(draw({ tasks, unreadableTasks: 2 }))
  expect(said).toContain('and 35 more: ')
  expect(said).toContain('2 task files unreadable')
})

test('only a session at work makes the camp move', () => {
  expect(isAwake({ sessions: [row(1), row(2, { group: 'needs' })] })).toBe(false)
  expect(isAwake({ sessions: [row(1, { crew: [agent(1)] })] })).toBe(true)
  const drawn = (o: Partial<Row>, ms: number): string => JSON.stringify(picture(draw({ sessions: [row(1, o)] }, 80, NOW + ms)))
  expect(drawn({}, 0) === drawn({}, 6_000)).toBe(true)
  expect(drawn({ group: 'working' }, 0) === drawn({ group: 'working' }, 6_000)).toBe(false)
})

// Regression: Iosevka draws ● and ▲ two cells wide, over their neighbour.
test('nothing in the picture is wider than its cell', () => {
  const v = { sessions: [row(1, { group: 'working', crew: [agent(1)] }), row(2, { said: 'paused' })], limits: { at: NOW, windows: [five(40), { kind: 'seven_day', percent: 60, resetsAt: NOW + 70 * HOUR }] } }
  expect([...text(picture(draw(v)))].every(c => /[\x20-\x7e\n▀-▟\u2800-\u28ff•Λ]/.test(c))).toBe(true)
})

describe('regressions', () => {
  test('an unknown state is never under a calm sentence', () => {
    expect(text(draw({ sessions: [row(1)] }))).toContain('Nothing is running')
    for (const v of [{ sessions: [row(1, { said: 'paused' })] }, { sessions: [row(1)], agentsError: true }]) expect(text(draw(v)).includes('Nothing is running')).toBe(false)
  })

  test('a waiting session whose agents are done is not listed at work', () => {
    const at = (isDone: boolean): string => text(draw({ sessions: [row(1, { group: 'needs', ask: 'Keep it?', crew: [agent(1, { isDone })] })] }))
    expect(at(false)).toContain('Working')
    expect(at(true).includes('Working')).toBe(false)
  })

  test('a pane too narrow for the picture has words only, the limits with them', () => {
    const limits = { at: NOW, windows: [five(40)] }
    expect(draw({ sessions: [row(1)], limits }, 33).flat().some(s => s.bg !== undefined)).toBe(false)
    expect(text(draw({ sessions: [row(1)], limits }, 33))).toContain('40%')
    expect(draw({ sessions: [row(1)], limits }, 34).flat().some(s => s.bg !== undefined)).toBe(true)
  })
})

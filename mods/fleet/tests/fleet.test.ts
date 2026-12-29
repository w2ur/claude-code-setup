import { expect, test } from 'claude-code/testing'

import { actOf } from '../hooks/act'
import { HOLD_MS, LINGER_MS, acted, cardOf, drawn, isOver, look } from '../hooks/fleet'
import { MOST, crew, hitOf, placesOf, rowsOf, sea } from '../hooks/sea'
import type { Boat } from '../types'

const BOAT: Boat = { id: 'a', name: 'a', type: 'general-purpose', model: 'claude-opus-5-6', rig: 'opus', state: 'sailing', startedAt: 0, tokens: 0, action: 'think' }

const agent = (id: string, status: 'running' | 'completed' | 'failed' | 'waiting', startTime = 0, model = 'claude-opus-5-6') => ({ id, description: `task ${id}`, type: 'general-purpose', status, startTime, model, tokenCount: 1200 })
const NOW = 10 * 60_000

test('a boat sails, comes home and stays in sight until a new crew leaves', () => {
  const out = look([], [agent('a', 'running'), agent('b', 'running', 1, 'claude-haiku-5-5')], NOW)
  expect(out.map(b => [b.state, b.rig])).toEqual([['sailing', 'opus'], ['sailing', 'haiku']])
  const back = look(out, [agent('a', 'completed'), agent('b', 'failed', 1)], NOW)
  expect(back.map(b => b.state)).toEqual(['home', 'lost'])
  // The engine forgets an ended agent: its boat stays.
  expect(look(back, [], NOW + 1).map(b => b.id)).toEqual(['a', 'b'])
  expect(look(back, [agent('c', 'running', NOW)], NOW).map(b => b.id)).toEqual(['c'])
})

test('an agent never seen out, or gone with no word of its end, is not drawn', () => {
  expect(look([], [agent('old', 'completed')], NOW)).toEqual([])
  expect(look(look([], [agent('a', 'running')], NOW), [], NOW)).toEqual([])
})

test('the tab leaves only once every boat has been in for a while', () => {
  const home: Boat = { ...BOAT, state: 'home', endedAt: NOW }
  expect(isOver([home], NOW + LINGER_MS)).toBe(false)
  expect(isOver([home], NOW + LINGER_MS + 1)).toBe(true)
  expect(isOver([home, { ...home, state: 'sailing' }], NOW * 9)).toBe(false)
})

test('every row is exactly as wide as the pane, whatever the crew', () => {
  const rigs = ['fable', 'opus', 'sonnet', 'haiku'] as const
  const acts = ['look', 'make', 'run', 'web', 'think', 'wait'] as const
  const states = ['sailing', 'waiting', 'home', 'lost'] as const
  for (const cols of [24, 37, 56, 80, 121]) {
    for (let n = 0; n <= MOST; n++) {
      const some = Array.from({ length: n }, (_, i): Boat => ({ ...BOAT, id: `${i}`, name: 'x'.repeat(i * 12), state: states[(i + n) % 4]!, startedAt: NOW - i * 90_000, rig: rigs[(i * 3 + n) % 4]!, action: acts[(i + n) % 6]! }))
      const lines = [...sea(some, NOW, cols, n * 7), ...crew(some, NOW, cols)]
      expect(lines.length).toBe(rowsOf(cols) + n)
      for (const l of lines) expect(l.reduce((k, s) => k + s.text.length, 0)).toBe(cols)
      expect(JSON.stringify(lines).includes('NaN')).toBe(false)
      for (const p of placesOf(some, NOW, cols)) expect(p.x >= 0 && p.x < cols).toBe(true)
      some.forEach((b, i) => {
        const h = hitOf(b, placesOf(some, NOW, cols)[i]!, cols)
        expect(h.left >= 0 && h.top >= 0 && h.width > 2 && h.height > 0 && h.left + h.width <= cols && h.top + h.height <= rowsOf(cols)).toBe(true)
      })
    }
  }
})

test('a full lake keeps those still out', () => {
  const many = Array.from({ length: 14 }, (_, i): Boat => ({ ...BOAT, id: `${i}`, state: i < 8 ? 'home' : 'sailing', startedAt: i, endedAt: i }))
  expect(drawn(many).map(b => b.id)).toEqual(['5', '6', '7', '8', '9', '10', '11', '12', '13'])
})

// Regression: agents launched in one message were drawn on top of one another.
test('boats that leave together each show their own mast', () => {
  for (const n of [2, 3, 4]) {
    const some = Array.from({ length: n }, (_, i): Boat => ({ ...BOAT, id: `${i}`, startedAt: NOW }))
    const xs = placesOf(some, NOW, 80).map(p => p.x).sort((a, b) => a - b)
    for (let i = 1; i < n; i++) expect(xs[i]! - xs[i - 1]! > 8).toBe(true)
  }
})

test('a tool shows aboard while it runs, a little after, then the agent thinks', () => {
  const list = [agent('a', 'running')]
  const out = look([], list, NOW)
  const busy = acted(out, 'a', NOW, actOf('Edit', { file_path: '/x/ridge.ts' }))
  expect([look(busy, list, NOW + HOLD_MS * 9)[0]!.action, cardOf(busy[0]!, NOW, 40)[2]]).toEqual(['make', 'edits ridge.ts'])
  const after = acted(busy, 'a', NOW, undefined)
  expect(look(after, list, NOW + HOLD_MS)[0]!.action).toBe('make')
  const later = look(after, list, NOW + HOLD_MS + 1)[0]!
  expect([later.action, cardOf(later, NOW, 40)[2]]).toEqual(['think', 'thinks'])
  expect(acted(out, 'other', NOW, actOf('Read', {}))).toEqual(out)
})

test('a shell command is read for what it does', () => {
  const of = (command: string) => actOf('Bash', { command }).action
  expect(['cat a.txt', 'cd /x && git log -3', 'sed -n 1,9p a', "cat > a <<'E'", 'sed -i s/a/b/ f', 'npm test', 'catalog build'].map(of)).toEqual(['look', 'look', 'look', 'make', 'make', 'run', 'run'])
  expect(actOf('mcp__claude-in-chrome__navigate', {}).action).toBe('web')
})

test('the card is cut to its width and names the model', () => {
  const lines = cardOf({ ...BOAT, name: 'n'.repeat(90), doing: 'd'.repeat(90), tokens: 48_200 }, 14 * 60_000, 30)
  expect(lines.every(l => l.length <= 30)).toBe(true)
  expect([lines[1], lines[3]]).toEqual(['Opus 5.6 · general-purpose', 'out for 14 min · 48k tokens'])
})

import { expect, test } from 'claude-code/testing'
import { ago, latest, parseFound, place, search } from '../hooks/recent'

const at = (s: number, path: string) => `${s} ${path}`

test('newest first, spaces in names kept, noise skipped', () => {
  expect(parseFound([at(1, '/h/a b.md'), 'find: denied', at(5, '/h/c.md')].join('\n')).map(r => r.path)).toEqual(['/h/c.md', '/h/a b.md'])
})

test('a checkout is searchable but not recent', () => {
  const all = parseFound([at(9, '/h/w.md'), at(9, '/h/x.md'), at(9, '/h/y.md'), at(9, '/h/z.md'), at(3, '/h/mine.md')].join('\n'))
  expect(latest(all).map(r => r.path)).toEqual(['/h/mine.md'])
  expect(search(all, 'x').length).toBe(1)
})

test('every word counts, accents do not, and the name comes before the folder', () => {
  const all = parseFound([at(9, '/h/revue/notes.md'), at(3, '/h/x/Revue générale.md'), at(1, '/h/x/other.md')].join('\n'))
  expect(search(all, 'revue').map(r => r.at)).toEqual([3000, 9000])
  expect(search(all, 'generale REVUE').length).toBe(1)
  expect(search(all, 'revue absent')).toEqual([])
  expect(search(all, '  ')).toEqual([])
})

test('place and age', () => {
  expect([place('/h/Dev/la-table/docs/a.md', '/h'), place('/h/.claude/plans/p.md', '/h'), place('/h/.claude/state/revue/x.md', '/h')]).toEqual(['la-table', 'plan', 'revue'])
  expect([ago(0), ago(3 * 3_600_000), ago(5 * 86_400_000)]).toEqual(['0 min', '3 h', '5 d'])
})

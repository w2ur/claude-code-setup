import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Boat } from '../types'
import { actOf } from './act'
import { acted, cardOf, drawn, isOut, isOver, look } from './fleet'
import { SAILS, crew, hex, hitOf, placesOf, sea } from './sea'
import type { Line } from './sea'

const PANE = 'fleet'
// The width every pane of the right panel asks for (mods/*/hooks/gfx.ts).
const PANE_COLUMNS = 80
// The panel mod's two answers to /panel (mods/panel/hooks/register.tsx).
const PANEL_OPENED = 'Panel opened.'
const PANEL_CLOSED = 'Panel closed.'
const LOOK_MS = 1_000
// Two frames a second: four cost a third of a core.
const FRAME_MS = 500
// After two minutes with no key pressed, one frame in four: a session left
// alone must not keep a core busy.
const LIVELY_FRAMES = (2 * 60_000) / FRAME_MS
const SLOW = 4

const boats = atom({ plugin: 'fleet', key: 'boats' } as const, [] as Boat[], { shape: 'boats-2' })
const tick = atom({ plugin: 'fleet', key: 'tick' } as const, 0)

// Whether the person closed the tab, or the panel, while this crew is out.
let isDismissed = false
let isPanelOpen = true
let isLooking = false
let frames = 0
let livelyUntil = LIVELY_FRAMES

const paneOf = async ($: EngineInterface) => (await $.ui.panes()).find(p => p.id === PANE)
const open = ($: EngineInterface) => $.ui.open({ id: PANE, title: 'Fleet', columns: PANE_COLUMNS })

// One look at the engine's own list: the tab comes with the first boat and
// leaves when all are in.
async function watch($: EngineInterface): Promise<void> {
  if (isLooking) return
  isLooking = true
  try {
    const held = await read($, boats)
    const list = await $.agent.list()
    if (held.length === 0 && list.length === 0) return
    const now = await $.clock.now()
    const next = look(held, list, now)
    const hasSailed = !held.some(isOut) && next.some(isOut)
    if (hasSailed) isDismissed = false
    if (JSON.stringify(next) !== JSON.stringify(held)) await update($, boats, () => next)
    const pane = await paneOf($)
    if (hasSailed && pane === undefined && isPanelOpen) await open($)
    else if (next.length > 0 && isOver(next, now)) {
      await update($, boats, () => [])
      if (pane !== undefined && !isDismissed) await $.ui.close({ id: PANE })
    }
  } finally {
    isLooking = false
  }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'fleet', description: "This session's agents as boats on a lake: open or close the tab" })
    if (!e.isInteractive) return next(e)
    isPanelOpen = (await $.store.get('isPanelOpen').catch(() => true)) !== false
    $.clock.every(LOOK_MS, () => void watch($).catch(() => undefined))
    $.clock.every(FRAME_MS, () => {
      frames += 1
      if (frames > livelyUntil && frames % SLOW !== 0) return
      void (async () => {
        if ((await read($, boats)).some(isOut) && (await paneOf($))?.isShown === true) await update($, tick, n => n + 1)
      })().catch(() => undefined)
    })

    return next(e)
  })

  // What each agent does, from its own tool calls; never in the way of one.
  on('tool.call', async ($, e, next) => {
    const id = e.agentId
    if (id === undefined) return next(e)
    const note = async (begun: ReturnType<typeof actOf> | undefined): Promise<void> => {
      if (!(await read($, boats)).some(b => b.id === id)) return
      const now = await $.clock.now()
      await update($, boats, list => acted(list, id, now, begun))
    }
    const input: unknown = e
    await note(actOf(String(e.tool), input as Record<string, unknown>)).catch(() => undefined)
    try {
      return await next(e)
    } finally {
      void note(undefined).catch(() => undefined)
    }
  })

  on('prompt.edit', (_, e, next) => {
    livelyUntil = frames + LIVELY_FRAMES

    return next(e)
  })

  on('ui.close', ($, e, next) => {
    if (e.id === PANE && e.origin.kind === 'person') isDismissed = true

    return next(e)
  })

  on('command.run', { command: 'fleet' }, async $ => {
    livelyUntil = frames + LIVELY_FRAMES
    if ((await paneOf($))?.isShown === true) {
      await $.ui.close({ id: PANE })

      return { text: 'Fleet closed.' }
    }
    await $.ui.close({ id: PANE }).catch(() => undefined)
    await open($)

    return { text: 'Fleet opened.' }
  })

  // The tab follows the panel, and with it open shows only when boats are out.
  on('command.run', { command: 'panel' }, async ($, e, next) => {
    const answer = await next(e)
    if (answer.text !== PANEL_OPENED && answer.text !== PANEL_CLOSED) return answer
    isPanelOpen = answer.text === PANEL_OPENED
    await $.store.set('isPanelOpen', isPanelOpen).catch(() => undefined)
    if (!isPanelOpen) await $.ui.close({ id: PANE }).catch(() => undefined)
    else if ((await read($, boats)).length > 0) await open($).catch(() => undefined)

    return answer
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text } = $.ui.resolve(e)
    const all = await read($, boats)
    const some = drawn(all)
    const now = await $.clock.now()
    const cols = Math.max(24, e.props.bodyColumns)
    const spots = placesOf(some, now, cols)
    const row = (line: Line, key: string) => (
      <Text key={key} wrap="truncate">
        {line.map((s, j) => (
          <Text key={`${key}:${j}`} color={s.color} backgroundColor={s.bg} dimColor={s.dim === true}>
            {s.text}
          </Text>
        ))}
      </Text>
    )
    // The pointer on a boat, or on its name, opens its card above it. The
    // surface does it alone: no hook runs, the picture does not move.
    const wide = Math.min(46, cols - 4)
    const card = (b: Boat, i: number) => {
      const hit = hitOf(b, spots[i]!, cols)
      // In the sky, over its boat: lower, it would hide the others and hold the pointer.
      const left = Math.round(Math.max(1, Math.min(cols - wide - 1, hit.left + (hit.width - wide) / 2)))
      const dye = hex(SAILS[some.indexOf(b) % SAILS.length]!)

      return (
        <Box key={`card:${b.id}`} position="absolute" top={0} left={left} width={wide} display="none" hover={{ scope: `boat:${b.id}`, display: 'flex' }} flexDirection="column" backgroundColor="#1d2536" paddingX={2}>
          {cardOf(b, now, wide - 4).map((l, j) => (
            <Text key={`card:${b.id}:${j}`} color={j === 0 ? dye : j === 2 ? '#f3f2ef' : '#a9adb8'} bold={j === 0}>
              {l}
            </Text>
          ))}
        </Box>
      )
    }
    const left = all.length - some.length

    return (
      <Box flexDirection="column">
        <Box flexDirection="column" mono>
          {sea(some, now, cols, await read($, tick)).map((l, i) => row(l, `s${i}`))}
          {some.map((b, i) => (
            <Box key={`hit:${b.id}`} position="absolute" {...hitOf(b, spots[i]!, cols)} hover={{ scope: `boat:${b.id}` }} />
          ))}
          {some.map(card)}
        </Box>
        <Text> </Text>
        {all.length === 0 ? (
          <Text dimColor> Nobody is out.</Text>
        ) : (
          crew(some, now, cols).map((l, i) => (
            <Box key={`crew:${some[i]!.id}`} hover={{ scope: `boat:${some[i]!.id}`, backgroundColor: '#2c3242' }}>
              {row(l, `c${i}`)}
            </Box>
          ))
        )}
        {left > 0 && <Text dimColor>{`   and ${left} more`}</Text>}
      </Box>
    )
  })
}

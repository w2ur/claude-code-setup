export type State = 'sailing' | 'waiting' | 'home' | 'lost'
export type Rig = 'fable' | 'opus' | 'sonnet' | 'haiku'
export type Action = 'look' | 'make' | 'run' | 'web' | 'think' | 'wait'
export type Boat = {
  id: string
  name: string
  type: string
  model: string
  rig: Rig
  state: State
  startedAt: number
  endedAt?: number
  tokens: number
  // What it does, in a few words, and when that was last true; `isBusy` while
  // the tool still runs.
  action: Action
  doing?: string
  actedAt?: number
  isBusy?: boolean
}

declare module 'claude-code' {
  interface PluginState {
    fleet: { boats: Shaped<Boat[]>; tick: number }
  }
}

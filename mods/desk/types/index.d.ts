export type Group = 'needs' | 'working' | 'idle'

// Read from the transcripts; absent until then, and no beat at all
// when none was found. `note` is the
// engine's own line on a background session.
export type Trace = { beats: number[]; lastAt?: number; ask?: string; note?: string; movedFrom?: string }

export type Agent = {
  id: string
  name: string
  type: string
  model: string
  startedAt: number
  seenAt: number
  isDone: boolean
}

export type Task = {
  id: string
  text: string
  project: string
  who: 'owner' | 'claude'
  status: 'open' | 'done' | 'dropped'
  addedAt: number
  due?: string
  session?: string
  endedAt?: number
}

export type Row = Partial<Trace> & {
  cwd: string
  sessionId: string
  // The id `claude attach` takes: background sessions only.
  attachId?: string
  name: string
  folder: string
  group: Group
  // What the source says, for a person: "input needed", "blocked", "working".
  said: string
  startedAt?: number
  // Its subagents seen in the last hour, the finished ones included.
  crew?: Agent[]
}

export type Limit = { kind: string; percent: number; resetsAt?: number; ratePerHour?: number; lastRiseAt?: number }
export type Limits = { at: number; windows: Limit[] }

// `undefined` is "could not be read", never "nothing there".
export type DeskView = {
  readAt?: number
  sessions?: Row[]
  sessionsError?: string
  agentsError?: boolean
  // Undefined when the folder could not be read; no folder yet is an empty list.
  tasks?: Task[]
  unreadableTasks?: number
  limits?: Limits
  propositions?: number
}

declare module 'claude-code' {
  interface McpToolInputs {
    mcp__desk__open_tasks: { action: 'add' | 'done' | 'drop' | 'list'; text?: string; who?: 'owner' | 'claude'; project?: string; due?: string; id?: string }
  }
  interface PluginState {
    desk: { view: Shaped<DeskView>; tick: number; look: string }
  }
}

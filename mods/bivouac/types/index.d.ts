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

declare module 'claude-code' {
  interface McpToolInputs {
    mcp__bivouac__open_tasks: { action: 'add' | 'done' | 'drop' | 'list'; text?: string; who?: 'owner' | 'claude'; project?: string; due?: string; id?: string }
  }
}

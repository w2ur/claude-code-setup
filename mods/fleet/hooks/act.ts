import type { Action } from '../types'

// What a tool call shows aboard, and the few words the card says of it.

const tail = (path: string): string => path.split('/').filter(p => p !== '').pop() ?? path
const host = (url: string): string => /^https?:\/\/([^/?#]+)/.exec(url)?.[1] ?? url
const str = (x: unknown): string => (typeof x === 'string' ? x.replace(/[\u0000-\u001F\u007F-\u009F\s]+/g, ' ').trim() : '')

// A shell command that only looks around, or that writes a file, says so.
const LOOKS = /^(?:cd [^;&|]+(?:&&|;) *)?(?:\/usr\/bin\/|\/bin\/)?(?:cat(?! *>)|sed -n|grep|rg|ls|find|head|tail|wc|stat|jq|git (?:log|show|diff|status|blame|grep))\b/
const WRITES = /<<|(?:^|[;&|] *)(?:sed -i|tee|cp|mv|mkdir)\b|cat *>/

export function actOf(tool: string, input: Record<string, unknown>): { action: Action; doing: string } {
  const file = tail(str(input.file_path) || str(input.notebook_path) || str(input.path))
  switch (tool) {
    case 'Read':
      return { action: 'look', doing: `reads ${file}` }
    case 'Grep':
    case 'Glob':
      return { action: 'look', doing: `searches ${str(input.pattern)}` }
    case 'LSP':
    case 'ToolSearch':
      return { action: 'look', doing: 'looks something up' }
    case 'Write':
      return { action: 'make', doing: `writes ${file}` }
    case 'Edit':
    case 'NotebookEdit':
      return { action: 'make', doing: `edits ${file}` }
    case 'WebSearch':
      return { action: 'web', doing: `searches the web: ${str(input.query)}` }
    case 'WebFetch':
      return { action: 'web', doing: `reads ${host(str(input.url))}` }
    case 'Bash': {
      const command = str(input.command)
      const said = str(input.description)

      return { action: LOOKS.test(command) ? 'look' : WRITES.test(command) ? 'make' : 'run', doing: said || command }
    }
  }
  if (/chrome|playwright|browser/i.test(tool)) return { action: 'web', doing: 'uses the browser' }

  return { action: 'run', doing: `uses ${tail(tool.replace(/^mcp__/, '').replace(/__/g, '/')).replace(/_/g, ' ')}` }
}

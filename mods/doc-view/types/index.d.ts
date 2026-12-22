// The Docs tab's state: the markdown files written this session, newest first;
// the one shown; a counter bumped whenever the shown file may have changed, so
// the pane redraws; the shown file's last seen modification time; and whether
// the person closed the tab (or the panel), which stops writes from reopening it.
export type Docs = { files: string[]; selected?: string; revision: number; seenMtime?: number; isMuted: boolean }

// A markdown file found on disk, whoever wrote it.
export type Recent = { path: string; at: number }
// What the last look at the disk gave: the newest files, or the hits of a
// search with how many there were. `isUnknown` when the disk could not be read.
export type Everywhere = { query?: string; files: Recent[]; total: number; isUnknown?: boolean }

declare module 'claude-code' {
  interface PluginState {
    'doc-view': { docs: Shaped<Docs>; everywhere: Shaped<Everywhere> }
  }
}

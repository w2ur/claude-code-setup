#!/bin/bash
# hook.sh — Stop hook: Claude may not end its turn while the repo's fast test suite is red.
# Usage (in a repo's .claude/settings.json):  ~/.claude/hooks/stop-tests/hook.sh npm test
#
# Runs the given command only when the working tree differs from the last state that
# was tested (HEAD + uncommitted diff + untracked file names), so chat-only turns cost nothing.
#
# Exit mapping. Claude Code: only exit 2 blocks a Stop; any other code lets it stop.
# Portfolio convention: 0 healthy · 1 finding · 2 could not run (unknown).
#   test command exits 0              -> hook 0, state remembered as green
#   test command exits non-zero twice -> hook 2 (block), tail of output on stderr
#                                        (one retry absorbs a flaky test)
#   runner, jq, git or node_modules missing, or exit 126/127
#                                     -> hook 0 + warning: unknown never blocks
#   stop_hook_active and same red tree -> hook 0 + warning: Claude made no progress,
#                                         blocking again would loop (the harness also caps at 8)

input=$(cat 2>/dev/null || echo "")
[ $# -eq 0 ] && { echo "stop-tests: no test command given" >&2; exit 0; }

warn() { echo "stop-tests: $*" >&2; exit 0; }

command -v jq >/dev/null 2>&1 || warn "jq not found, tests not run"
command -v "$1" >/dev/null 2>&1 || warn "'$1' not found (PATH=$PATH), tests not run"

cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)
# Anchor on the project that installed the hook, not on wherever Claude last cd'd.
dir="${CLAUDE_PROJECT_DIR:-$cwd}"
[ -n "$dir" ] && cd "$dir" 2>/dev/null
root=$(git rev-parse --show-toplevel 2>/dev/null) || warn "not in a git repo, tests not run"
cd "$root" || warn "cannot cd to $root"

state_dir="${STOP_TESTS_STATE_DIR:-$HOME/.claude/state/stop-tests}"
mkdir -p "$state_dir" 2>/dev/null || warn "cannot create $state_dir"
key=$(printf '%s' "$root" | shasum | cut -c1-16)
green_file="$state_dir/$key.green"
red_file="$state_dir/$key.red"

tree_fingerprint() {
  {
    git rev-parse HEAD 2>/dev/null
    git diff HEAD 2>/dev/null
    # Contents, not just names: an edited untracked test file must re-run the suite.
    git ls-files -z --others --exclude-standard 2>/dev/null | xargs -0 shasum 2>/dev/null
  } | shasum | cut -c1-40
}
fingerprint=$(tree_fingerprint)

[ "$fingerprint" = "$(cat "$green_file" 2>/dev/null)" ] && exit 0

# npm with declared dependencies but no node_modules (a fresh worktree) cannot run: unknown.
if [ "$1" = npm ] && [ -f package.json ] && [ ! -d node_modules ] &&
   [ "$(jq '(.dependencies // {}) + (.devDependencies // {}) | length' package.json 2>/dev/null)" != 0 ]; then
  warn "node_modules missing in $root, tests not run (npm ci first)"
fi

if [ "$active" = "true" ] && [ "$fingerprint" = "$(cat "$red_file" 2>/dev/null)" ]; then
  warn "tests still red and nothing changed since the last block; letting Claude stop"
fi

out=$("$@" 2>&1)
code=$?
# One retry before blocking: a timing-sensitive test can fail under load (measured in
# vigie, 2026-11-28), and sending Claude to "fix" a flake costs more than 4 s of re-run.
if [ $code -ne 0 ]; then
  out=$("$@" 2>&1)
  code=$?
fi
# 126/127: the command itself could not start (node missing behind npm, bad shebang): unknown.
[ $code -eq 126 ] || [ $code -eq 127 ] && warn "'$*' could not start (exit $code), tests not run"
if [ $code -eq 0 ]; then
  # Re-fingerprint: a suite that writes untracked files would otherwise re-run on every stop.
  tree_fingerprint > "$green_file"
  rm -f "$red_file"
  exit 0
fi

tree_fingerprint > "$red_file"
{
  echo "stop-tests: '$*' failed (exit $code) in $root. Fix the failures before finishing:"
  printf '%s\n' "$out" | tail -40
} >&2
exit 2

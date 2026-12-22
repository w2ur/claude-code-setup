#!/usr/bin/env bash
# disk-hygiene.sh
#
# Deterministic, idempotent, retention-driven disk-hygiene sweep for
# ~/.claude. No model involved. Read-only by default: `plan` mode only
# prints what would happen. `apply` mode performs the AUTO tier
# unconditionally and the CONFIRM tier only for the categories whose
# --yes-* flag is passed.
#
# Usage:
#   disk-hygiene.sh [plan|apply] [--yes-projects] [--yes-plugins]
#
# Output format (one action per line, tab-separated):
#   <VERB>\t<path>\t<reason>
# VERB is DELETE, ARCHIVE (reason carries the destination as "-> <dest>"),
# TRUNCATE (a job log cut to its tail, mtime preserved), or REPORT. Lines are grouped under "# <category>" comment lines. The
# final line is always:
#   SUMMARY actions=<n> auto=<n> confirm=<n>
# A clean tree prints only that SUMMARY line, with actions=0.
#
# Safety: every path this script deletes/archives is built from $ROOT (the
# canonicalized root directory) and validated by assert_under_root before
# any filesystem mutation. The script refuses to run at all if
# $CLAUDE_DIR/settings.json is missing (guards against a mistyped root).
set -euo pipefail

CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"
# The job-logs category discovers its targets from these plists; redirect it
# to a fixture tree together with CLAUDE_DIR.
LAUNCH_AGENTS_DIR="${LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
JOB_PLIST_PREFIX="com.example."

# ---------------------------------------------------------------------------
# Retention constants -- this table is authoritative (verified in a prior
# task). Do not restate these numbers elsewhere (e.g. in commands/cleanup.md)
# -- they will drift. Change them here only.
# ---------------------------------------------------------------------------
SESSION_ENV_DAYS=7      # session-env/ entries older than this are deleted
FILE_HISTORY_DAYS=30    # file-history/ entries older than this are deleted
PASTE_CACHE_DAYS=14     # paste-cache/ entries older than this are deleted
TASKS_DAYS=7            # tasks/ entries older than this are deleted.
                        # This is a TIME WINDOW, not a liveness check: no
                        # .lock is ever held by a running process, so a
                        # "keep entries with a live session" rule would
                        # delete everything.
SESSION_WATCH_DAYS=1    # state/session-watch/ -- dead agent-fleet session
                        # files, and the desk mod's two caches, which any open
                        # session writes again. A live one does so every 15 s,
                        # so a day of silence is death; mtime alone decides.
                        # find -mtime +N rounds down: this matches files at
                        # least 48 h old, not 24 h.
BACKUPS_KEEP=2          # backups/ -- keep the newest N *.claude.json.backup.*
                        # files (see the two traps documented in do_backups).
SHELL_SNAPSHOTS_KEEP=1  # shell-snapshots/ -- keep the newest N, PLUS any
                        # snapshot protected by the liveness guard (see
                        # oldest_claude_cli_start_epoch).
PLANS_ARCHIVE_DAYS=21   # plans/ entries older than this are ARCHIVEd, never
                        # deleted. Owner decision: 21 days, matching the
                        # one-off catch-up that first flattened plans/.
                        # The HOLD list below is what keeps long-running
                        # working documents alive past the cutoff.
                        # Applies to every top-level entry of plans/ --
                        # .md, other files and directories alike; a
                        # directory's age is that of its NEWEST entry.
JOB_LOG_KEEP_LINES=2000 # job-logs: a com.example.* log is truncated to its
                        # last N lines...
JOB_LOG_TRUNCATE_ABOVE_LINES=4000
                        # ...once it exceeds THIS many. The gap is not
                        # decoration: cleanup-cron.sh writes into its own
                        # plist log between `apply` and its verify `plan`,
                        # so a single threshold would re-plan that log on
                        # the verify pass and fail the convergence check.

# Plans that are live working documents regardless of age -- never archived.
PLANS_HOLD_PATTERNS=(
  # Owner-action documents: the files the owner personally works from. Their
  # deadlines run past the 21-day cutoff, so archiving one would file away
  # instructions while they are still due.
  #
  # This was a single pattern ("*actions-owner.md") until two siblings
  # serving the same role -- owner-actions-guide.md and OWNER-TODO.md --
  # were found unprotected and 21-day-archivable. Deliberately narrow rather
  # than a blanket "*actions*", which would also hold an unrelated plan such
  # as "github-actions-migration.md" forever.
  #
  # CONVENTION: to be held, an owner-action document must be named to match
  # one of these. Adding a new such document means adding a pattern here.
  "*actions-owner.md"
  "*owner-actions*"
  "*OWNER-TODO.md"
)

MODE="plan"
YES_PROJECTS="false"
YES_PLUGINS="false"

usage() {
  echo "Usage: $(basename "$0") [plan|apply] [--yes-projects] [--yes-plugins]" >&2
}

for arg in "$@"; do
  case "$arg" in
    plan|apply) MODE="$arg" ;;
    --yes-projects) YES_PROJECTS="true" ;;
    --yes-plugins) YES_PLUGINS="true" ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [ ! -f "$CLAUDE_DIR/settings.json" ]; then
  echo "Error: $CLAUDE_DIR/settings.json not found -- refusing to run (this guards against a mistyped CLAUDE_DIR root)" >&2
  exit 1
fi

# Canonical root. Every path this script constructs below is built from
# $ROOT (never from the raw, possibly-relative $CLAUDE_DIR), so a plain
# string-prefix check in assert_under_root is sufficient and does not
# depend on the target already existing on disk.
ROOT="$(cd "$CLAUDE_DIR" && pwd -P)"

ACTIONS=0
AUTO_COUNT=0
CONFIRM_COUNT=0
CURRENT_CATEGORY=""
CATEGORY_HEADER_PRINTED="false"

# ---------------------------------------------------------------- Python (uv)
# uv is the sole Python manager on this machine, so the interpreter is resolved
# explicitly instead of inherited from a bare `python3`, which is not
# trustworthy here: it resolves to /opt/homebrew/bin/python3, which exists ONLY
# as a dependency of gcloud-cli/mpv/yt-dlp/vapoursynth/peon-ping, and behind it
# sits Apple's /usr/bin/python3 (3.9.6). Order: `uv python find` (forced to
# managed-only), then uv's ~/.local/bin shim — the shim is what makes this work
# under the 15th-of-month cleanup entry, whose PATH (`~/.local/bin:/usr/bin:/bin`)
# carries the shims but no uv at all.
#
# NOT fatal here, deliberately, and this is the one script in the set where that
# is right: Python is used by exactly one check (payload-baseline orphans) and a
# fatal exit would abort an entire disk sweep over a sub-check. But it must not
# degrade SILENTLY either — the old code swallowed a failed interpreter with
# `2>/dev/null`, which made "no orphans" and "could not look" byte-identical.
# An empty $PYTHON is therefore reported as an explicit REPORT row instead.
resolve_uv_python() {
  local candidate
  if command -v uv >/dev/null 2>&1; then
    candidate="$(UV_PYTHON_PREFERENCE=only-managed uv python find 2>/dev/null || true)"
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then printf '%s' "$candidate"; return 0; fi
  fi
  # Sorted on the MINOR field numerically: a lexical sort puts 3.9 above 3.12.
  candidate="$(printf '%s\n' "$HOME"/.local/bin/python3.* 2>/dev/null \
               | grep -E '/python3\.[0-9]+$' | sort -t. -k2,2n | tail -1)"
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then printf '%s' "$candidate"; return 0; fi
  return 1
}
PYTHON="$(resolve_uv_python || true)"

assert_under_root() {
  local target="$1"
  case "$target" in
    "$ROOT"/*) ;;
    *)
      echo "Error: refusing to act outside root: $target" >&2
      exit 1
      ;;
  esac
}

category_start() {
  CURRENT_CATEGORY="$1"
  CATEGORY_HEADER_PRINTED="false"
}

# Prints a non-action comment line inside the current category, emitting
# the category header first if this is the category's first output.
print_comment() {
  if [ "$CATEGORY_HEADER_PRINTED" = "false" ]; then
    echo "# $CURRENT_CATEGORY"
    CATEGORY_HEADER_PRINTED="true"
  fi
  echo "# $1"
}

# emit VERB PATH REASON TIER  (TIER is "auto" or "confirm")
emit() {
  local verb="$1" path="$2" reason="$3" tier="$4"
  if [ "$CATEGORY_HEADER_PRINTED" = "false" ]; then
    echo "# $CURRENT_CATEGORY"
    CATEGORY_HEADER_PRINTED="true"
  fi
  printf '%s\t%s\t%s\n' "$verb" "$path" "$reason"
  ACTIONS=$((ACTIONS + 1))
  if [ "$tier" = "auto" ]; then
    AUTO_COUNT=$((AUTO_COUNT + 1))
  else
    CONFIRM_COUNT=$((CONFIRM_COUNT + 1))
  fi
}

# ---------------------------------------------------------------------------
# AUTO tier -- ephemeral state, applied without confirmation
# ---------------------------------------------------------------------------

do_telemetry() {
  category_start "telemetry"
  local dir="$ROOT/telemetry"
  [ -d "$dir" ] || return 0
  # "delete ALL files" is read literally: recursive, files only (a stray
  # empty subdirectory left behind is not this category's concern).
  local f
  while IFS= read -r -d '' f; do
    emit "DELETE" "$f" "telemetry spool entry (no retention stated -- delete all)" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$f"
      rm -f -- "$f"
    fi
  done < <(find "$dir" -type f -print0 | sort -z)
}

do_debug() {
  category_start "debug"
  local dir="$ROOT/debug"
  [ -d "$dir" ] || return 0

  local latest_target=""
  if [ -L "$dir/latest" ]; then
    local raw_target
    raw_target="$(readlink "$dir/latest")"
    case "$raw_target" in
      /*) latest_target="$raw_target" ;;
      *) latest_target="$dir/$raw_target" ;;
    esac
  fi

  local f base
  while IFS= read -r -d '' f; do
    base="$(basename "$f")"
    [ "$base" = "latest" ] && continue
    if [ -n "$latest_target" ] && [ "$f" = "$latest_target" ]; then
      continue
    fi
    emit "DELETE" "$f" "stale debug log (keeping latest and its symlink target)" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$f"
      rm -f -- "$f"
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -name '*.txt' -print0 | sort -z)
}

# Converts a ps `etime` value ([[DD-]HH:]MM:SS) to whole seconds.
etime_to_seconds() {
  local raw="$1" days=0 rest
  if [[ "$raw" == *-* ]]; then
    days="${raw%%-*}"
    rest="${raw#*-}"
  else
    rest="$raw"
  fi
  local IFS=':'
  local -a parts
  read -ra parts <<< "$rest"
  local h=0 m=0 s=0
  case "${#parts[@]}" in
    3) h="${parts[0]}"; m="${parts[1]}"; s="${parts[2]}" ;;
    2) m="${parts[0]}"; s="${parts[1]}" ;;
    1) s="${parts[0]}" ;;
  esac
  printf '%s' $(( 10#$days * 86400 + 10#$h * 3600 + 10#$m * 60 + 10#$s ))
}

# Prints the epoch start time of the OLDEST currently-running CLI `claude`
# process (matching commands that ARE "claude" or BEGIN WITH "claude "),
# or nothing if none is running.
#
# NOTE ON SPEC DEVIATION: the plan called for deriving this from
# `ps -Ao etimes=,args=` (elapsed seconds). macOS's BSD ps has no `etimes`
# keyword at all -- only `etime` (the [[DD-]HH:]MM:SS format) is supported
# on this machine (verified: `ps -Ao etimes=,args=` errors with
# "ps: etimes: keyword not found"). This parses `etime` and derives seconds
# itself instead. The GUI app helpers under /Applications/Claude.app are
# excluded implicitly: their command lines start with an absolute path, so
# they never match "claude" or "claude "-prefixed commands.
oldest_claude_cli_start_epoch() {
  local now oldest="" line etime cmd elapsed start
  now="$(date +%s)"
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    etime="${line%% *}"
    cmd="${line#* }"
    case "$cmd" in
      claude|"claude "*) : ;;
      *) continue ;;
    esac
    elapsed="$(etime_to_seconds "$etime")"
    start=$((now - elapsed))
    if [ -z "$oldest" ] || [ "$start" -lt "$oldest" ]; then
      oldest="$start"
    fi
  done < <(ps -Ao etime=,args= 2>/dev/null | sed -E 's/^[[:space:]]+//')
  printf '%s' "$oldest"
}

do_shell_snapshots() {
  category_start "shell-snapshots"
  local dir="$ROOT/shell-snapshots"
  [ -d "$dir" ] || return 0

  local guard_epoch
  guard_epoch="$(oldest_claude_cli_start_epoch)"

  # TRAP (macOS): `/bin/ls -t` does NOT list dotfiles. This category's
  # files aren't dotfiles, but the same "glob explicitly, sort by mtime
  # ourselves" discipline is applied here (see do_backups for the category
  # where this trap actually bites).
  local listing f
  listing="$(
    while IFS= read -r -d '' f; do
      printf '%s\t%s\n' "$(stat -f %m "$f")" "$f"
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type f -print0)
  )"
  [ -z "$listing" ] && return 0

  local sorted idx=0 mtime
  sorted="$(printf '%s\n' "$listing" | sort -t "$(printf '\t')" -k1,1nr)"
  while IFS=$'\t' read -r mtime f; do
    idx=$((idx + 1))
    if [ "$idx" -le "$SHELL_SNAPSHOTS_KEEP" ]; then
      continue
    fi
    # Liveness guard: every running CLI session sources its own snapshot on
    # every shell call, so deleting a live one breaks that session. Protect
    # any snapshot at or after the oldest running CLI process's start time.
    # Inert (guard_epoch empty) if no CLI process is running.
    if [ -n "$guard_epoch" ] && [ "$mtime" -ge "$guard_epoch" ]; then
      continue
    fi
    emit "DELETE" "$f" "stale shell snapshot (keeping newest $SHELL_SNAPSHOTS_KEEP + any live session's)" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$f"
      rm -f -- "$f"
    fi
  done <<< "$sorted"
}

# Generic "entries (files or dirs) older than N days" sweep, used for
# session-env/, file-history/, paste-cache/, and tasks/.
do_older_than() {
  local category="$1" dir="$2" days="$3"
  category_start "$category"
  [ -d "$dir" ] || return 0
  local entry
  while IFS= read -r -d '' entry; do
    emit "DELETE" "$entry" "older than ${days}d" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$entry"
      rm -rf -- "$entry"
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 \( -type f -o -type d \) -mtime "+$days" -print0 | sort -z)
}

do_backups() {
  category_start "backups"
  local dir="$ROOT/backups"
  [ -d "$dir" ] || return 0

  # TRAP (a): backups/ is a LIVE ROLLING BUFFER. The app writes new backup
  # files and rotates old ones away *during* a sweep. "Newest N" is a
  # sweep-time invariant, never a steady state -- so this glob is
  # re-evaluated fresh right here, at the moment this function runs
  # (never from a list captured during an earlier `plan` invocation). A
  # plan/apply diff on this category is expected, not a bug.
  #
  # TRAP (b): `/bin/ls -t` does NOT list dotfiles, and these files are
  # named `.claude.json.backup.*` -- so the obvious `ls -t | tail -n +3`
  # is a silent no-op. Glob `.claude.json.backup.*` explicitly and sort by
  # mtime ourselves.
  local listing f
  listing="$(
    while IFS= read -r -d '' f; do
      printf '%s\t%s\n' "$(stat -f %m "$f")" "$f"
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type f -name '.claude.json.backup.*' -print0)
  )"
  [ -z "$listing" ] && return 0

  local sorted idx=0 mtime
  sorted="$(printf '%s\n' "$listing" | sort -t "$(printf '\t')" -k1,1nr)"
  while IFS=$'\t' read -r mtime f; do
    idx=$((idx + 1))
    [ "$idx" -le "$BACKUPS_KEEP" ] && continue
    emit "DELETE" "$f" "old backup (keeping newest $BACKUPS_KEEP)" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$f"
      rm -f -- "$f"
    fi
  done <<< "$sorted"
}

do_changelog() {
  category_start "changelog"
  local f="$ROOT/cache/changelog.md"
  [ -f "$f" ] || return 0
  emit "DELETE" "$f" "regenerable cache file" "auto"
  if [ "$MODE" = "apply" ]; then
    assert_under_root "$f"
    rm -f -- "$f"
  fi
}

# Prints, one per line and deduplicated, the StandardOutPath and
# StandardErrorPath of every com.example.* plist, with the directory part
# canonicalized so it compares equal to paths built from $ROOT.
plist_log_paths() {
  local p key raw dir
  for p in "$LAUNCH_AGENTS_DIR/$JOB_PLIST_PREFIX"*.plist; do
    [ -f "$p" ] || continue
    for key in StandardOutPath StandardErrorPath; do
      raw="$(plutil -extract "$key" raw -o - "$p" 2>/dev/null)" || continue
      [ -n "$raw" ] || continue
      dir="$(cd "$(dirname "$raw")" 2>/dev/null && pwd -P)" || dir="$(dirname "$raw")"
      printf '%s\n' "$dir/$(basename "$raw")"
    done
  done | sort -u
}

# Cuts a log to its last JOB_LOG_KEEP_LINES lines WITHOUT changing its mtime.
#
# The mtime is load-bearing: jobs-inventory.sh reads a log's age as the job's
# last-run signal -- a dead agent never exits with an error, it goes quiet --
# so a truncation that bumped the mtime would make every rotated job read as
# having run today. The reference is taken BEFORE the log is touched.
#
# Rewritten in place (same inode), never replaced by a mv: launchd holds the
# log open in append mode for a running job, and a replaced file would take
# that job's further output into an unlinked inode.
truncate_keep_mtime() {
  local log="$1" ref tail_tmp
  ref="$(mktemp -t disk-hygiene-ref)"
  tail_tmp="$(mktemp -t disk-hygiene-tail)"
  touch -r "$log" "$ref"
  tail -n "$JOB_LOG_KEEP_LINES" "$log" > "$tail_tmp"
  cat "$tail_tmp" > "$log"
  touch -r "$ref" "$log"
  rm -f -- "$ref" "$tail_tmp"
}

do_job_logs() {
  category_start "job-logs"

  # The plists are the only authority on which logs are job logs. Without
  # them nothing can be told apart, so say so rather than printing nothing
  # -- an empty glob is indistinguishable from a wiped LaunchAgents dir.
  local plist_count=0 p
  for p in "$LAUNCH_AGENTS_DIR/$JOB_PLIST_PREFIX"*.plist; do
    if [ -f "$p" ]; then plist_count=$((plist_count + 1)); fi
  done
  if [ "$plist_count" -eq 0 ] || ! command -v plutil >/dev/null 2>&1; then
    emit "REPORT" "$LAUNCH_AGENTS_DIR" "job-log rotation SKIPPED -- no readable ${JOB_PLIST_PREFIX}*.plist (or no plutil); this is not a clean result" "confirm"
    return 0
  fi

  local known log lines
  known="$(plist_log_paths)"
  while IFS= read -r log; do
    [ -n "$log" ] || continue
    case "$log" in
      "$ROOT"/*) ;;
      *) print_comment "not rotated (outside $ROOT): $log"; continue ;;
    esac
    [ -f "$log" ] || continue
    lines="$(wc -l < "$log" | tr -d ' ')"
    [ "$lines" -gt "$JOB_LOG_TRUNCATE_ABOVE_LINES" ] || continue
    emit "TRUNCATE" "$log" "$lines lines > $JOB_LOG_TRUNCATE_ABOVE_LINES -> keep last $JOB_LOG_KEEP_LINES, mtime preserved" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$log"
      truncate_keep_mtime "$log"
    fi
  done <<< "$known"

  # Logs no plist writes: reported, NEVER touched. Some have a live writer
  # that is not a LaunchAgent (the Claude Code daemon writes daemon.log, a
  # script can keep its own log); others are leftovers of retired jobs. The
  # owner tells them apart. A comment, not a REPORT action: a row that can
  # never be acted on for daemon.log would sit in cleanup-cron's owner-action
  # count every month and teach the owner to skip that count.
  local f
  while IFS= read -r -d '' f; do
    # Here-string, not a pipe: under pipefail an early-exiting grep -q can
    # SIGPIPE the printf and read a match as a miss.
    grep -Fxq -- "$f" <<< "$known" && continue
    print_comment "not written by any ${JOB_PLIST_PREFIX}* plist, left untouched: $f"
  done < <(find "$ROOT" -mindepth 1 -maxdepth 1 -type f -name '*.log' -print0 | sort -z)
}

is_plans_hold() {
  local name="$1" pattern
  for pattern in "${PLANS_HOLD_PATTERNS[@]}"; do
    case "$name" in
      $pattern) return 0 ;;
    esac
  done
  return 1
}

do_plans_archive() {
  category_start "plans"
  local dir="$ROOT/plans"
  [ -d "$dir" ] || return 0
  # AUTO tier, but never deletes. Never touches anything already under
  # plans/archive/ (find is -maxdepth 1 here and skips archive/ itself).
  #
  # Every top-level entry is a candidate, not only *.md: a scratch folder or
  # a measurements .json filtered out by name would sit in plans/ forever. A
  # directory is only as old as its newest entry, so a folder still being
  # worked in is kept even when the folder's own mtime is old.
  local f base year dest
  while IFS= read -r -d '' f; do
    base="$(basename "$f")"
    is_plans_hold "$base" && continue
    if [ -d "$f" ] && [ -n "$(find "$f" ! -mtime "+$PLANS_ARCHIVE_DAYS" -print -quit)" ]; then
      continue
    fi
    if [[ "$base" =~ ^([0-9]{4})-[0-9]{2}-[0-9]{2}- ]]; then
      year="${BASH_REMATCH[1]}"
    else
      year="$(date -r "$(stat -f %m "$f")" +%Y)"
    fi
    dest="$dir/archive/$year"
    # A same-name entry already in the archive would be overwritten by a file
    # mv, or receive a directory INSIDE it -- either way a plan is lost.
    if [ -e "$dest/$base" ]; then
      print_comment "not archived, $dest/$base already exists: $f"
      continue
    fi
    emit "ARCHIVE" "$f" "older than ${PLANS_ARCHIVE_DAYS}d -> $dest/$base" "auto"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$f"
      assert_under_root "$dest"
      mkdir -p -- "$dest"
      mv -- "$f" "$dest/$base"
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 ! -name archive ! -name '.*' \
             \( \( -type f -mtime "+$PLANS_ARCHIVE_DAYS" \) -o -type d \) -print0 | sort -z)
}

# ---------------------------------------------------------------------------
# CONFIRM tier -- reported in `plan`, applied only behind a flag
# ---------------------------------------------------------------------------

# Replaces every non-alphanumeric character with "-", one for one (no run
# collapsing). Used both to forward-encode a live path AND to normalize an
# existing projects/ directory name before comparing -- this is required
# because the encoding scheme changed between CLI versions: some dirs
# encode "." as "-", others keep the literal ".". Applying this same
# character-wise transform to both sides makes them comparable regardless
# of which scheme produced the on-disk name.
normalize_encode() {
  printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'
}

# Candidate live paths, encoded forward from reality (never by decoding a
# projects/ dir name, which is lossy): ~/.claude, ~/Dev, every immediate
# subdirectory of ~/Dev, and every worktree path reported by
# `git worktree list --porcelain` run inside each git repo under ~/Dev.
collect_live_project_paths() {
  printf '%s\n' "$HOME/.claude"
  printf '%s\n' "$HOME/Dev"
  local sub
  while IFS= read -r -d '' sub; do
    printf '%s\n' "$sub"
    if git -C "$sub" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$sub" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10)}'
    fi
  done < <(find "$HOME/Dev" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
}

# A session can start anywhere (a Drive mount, an iCloud folder, a plugin
# checkout), and those paths cannot be enumerated forward. Each transcript
# records the directory it ran in, so a dir is also live when one of its
# transcripts, a subagent's included, names a directory that still exists.
#
# A recorded directory that is absent is not always gone: an unplugged
# volume, a cloud provider that is not running, and a folder this process may
# not read (a LaunchAgent's bash cannot list iCloud Drive) all look the same.
# Under those roots the answer is "stale" only when the nearest ancestor that
# still exists lists something; otherwise it is unknown, and unknown is never
# deleted.
cwd_is_unknowable() {
  local root anc
  for root in "/Volumes" "$HOME/Library/CloudStorage" "$HOME/Library/Mobile Documents" \
              "$HOME/Desktop" "$HOME/Documents" "$HOME/Downloads"; do
    case "$1" in
      "$root"/*)
        # Nearest ancestor that exists. A provider that is offline can still
        # show its top level, so the mount point alone answers nothing.
        anc="$(dirname "$1")"
        while [ "$anc" != "$root" ] && [ ! -d "$anc" ]; do
          anc="$(dirname "$anc")"
        done
        # Hidden files do not count: Finder leaves a .DS_Store in an offline
        # provider folder.
        if [ "$anc" != "$root" ] && [ -n "$(find "$anc" -mindepth 1 -maxdepth 1 ! -name ".*" -print -quit 2>/dev/null)" ]; then
          return 1
        fi
        return 0
        ;;
    esac
  done
  return 1
}

# Prints one verdict for a projects/ dir:
#   live    -- a transcript names a directory that exists;
#   stale   -- every recorded directory is absent, and none is unknowable;
#   unknown -- a recorded directory cannot be answered for, a transcript
#              records no directory, or a file could not be read;
#   empty   -- no transcript at all (a plugin log is not one): nothing here
#              says anything.
# Lines are read raw and parsed one by one, so a truncated record does not
# hide the ones after it; the first 200 records of a file are enough. With -R
# a malformed line is not an error, so a non-zero jq means the file itself
# could not be read.
project_liveness() {
  local f cwd files=0 recorded=0 unreadable=0 verdict="stale"
  while IFS= read -r -d "" f; do
    cwd="$(jq -rnR '[limit(200; inputs | fromjson? | objects)] as $o | (first($o[] | .cwd | strings | select(. != ""))) // (if any($o[]; has("sessionId") or has("uuid") or has("type")) then "?" else empty end)' "$f" 2>/dev/null)" || { unreadable=$((unreadable + 1)); continue; }
    # No answer: not a transcript (a plugin log, a file of garbage).
    [ -n "$cwd" ] || continue
    files=$((files + 1))
    # A transcript that records no directory: evidence of a session, not of where.
    [ "$cwd" != "?" ] || continue
    recorded=$((recorded + 1))
    if [ -d "$cwd" ]; then
      echo "live"
      return 0
    fi
    if cwd_is_unknowable "$cwd"; then
      verdict="unknown"
    fi
  done < <(find "$1" -mindepth 1 -type f -name "*.jsonl" -print0 2>/dev/null)
  if [ "$unreadable" -gt 0 ]; then
    verdict="unknown"
  elif [ "$files" -eq 0 ]; then
    verdict="empty"
  elif [ "$recorded" -eq 0 ]; then
    verdict="unknown"
  fi
  echo "$verdict"
}

# With no transcript, the dir name is the only clue. It cannot be decoded
# for certain (a hyphen in a folder name reads as a separator), but a naive
# decode that lands on an existing directory is reason enough to keep the
# dir: the mistake can only err toward keeping.
project_name_decodes_to_existing_dir() {
  local name="$1" path
  path="$(printf '%s' "$name" | sed -e 's|--|/.|g' -e 's|-|/|g')"
  [ -n "$path" ] && [ -d "$path" ]
}

do_projects() {
  # Only compute/report this category in plan mode, or in apply mode when
  # its flag was passed -- an unset flag means this category is not
  # performed at all, so it prints nothing.
  if [ "$MODE" = "apply" ] && [ "$YES_PROJECTS" != "true" ]; then
    return 0
  fi
  category_start "projects"
  local dir="$ROOT/projects"
  [ -d "$dir" ] || return 0

  # Without jq the recorded-directory check cannot run, and a dir it would
  # have kept must not be planned: report and stop, never delete on a guess.
  if ! command -v jq >/dev/null 2>&1; then
    emit "REPORT" "$dir" "stale transcript dir check SKIPPED -- no jq; this is not a clean result" "confirm"
    return 0
  fi

  local live_encoded
  live_encoded="$(collect_live_project_paths | while IFS= read -r p; do printf '%s\n' "$(normalize_encode "$p")"; done | sort -u)"

  # Kept dirs are comments, not rows: a row nobody can act on would sit in
  # cleanup-cron's owner-action count every month (see do_job_logs).
  local entry base norm unknown=0 kept_memory=""
  while IFS= read -r -d '' entry; do
    base="$(basename "$entry")"
    norm="$(normalize_encode "$base")"
    if printf '%s\n' "$live_encoded" | grep -Fxq -- "$norm"; then
      continue
    fi
    local verdict reason="stale transcript dir (no matching live path)"
    verdict="$(project_liveness "$entry")"
    case "$verdict" in
      live) continue ;;
      unknown) unknown=$((unknown + 1)); continue ;;
      # Not "stale": with no transcript nothing says the folder is gone. A
      # shell whose name still decodes to a folder is left alone: the next
      # session there would recreate it, and the row would return monthly.
      empty)
        if project_name_decodes_to_existing_dir "$base"; then
          continue
        fi
        reason="empty transcript dir (no transcript, no auto-memory)"
        ;;
    esac
    # Auto-memory is never deleted here, whatever the liveness answer: it is
    # the one thing in projects/ that no transcript retention can rebuild.
    if [ -n "$(find "$entry/memory" -type f -print -quit 2>/dev/null)" ]; then
      kept_memory="$kept_memory $base"
      continue
    fi
    emit "DELETE" "$entry" "$reason" "confirm"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$entry"
      rm -rf -- "$entry"
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)

  if [ "$unknown" -gt 0 ]; then
    print_comment "projects: $unknown dir(s) kept -- their recorded folder cannot be answered for right now (a volume, a cloud mount, a protected folder, an unreadable or directory-less transcript); that is unknown, not stale"
  fi
  if [ -n "$kept_memory" ]; then
    print_comment "projects: kept, no live path but auto-memory inside (remove by hand only if the folder is gone for good):$kept_memory"
  fi
}

do_payload_baselines() {
  category_start "payload-baselines"
  local dir="$ROOT/payload-baselines"
  [ -d "$dir" ] || return 0

  # REPORTED, NEVER DELETED -- and deliberately NOT age-based.
  #
  # These are the push-build-gate's memory: `last` and `first_seen` byte sizes
  # per route. Deleting a baseline for a LIVE repo does not free meaningful
  # space (they are ~300 B) and silently destroys the ratchet -- the next push
  # re-baselines at whatever the current, possibly already-bloated, size is and
  # reports nothing. An expiry here would quietly disarm the guard that exists
  # because two production sites blew their hosting limits.
  #
  # So the only thing worth surfacing is an ORPHAN: a baseline whose repo is no
  # longer on disk. Reported rather than removed, following the same rule as
  # orphan marketplaces -- the owner decides.
  # A check that could not run must never read as a check that passed: without
  # an interpreter this loop would parse nothing, find no orphans, and print
  # the reassuring "no orphans" line below. Say so instead and stop.
  if [ -z "$PYTHON" ]; then
    emit "REPORT" "$dir" "payload-baseline orphan check SKIPPED -- no uv-managed Python (run \`uv python install 3.12\`); this is not a clean result" "confirm"
    return 0
  fi

  local f repo orphans=0
  while IFS= read -r f; do
    repo="$("$PYTHON" -c "
import json,sys
try: print(json.load(open(sys.argv[1])).get('repo',''))
except Exception: print('')" "$f" 2>/dev/null)"
    if [ -n "$repo" ] && [ ! -d "$repo" ]; then
      emit "REPORT" "$f" "baseline for a repo no longer on disk ($repo) -- delete only if that repo is gone for good" "confirm"
      orphans=$((orphans + 1))
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -name '*.json' -print | sort)

  if [ "$orphans" -eq 0 ]; then
    print_comment "payload-baselines: $(find "$dir" -name '*.json' | wc -l | tr -d ' ') baseline(s), no orphans -- nothing to do (never expired by age, see comment in script)"
  fi
}

do_plugins() {
  if [ "$MODE" = "apply" ] && [ "$YES_PLUGINS" != "true" ]; then
    return 0
  fi
  category_start "plugins"
  local plugins_dir="$ROOT/plugins"
  [ -d "$plugins_dir" ] || return 0

  # plugins/cache/temp_git_* -- safe to delete.
  local entry
  while IFS= read -r -d '' entry; do
    emit "DELETE" "$entry" "stale plugin cache temp dir" "confirm"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$entry"
      rm -rf -- "$entry"
    fi
  done < <(find "$plugins_dir/cache" -mindepth 1 -maxdepth 1 -type d -name 'temp_git_*' -print0 2>/dev/null | sort -z)

  # Directory names containing whitespace anywhere under plugins/.
  while IFS= read -r -d '' entry; do
    emit "DELETE" "$entry" "plugin directory name contains whitespace" "confirm"
    if [ "$MODE" = "apply" ]; then
      assert_under_root "$entry"
      rm -rf -- "$entry"
    fi
  done < <(find "$plugins_dir" -type d -name '* *' -print0 2>/dev/null | sort -z)

  # Marketplaces with no enabled plugin -- REPORT only, NEVER delete.
  # Deleting the marketplace directory alone does not work:
  # plugins/known_marketplaces.json re-clones it on the next session; it
  # must be deregistered through the CLI first. Never report
  # claude-plugins-official: it is a hardcoded built-in.
  local marketplaces_dir="$plugins_dir/marketplaces"
  if [ -d "$marketplaces_dir" ]; then
    local real_claude_dir=""
    real_claude_dir="$(cd "$HOME/.claude" 2>/dev/null && pwd -P)" || real_claude_dir=""
    if ! command -v claude >/dev/null 2>&1 || [ "$ROOT" != "$real_claude_dir" ]; then
      print_comment "skipped marketplace enabled-plugin check: requires the claude CLI and the real ~/.claude"
    else
      local enabled_marketplaces
      enabled_marketplaces="$(
        claude plugin list 2>/dev/null | awk '
          /❯/ { line=$0; sub(/^.*❯[[:space:]]*/,"",line); current=line }
          /Status:/ && /enabled/ { print current }
        ' | sed -E 's/.*@//'
      )"
      local mdir mname
      while IFS= read -r -d '' mdir; do
        mname="$(basename "$mdir")"
        [ "$mname" = "claude-plugins-official" ] && continue
        if printf '%s\n' "$enabled_marketplaces" | grep -Fxq -- "$mname"; then
          continue
        fi
        emit "REPORT" "$mdir" "no enabled plugin -> run: claude plugin marketplace remove $mname (then delete)" "confirm"
      done < <(find "$marketplaces_dir" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
    fi
  fi
}

main() {
  do_telemetry
  do_debug
  do_shell_snapshots
  do_older_than "session-env" "$ROOT/session-env" "$SESSION_ENV_DAYS"
  do_backups
  do_older_than "file-history" "$ROOT/file-history" "$FILE_HISTORY_DAYS"
  do_older_than "paste-cache" "$ROOT/paste-cache" "$PASTE_CACHE_DAYS"
  do_older_than "tasks" "$ROOT/tasks" "$TASKS_DAYS"
  do_older_than "session-watch" "$ROOT/state/session-watch" "$SESSION_WATCH_DAYS"
  do_changelog
  do_job_logs
  do_plans_archive
  do_payload_baselines
  do_projects
  do_plugins

  echo "SUMMARY actions=$ACTIONS auto=$AUTO_COUNT confirm=$CONFIRM_COUNT"
}

main

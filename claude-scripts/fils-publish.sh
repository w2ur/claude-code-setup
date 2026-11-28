#!/usr/bin/env bash
# vigie: notifie-sa-sortie-1 (its exit 1 sends its own notification; vigie keeps it out of the band)
# fils-publish.sh — refreshes the threads graph heading {portfolio-site-url}/lettre/
# (src/data/fils.json) from the writings graph, and pushes it when it changed.
#
# Chained by graphe.sh, never scheduled on its own: it runs right after a graphe run whose
# journal line says the graph was built and published (« publication: faite », nodes above
# zero). Same LaunchAgent, same GUI session (keychain for `git push`, vault access), and no
# race on a graphe.json half-written after the Mac slept through two separate slots.
#
# It never works in the owner's checkout (which may sit on any branch): it keeps a DETACHED
# worktree of that repo at $WORKTREE, forced back to origin/main on every run (whatever an
# earlier run left behind), `clean -fd`, not `-fdx`, so node_modules survives between runs;
# `npm ci` runs when node_modules was not installed for the current lockfile (a stamp written
# after a successful install, so a disk sweep or a failed install is retried).
#
# One run holds a lock (.lock, mkdir, reclaimed after LOCK_STALE_S): a manual run
# beside the scheduled one would otherwise share the worktree and push what its gate never saw.
#
# Sequence, at most twice: fetch → force the worktree to origin/main → install if needed →
# `npm run fils:sync` (its own guards, nothing written on either: exit 1 for a finding, a graph
# halved or a refused numbering; exit 2 for could-not-run, an empty graph or a failed read; an
# unchanged content writes nothing) → if fils.json
# changed: refuse when any other TRACKED path is dirty, then `check && test && build && test`,
# commit fils.json alone, push HEAD:main. A rejected push (lettre-sync or the owner pushed
# meanwhile) is never rebased: the second pass starts again from the new origin/main, so
# what lands on main is always exactly what the gate checked. Every network, install and
# gate step has a time limit (perl alarm; launchd has none, and a hang would also stop the
# graphe job it is chained to).
#
# Exit codes, portfolio convention: 0 healthy (pushed, or nothing changed) · 1 a finding
# (the sync found the sources contradicting each other, the gate failed, or the push still
# failed) · 2 could not run (a missing binary, the worktree unusable, the sync could not run).
# 1 and 2 notify through notifier.sh with counts only:
# the topic is PUBLIC, so never a thread label, a title or a path. A push notifies once
# with the counts and the number of new threads. Every run ends with one timestamped
# summary line, so the log's age stays a liveness signal.
#
# DRY RUNS: always set FILS_WORKTREE to a scratch directory (and FILS_REPO to a clone, FILS_NOTIFIER
# to a stub). The default worktree is the real one, which every run resets --hard to origin/main.
# Test overrides: FILS_REPO (the repo the worktree belongs to), FILS_WORKTREE, FILS_REMOTE
# (default origin), FILS_NOTIFIER, FILS_SYNC_CMD, FILS_GATE_CMD and FILS_INSTALL_CMD (replace the npm calls),
# FILS_NO_NPM_CI=1, FILS_DRY=1 (sync, report, never commit or push), FILS_GATE_S. FILS_VAULT and
# FILS_JOURNAL pass through to the sync.
set -euo pipefail
NODE_DIR="/Users/{username}/.local/share/fnm/aliases/default/bin"
export PATH="$NODE_DIR:/Users/{username}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"
REPO="${FILS_REPO:-/Users/{username}/Dev/{portfolio-site}}"
WORKTREE="${FILS_WORKTREE:-/Users/{username}/.local/share/wrp-fils}"
REMOTE="${FILS_REMOTE:-origin}"
NOTIFIER="${FILS_NOTIFIER:-/Users/{username}/.claude/scripts/notifier.sh}"
SYNC_CMD="${FILS_SYNC_CMD:-npm run --silent fils:sync}"
GATE_CMD="${FILS_GATE_CMD:-npm run --silent check && npm test --silent && npm run --silent build && npm test --silent}"
INSTALL_CMD="${FILS_INSTALL_CMD:-npm ci --silent --no-audit --no-fund}"
SNAPSHOT="src/data/fils.json"
started=$(date +%s)

notify() {
  local f
  f="$(mktemp 2>/dev/null)" || { echo "mktemp failed, no notification" >&2; return 0; }
  printf '%s\n' "$2" > "$f"
  "$NOTIFIER" "$1" "$f" || echo "notifier failed: $?" >&2
  rm -f "$f"
}

# finish <rc> <word>: the one summary line, and the notification on 1 or 2.
finish() {
  local rc="$1" word="$2"
  if [ "$rc" -ne 0 ]; then notify "fils: exit $rc" "$word"; fi
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) fils-publish exit $rc: $word, $(( $(date +%s) - started ))s"
  exit "$rc"
}

# bounded <seconds> <cmd…>: the command, killed after <seconds> (exit 142). launchd has no
# timeout, and this script runs inside the graphe job, so a hang here would stop that too.
# The command runs in its own process group, and the whole group is killed (TERM, then KILL),
# so no npm, node or git child outlives the limit and keeps writing after the lock is gone.
bounded() {
  local s="$1"; shift
  perl -e '
    my $t = shift @ARGV;
    my $pid = fork() // exit 127;
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV or exit 127; }
    local $SIG{ALRM} = sub { kill "TERM", -$pid; sleep 2; kill "KILL", -$pid; waitpid($pid, 0); exit 142; };
    alarm $t;
    waitpid($pid, 0);
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
  ' "$s" "$@"
}
NET_S=300; INSTALL_S=900; SYNC_S=300; GATE_S="${FILS_GATE_S:-1800}"; LOCK_STALE_S=10800

for bin in node npm git jq perl; do
  command -v "$bin" >/dev/null 2>&1 || finish 2 "$bin introuvable"
done
[ -d "$REPO/.git" ] || finish 2 "dépôt introuvable"

# One run at a time. mkdir is atomic; a lock older than LOCK_STALE_S (a run killed by a
# reboot) is reclaimed, since no healthy run lasts that long.
LOCK="$WORKTREE.lock"
mkdir -p "$(dirname "$WORKTREE")"
if ! mkdir "$LOCK" 2>/dev/null; then
  age=$(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || date +%s) ))
  if [ "$age" -gt "$LOCK_STALE_S" ]; then
    rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || finish 2 "verrou impossible"
  else
    finish 2 "un autre passage est en cours"
  fi
fi
ERRF="$(mktemp 2>/dev/null)" || { rmdir "$LOCK"; finish 2 "mktemp impossible"; }
trap 'rm -rf "$LOCK" "$ERRF"' EXIT

# The worktree: created once, detached.
if [ ! -e "$WORKTREE/.git" ]; then
  bounded "$NET_S" git -C "$REPO" fetch --quiet "$REMOTE" main || finish 2 "fetch impossible"
  # A worktree directory deleted by hand or by a sweep stays registered until pruned.
  git -C "$REPO" worktree prune >/dev/null 2>&1 || true
  git -C "$REPO" worktree add --quiet --detach "$WORKTREE" "$REMOTE/main" >/dev/null 2>&1 || finish 2 "worktree impossible"
fi
cd "$WORKTREE" || finish 2 "worktree illisible"
STAMP="node_modules/.fils-publish-lock"

for pass in 1 2; do
  bounded "$NET_S" git fetch --quiet "$REMOTE" main || finish 2 "fetch impossible"
  # Whatever an earlier pass or run left (a failed gate's fils.json, a commit never pushed),
  # it is thrown away: --force first, so a dirty tracked file can never wedge the checkout.
  git rebase --abort >/dev/null 2>&1 || true
  git checkout --quiet --force --detach "$REMOTE/main" || finish 2 "checkout impossible"
  git reset --quiet --hard "$REMOTE/main" || finish 2 "reset impossible"
  git clean --quiet -fd || finish 2 "clean impossible"
  # dist/ is ignored, so it survives the clean: a build from an earlier run would be tested
  # against the new snapshot before this run rebuilds it, and fail every day from then on.
  rm -rf dist

  # npm ci when node_modules was not installed for this lockfile: the stamp is written only
  # after a successful install, so a failed one is retried on the next run.
  lock_hash="$(git hash-object package-lock.json 2>/dev/null || echo none)"
  if [ "${FILS_NO_NPM_CI:-}" != 1 ] && [ "$(cat "$STAMP" 2>/dev/null || true)" != "$lock_hash" ]; then
    rm -f "$STAMP"
    bounded "$INSTALL_S" sh -c "$INSTALL_CMD" >/dev/null 2>&1 || finish 2 "npm ci impossible"
    printf '%s\n' "$lock_hash" > "$STAMP"
  fi

  old_threads="$(jq -r '.threads[].id' "$SNAPSHOT" 2>/dev/null | LC_ALL=C sort || true)"
  sync_rc=0
  bounded "$SYNC_S" sh -c "$SYNC_CMD" 2>"$ERRF" || sync_rc=$?
  cat "$ERRF" >&2
  [ "$sync_rc" -ne 142 ] || finish 2 "sync hors délai"
  # node and npm also exit 1 on a crash, a missing module or a missing script: a 1 is a finding only
  # when the sync said so itself, with the line it prints before returning its own exit 1.
  if [ "$sync_rc" -eq 1 ]; then
    if grep -q '^\[fils\] refused, nothing written' "$ERRF"; then finish 1 "constat de la sync, rien écrit"; fi
    finish 2 "sync plantée (exit 1)"
  fi
  [ "$sync_rc" -eq 0 ] || finish 2 "sync refusée (exit $sync_rc)"

  # Porcelain, not `git diff`: it also sees a snapshot that main does not track yet. Unchanged
  # on a second pass means someone already pushed this content.
  if [ -z "$(git status --porcelain -- "$SNAPSHOT")" ]; then
    [ "$pass" -eq 1 ] && finish 0 "inchangé"
    finish 0 "inchangé, déjà publié par un autre"
  fi

  # Only the snapshot may have changed among tracked files; untracked build outputs are fine.
  others="$(git diff --name-only -- . ":(exclude)$SNAPSHOT" | wc -l | tr -d ' ')"
  [ "$others" -eq 0 ] || finish 2 "autres fichiers suivis modifiés ($others)"

  counts="$(jq -r '"\(.letters | length) lettres, \(.threads | length) fils, \(.links | length) liens"' "$SNAPSHOT" 2>/dev/null)" \
    || finish 2 "instantané illisible"
  new_threads="$(LC_ALL=C comm -13 <(printf '%s\n' "$old_threads") <(jq -r '.threads[].id' "$SNAPSHOT" | LC_ALL=C sort) | grep -c . || true)"

  if [ "${FILS_DRY:-}" = 1 ]; then finish 0 "à sec, changé : $counts, $new_threads nouveaux fils"; fi

  bounded "$GATE_S" sh -c "$GATE_CMD" >/dev/null 2>&1 || finish 1 "contrôles en échec, rien poussé"
  # The gate may not touch any tracked file but the snapshot: what is committed is what it checked.
  others="$(git diff --name-only -- . ":(exclude)$SNAPSHOT" | wc -l | tr -d ' ')"
  [ "$others" -eq 0 ] || finish 2 "le contrôle a modifié $others fichiers suivis"
  git add -- "$SNAPSHOT"
  # useConfigOnly: without a configured identity git would invent one from the passwd name and
  # the hostname, and publish it; it must refuse instead (exit 2, « commit impossible »).
  git -c user.useConfigOnly=true commit --quiet -m "chore(fils): the letter's threads, $(date +%Y-%m-%d)" -- "$SNAPSHOT" || finish 2 "commit impossible"

  # --no-follow-tags: the worktree shares the owner's tags, and his global push.followTags
  # would publish any local annotated tag (and its message) with the snapshot.
  if bounded "$NET_S" git push --quiet --no-follow-tags "$REMOTE" HEAD:main 2>/dev/null; then
    notify "fils: publié" "$counts, $new_threads nouveaux fils"
    finish 0 "publié : $counts, $new_threads nouveaux fils"
  fi
  # Rejected: someone pushed meanwhile. The next pass starts over from the new main.
done
finish 1 "push refusé deux fois"

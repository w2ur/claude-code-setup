#!/usr/bin/env bash
# vigie: notifie-sa-sortie-1 (its exit 1 sends its own notification; vigie keeps it out of the band)
# cleanup-cron.sh
#
# Unattended weekly wrapper around disk-hygiene.sh's AUTO tier.
#
# Why a script and not `claude -p "/cleanup"`: /cleanup's Steps 1-4 make
# git commits in project repos and can trigger /sync-setup, and its CONFIRM
# tier is interactive by design (it asks the owner before touching
# projects/ or plugins/ entries) -- none of that is safe to run unattended
# unattended. This wrapper covers Step 0's AUTO tier only: plan, apply
# (AUTO tier, no --yes-* flags), verify, check free space, and report.
#
# Deterministic: no model is ever invoked. The only writes outside $CLAUDE_DIR
# are the package caches, which disk-hygiene.sh cleans through each tool's own
# command.
#
# Usage:
#   cleanup-cron.sh
#
# Honours CLAUDE_DIR the same way disk-hygiene.sh does, so this can be
# exercised against a dirtied copy for testing. HYGIENE_SCRIPT overrides the
# disk-hygiene.sh it runs, NOTIFIER_BIN the notifier and DF_BIN df (tests).
#
# Exit codes (portfolio convention): 0 healthy; 1 a finding (the sweep did not
# converge, or free space is under the floor after it); 2 could not run or
# measured nothing (hygiene script missing; the finished-job or scratch sweep
# reported SKIPPED; plan, apply or the verify pass
# failed or ended with no SUMMARY line; free space unreadable; push-text.sh
# unloadable; notifier missing; any unexpected set -e death) -- unknown, never
# "healthy".
#
# Notification: a run pushes ONE message through notifier.sh on any non-zero
# exit, from the EXIT trap so no exit path after the guards skips it. The two
# refusals for a missing push-text.sh or a missing notifier exit 2 BEFORE the
# trap exists and push nothing (they cannot); only vigie's job-unknown shows
# them. The topic is PUBLIC: the message carries the job name, the exit code
# cause words and a number of GB only, never a path. The job runs weekly, on
# the day and hour of scripts/launchd/com.example.cleanup.plist.
set -euo pipefail

CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"

# Derive the sibling disk-hygiene.sh path from this script's own location
# rather than hardcoding a user path.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
HYGIENE_SCRIPT="${HYGIENE_SCRIPT:-$SCRIPT_DIR/disk-hygiene.sh}"

# Cause words for the notification (set before each step that can end the run).
FAIL_REASON="unexpected failure"
FINDING=0
ALERT_TITLE="cleanup FAILED"
ALERT_TAIL="The weekly sweep did not complete."
FREE_SPACE_MIN_GB=20 # less than this free after the sweep is a finding
# Without push_text no alert can leave: the wrapper must not run (exit 2 =
# unknown). A failing `.` does not stop bash under set -e here, hence the test.
PUSH_TEXT_LIB="$SCRIPT_DIR/push-text.sh"
# shellcheck disable=SC1090
if [ ! -r "$PUSH_TEXT_LIB" ] || ! . "$PUSH_TEXT_LIB" || ! declare -F push_text >/dev/null; then
  echo "cleanup-cron: cannot load $PUSH_TEXT_LIB -- no alert possible, refusing to run (exit 2 = unknown)" >&2
  exit 2
fi
# push_text returns 0 when its notifier is missing, so without one every alert is
# lost in silence. The path is the helper's own resolution.
if ! declare -F push_text_notifier >/dev/null; then
  PUSH_NOTIFIER=""
else
  PUSH_NOTIFIER="$(push_text_notifier)"
fi
if [ -z "$PUSH_NOTIFIER" ] || [ ! -x "$PUSH_NOTIFIER" ]; then
  echo "cleanup-cron: notifier missing or not executable ($PUSH_NOTIFIER) -- no alert possible, refusing to run (exit 2 = unknown)" >&2
  exit 2
fi
# shellcheck disable=SC2329  # reached only from the EXIT trap
notify_on_exit() {
  local rc=$?
  [ "$rc" -eq 0 ] && return 0
  # Only a deliberate exit 1 is a finding; any other non-zero
  # status (a set -e death included) is "could not run": exit 2, never 1.
  if [ "$rc" -ne 2 ] && [ "${FINDING:-0}" -ne 1 ]; then rc=2; fi
  push_text "$ALERT_TITLE (exit $rc)" \
    "cleanup exited $rc: $FAIL_REASON. $ALERT_TAIL See the job log." high
  exit "$rc"
}
trap notify_on_exit EXIT

# A plan whose last line is not a SUMMARY measured nothing: unknown (exit 2),
# never a convergence finding. $1 = pass name, $2 = its output, $3 = fields.
require_summary() {
  if ! printf '%s\n' "$2" | tail -1 | grep -Eq "^SUMMARY .*$3"; then
    FAIL_REASON="the $1 output had no SUMMARY line"
    echo "ERROR: $1 output does not end with a SUMMARY line -- nothing measured"
    exit 2
  fi
}

echo "=== $(date '+%Y-%m-%d %H:%M') cleanup-cron ==="

FAIL_REASON="the hygiene script is missing or not executable"
if [ ! -x "$HYGIENE_SCRIPT" ]; then
  echo "ERROR: $HYGIENE_SCRIPT not found or not executable -- aborting"
  exit 2
fi
FAIL_REASON="unexpected failure"

# Free space on the volume of CLAUDE_DIR, in whole GB; fails when unreadable.
free_gb() {
  local kb
  kb="$("${DF_BIN:-df}" -Pk "$CLAUDE_DIR" 2>/dev/null | awk 'NR==2{print $4}')" || return 1
  case "$kb" in ''|*[!0-9]*) return 1 ;; esac
  echo $((kb / 1048576))
}

FREE_BEFORE="$(free_gb)" || FREE_BEFORE="unknown"
echo "free before: $FREE_BEFORE GB"
# du exits non-zero on one unreadable folder; the size is only a log line.
SIZE_BEFORE="$(du -sh "$CLAUDE_DIR" 2>/dev/null | cut -f1)" || true
SIZE_BEFORE="${SIZE_BEFORE:-unknown}"
echo "size before: $SIZE_BEFORE"

echo "[plan]"
FAIL_REASON="the plan step failed"
if ! PLAN_OUTPUT="$(CLAUDE_DIR="$CLAUDE_DIR" "$HYGIENE_SCRIPT" plan)"; then
  printf '%s\n' "$PLAN_OUTPUT"
  echo "ERROR: $HYGIENE_SCRIPT plan exited non-zero"
  exit 2
fi
echo "$PLAN_OUTPUT"
require_summary "plan" "$PLAN_OUTPUT" 'auto=[0-9]+'

echo "[apply]"
FAIL_REASON="the apply step failed"
if ! APPLY_OUTPUT="$(CLAUDE_DIR="$CLAUDE_DIR" "$HYGIENE_SCRIPT" apply)"; then
  printf '%s\n' "$APPLY_OUTPUT"
  echo "ERROR: $HYGIENE_SCRIPT apply exited non-zero"
  exit 2
fi
echo "$APPLY_OUTPUT"

echo "[verify]"
FAIL_REASON="the verify pass failed"
if ! VERIFY_OUTPUT="$(CLAUDE_DIR="$CLAUDE_DIR" "$HYGIENE_SCRIPT" plan)"; then
  printf '%s\n' "$VERIFY_OUTPUT"
  echo "ERROR: $HYGIENE_SCRIPT plan (verify pass) exited non-zero"
  exit 2
fi
echo "$VERIFY_OUTPUT"
require_summary "verify pass" "$VERIFY_OUTPUT" 'auto=[0-9]+ confirm=[0-9]+'
FAIL_REASON="unexpected failure after the verify pass"

VERIFY_AUTO="$(printf '%s\n' "$VERIFY_OUTPUT" | tail -1 | sed -E 's/.*auto=([0-9]+).*/\1/')"
NOT_CONVERGED=0
if [ "$VERIFY_AUTO" != "0" ]; then
  echo "WARNING: sweep did not converge -- verify pass still reports auto=$VERIFY_AUTO (expected 0)"
  NOT_CONVERGED=1
fi

SIZE_AFTER="$(du -sh "$CLAUDE_DIR" 2>/dev/null | cut -f1)" || true
SIZE_AFTER="${SIZE_AFTER:-unknown}"
echo "size: $SIZE_BEFORE -> $SIZE_AFTER"
FAIL_REASON="free space could not be read"
if ! FREE_AFTER="$(free_gb)"; then
  echo "ERROR: free space could not be read -- unknown"
  exit 2
fi
echo "free: $FREE_BEFORE GB -> $FREE_AFTER GB"
FAIL_REASON="unexpected failure after the verify pass"

# The SUMMARY's confirm= count ALREADY includes REPORT-verb lines --
# disk-hygiene.sh emits them with tier "confirm" (marketplaces with no
# enabled plugin). Do not add REPORT lines on top of it; that inflates the
# owner-action count in an unattended log, which is exactly the kind of
# wrong number nobody is present to sanity-check.
PENDING_COUNT="$(printf '%s\n' "$VERIFY_OUTPUT" | tail -1 | sed -E 's/.*confirm=([0-9]+).*/\1/')"

# What only the apply pass says: a removal that left something behind, and a
# kept repository, which drops out of the verify pass once the junk removed
# beside it has given the folder a new date.
VERIFY_ROWS="$(printf '%s\n' "$VERIFY_OUTPUT" | awk -F'\t' '$1 == "REPORT" { print "  " $1 "\t" $2 }')"
APPLY_ONLY="$(printf '%s\n' "$APPLY_OUTPUT" | awk -F'\t' '$1 == "REPORT" && $3 ~ /^left behind|holds a git repository$/ { print "  " $1 "\t" $2 }' | grep -Fxv -f <(printf '%s\n' "$VERIFY_ROWS"))" || true
if [ -n "$APPLY_ONLY" ]; then
  echo "owner action: left in place by the apply pass, see to by hand:"
  printf '%s\n' "$APPLY_ONLY"
fi

if [ "$PENDING_COUNT" -eq 0 ]; then
  [ -n "$APPLY_ONLY" ] || echo "owner action: none"
else
  echo "owner action: $PENDING_COUNT item(s) need a human confirmation -- run /cleanup interactively. Pending paths:"
  printf '%s\n' "$VERIFY_OUTPUT" | awk -F'\t' '$1 == "DELETE" || $1 == "ARCHIVE" || $1 == "REPORT" { print "  " $1 "\t" $2 }' | grep -v $'\t''$' || true
fi

FAIL_REASON=""
if [ "$NOT_CONVERGED" -eq 1 ]; then
  FAIL_REASON="the sweep did not converge"
fi
if [ "$FREE_AFTER" -lt "$FREE_SPACE_MIN_GB" ]; then
  echo "WARNING: only $FREE_AFTER GB free, under the floor of $FREE_SPACE_MIN_GB GB"
  FAIL_REASON="${FAIL_REASON:+$FAIL_REASON; }only $FREE_AFTER GB free"
  if [ "$NOT_CONVERGED" -eq 0 ]; then
    ALERT_TITLE="cleanup: low disk space"
    ALERT_TAIL="The sweep ran."
  fi
fi
# A sweep that could not tell what is in use did nothing: unknown, not healthy.
if grep -Eq $'^REPORT\t.*sweep SKIPPED' <<< "$APPLY_OUTPUT"$'\n'"$VERIFY_OUTPUT"; then
  echo "WARNING: a finished-job or scratch sweep was SKIPPED"
  FAIL_REASON="${FAIL_REASON:+$FAIL_REASON; }the job or scratch sweep was skipped, what is in use is unknown"
  ALERT_TITLE="cleanup FAILED"
  ALERT_TAIL="The sweep is incomplete."
  exit 2
fi
if [ -n "$FAIL_REASON" ]; then
  FINDING=1
  exit 1
fi

#!/usr/bin/env bash
# vigie: notifie-sa-sortie-1 (its exit 1 sends its own notification; vigie keeps it out of the band)
# Monthly retention for the Umami instance (~/Dev/analytics, Neon Postgres):
# visit data older than RETENTION_MONTHS is deleted, one title is rewritten
# (see error_issue below), and nothing else is touched.
# Owner decision 2026-10-19: 13 months. The privacy notices of the tracked
# sites state the same number; change both together.
#
# Usage: umami-retention.sh [--dry-run]
#   --dry-run  counts what would be deleted in a READ ONLY transaction.
#
# LAUNCHAGENT, NEVER CRONTAB. The connection string lives in the login keychain
# (service `umami-retention`, account $USER). Outside the GUI session `security`
# returns an empty string with no error.
#
# DIRECT HOST ONLY, as for db-backup. A "-pooler." host is rewritten to the
# direct one as a safety net; store the direct string anyway.
#
# TABLES. Visit data, from prisma/schema.prisma of the analytics repo, children
# first, all inside ONE transaction, so a failure rolls everything back. The
# schema declares `relationMode = "prisma"`: the database holds no foreign key
# between these tables, so the order is a convention and the session rule
# below is what keeps a kept row from pointing at a deleted session.
# POSTGRES MODE ONLY. With CLICKHOUSE_URL set the application keeps its events
# in ClickHouse and leaves these tables empty: every old issue would look
# emptied and go. Production sets no such variable (checked 2026-12-22).
#   event_data      by its own created_at, or because its website_event is old
#   website_event   created_at
#   session_data    created_at
#   revenue         created_at
#   session_replay  created_at
#   heatmap_event   created_at
#   session_link    created_at
#   error_event     received_at, NOT created_at. created_at is the visitor's
#                   own clock: the collector refuses one more than five minutes
#                   ahead of the server, but accepts any earlier one, so a
#                   browser set in the past would lose its row early.
#                   received_at is written by the server and is NOT NULL.
#   error_issue     created_at, and only when no error_event row younger than
#                   the cutoff is left for it. Its title is a copy of a
#                   visitor's error message, and the application lists an issue
#                   only through its events, so an emptied one would stay
#                   stored and leave every list. If the error comes back, the
#                   collector recreates the issue under the same id, as
#                   unresolved.
#   error_issue     TITLE REFRESH, the one UPDATE (owner decision 2026-12-22).
#                   The collector writes the title once, from the first event,
#                   and an error that keeps recurring never empties its issue:
#                   the first visitor's message would stay for years. An issue
#                   older than the cutoff that still has events takes its title
#                   from the oldest event kept: name, ': ', message, cut at
#                   the column's length. The collector cuts by UTF-16 units and
#                   Postgres by characters, so a title holding characters
#                   outside the basic plane can be rewritten once, to the same
#                   text cut a little later. Status and dates are not touched.
#   session         created_at, and only when no kept row of website_event,
#                   session_data, revenue, session_replay or error_event still
#                   names it (a session can outlive its first day, and the
#                   application reads these through their session: a replay
#                   without it leaves the list). heatmap_event and session_link
#                   are NOT in the rule: no kept row is hidden when their
#                   session goes (a heatmap row is shown through its visit's
#                   website_event, which keeps the session by itself; a link
#                   is read by its ids), and a heatmap row can carry any date
#                   (see KNOWN LIMIT): one dated in year 9999 would keep its
#                   session for ever.
# NEVER touched: user, website, team, team_user, report, annotation, segment,
# link, pixel, board, share, api_key, app_setting, the two_factor_* tables,
# error_rate_limit (one counter per site, no visitor data),
# session_replay_saved (an owner-pinned marker holding a name and a visit id,
# no visitor data). A row whose created_at is NULL is never deleted on its own
# date, which is unknown; an event_data row still follows its website_event.
# KNOWN LIMIT, not this script's to fix: most of these tables are dated by the
# caller and have no server clock. /api/send accepts a `timestamp` up to 2038
# and stores the visit under it: session, website_event, event_data,
# session_data, revenue, session_link. /api/record stores a heatmap_event under
# any date at all. Only session_replay and error_event (received_at) are dated
# by the server. A row dated in the future is not old and stays; a
# website_event, session_data or revenue row so dated keeps its session with
# it, until 2038 at most; a row dated in the past goes early.
# No batching: the instance is a handful of low-traffic sites and one
# all-or-nothing transaction is worth more than smaller statements. Revisit if
# a first real run shows tens of thousands of rows per table.
#
# TWO PASSES. Every run first sends the counting form of each statement in a
# READ ONLY transaction. It shares its predicates with the real statements, so
# it proves that every table and column they name exists before anything is
# deleted; a dry-run stops there and prints the counts. A schema this script
# does not recognise (a migration not applied, a table or column renamed
# upstream) fails that pass: exit 2, nothing deleted.
#
# The URL is a psql argument, so it is visible in `ps` for the run on this
# single-user machine. It is never printed: psql's stderr is captured and any
# URL in it is redacted before it reaches the log. THE ALERT CARRIES FIXED
# WORDS ONLY: the notifier's topic is public, and a psql error names the
# server, the role, and sometimes a row. The detail goes to the job log.
#
# Numbers this script owns: RETENTION_MONTHS. Command prose must not restate it.
#
# Exit: 0 done (or dry-run counted); 1 a finding (a statement of the
# transaction errored, everything rolled back); 2 could not run — no psql,
# missing keychain item, connection failed, the database has no Umami schema,
# the read-only pass failed, psql ended the transaction any other way than
# by a statement error (a connection lost at COMMIT leaves the outcome unknown),
# or a pass succeeded without returning one count per statement — UNKNOWN,
# never healthy. Non-zero exits of a real run alert through notifier.sh; a
# dry-run never alerts. The summary line and every WARN start with a UTC date:
# the log is appended to, month after month.
set -uo pipefail

RETENTION_MONTHS=13
KEYCHAIN_SERVICE="umami-retention"

NOTIFIER="${NOTIFIER_BIN:-$HOME/.claude/scripts/notifier.sh}"
ACCOUNT="${USER:-$(id -un)}"

DRY_RUN=0
case "${1:-}" in
  '') ;;
  --dry-run) DRY_RUN=1 ;;
  *) echo "usage: umami-retention.sh [--dry-run]" >&2; exit 2 ;;
esac

now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
warn() { echo "$(now_utc) WARN: $*" >&2; }

notify() {
  [ "$DRY_RUN" -eq 0 ] || return 0
  [ -x "$NOTIFIER" ] || return 0
  local body_file
  body_file=$(mktemp)
  printf '%s\n' "$2" > "$body_file"
  "$NOTIFIER" "$1" "$body_file" --priorite 4 >/dev/null 2>&1 || true
  rm -f "$body_file"
}

# $1 goes to the log; $2, fixed words, to the public alert ($1 when absent,
# for the messages that hold nothing but this script's own text).
die2() {
  warn "$1"
  notify "umami-retention — could not run (exit 2 = unknown)" "${2:-$1}"
  exit 2
}

redact() { sed -E 's#postgres(ql)?://[^[:space:]"'"'"']*#<url-redacted>#g'; }

# psql exiting 0 proves nothing about what it printed: true only when $1 is one
# "<label> <count>" line per statement, in order, as listed in $expected.
counted() { [ "$(printf '%s\n' "$1" | sed -E 's/^([a-z_]+) [0-9]+$/=\1/')" = "$expected" ]; }

PSQL="${UMAMI_RETENTION_PSQL:-}"
if [ -z "$PSQL" ]; then
  PSQL=$(command -v psql 2>/dev/null || true)
  [ -z "$PSQL" ] && [ -x /opt/homebrew/opt/libpq/bin/psql ] && PSQL=/opt/homebrew/opt/libpq/bin/psql
fi
[ -n "$PSQL" ] && [ -x "$PSQL" ] || die2 "psql not found. Install it with: brew install libpq"

url=$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w 2>/dev/null || true)
[ -n "$url" ] || die2 "no keychain item (service '$KEYCHAIN_SERVICE', account \$USER). Set it with: security add-generic-password -U -s '$KEYCHAIN_SERVICE' -a \"\$USER\" -w"
url=$(printf '%s' "$url" | sed -E 's#^([a-z]+://[^/@]*@[^/?]*)-pooler\.#\1.#')

err=$(mktemp)
trap 'rm -f "$err"' EXIT

# Preflight: reachable, and really an Umami database. A wrong URL that connects
# to some other database must be "unknown", not "nothing to delete".
probe=$("$PSQL" -X -q -A -t -v ON_ERROR_STOP=1 "$url" \
  -c "select to_regclass('public.website_event') is not null and to_regclass('public.session') is not null" 2>"$err")
if [ $? -ne 0 ]; then
  die2 "connection failed — $(tail -n 3 "$err" | redact | tr '\n' ' ')" \
    "connection failed (the detail is in the job log)"
fi
[ "$probe" = "t" ] || die2 "connected, but the database has no Umami schema (website_event/session) — wrong URL?"

# One predicate per table, shared by the counting pass and the real statements.
CUTOFF="now() - interval '${RETENTION_MONTHS} months'"
P_EVENT_DATA="created_at < ${CUTOFF} or website_event_id in (select event_id from website_event where created_at < ${CUTOFF})"
P_SESSION="created_at < ${CUTOFF}
  and not exists (select 1 from website_event e where e.session_id = session.session_id and (e.created_at >= ${CUTOFF} or e.created_at is null))
  and not exists (select 1 from session_data d where d.session_id = session.session_id and (d.created_at >= ${CUTOFF} or d.created_at is null))
  and not exists (select 1 from revenue r where r.session_id = session.session_id and (r.created_at >= ${CUTOFF} or r.created_at is null))
  and not exists (select 1 from session_replay p where p.session_id = session.session_id and (p.created_at >= ${CUTOFF} or p.created_at is null))
  and not exists (select 1 from error_event x where x.session_id = session.session_id and x.received_at >= ${CUTOFF})"
P_ERROR_ISSUE="created_at < ${CUTOFF}
  and not exists (select 1 from error_event x where x.website_id = error_issue.website_id and x.issue_id = error_issue.issue_id and x.received_at >= ${CUTOFF})"

# table|predicate, in deletion order.
STEPS=(
  "event_data|${P_EVENT_DATA}"
  "website_event|created_at < ${CUTOFF}"
  "session_data|created_at < ${CUTOFF}"
  "revenue|created_at < ${CUTOFF}"
  "session_replay|created_at < ${CUTOFF}"
  "heatmap_event|created_at < ${CUTOFF}"
  "session_link|created_at < ${CUTOFF}"
  "error_event|received_at < ${CUTOFF}"
  "error_issue|${P_ERROR_ISSUE}"
  "session|${P_SESSION}"
)

# The title refresh. `e` is the oldest event kept for each issue; the join
# reads only events at or after the cutoff, which no step deletes, so its
# count does not depend on the deletes before it. An issue already carrying
# that title is left alone, so a second run changes nothing. (The two passes
# are two transactions a moment apart: the real run prints its own counts.)
TITLE_NEW="left(e.name || ': ' || e.message, 2200)"
TITLE_FROM="(select distinct on (website_id, issue_id) website_id, issue_id, name, message
    from error_event where received_at >= ${CUTOFF}
    order by website_id, issue_id, received_at, event_id) e"
TITLE_WHERE="i.created_at < ${CUTOFF} and e.website_id = i.website_id and e.issue_id = i.issue_id
    and i.title is distinct from ${TITLE_NEW}"

count_sql="begin read only;"$'\n'
run_sql="begin;"$'\n'
expected=""
for step in "${STEPS[@]}"; do
  table=${step%%|*}
  pred=${step#*|}
  count_sql+="select '${table}', count(*) from ${table} where ${pred};"$'\n'
  run_sql+="with d as (delete from ${table} where ${pred} returning 1) select '${table}', count(*) from d;"$'\n'
  expected+="=${table}"$'\n'
done
expected+="=error_issue_title"
count_sql+="select 'error_issue_title', count(*) from error_issue i, ${TITLE_FROM} where ${TITLE_WHERE};"$'\n'
run_sql+="with u as (update error_issue i set title = ${TITLE_NEW} from ${TITLE_FROM} where ${TITLE_WHERE} returning 1) select 'error_issue_title', count(*) from u;"$'\n'
count_sql+="rollback;"$'\n'
run_sql+="commit;"$'\n'

out=$("$PSQL" -X -q -A -t -F ' ' -v ON_ERROR_STOP=1 "$url" <<<"$count_sql" 2>"$err")
if [ $? -ne 0 ]; then
  die2 "the read-only pass failed, nothing deleted — $(tail -n 3 "$err" | redact | tr '\n' ' ')" \
    "the read-only pass failed: connection lost, a migration not applied, or a table or column renamed. Nothing deleted (the detail is in the job log)"
fi
counted "$out" || die2 "the read-only pass returned no readable counts, nothing deleted — got: $(printf '%s' "$out" | redact | tr '\n' ' ')" \
  "the read-only pass returned no readable counts. Nothing deleted (the detail is in the job log)"

if [ "$DRY_RUN" -eq 0 ]; then
  out=$("$PSQL" -X -q -A -t -F ' ' -v ON_ERROR_STOP=1 "$url" <<<"$run_sql" 2>"$err")
  rc=$?
  # psql: 3 is a statement that errored under ON_ERROR_STOP, so the transaction
  # never reached its COMMIT. Anything else non-zero is psql or the connection
  # giving up, possibly while the COMMIT was on its way: outcome unknown.
  if [ "$rc" -eq 3 ]; then
    warn "retention delete failed (rolled back) — $(tail -n 3 "$err" | redact | tr '\n' ' ')"
    notify "umami-retention — finding" "delete failed, transaction rolled back (the detail is in the job log)"
    exit 1
  elif [ "$rc" -ne 0 ]; then
    die2 "the transaction did not report its end (psql exit $rc), outcome unknown — $(tail -n 3 "$err" | redact | tr '\n' ' ')" \
      "psql ended without reporting the end of the delete: outcome unknown, a dry-run will tell (the detail is in the job log)"
  fi
  counted "$out" || die2 "the transaction returned no readable counts, outcome unknown — got: $(printf '%s' "$out" | redact | tr '\n' ' ')" \
    "psql succeeded but returned no readable counts for the delete: outcome unknown, a dry-run will tell (the detail is in the job log)"
fi

if [ "$DRY_RUN" -eq 1 ]; then mode="would delete"; titles="titles that would be rewritten"
else mode="deleted"; titles="titles rewritten"; fi
echo "$(now_utc) umami-retention: $mode rows older than ${RETENTION_MONTHS} months"
printf '%s\n' "$out" | redact | while read -r table n; do
  case "$table" in
    error_issue_title) echo "  error_issue, $titles: $n" ;;
    *) echo "  $table: $n" ;;
  esac
done
exit 0

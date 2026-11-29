#!/usr/bin/env bash
# Reports how much of the Elenchus free tier's daily allowance is left, and
# which of the three service-wide ceilings — extension requests, web
# requests, tokens — is closest to binding.
#
# This exists because the free tier's success case and its failure case look
# identical from outside. When a service-wide ceiling is reached the proxy
# refuses everyone for the rest of the UTC day, and nothing anywhere says so:
# the extension shows a per-user "daily limit" message, which is what a heavy
# individual user sees too. The first report would come from a stranger who
# has no way to reach us.
#
# It reads GET /status on the Worker, which calls the rate limiter's peek() —
# a read that claims no quota. Watching the service therefore never consumes
# what it is watching, and that invariant is pinned by a test in
# elenchus-proxy/test/status.test.js rather than trusted.
#
# TIMING IS PART OF THE DESIGN. The counters roll over at 00:00 UTC, computed
# inside the Durable Object from its own clock (currentDay() is toISOString()).
# A run scheduled for the morning in Paris would sample a UTC day only a few
# hours old and read near-zero every single time — a watcher that always says
# "plenty left", including on the day the service refused everyone at 23:00.
# The LaunchAgent fires at 23:47 Paris, which is 21:47 UTC: ~91% of the UTC day
# elapsed in summer, ~95% in winter.
#
# The status secret is NOT the extension's X-Elenchus-Key. That key ships
# inside the .crx and is not an authentication boundary — anyone who unpacks a
# published build holds it — so it must never open an operational surface.
#
# Reports state; never changes a ceiling. Raising one is a provider decision
# that needs the published RPD re-derived in the same change, which is what
# elenchus-proxy/test/token-budget.test.js guards.
#
# Exit: 0 headroom above the threshold; 1 a ceiling has bound today, a web
# finding was raised, a paid provider tier reached (or lost) its daily cap, the
# Anthropic tier has no key or answers every call with a non-2xx error, or headroom is below the
# threshold; 2 the check could not run, or read a body it cannot trust (an
# unreadable `tiers` block, an Anthropic entry without a boolean `keyPresent`):
# read as UNKNOWN, never as healthy. A 405 is exit 2,
# not exit 0: it means the route is not deployed or the secret is wrong, and
# a watcher that cannot see the counters knows nothing about them.
#
# NOTIFICATION. A finding nobody is told about is the failure this whole file
# exists to stop, so exit 1 AND exit 2 both notify — exit 2 especially,
# because "could not run" is the state most easily mistaken for a quiet day.
# Every exit-2 site below therefore goes through die2(), which notifies
# before exiting, rather than a bare `exit 2` that would return before ever
# reaching a notifier call.
# The ntfy topic is PUBLIC, so a push carries the job name and a count only
# ("exit 1, N finding(s)", "exit 2, could not run"); the verdict text, which
# names tiers and providers, stays in the log and the --json body.
#
# PROVIDER TIERS. The body's `tiers` block counts the day's provider calls per
# tier (counts only). A PAID tier (anthropic = the Claude tier ahead of the
# ladder, primary = Mistral, openrouterPaid = the paid
# OpenRouter entry) whose `used` reached its `ceiling` is a finding: not an
# outage — the proxy skips to the next tier — but a day that spent a paid
# tier's whole cap, which nothing else makes visible. A paid `ceiling` of
# null means the cap var is not deployed and that tier is being skipped; also a
# finding. A ceiling of 0 is the tier switched off on purpose: never a finding.
# Also a finding: paid OpenRouter slots charged today while the key's own
# usageDaily reads exactly 0 — :free replies lacking usage.cost are being
# charged to the paid cap (the Worker counts a missing cost as billed).
# Tier findings are added to the headroom verdict, never in place of it.
# A body without `tiers` (a Worker predating it) prints n/a and raises nothing;
# a `tiers` block of any other shape is exit 2 (unknown), never a guess.
# The `anthropic` entry was added after the others, so it is optional in the
# same way: a `tiers` block WITHOUT the key is a Worker that predates the
# Anthropic tier — printed n/a, no finding, so the nightly run does not page
# before the deploy. Present but not {used: number, ceiling: number|null}
# (null, a string `used`, no `ceiling` key) is exit 2, exactly like the other
# paid entries. Exit 0 on an absent anthropic block is deliberate and only
# ever happens on a Worker that predates the tier; the output says "anthropic n/a".
# A Worker that has the tier always emits `keyPresent` (a boolean, never the
# secret). `keyPresent: false` while the ceiling is above 0 is a finding: the
# tier is switched on by its cap but its key was lost or never set. A ceiling of
# 0 (off) never adds it, and null already is a finding. A `keyPresent` that is
# missing or not a boolean is exit 2 (a Worker with the tier always emits it, so
# its absence is unknown, never healthy).
#
# DEPLOY ORDER. The `keyPresent: false` finding assumes the secret ANTHROPIC_API_KEY
# is put on the Worker BEFORE the proxy change that carries `tiers.anthropic`
# (and its cap) is merged: with the cap above 0 and no key yet, the first night
# would raise a false finding. The "Anthropic tier served nothing" finding is
# used 0 with a cap above 0 and a present key, while the tiers behind it (primary,
# paid OpenRouter, free OpenRouter) together took at least 5 calls the same day:
# the tier answered every call with a non-2xx error or is not configured (revoked
# key, 5xx, wrong model or URL) — see `wrangler tail`; it does not blame the key
# alone. The first night can still fire it if at least 5 analyses reach the tiers
# behind before the tier has served one (a mid-day merge).
#
# The web surface's own headroom hitting 0 is NOT a finding: a drained web
# bucket is the intended steady state (the web gate is meant to be tight),
# and the top-level `headroom` field the proxy publishes already excludes it
# for the same reason. It is printed, never paged on.
set -euo pipefail

STATUS_URL="${ELENCHUS_STATUS_URL:-https://elenchus-proxy.{workers-subdomain}.workers.dev/status}"
KEYCHAIN_SERVICE="${ELENCHUS_KEYCHAIN_SERVICE:-elenchus-status}"
HEADROOM_MIN="${ELENCHUS_HEADROOM_MIN:-0.20}"
. "$(dirname "${BASH_SOURCE[0]}")/push-text.sh"

JSON_OUTPUT=false
[ "${1:-}" = "--json" ] && JSON_OUTPUT=true

warn() { echo "WARN: $*" >&2; }

# Single push path for every non-zero exit, so a finding is never silent.
# --json runs stay quiet on purpose: that mode is for a caller that reads the
# body itself, not a human waiting on a push.
notify() {
  # $1 = title, $2 = body text (may be multi-line)
  if $JSON_OUTPUT; then return 0; fi
  push_text "$1" "$2" 4
}

# Every "could not run" exit goes through here. Previously several sites did a
# bare `exit 2` above the notifier block at the bottom of the file and the
# owner never heard about it — this closes that gap structurally, so a
# early exit added later can't reopen it by accident.
die2() {
  warn "$1"
  notify "Elenchus watch — could not run (exit 2 = unknown)" "exit 2, could not run. Detail is in the job log."
  exit 2
}

command -v curl >/dev/null 2>&1 || die2 "curl not found — cannot run."
command -v jq   >/dev/null 2>&1 || die2 "jq not found — cannot run."

# The secret lives in the login keychain, where gh's and claude's credentials
# already live. That is also why this must be a LaunchAgent and never a crontab
# entry: outside the GUI session the login keychain is not in the search list,
# `security` returns empty, and the request would 405 — reported as UNKNOWN,
# but for a reason that looks nothing like the real one.
SECRET="${ELENCHUS_STATUS_SECRET:-}"
if [ -z "$SECRET" ]; then
  SECRET=$(security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null || true)
fi
if [ -z "$SECRET" ]; then
  die2 "no status secret (keychain service '$KEYCHAIN_SERVICE', or \$ELENCHUS_STATUS_SECRET). Set it with: security add-generic-password -s '$KEYCHAIN_SERVICE' -a \"\$USER\" -w"
fi

response=$(curl -sS --max-time 20 -w $'\n%{http_code}' \
  -H "X-Elenchus-Status: $SECRET" "$STATUS_URL" 2>/dev/null) \
  || die2 "could not reach $STATUS_URL"

http_code="${response##*$'\n'}"
body="${response%$'\n'*}"

if [ "$http_code" != "200" ]; then
  # 405 is the deliberate answer to an unauthenticated caller: the route is
  # invisible without its secret, byte-identical to any other GET. So a 405
  # here means the secret is wrong, or the Worker predates the route.
  case "$http_code" in
    405) die2 "HTTP 405 — the status route is not deployed, or the secret is wrong." ;;
    *)   die2 "HTTP $http_code from $STATUS_URL." ;;
  esac
fi

# v2 shape: no top-level .requests — the per-surface breakdown lives under
# .surfaces. Against a v1-shape body this fails (missing .surfaces.extension),
# which is the intended "cannot read" outcome, not a crash.
if ! printf '%s' "$body" | jq -e '.day and .tokens and .surfaces.extension.requests' >/dev/null 2>&1; then
  die2 "the status route answered 200 with a body this script cannot read."
fi

day=$(printf '%s' "$body" | jq -r '.day')
binding=$(printf '%s' "$body" | jq -r '.binding')
headroom=$(printf '%s' "$body" | jq -r '.headroom')
# Rounded for the human line and the notification only. The --json path emits
# the body's own value untouched, so nothing downstream loses precision.
headroom_pct=$(printf '%s' "$body" | jq -r '(.headroom * 1000 | round) / 10')

req_used=$(printf '%s' "$body" | jq -r '.surfaces.extension.requests.used')
req_ceil=$(printf '%s' "$body" | jq -r '.surfaces.extension.requests.ceiling')
tok_used=$(printf '%s' "$body" | jq -r '.tokens.used')
tok_ceil=$(printf '%s' "$body" | jq -r '.tokens.ceiling')

# Web surface: read defensively. A missing ceiling and a cleared Turnstile
# secret move no counter and are otherwise invisible — they are findings in
# their own right below, not just display fields.
web_req_used=$(printf '%s' "$body" | jq -r '.surfaces.web.requests.used // "n/a"')
web_req_ceil=$(printf '%s' "$body" | jq -r '.surfaces.web.requests.ceiling // "n/a"')
web_ceil_missing=$(printf '%s' "$body" | jq -r 'if .surfaces.web.requests.ceiling == null then "yes" else "no" end')
web_turnstile_missing=$(printf '%s' "$body" | jq -r 'if .surfaces.web.turnstileSecretPresent == true then "no" else "yes" end')
# Draining the web bucket to zero is the intended steady state (the web gate
# is meant to be tight) — this is display-only, never a status input.
web_dry=$(printf '%s' "$body" | jq -r 'if (.surfaces.web.headroom // 1) == 0 then "yes" else "no" end')

# Provider tiers, in ONE jq program whose failure is exit 2. Every field is
# type-checked before use: a hand-edited or half-deployed body must never make
# jq itself error (exit 5 under set -e, outside the exit convention), and a
# string "used" must never read as a number at its cap. States:
#   absent — no `tiers` key: a Worker that predates it. n/a, no finding.
#   bad    — present but not the shape below (null, a string, an array, a paid
#            entry that is not {used: number, ceiling: number|null}, an
#            anthropic entry whose keyPresent is missing or not a boolean,
#            a non-numeric free count): unreadable, so exit 2 = unknown.
#   ok     — read; findings below.
tier_program='
def num: type == "number";
def paid_ok: type == "object" and (.used | num) and has("ceiling")
             and ((.ceiling | num) or .ceiling == null);
def fmt: "\(.used)/\(if .ceiling == null then "unset" else .ceiling end)";
def money: if num then "$\(. * 100 | round / 100)" else "?" end;
if has("tiers") | not then ["absent", "n/a", "n/a", "n/a", "n/a", "", "", "no", "n/a", "no", "no"]
elif (.tiers | type) != "object" then ["bad", "", "", "", "", "", "", "no", "", "no", "no"]
else .tiers as $t
  | (["primary", "openrouterPaid"] + (if ($t | has("anthropic")) then ["anthropic"] else [] end)) as $paid
  | if ($t.primary | paid_ok) and ($t.openrouterPaid | paid_ok)
       and (($t | has("anthropic") | not) or (($t.anthropic | paid_ok) and (($t.anthropic | has("keyPresent")) and ($t.anthropic.keyPresent | type) == "boolean")))
       and ($t.openrouterFree == null
            or (($t.openrouterFree | type) == "object" and ($t.openrouterFree.used | num)))
    then ["ok",
          ($t.primary | fmt),
          ($t.openrouterPaid | fmt),
          (if $t.openrouterFree == null then "n/a" else ($t.openrouterFree.used | tostring) end),
          ($t.openrouterKey
            | if type == "object"
              then "key spent \(.usageDaily | money) today, \(.usage | money) all-time; limit left \(if (.limitRemaining | num) then (.limitRemaining | money) else "none set" end); free requests today \(if (.freeRequestsToday | num) then .freeRequestsToday else "?" end)\(if (.freeRequestsLimit | num) then "/\(.freeRequestsLimit)" else "" end) (account-wide)"
              else "n/a" end),
          ([$paid[] as $n | $t[$n]
             | select(.ceiling != null and .ceiling > 0 and .used >= .ceiling) | $n] | join(",")),
          ([$paid[] as $n | $t[$n] | select(.ceiling == null) | $n] | join(",")),
          # Paid slots burnt while OpenRouter says the key spent nothing today:
          # :free replies that lacked usage.cost were charged to the paid cap.
          (if $t.openrouterPaid.used > 0
              and ($t.openrouterKey | type) == "object"
              and ($t.openrouterKey.usageDaily | num)
              and $t.openrouterKey.usageDaily == 0
           then "yes" else "no" end),
          (if ($t | has("anthropic")) then ($t.anthropic | fmt) else "n/a" end),
          (if ($t | has("anthropic")) and $t.anthropic.keyPresent == false and ($t.anthropic.ceiling | num) and $t.anthropic.ceiling > 0 then "yes" else "no" end),
          # The tier ahead counts no call while the tiers behind it took at least 5
          # today: it answers every call with a non-2xx error or is not configured.
          (if ($t | has("anthropic")) and $t.anthropic.keyPresent == true
              and ($t.anthropic.ceiling | num) and $t.anthropic.ceiling > 0
              and $t.anthropic.used == 0
              and ($t.primary.used + $t.openrouterPaid.used
                   + (if ($t.openrouterFree | type) == "object" then $t.openrouterFree.used else 0 end)) >= 5
           then "yes" else "no" end)]
    else ["bad", "", "", "", "", "", "", "no", "", "no", "no"] end
end | join("\u001f")'
tier_row=$(printf '%s' "$body" | jq -r "$tier_program" 2>/dev/null) \
  || die2 "the status route's tiers block could not be read (jq failed)."
IFS=$'\x1f' read -r tiers_state tier_primary tier_paid tier_free tier_key tier_capped tier_unset paid_unspent tier_anthropic anthropic_keyless anthropic_unserved <<< "$tier_row"
if [ "$tiers_state" = "bad" ]; then
  die2 "the status route answered a tiers block this script cannot read."
fi
tiers_present=$([ "$tiers_state" = "ok" ] && echo yes || echo no)

# "bound" and "low" both stay scoped to extension + tokens, same as the
# top-level `headroom` the proxy publishes — the web surface is deliberately
# excluded from both, for the reason in web_dry above.
bound=$(printf '%s' "$body" \
  | jq -r 'if .surfaces.extension.requests.used >= .surfaces.extension.requests.ceiling
             or .tokens.used >= .tokens.ceiling
           then "yes" else "no" end')
low=$(printf '%s' "$body" \
  | jq -r --argjson min "$HEADROOM_MIN" 'if .headroom < $min then "yes" else "no" end')

status=0
finding_count=0
findings=()
# Each finding is independent: several can hold at once, and each is counted and
# worded on its own. add_finding <text> [count]: a capped-tier list counts every tier.
add_finding() { findings+=("$1"); finding_count=$((finding_count + ${2:-1})); status=1; }
list_count() { local IFS=,; set -- $1; echo "$#"; }

if [ "$bound" = "yes" ]; then
  add_finding "A ceiling has BOUND today — the free tier is refusing everyone until 00:00 UTC."
fi
if [ "$web_ceil_missing" = "yes" ]; then
  add_finding "MAX_DAILY_REQUESTS_WEB is missing or unparseable — every web request is 500ing."
fi
if [ "$web_turnstile_missing" = "yes" ]; then
  add_finding "The web gate's Turnstile secret is cleared or was never deployed — every web request is refused (\"Verification failed.\")."
fi
if [ "$low" = "yes" ] && [ "$bound" != "yes" ]; then
  add_finding "Headroom is below $HEADROOM_MIN — the '$binding' ceiling is the one closing in."
fi
if [ -n "$tier_capped" ]; then
  add_finding "Paid tier(s) reached their daily cap today: $tier_capped — the proxy is serving from the next tier until 00:00 UTC." "$(list_count "$tier_capped")"
fi
if [ -n "$tier_unset" ]; then
  add_finding "Paid tier cap var missing: $tier_unset — that tier is being skipped (PRIMARY_DAILY_CAP / PAID_UPSTREAM_DAILY_CAP / ANTHROPIC_DAILY_CAP in wrangler.toml)." "$(list_count "$tier_unset")"
fi
if [ "$anthropic_keyless" = "yes" ]; then
  add_finding "Anthropic tier has a cap above 0 but its API key is not present on the Worker (ANTHROPIC_API_KEY lost or never set) — the tier is being skipped."
fi
if [ "$anthropic_unserved" = "yes" ]; then
  add_finding "The Anthropic tier answered every call with a non-2xx error or is not configured (revoked key, 5xx, wrong model or URL) — see wrangler tail."
fi
if [ "$paid_unspent" = "yes" ]; then
  add_finding "Paid OpenRouter slots were charged today while OpenRouter reports \$0 spent by the key — :free replies are arriving without usage.cost and burning the paid cap."
fi
if [ ${#findings[@]} -gt 0 ]; then
  verdict="${findings[*]}"
else
  verdict="Headroom is fine."
fi

if [ "$web_dry" = "yes" ]; then
  web_suffix=" (dry — by design)"
elif [ "$web_ceil_missing" = "yes" ]; then
  web_suffix=" (MAX_DAILY_REQUESTS_WEB not set)"
else
  web_suffix=""
fi

if $JSON_OUTPUT; then
  printf '%s' "$body" | jq -c --arg verdict "$verdict" --argjson status "$status" \
    '{day, binding, headroom, surfaces, tokens, tiers, verdict: $verdict, status: $status}'
else
  echo "Elenchus free tier — UTC day $day"
  echo
  printf '  %-10s extension %s/%s · web %s/%s%s\n' "requests" "$req_used" "$req_ceil" "$web_req_used" "$web_req_ceil" "$web_suffix"
  printf '  %-10s %12s / %-12s\n' "tokens"   "$tok_used" "$tok_ceil"
  printf '  %-10s %11s%%   (binding ceiling: %s)\n' "headroom" "$headroom_pct" "$binding"
  if [ "$tiers_present" = "yes" ]; then
    printf '  %-10s anthropic %s · primary %s · openrouter paid %s · openrouter free %s\n' "tiers" "$tier_anthropic" "$tier_primary" "$tier_paid" "$tier_free"
    printf '  %-10s %s\n' "" "$tier_key"
  else
    printf '  %-10s n/a (the deployed Worker does not report them yet)\n' "tiers"
  fi
  if [ "$web_turnstile_missing" = "yes" ]; then
    echo "  web turnstile secret: MISSING"
  fi
  echo
  echo "$verdict"
fi

# A finding nobody is told about is the failure this whole file exists to
# stop, so exit 1 AND exit 2 both notify (see die2() above for the early
# exit-2 sites that used to return silently before ever reaching here).
if [ "$status" -ne 0 ]; then
  # The topic is public: job name and a count only. The verdict text, which
  # names tiers and providers, stays in the log above.
  notify "Elenchus watch — finding" "exit 1, $finding_count finding(s). Detail is in the job log."
fi

exit "$status"

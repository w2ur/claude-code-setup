#!/usr/bin/env bash
# vigie: notifie-sa-sortie-1 (its exit 1 sends its own notification; vigie keeps it out of the band)
# portrait-consolide.sh — monthly PROPOSAL of updates to the owner portrait
# (~/.claude/portrait.md), drawn from the auto-memories written since the last run.
#
# It proposes and never writes the portrait. The portrait is imported into every
# session, so a wrong fact in it misleads every session at once; an unattended
# model must not be the one to put it there. The owner reads the proposal in the
# /portrait pane and applies or dismisses it there (`/portrait tout`,
# `/portrait applique`, `/portrait ecarte`), where portrait-check.sh guards the size after each write.
# This script only ever writes $ETAT/proposition-<date>.md.
#
# Run by the LaunchAgent com.example.portrait, never by cron: `claude -p` reads
# its OAuth credentials from the login keychain, which exists only in the GUI
# session.
#
# Constants, owned here and restated nowhere:
#   FENETRE_JOURS — the longest month, the cadence of the agent, for a first run.
#     After that each run reads what changed since the last one that ended in 0
#     or 1 ($ETAT/dernier-passage, dated from that run's start), so a missed or
#     failed month is caught up by the next.
#   RATTRAPAGE_JOURS — how far a catch-up goes back: without a bound, runs that
#     fail because the prompt is too long would make the next one longer still.
#   MODELE — pinned, same pin as my-editor-app/tools/graphe/extraire.py: an
#     unattended judgment must not move with the alias.
#   EFFORT — pinned beside MODELE, same value as EFFORT_CLAUDE in extraire.py:
#     left out, it follows settings.json modelSettings in silence.
#   MAX_PROPOSITIONS — what the owner can judge in one sitting; passed to the
#     prompt as {{MAX}}. A longer answer is still written whole, never truncated
#     in silence.
#   DELAI_S — launchd has no timeout of its own; a call still running after this
#     is a hung call, not a slow one.
#
# Exit codes follow the portfolio convention: 0 nothing to propose (no recent
# memory, or the model proposed nothing), 1 a proposal written, 2 could not run
# (missing or unreadable memories root or portrait, `claude` absent, timeout,
# invalid JSON). Only 1 and 2 notify; the notifier topic is PUBLIC, so the body
# is counts and a fixed cause, never a proposed text or a path. Every run ends
# with one timestamped summary line, so the log's age is a liveness signal.
#
# The prompt goes to `claude -p` on stdin: `claude --help` (2026-10-27) has no
# file-input flag, and a prompt in argv would be visible in `ps`. The prompt is
# built from memory text, so the call is closed: `--tools ""` removes the
# built-in tools, `--strict-mcp-config` with no `--mcp-config` loads no MCP
# server (`--tools` alone leaves connectors reachable), and
# `--no-session-persistence` leaves no resumable session behind. All three
# checked in `claude --help` on 2026-10-27.
#
# The prompt carries the portrait size and the margin under the threshold, read
# from portrait-check.sh (the single owner of that number), so the model can keep
# each addition net-neutral.
#
# One sheet at a time: a proposition nobody treated is handed to the model as
# {{EN_ATTENTE}}, which keeps what still holds, and its file moves to traitees/
# marked « remplacée » once the new sheet is written. Two sheets waiting side by
# side is what made them contradict each other (December 2026). When the model
# proposes nothing, the waiting sheet stays where it is.
#
# Test overrides: PORTRAIT_MEMOIRES, PORTRAIT, PORTRAIT_ETAT, PORTRAIT_CLAUDE,
# PORTRAIT_NOTIFIER, PORTRAIT_CHECK.
set -euo pipefail
# wc -m counts bytes when no locale is set (the launchd case); pin one.
export LC_ALL=C.UTF-8

FENETRE_JOURS=31
RATTRAPAGE_JOURS=93
MODELE=claude-opus-5-6
EFFORT=medium
DELAI_S=900
MAX_PROPOSITIONS=8

export PATH="/Users/{username}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"

MEMOIRES="${PORTRAIT_MEMOIRES:-/Users/{username}/.claude/projects}"
PORTRAIT_FICHIER="${PORTRAIT:-$HOME/.claude/portrait.md}"
ETAT="${PORTRAIT_ETAT:-/Users/{username}/.claude/state/portrait}"
CLAUDE="${PORTRAIT_CLAUDE:-claude}"
NOTIFIER="${PORTRAIT_NOTIFIER:-/Users/{username}/.claude/scripts/notifier.sh}"
CHECK="${PORTRAIT_CHECK:-/Users/{username}/.claude/scripts/portrait-check.sh}"
MODELE_PROMPT="/Users/{username}/.claude/scripts/prompts/portrait-consolide.md"

n_memoires=0
n_propositions=0
REPERE="$ETAT/dernier-passage"

# fd 3 is the real stdout: fin may run inside a loop whose stdout is a file.
exec 3>&1

TMP="$(mktemp -d)" || {
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) portrait-consolide exit 2 (0 mémoires, 0 propositions : mktemp impossible)"
  exit 2
}
trap 'rm -rf "$TMP"' EXIT

# notify <title> <body text>: the notifier reads its body from a file.
notify() {
  printf '%s\n' "$2" > "$TMP/corps" 2>/dev/null || true
  "$NOTIFIER" "$1" "$TMP/corps" || echo "notifier failed: $?" >&2
}

# fin <rc> [cause]: the one summary line, a notification on 2, then exit.
fin() {
  local rc="$1" cause="${2:-}" suffixe=""
  [ -z "$cause" ] || suffixe=" : $cause"
  if [ "$rc" -eq 2 ]; then
    echo "portrait-consolide: $cause" >&2
    notify "portrait: exit 2" "$cause ($n_memoires mémoires, $n_propositions propositions)"
  fi
  # Memories read are behind us; a run that failed leaves them for the next.
  if [ "$rc" -ne 2 ]; then
    { mkdir -p "$ETAT" && touch -r "$TMP/debut" "$REPERE"; } 2>/dev/null || echo "portrait-consolide: repère non écrit" >&2
  fi
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) portrait-consolide exit $rc ($n_memoires mémoires, $n_propositions propositions$suffixe)" >&3
  exit "$rc"
}

# Any command that fails outside an explicit `|| fin` is unknown, never healthy.
trap 'fin 2 "erreur inattendue"' ERR

[ -d "$MEMOIRES" ] && [ -r "$MEMOIRES" ] || fin 2 "racine des mémoires illisible"
[ -f "$PORTRAIT_FICHIER" ] && [ -r "$PORTRAIT_FICHIER" ] && [ -s "$PORTRAIT_FICHIER" ] || fin 2 "portrait illisible"
[ -r "$MODELE_PROMPT" ] || fin 2 "prompt introuvable"
# An unreadable folder must not read as "no sheet waiting".
[ ! -e "$ETAT" ] || { [ -d "$ETAT" ] && [ -r "$ETAT" ] && [ -x "$ETAT" ]; } || fin 2 "dossier d'état illisible"
[ ! -e "$ETAT/traitees" ] || [ -x "$ETAT/traitees" ] || fin 2 "dossier d'état illisible"
: > "$TMP/debut"

# Recent memories, MEMORY.md indexes excluded. A find error is unknown, not empty.
depuis=(-mtime "-$FENETRE_JOURS")
[ ! -f "$REPERE" ] || depuis=(-newer "$REPERE" -mtime "-$RATTRAPAGE_JOURS")
find "$MEMOIRES" -path '*/memory/*.md' ! -name MEMORY.md "${depuis[@]}" -print0 \
  > "$TMP/liste" 2>/dev/null || fin 2 "parcours des mémoires impossible"

: > "$TMP/memoires"
while IFS= read -r -d '' chemin; do
  {
    printf '### %s\n\n' "$chemin"
    cat "$chemin"
    printf '\n'
  } >> "$TMP/memoires" 2>/dev/null || fin 2 "mémoire illisible"
  n_memoires=$((n_memoires + 1))
done < "$TMP/liste"

[ "$n_memoires" -gt 0 ] || fin 0 "rien de neuf"

# The sheets nobody treated yet, oldest first. One already under traitees/ is
# done: a move whose removal failed leaves the original behind.
: > "$TMP/en-attente"
: > "$TMP/anciennes"
for f in "$ETAT"/proposition-????-??-??.md; do
  [ -f "$f" ] && [ ! -e "$ETAT/traitees/$(basename "$f")" ] || continue
  cat "$f" >> "$TMP/en-attente" 2>/dev/null || fin 2 "proposition en attente illisible"
  printf '%s\n' "$f" >> "$TMP/anciennes"
done
[ -s "$TMP/en-attente" ] || echo "(aucune)" > "$TMP/en-attente"

cp "$PORTRAIT_FICHIER" "$TMP/portrait-lu" || fin 2 "portrait illisible"

command -v "$CLAUDE" > /dev/null 2>&1 || fin 2 "claude absent"

# Size and margin, counted the way portrait-check.sh counts, against the
# threshold read from that script rather than restated here.
seuil="$(sed -n 's/^THRESHOLD=\([0-9][0-9]*\)$/\1/p' "$CHECK" 2>/dev/null)" || fin 2 "seuil illisible"
[ -n "$seuil" ] || fin 2 "seuil illisible"
taille="$(wc -m < "$PORTRAIT_FICHIER" | tr -d ' ')" || fin 2 "portrait illisible"
# portrait-check.sh refuses at >= the threshold, so the last allowed size is seuil - 1.
marge=$((seuil - taille - 1))

# {{PORTRAIT}} and {{MEMOIRES}} sit on lines of their own and are copied
# verbatim, where a ${var//…} substitution would interpret `&` in their text.
# Only the numbers are substituted inline, and only in the template's own lines.
while IFS= read -r ligne || [ -n "$ligne" ]; do
  case "$ligne" in
    '{{PORTRAIT}}') cat "$PORTRAIT_FICHIER" || fin 2 "portrait illisible" ;;
    '{{EN_ATTENTE}}') cat "$TMP/en-attente" || fin 2 "proposition en attente illisible" ;;
    '{{MEMOIRES}}') cat "$TMP/memoires" || fin 2 "mémoire illisible" ;;
    *)
      ligne="${ligne//\{\{TAILLE\}\}/$taille}"
      ligne="${ligne//\{\{MARGE\}\}/$marge}"
      ligne="${ligne//\{\{MAX\}\}/$MAX_PROPOSITIONS}"
      printf '%s\n' "$ligne"
      ;;
  esac
done < "$MODELE_PROMPT" > "$TMP/prompt" || fin 2 "prompt non construit"

# perl's alarm survives exec: the model call is killed by SIGALRM (rc 142).
rc=0
/usr/bin/perl -e 'alarm shift; exec @ARGV or exit 127' "$DELAI_S" \
  "$CLAUDE" -p --model "$MODELE" --effort "$EFFORT" --output-format json \
  --strict-mcp-config --no-session-persistence --tools "" \
  < "$TMP/prompt" > "$TMP/sortie" 2> "$TMP/erreurs" || rc=$?
[ "$rc" -ne 142 ] || fin 2 "délai dépassé"
[ "$rc" -eq 0 ] || fin 2 "claude a échoué (rc $rc)"

/usr/bin/jq -e 'type == "object" and (.is_error != true) and (.result | type == "string")' \
  "$TMP/sortie" > /dev/null 2>&1 || fin 2 "réponse de claude invalide"
# A fenced answer is tolerated: the fence lines are dropped before parsing.
{ /usr/bin/jq -r '.result' "$TMP/sortie" | sed '/^[[:space:]]*```/d' > "$TMP/brut"; } \
  || fin 2 "réponse de claude invalide"

# Slurped, so that several JSON values in one answer are seen as several:
# `jq -e` on its own judges only the last value, and a first empty list would
# hide a second non-empty one. Exactly one object is accepted.
/usr/bin/jq -e -s '
  length == 1
  and (.[0] | type == "object")
  and (.[0].propositions | type == "array")
  and all(.[0].propositions[];
    type == "object"
    and (.op | IN("+", "~", "-"))
    and (.texte | type == "string" and length > 0)
    and (.source | type == "string" and length > 0)
    and (if .op == "~" then (.texte | test("^ancien: .+ \\| nouveau: .+")) else true end))
' "$TMP/brut" > /dev/null 2>&1 || fin 2 "JSON invalide"
# Two edits of one passage, or of one inside the other, cannot both apply: the
# first, the more important, wins. An addition is new text, not a passage: only
# its exact double goes.
/usr/bin/jq -s '
  .[0] | .propositions |= (
    reduce .[] as $p ({vus: [], garde: []};
      (if $p.op == "+" then $p.texte
       elif $p.op == "-" then $p.texte
       else ($p.texte | capture("^ancien: (?<a>.+) \\| nouveau: ").a) end) as $cle
      | ($p.op == "+") as $ajout
      | if any(.vus[]; .ajout == $ajout and (.cle as $v
          | if $ajout then $v == $cle else ($v | contains($cle)) or ($cle | contains($v)) end))
        then . else .vus += [{cle: $cle, ajout: $ajout}] | .garde += [$p] end)
    | .garde)
' "$TMP/brut" > "$TMP/resultat" || fin 2 "JSON invalide"

n_recues="$(/usr/bin/jq -s '.[0].propositions | length' "$TMP/brut")" || fin 2 "JSON invalide"
n_propositions="$(/usr/bin/jq '.propositions | length' "$TMP/resultat")" || fin 2 "JSON invalide"
case "$n_propositions" in ''|*[!0-9]*) fin 2 "JSON invalide" ;; esac
[ "$n_recues" = "$n_propositions" ] || echo "portrait-consolide: $((n_recues - n_propositions)) doublon(s) écarté(s)" >&2
[ "$n_propositions" -gt 0 ] || fin 0

mkdir -p "$ETAT" || fin 2 "dossier d'état impossible"
cible="$ETAT/proposition-$(date +%Y-%m-%d).md"
# A name already under traitees/ is hidden from the pane.
[ ! -e "$ETAT/traitees/$(basename "$cible")" ] || fin 2 "proposition du jour déjà traitée"
# The owner may have treated a sheet or edited the portrait while the model was
# answering: its answer is then about a text that no longer exists.
cmp -s "$PORTRAIT_FICHIER" "$TMP/portrait-lu" || fin 2 "portrait modifié pendant le passage"
while IFS= read -r f; do
  [ -f "$f" ] && [ ! -e "$ETAT/traitees/$(basename "$f")" ] || fin 2 "proposition traitée pendant le passage"
done < "$TMP/anciennes"
/usr/bin/jq -r '
  .propositions | to_entries[]
  | "\(.key + 1). [\(.value.op)] \(.value.texte | gsub("[\r\n]+"; " ")) — \(.value.source | gsub("[\r\n]+"; " "))"
' "$TMP/resultat" > "$TMP/proposition" || fin 2 "écriture de la proposition impossible"
mv "$TMP/proposition" "$cible" || fin 2 "écriture de la proposition impossible"

while IFS= read -r f; do
  [ "$f" != "$cible" ] || continue
  mkdir -p "$ETAT/traitees" || fin 2 "ancienne proposition non retirée"
  { echo "remplacée: $(basename "$cible")"; cat "$f"; } > "$TMP/retiree" || fin 2 "ancienne proposition non retirée"
  mv "$TMP/retiree" "$ETAT/traitees/$(basename "$f")" && rm -f "$f" || fin 2 "ancienne proposition non retirée"
done < "$TMP/anciennes"

# Counts only: the topic is public.
notify "portrait: 1 proposition" "$n_propositions propositions, $n_memoires mémoires lues"
fin 1

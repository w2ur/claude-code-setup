#!/bin/bash
# env-keys.sh — print the key NAMES a dotenv file sets, never a value.
# Usage: env-keys.sh <file> [file…]      e.g. env-keys.sh .env .dev.vars
#
# Exists because ~/.claude/settings.json denies reading .env/.env.local/.dev.vars
# (the Read tool, and cat/head/sed/grep naming them), while "is KEY set here?" is a
# routine question. Owner-approved 2026-11-28 as the sanctioned way to ask it.
# A key whose value is empty, "" or '' (a trailing # comment ignored) is "KEY (empty)".
# Lines inside a multi-line quoted value are skipped, so a PEM or base64 line ending
# in "=" is never mistaken for a key.
#
# Exit: 0 every file read · 2 a file missing, not a regular file, or unreadable
# (unknown, never "no keys").

[ $# -eq 0 ] && { echo "usage: env-keys.sh <file> [file…]" >&2; exit 2; }
status=0
for f in "$@"; do
  if [ ! -f "$f" ] || [ ! -r "$f" ]; then
    echo "env-keys: cannot read $f" >&2
    status=2
    continue
  fi
  [ $# -gt 1 ] && echo "# $f"
  awk '
    function count(s, q,   n, i) { n = 0; for (i = 1; i <= length(s); i++) if (substr(s, i, 1) == q) n++; return n }
    open != "" { if (index($0, open)) open = ""; next }          # inside a multi-line value
    {
      line = $0
      sub(/^[ \t]*/, "", line); sub(/^export[ \t]+/, "", line)
      if (line !~ /^[A-Za-z_][A-Za-z0-9_]*[ \t]*=/) next
      key = line; sub(/[ \t]*=.*/, "", key)
      val = line; sub(/^[^=]*=[ \t]*/, "", val)
      q = substr(val, 1, 1)
      if ((q == "\"" || q == "\x27") && count(val, q) == 1) { open = q; print key; next }
      if (q == "\"" || q == "\x27") { inner = substr(val, 2); sub(q ".*", "", inner) }
      else { inner = val; sub(/[ \t]*#.*/, "", inner); sub(/[ \t]+$/, "", inner) }
      print (inner == "" ? key " (empty)" : key)
    }' "$f" || status=2
done
exit $status

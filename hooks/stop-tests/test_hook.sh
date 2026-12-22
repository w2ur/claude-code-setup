#!/bin/bash
# test_hook.sh — behaviour tests for stop-tests/hook.sh. Run: bash test_hook.sh
HOOK="$(cd "$(dirname "$0")" && pwd)/hook.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export STOP_TESTS_STATE_DIR="$T/state"
unset CLAUDE_PROJECT_DIR   # the payload cwd must drive these tests
fail=0
check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (expected $2, got $3)"; fail=1; fi
}
run() { # stop_hook_active, then test command
  local active=$1; shift
  printf '{"cwd":"%s","stop_hook_active":%s}' "$T/repo" "$active" | bash "$HOOK" "$@" 2>"$T/err"
  echo $?
}

git init -q "$T/repo" && cd "$T/repo" && echo 1 > a && git add a && git -c user.email=t@t -c user.name=t commit -qm init
echo "#!/bin/bash
[ \"\$(cat $T/repo/a)\" = 1 ]" > "$T/suite" && chmod +x "$T/suite"
counter="$T/runs"; : > "$counter"
echo "#!/bin/bash
echo run >> $counter; exec $T/suite" > "$T/counted" && chmod +x "$T/counted"

check "green suite lets Claude stop"            0 "$(run false "$T/counted")"
check "unchanged tree does not re-run the suite" 1 "$(run false "$T/counted" >/dev/null; wc -l < "$counter" | tr -d ' ')"
echo 2 > a
check "red suite blocks with exit 2"            2 "$(run false "$T/counted")"
grep -q "failed" "$T/err"; check "block explains itself on stderr" 0 $?
check "forced stop on the same red tree releases" 0 "$(run true "$T/counted")"
check "a new stop on the red tree blocks again" 2 "$(run false "$T/counted")"
echo 1 > a
check "fixed tree lets Claude stop"             0 "$(run true "$T/counted")"
flaky="$T/flaky"; echo "#!/bin/bash
[ -f $T/flaked ] && exit 0; touch $T/flaked; exit 1" > "$flaky" && chmod +x "$flaky"
echo 3 > a
check "a flaky failure passing on retry does not block" 0 "$(run false "$flaky")"
echo 1 > a
echo "#!/bin/bash
[ \"\$(cat $T/repo/u 2>/dev/null)\" != broken ]" > "$T/usuite" && chmod +x "$T/usuite"
echo ok > u
check "untracked file, green"                   0 "$(run false "$T/usuite")"
echo broken > u
check "editing an untracked file re-runs and blocks" 2 "$(run false "$T/usuite")"
rm u
echo "#!/bin/bash
exit 127" > "$T/nostart" && chmod +x "$T/nostart"
echo 4 > a
check "a command that cannot start (127) never blocks" 0 "$(run false "$T/nostart")"
echo 1 > a
echo '{"devDependencies":{"x":"1"}}' > package.json
mkdir -p "$T/bin"; printf '#!/bin/bash\nexit 1\n' > "$T/bin/npm"; chmod +x "$T/bin/npm"
check "npm without node_modules never blocks"   0 "$(PATH="$T/bin:$PATH" run false npm test)"
rm package.json
echo 5 > a
anchored=$(cd / && printf '{"cwd":"/","stop_hook_active":false}' | CLAUDE_PROJECT_DIR="$T/repo" bash "$HOOK" "$T/counted" 2>/dev/null; echo $?)
check "CLAUDE_PROJECT_DIR wins over payload cwd" 2 "$anchored"
echo 1 > a
check "missing runner never blocks"             0 "$(run false no-such-runner-xyz)"
check "no command given never blocks"           0 "$(run false)"
exit $fail

#!/bin/bash
# test_resolve-repo.sh — unit tests for git_push_scan, the one push parser that
# push-build-gate and stale-readme-guard share.
#
# Run it under macOS's own bash, which is 3.2, on purpose:
#   /bin/bash ~/.claude/hooks/lib/test_resolve-repo.sh
# settings.json launches the hooks with a bare `bash`, which resolves to
# Homebrew's bash 5 in an interactive shell but may be /bin/bash elsewhere, so
# the parser has to hold on the oldest one. Nothing here runs git or any hook;
# every directory is under a fresh mktemp -d.

set -u

LIB="${RESOLVE_REPO_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/resolve-repo.sh}"
# shellcheck source=resolve-repo.sh
source "$LIB"

ROOT=$(mktemp -d); ROOT=$(cd "$ROOT" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
R="$ROOT/r"; SP="$ROOT/r s"; OTHER="$ROOT/other"
mkdir -p "$R" "$SP" "$OTHER" "$ROOT/base/rel" "$ROOT/r1"

PASS=0; FAIL=0

# expect <none|push|unparseable> <expected PUSH_DIR or -> <name> <cwd> <cmd>
expect() {
  local want="$1" wantdir="$2" name="$3" cwd="$4" cmd="$5"
  git_push_scan "$cmd" "$cwd"
  if [ "$PUSH_SCAN" = "$want" ] && { [ "$wantdir" = "-" ] || [ "$PUSH_DIR" = "$wantdir" ]; }; then
    PASS=$((PASS + 1)); printf '  ok    %s\n' "$name"
  else
    FAIL=$((FAIL + 1))
    printf '  FAIL  %s — expected %s %s, got %s dir=[%s] reason=[%s]\n' \
      "$name" "$want" "$wantdir" "${PUSH_SCAN:-}" "${PUSH_DIR:-}" "${PUSH_REASON:-}"
  fi
}

# expect_reason <needle> <name> <cwd> <cmd> — unparseable, and the reason says why
expect_reason() {
  local needle="$1" name="$2" cwd="$3" cmd="$4"
  git_push_scan "$cmd" "$cwd"
  case "$PUSH_SCAN:$PUSH_REASON" in
    unparseable:*"$needle"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "$name" ;;
    *) FAIL=$((FAIL + 1)); printf '  FAIL  %s — got %s [%s]\n' "$name" "$PUSH_SCAN" "$PUSH_REASON" ;;
  esac
}

# expect_env <NAME> <0 enabled | 1 not> <name> <cmd>
expect_env() {
  local var="$1" want="$2" name="$3" cmd="$4" got
  git_push_scan "$cmd" "$R"
  push_env_enabled "$var"; got=$?
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1)); printf '  ok    %s\n' "$name"
  else
    FAIL=$((FAIL + 1)); printf '  FAIL  %s — expected %s, got %s\n' "$name" "$want" "$got"
  fi
}

echo "resolve-repo.sh — git_push_scan (bash $BASH_VERSION)"

# --- Pushes git accepts, each gated on the repo it targets --------------------
# Regression: 02f4594 — any global option between `git` and `push` other
# than one leading `-C <path>` skipped the gate at exit 0 (overnight 2026-12-09,
# s-hooks-permissions-push-gate-regex-misses-git-options).
expect push "$R"   "plain git push gates the call cwd"            "$R"     "git push"
expect push "$R"   "git -C <dir> push"                            "$OTHER" "git -C $R push"
expect push "$R"   "git -c k=v push gates the cwd"                "$R"     "git -c core.foo=bar push"
expect push "$R"   "git -C <dir> -c k=v push"                     "$OTHER" "git -C $R -c k=v push"
expect push "$R"   "git -c k=v -C <dir> push"                     "$OTHER" "git -c core.foo=bar -C $R push"
expect push "$R"   "git --no-pager push"                          "$R"     "git --no-pager push"
expect push "$R"   "git -P -C <dir> push origin main"             "$OTHER" "git -P -C $R push origin main"
expect push "$R"   "git -C <dir> --no-pager -c x=y push"          "$OTHER" "git -C $R --no-pager -c push.default=current push origin main"
expect push "$R"   "git --git-dir=<dir>/.git push"                "$OTHER" "git --git-dir=$R/.git push"
expect push "$R"   "git --git-dir <dir>/.git push (separate arg)" "$OTHER" "git --git-dir $R/.git push"
expect push "$R"   "git --work-tree=<dir> --git-dir=<dir>/.git push" "$OTHER" "git --work-tree=$R --git-dir=$R/.git push"
expect push "$R"   "git --work-tree <dir> push"                   "$OTHER" "git --work-tree $R push"
expect push "$R"   "git --namespace ns push (separate arg skipped)" "$R"   "git --namespace ns push"
expect push "$SP"  "double-quoted -C path with a space"           "$OTHER" "git -C \"$SP\" push"
expect push "$SP"  "single-quoted -C path with a space"           "$OTHER" "git -C '$SP' push"
expect push "$SP"  "backslash-escaped space in -C path"           "$OTHER" "git -C $ROOT/r\\ s push"
expect push "$R"   "path-qualified /usr/bin/git"                  "$OTHER" "/usr/bin/git -C $R push"
expect push "$R"   "push after && from an unrelated cwd"          "$OTHER" "npm test && git -C $R push"
expect push "$R"   "push piped into tail"                         "$R"     "git push 2>&1 | tail -5"
expect push "$R"   "push on the second line of a command"         "$OTHER" "echo start
git -C $R push"
expect push "$ROOT/r1"       "relative -C resolves against the payload cwd" "$ROOT" "git -C r1 push"
expect push "$ROOT/base/rel" "two -C options accumulate"         "$OTHER" "git -C $ROOT/base -C rel push"
expect push "$R"   "cd <dir>; git push (semicolon)"               "$OTHER" "cd $R; git push"
expect push "$R"   "cd <dir> && git push"                         "$OTHER" "cd $R && git push"
expect push "$R"   "(cd <dir> && git push) subshell"              "$OTHER" "(cd $R && git push)"
expect push "$OTHER" "a subshell cd does not leak to the next command" "$OTHER" "(cd $R && ls); git push"
expect push "$R"   "env-prefixed push"                            "$OTHER" "TEST_GATE_SKIP=1 git -c x=y -C $R push"
expect push "$R"   "env wrapper"                                  "$OTHER" "env FOO=1 git -C $R push"
expect push "$R"   "command wrapper"                              "$OTHER" "command git -C $R push"
expect push "$R"   "time wrapper"                                 "$OTHER" "time git -C $R push"
expect push "$R"   "nohup wrapper"                                "$OTHER" "nohup git -C $R push"
expect push "$R"   "if ...; then"                                 "$OTHER" "if git -C $R push; then echo ok; fi"
expect push "$R"   "push inside \$(...)"                          "$OTHER" "out=\$(git -C $R push 2>&1)"
expect push "$R"   "bash -c 'git -C <dir> push'"                  "$OTHER" "bash -c 'git -C $R push'"
expect push "$R"   "eval with a literal push"                     "$OTHER" "eval git -C $R push"
expect push "$R"   "GIT_DIR=<dir>/.git env prefix"                "$OTHER" "GIT_DIR=$R/.git git push"
expect push "$HOME/no-such-pushgate-dir" "tilde in -C"            "$OTHER" "git -C ~/no-such-pushgate-dir push"
expect push "$HOME/no-such-pushgate-dir" "\$HOME in -C"           "$OTHER" "git -C \$HOME/no-such-pushgate-dir push"
expect push "$HOME/no-such-pushgate-dir" "\"\${HOME}\" in -C"     "$OTHER" "git -C \"\${HOME}/no-such-pushgate-dir\" push"
expect push "$R"   "push after a heredoc"                         "$OTHER" "cat > /dev/null <<'EOF'
don't stop
EOF
git -C $R push"

# --- Not pushes: must stay ungated -------------------------------------------
expect none - "git log --grep push"                 "$R" "git log --grep push"
expect none - "echo git push"                       "$R" "echo git push"
expect none - "git status"                          "$R" "git status"
expect none - "git -C <dir> status"                 "$R" "git -C $R status"
expect none - "git stash push"                      "$R" "git stash push"
expect none - "commit message containing push"      "$R" "git commit -m \"push the gate\""
expect none - "commit message containing git push"  "$R" "git commit -m \"make git -C /x push faster\""
expect none - "single-quoted git push"              "$R" "echo 'git -C x push'"
expect none - "grep for git push"                   "$R" "grep -n \"git push\" README.md"
expect none - "a comment naming git push"           "$R" "ls # then git push"
expect none - "heredoc body naming git push"        "$R" "cat > notes.md <<EOF
git -C /x push
EOF"
expect none - "commit via \$(cat <<'EOF') with an apostrophe" "$R" "git commit -m \"\$(cat <<'EOF'
fix: don't let git -c x=y push skip the gate
EOF
)\""
expect none - "unterminated quote without git push" "$R" "echo 'oops"
expect none - "git --version"                       "$R" "git --version push"

# --- Pushes whose target cannot be read: block, never guess ------------------
expect unparseable - "-C from a variable"               "$R" "git -C \"\$DIR\" push"
expect unparseable - "-C from a command substitution"   "$R" "git -C \$(pwd) push"
expect unparseable - "loop over repos"                  "$R" "for r in a b; do git -C ~/Dev/\$r push; done"
expect unparseable - "cd to a variable, then push"      "$R" "cd \"\$X\" && git push"
expect unparseable - "cd to a variable, then a relative -C" "$R" "cd \"\$X\" && git -C rel push"
expect push "$R" "cd to a variable, then an absolute -C"   "$OTHER" "cd \"\$X\" && git -C $R push"
expect push "$R" "cd to a variable, then cd to a literal" "$OTHER" "cd \"\$X\"; cd $R; git push"
expect unparseable - "two repos in one call"            "$OTHER" "git -C $R push && git -C \"$SP\" push"
expect unparseable - "xargs git push"                   "$R" "echo origin | xargs git push"
expect unparseable - "timeout wrapper"                  "$R" "timeout 60 git push"
expect unparseable - "unknown git option before push"   "$R" "git --frobnicate push"
expect unparseable - "-c alias that names push"         "$R" "git -c alias.p=push p"
expect unparseable - "--git-dir not ending in .git"     "$R" "git --git-dir=/srv/bare-repo push"
expect unparseable - "bash -c with an expansion"        "$R" "bash -c \"git -C \$X push\""
expect unparseable - "git submodule foreach push"       "$R" "git submodule foreach 'git push'"
expect unparseable - "dynamic git binary"               "$R" "\"\$(command -v git)\" -C $R push"
expect unparseable - "unterminated quote after a push"  "$R" "git -C $R push 'oops"

expect push "$R" "same repo twice is one target"        "$OTHER" "git -C $R push origin a && git -C $R push origin b"
mkdir -p "$ROOT/café x"
expect push "$ROOT/café x" "a non-ASCII path, and non-ASCII text after it" "$OTHER" "git -C \"$ROOT/café x\" push; echo \"é ü — fin\""

# --- Review round 2 (2026-12-11): shapes the round-1 parser let through -------
# Regression: ecb4764 — each of these exited 0 on a red repo under 02f4594.
expect push "$R"   "env -C <dir> git push"                         "$OTHER" "env -C $R git push"
expect push "$R"   "env --chdir=<dir> git push"                    "$OTHER" "env --chdir=$R git push"
expect push "$R"   "/usr/bin/env --chdir <dir> git push"           "$OTHER" "/usr/bin/env --chdir $R git push"
expect unparseable - "env -C <expansion> git push"                 "$OTHER" "env -C \"\$X\" git push"
expect push "$OTHER" "an env -C ends with its own command"         "$OTHER" "env -C $R true; git push"
expect push "$HOME/no-such-pushgate-dir" "GIT_DIR=~/... expands like bash" "$OTHER" "GIT_DIR=~/no-such-pushgate-dir/.git git push"
expect push "$HOME/no-such-pushgate-dir" "GIT_WORK_TREE=~/... expands"     "$OTHER" "GIT_WORK_TREE=~/no-such-pushgate-dir git push"
expect unparseable - "-C ~user/... cannot be read"                 "$OTHER" "git -C ~someuser/Dev/red push"
expect push "$R"   "/usr/bin/time git push"                        "$OTHER" "/usr/bin/time -p git -C $R push"
expect push "$R"   "stdbuf -oL git push"                           "$OTHER" "stdbuf -oL -e 0 git -C $R push"
expect push "$R"   "arch -arm64 git push"                          "$OTHER" "arch -arm64 git -C $R push"
expect push "$R"   "builtin-free command path: /usr/bin/nohup"     "$OTHER" "/usr/bin/nohup git -C $R push"
expect push "$R"   "caffeinate -dims git push"                     "$OTHER" "caffeinate -dims -t 60 git -C $R push"
expect push "$R"   "nice -n 5 git push"                            "$OTHER" "nice -n 5 git -C $R push"
expect unparseable - "an unknown wrapper in front of git push"     "$OTHER" "with-retry 3 git -C $R push"
expect none - "echo git push stays inert"                          "$OTHER" "echo git -C $R push"
expect push "$R"   "bash <<'EOF' heredoc script"                   "$OTHER" "bash <<'EOF'
cd $R
git push
EOF"
expect push "$R"   "sh -s <<EOF heredoc script"                    "$OTHER" "sh -s <<EOF
git -C $R push
EOF"
expect none - "a heredoc fed to cat is not a script"               "$OTHER" "cat <<'EOF' > f
git -C $R push
EOF"
expect push "$R"   "bash <<< here-string"                          "$OTHER" "bash <<< 'git -C $R push'"
expect unparseable - "a pipe into bash"                            "$OTHER" "echo 'git -C $R push' | bash"
expect unparseable - "bash < file"                                 "$OTHER" "bash < push-it.sh; echo git"
expect push "$R"   "\${x:-\"}\"} before a push parses"             "$OTHER" "echo \${x:-\"}\"}; git -C $R push"
expect_reason "cd -" "cd - && git push names cd - in its reason"   "$OTHER" "cd - && git push"
expect_reason "unterminated" "an unparseable command says what is unterminated" "$OTHER" "git -C $R push 'oops"
PUSH_SCAN_MAX_BYTES=2000 git_push_scan "$(printf 'git -C %s push #%02000d' "$R" 0)" "$OTHER"
if [ "$PUSH_SCAN" = unparseable ] && case "$PUSH_REASON" in *"too large"*) true ;; *) false ;; esac; then
  PASS=$((PASS + 1)); printf '  ok    a command over the size bound blocks rather than risk the hook timeout\n'
else
  FAIL=$((FAIL + 1)); printf '  FAIL  size bound — got %s [%s]\n' "$PUSH_SCAN" "$PUSH_REASON"
fi

# Regression: ecb4764 — the reader rebuilt the whole text per line and grew
# words a character at a time: 1 MB took 53.6 s through the hook (180 s hook
# ceiling, and a timed-out hook does not block). Bound is generous on purpose.
BIGF="$ROOT/big.txt"
# Long lines and long words are what made it quadratic, not line count.
{ printf "cat > notes <<'EOF'\n%0240000d git -C x push, don't\n%0240000d\nEOF\n" 1 2
  printf "echo '%0240000d' %0240000d\n" 3 4
  printf 'git -C %s push\n' "$R"; } > "$BIGF"
T0=$(date +%s); git_push_scan "$(cat "$BIGF")" "$OTHER"; T1=$(date +%s)
if [ "$PUSH_SCAN" = push ] && [ "$PUSH_DIR" = "$R" ] && [ $((T1 - T0)) -le 5 ]; then
  PASS=$((PASS + 1)); printf '  ok    a 1 MB heredoc command parses in %ss (bound 5s)\n' $((T1 - T0))
else
  FAIL=$((FAIL + 1)); printf '  FAIL  1 MB parse — %s dir=[%s] in %ss\n' "$PUSH_SCAN" "$PUSH_DIR" $((T1 - T0))
fi

# Regression: 2026-12-11 round 3. The default bound was 8,000,000 characters, but
# token-dense text parses superlinearly (5.9 MB in 252 s), past the hook's 180 s
# timeout, which does not block. The default must refuse anything over 1 MB.
git_push_scan "$(printf 'git -C %s push #%01000000d' "$R" 0)" "$OTHER"
if [ "$PUSH_SCAN" = unparseable ]; then
  PASS=$((PASS + 1)); printf '  ok    default bound refuses a command over 1,000,000 characters\n'
else
  FAIL=$((FAIL + 1)); printf '  FAIL  default bound let %s characters through (%s)\n' "$(printf 'git -C %s push #%01000000d' "$R" 0 | wc -c)" "$PUSH_SCAN"
fi

# --- The env prefix belongs to the push's own simple command ------------------
expect_env TEST_GATE_SKIP 0 "skip honoured on git -c x=y push"         "TEST_GATE_SKIP=1 git -c x=y push"
expect_env TEST_GATE_SKIP 0 "skip honoured through env"                "env TEST_GATE_SKIP=true git --no-pager push"
expect_env TEST_GATE_SKIP 1 "skip named in an earlier command is not"  "echo TEST_GATE_SKIP=1 && git -c x=y push"
expect_env TEST_GATE_SKIP 1 "skip on another command's prefix is not"  "TEST_GATE_SKIP=1 npm test && git push"
expect_env TEST_GATE_SKIP 1 "TEST_GATE_SKIP=0 is not"                  "TEST_GATE_SKIP=0 git push"
expect_env TEST_GATE_SKIP 1 "one of two pushes without it is not"      "TEST_GATE_SKIP=1 git push origin a && git push origin b"
expect_env PAYLOAD_GATE_ACCEPT 0 "quoted value is honoured"            "PAYLOAD_GATE_ACCEPT=\"1\" git push"

echo
printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]

#!/bin/bash
# resolve-repo.sh — the one parser that decides whether a Bash command pushes,
# and which repo that push targets. Sourced by push-build-gate (blocking) and
# stale-readme-guard (advisory), never executed; the shebang is for shellcheck.
# Must run on macOS's /bin/bash 3.2: no associative arrays, no ${x,,}.
#
# git_push_scan <cmd> <base cwd>
#   cmd       the shell command text (tool_input.command)
#   base cwd  the payload's .cwd, the directory the command starts in
# Sets:
#   PUSH_SCAN    none         the command runs no `git ... push`
#                push         it does; PUSH_DIR names the target directory
#                unparseable  it pushes, or may, but the target cannot be read
#                             from the text; PUSH_REASON says why
#   PUSH_DIR     target directory: NOT necessarily a repo or a repo toplevel.
#                Callers run `git -C "$PUSH_DIR" rev-parse --show-toplevel`
#                and treat failure as a no-op, never as a guess (2026-09-24:
#                a helper that guessed turned a push from ~/Dev into a build
#                of every child repo).
#   PUSH_REASON  for unparseable
#   PUSH_ENV     one "<push index> NAME=VALUE" line per env assignment on each
#                push's own simple command; read it through push_env_enabled.
#
# Why a tokenizer and not a regex. Until 2026-12-11 three regexes and a Python
# one answered this, all of the shape `git( -C <path>)? push`. Every other global
# option git accepts before the subcommand (`-c k=v`, `--no-pager`, `--git-dir`,
# a second option after `-C`) skipped the build gate at exit 0, and those shapes
# match the allow rule `Bash(git -C * push*)`, so they ran unattended. A regex
# also cannot read a quoted path, tell `git push` from `echo git push`, or skip
# a heredoc body. So the awk program below lexes the command the way the shell
# would — quotes, escapes, comments, heredocs, `$(...)`, subshells, separators —
# and then reads each simple command in command position:
#   - leading NAME=VALUE words (a leading ~ in the value expands, as in bash)
#     and the wrappers that run their operand in place, matched by basename:
#     env (its -C/--chdir is a directory change for that command only),
#     command, builtin, exec, time, nohup, stdbuf, arch, caffeinate, nice,
#     ionice;
#   - `cd`/`pushd` change the directory later commands start from (a subshell's
#     cd ends with the subshell);
#   - `bash|sh|zsh -c <script>`, `eval`, and a shell fed a heredoc or a
#     here-string are lexed again as commands; a shell fed a pipe or a file
#     runs a script the gate cannot read;
#   - for `git`, the global options with git's own arity (git 2.54 man page,
#     separate argument probed: -C -c --git-dir --work-tree --namespace
#     --config-env --attr-source), then the subcommand. `push` is a push.
#   - any other command with a `git` word and a later `push` word is a wrapper
#     the gate cannot see through, unless it only prints or matches its
#     arguments (echo, printf, grep...: see inert() below).
# `-c` values are skipped, never forwarded: the target is resolved from -C,
# --git-dir and --work-tree only, so `-c core.fsmonitor=<program>` can never
# make the gate itself run something.
#
# Unparseable is a block in push-build-gate (exit 2), on purpose. It covers a
# target the text does not fix (`-C "$X"`, `cd $(...)`, `cd -`, `~user`, a
# loop), two repos in one call, a push behind a wrapper it cannot read
# (xargs, timeout, sudo, find, submodule foreach, a shell reading a pipe), an
# unknown git option or a `-c alias.*` naming push, a command the lexer cannot
# read whose text still holds a git ... push shape, and a command too large to
# parse well inside the hook's 180 s ceiling. Gating such a push against the
# call cwd would build the wrong repo in silence, which is the bypass itself.

_PUSH_SCAN_AWK='
function emit(t, v, d) { nt++; tt[nt] = t; tv[nt] = v; td[nt] = d }
function endword() {
  if (inw) emit("W", w, dyn)
  w = ""; inw = 0; dyn = 0
}
function pushctx(kind) {
  sp++; stk[sp] = kind; sw[sp] = w; sinw[sp] = inw; sdyn[sp] = dyn
  w = ""; inw = 0; dyn = 0
}
function popsubst() {
  endword(); emit("SCLOSE", "", 0)
  w = sw[sp]; inw = 1; dyn = 1; sp--
}
function fail(why) { if (!lexerr) lexwhy = why; lexerr = 1 }
# Every scan below appends runs with substr(), never a character at a time:
# growing a string by one character is quadratic in awk, and a 1 MB command
# took 53.6 s that way (review round 2, 2026-12-11).
#
# The dollar at C[i]; returns the index of the last character consumed.
function dollar(i,    nx, j, depth, q) {
  nx = C[i + 1]
  if (nx == "(") {
    if (C[i + 2] == "(") {
      depth = 0
      for (j = i + 1; j <= n; j++) {
        if (C[j] == "(") depth++
        else if (C[j] == ")") { depth--; if (depth == 0) break }
      }
      if (j > n) fail("unterminated $((...))")
      dyn = 1; inw = 1; return j
    }
    pushctx("subst"); emit("SOPEN", "", 0); return i + 1
  }
  if (nx == "{") {
    # Quotes inside ${...} hold braces that do not close it: ${x:-"}"}.
    depth = 0; q = ""
    for (j = i + 1; j <= n; j++) {
      if (q != "") { if (C[j] == "\\" && q == "\"") j++; else if (C[j] == q) q = ""; continue }
      if (C[j] == "\047" || C[j] == "\"") { q = C[j]; continue }
      if (C[j] == "\\") { j++; continue }
      if (C[j] == "{") depth++
      else if (C[j] == "}") { depth--; if (depth == 0) break }
    }
    if (j > n) { fail("unterminated ${...}"); return n }
    if (substr(s, i + 2, j - i - 2) == "HOME") w = w HOMEV; else dyn = 1
    inw = 1; return j
  }
  if (nx == "\047") {
    for (j = i + 2; j <= n; j++) {
      if (C[j] == "\\") { w = w C[j + 1]; j++; continue }
      if (C[j] == "\047") break
      w = w C[j]
    }
    if (j > n) fail("unterminated $\047...\047")
    inw = 1; return j
  }
  if (nx ~ /[A-Za-z_]/) {
    for (j = i + 1; j <= n && C[j] ~ /[A-Za-z0-9_]/; j++) ;
    if (substr(s, i + 1, j - i - 1) == "HOME") w = w HOMEV; else dyn = 1
    inw = 1; return j - 1
  }
  if (nx ~ /[0-9@*#?$!-]/) { dyn = 1; inw = 1; return i + 1 }
  w = w "$"; inw = 1; return i
}
# Called on an unquoted newline at C[i]: reads the bodies of pending heredocs,
# keeping each one (a shell fed a heredoc runs it as its script).
function heredocs(i,    k, j, st, cmp, b0) {
  for (k = 1; k <= nhd; k++) {
    b0 = i + 1; j = i
    while (j < n) {
      st = j + 1
      for (j = st; j <= n && C[j] != "\n"; j++) ;
      cmp = substr(s, st, j - st)
      if (hdstrip[k]) sub(/^\t+/, "", cmp)
      if (cmp == hd[k]) { hdbody[hdid[k]] = substr(s, b0, st - b0); break }
    }
    if (j > n) hdbody[hdid[k]] = substr(s, b0)
    i = (j > n ? n : j)
  }
  nhd = 0
  return i
}
# A tilde bash expands: at the start of a word, or right after the = (or a :)
# of an assignment. ~ and ~/ are $HOME; ~user, ~+ and ~- are not knowable here.
function tildepos() {
  return !inw || w ~ /^[A-Za-z_][A-Za-z0-9_]*=$/ || (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ && w ~ /:$/)
}
function lex(text,    i, c, top, j, d, delim, q, quoted, op) {
  s = text
  n = split(s, C, ""); nt = 0; sp = 0; w = ""; inw = 0; dyn = 0; nhd = 0; hdn = 0
  lexerr = 0; lexwhy = ""
  for (i = 1; i <= n; i++) {
    c = C[i]; top = (sp > 0 ? stk[sp] : "")
    if (top == "dq") {
      if (c == "\"") { sp--; continue }
      if (c == "\\") {
        if (C[i + 1] == "\n") { i++; continue }
        if (C[i + 1] ~ /[$`"\\]/) { w = w C[i + 1]; i++; continue }
        w = w c; continue
      }
      if (c == "$") { i = dollar(i); continue }
      if (c == "`") { pushctx("btick"); emit("SOPEN", "", 0); continue }
      for (j = i; j <= n && C[j] !~ /["\\$`]/; j++) ;
      w = w substr(s, i, j - i); i = j - 1; continue
    }
    if (c == "\\") {
      if (C[i + 1] == "\n") { i++; continue }
      w = w C[i + 1]; inw = 1; i++; continue
    }
    if (c == "\047") {
      for (j = i + 1; j <= n && C[j] != "\047"; j++) ;
      if (j > n) { fail("unterminated single quote"); return 0 }
      w = w substr(s, i + 1, j - i - 1); inw = 1; i = j; continue
    }
    if (c == "\"") { inw = 1; sp++; stk[sp] = "dq"; continue }
    if (c == "$") { i = dollar(i); continue }
    if (c == "`") {
      if (top == "btick") popsubst()
      else { pushctx("btick"); emit("SOPEN", "", 0) }
      continue
    }
    if (c == "#" && !inw) {
      while (i < n && C[i + 1] != "\n") i++
      continue
    }
    if (c == " " || c == "\t") { endword(); continue }
    if (c == "\n") { endword(); emit("SEP", "", 0); i = heredocs(i); continue }
    if (c == ";") { endword(); emit("SEP", "", 0); continue }
    if (c == "&") {
      if (C[i + 1] == ">") { endword(); emit("REDIR", "", 0); i++; if (C[i + 1] == ">") i++; continue }
      if (C[i + 1] == "&") i++
      endword(); emit("SEP", "", 0); continue
    }
    if (c == "|") {
      endword()
      if (C[i + 1] == "|") { i++; emit("SEP", "", 0); continue }
      if (C[i + 1] == "&") i++
      emit("PIPE", "", 0); continue
    }
    if (c == "(") { endword(); sp++; stk[sp] = "paren"; emit("OPEN", "", 0); continue }
    if (c == ")") {
      if (top == "subst") { popsubst(); continue }
      endword()
      if (top == "paren") { sp--; emit("CLOSE", "", 0) } else emit("SEP", "", 0)
      continue
    }
    if (c == "<" || c == ">") {
      if (C[i + 1] == "(") { inw = 1; pushctx("subst"); emit("SOPEN", "", 0); i++; continue }
      if (inw && w ~ /^[0-9]+$/) { w = ""; inw = 0 }
      endword()
      if (c == "<" && C[i + 1] == "<" && C[i + 2] == "<") { i += 2; emit("HS", "", 0); continue }
      if (c == "<" && C[i + 1] == "<") {
        i += 1; d = 0
        if (C[i + 1] == "-") { d = 1; i++ }
        while (C[i + 1] == " " || C[i + 1] == "\t") i++
        delim = ""; q = ""; quoted = 0
        for (j = i + 1; j <= n; j++) {
          if (q != "") { if (C[j] == q) q = ""; else delim = delim C[j]; continue }
          if (C[j] == "\047" || C[j] == "\"") { q = C[j]; quoted = 1; continue }
          if (C[j] == "\\") { delim = delim C[j + 1]; quoted = 1; j++; continue }
          if (C[j] ~ /[ \t\n;&|<>()]/) break
          delim = delim C[j]
        }
        i = j - 1; nhd++; hdn++; hd[nhd] = delim; hdstrip[nhd] = d; hdid[nhd] = hdn
        hdbody[hdn] = ""; hdq[hdn] = quoted
        emit("HD", hdn, 0)
        continue
      }
      op = c
      while (C[i + 1] ~ /[<>&|]/) { i++; op = op C[i] }
      emit(op == "<" ? "RIN" : "REDIR", "", 0); continue
    }
    if (c == "~" && tildepos()) {
      if (i == n || C[i + 1] ~ /[\/ \t\n;&|)<>:]/) { w = w HOMEV; inw = 1; continue }
      if (C[i + 1] ~ /[A-Za-z_+-]/) { w = w "~"; inw = 1; dyn = 1; continue }
    }
    for (j = i + 1; j <= n && C[j] !~ /[ \t\n;&|()<>"\047\\$`~]/; j++) ;
    w = w substr(s, i, j - i); inw = 1; i = j - 1
  }
  endword()
  if (sp > 0) fail("unterminated " (stk[sp] == "dq" ? "double quote" : stk[sp] == "paren" ? "( subshell" : stk[sp] == "btick" ? "backtick" : "$(...)"))
  return !lexerr
}
function base(p) { sub(/.*\//, "", p); return p }
# Loose text check, used only where the text is opaque to the walk below.
function loosepush(t) {
  return t ~ /(^|[^A-Za-z0-9_.-])git([ \t\n]+-[^ \t\n]*([ \t\n]+[^- \t\n][^ \t\n]*)?)*[ \t\n]+push([^A-Za-z0-9_-]|$)/
}
function unparse(why) { if (!unres) unres = why }
function addstep(lv, p) {
  if (p ~ /^\//) steps[lv] = p; else if (steps[lv] == "") steps[lv] = p; else steps[lv] = steps[lv] SUBSEP p
}
function queue(text, lv, extra, kn) {
  nq++; qtext[nq] = text; qsteps[nq] = steps[lv] extra; qknown[nq] = kn; qwhy[nq] = kwhy[lv]
}
# Commands that only print, read or match their arguments: `echo git push`
# and `grep git push` run no push. Any OTHER command with a `git` word and a
# later `push` word is treated as a wrapper the gate cannot see through.
function inert(b) {
  return b ~ /^(echo|printf|print|grep|egrep|fgrep|rg|ag|ack|cat|head|tail|less|more|wc|sort|uniq|tr|cut|sed|awk|gawk|jq|yq|man|which|type|whatis|apropos|test|\[|\[\[|true|false|read|local|export|declare|typeset|readonly|alias|unalias|set|printenv|tee|column|fmt|fold|nl|diff|cmp|comm|file|basename|dirname|realpath|readlink|ls|mkdir|rm|cp|mv|touch|chmod|ln|git|gh|claude)$/
}
function analyze(lv,    m, k, a, ad, nas, an, av, avd, cmd, b, j, o, hasc, hass, script, Cs, gd, wt, gdd, wtd, alias, sub1, x, pu, why, hadx, ck, src, srcid, srct, srcd, pin, lst, lk, lkwhy, nsp, sparts) {
  m = cnt[lv]; cnt[lv] = 0; skip[lv] = 0; hsnext[lv] = 0
  src = cin[lv]; srcid = cinid[lv]; srct = cint[lv]; srcd = cind[lv]; cin[lv] = ""
  pin = pipein[lv]; pipein[lv] = 0
  if (m == 0) return
  for (k = 1; k <= m; k++) { a[k] = cw[lv, k]; ad[k] = cdy[lv, k] }
  if (src == "" && pin) src = "pipe"
  k = 1; nas = 0; lst = ""; lk = known[lv]; lkwhy = kwhy[lv]
  while (k <= m && a[k] ~ /^(!|\{|\}|then|do|else|elif|if|while|until|\[\[)$/) k++
  if (k <= m && a[k] ~ /^(for|case|select|function)$/) return
  # Assignments and the wrappers that run their operand as a command in this
  # same process tree, matched by basename (/usr/bin/time is time).
  while (k <= m) {
    if (a[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
      nas++; an[nas] = a[k]; sub(/=.*/, "", an[nas]); av[nas] = substr(a[k], length(an[nas]) + 2); avd[nas] = ad[k]
      k++; continue
    }
    if (ad[k]) break
    b = base(a[k])
    if (b == "command") { k++; if (a[k] == "-v" || a[k] == "-V") return; if (a[k] == "-p") k++; continue }
    if (b == "builtin" || b == "nohup") { k++; continue }
    if (b == "exec") { k++; while (a[k] ~ /^-/) { if (a[k] == "-a") k++; k++ }; continue }
    if (b == "time") { k++; while (a[k] ~ /^-[plh]+$/) k++; continue }
    if (b == "stdbuf") { k++; while (a[k] ~ /^-/) { if (a[k] ~ /^-[ioe]$/) k++; k++ }; continue }
    if (b == "arch") { k++; while (a[k] ~ /^-/) { if (a[k] ~ /^-[ed]$/) k++; k++ }; continue }
    if (b == "caffeinate") { k++; while (a[k] ~ /^-/) { if (a[k] ~ /^-[dimsu]*[wt]$/) k++; k++ }; continue }
    if (b == "nice") { k++; while (a[k] ~ /^-/) { if (a[k] == "-n") k++; k++ }; continue }
    if (b == "ionice") { k++; while (a[k] ~ /^-/) { if (a[k] ~ /^-[cnpPu]$/) k++; k++ }; continue }
    if (b == "env") {
      k++
      while (k <= m && a[k] ~ /^-/) {
        x = ""
        if (a[k] == "-C" || a[k] == "--chdir") { x = a[k + 1]; hadx = ad[k + 1]; k += 2 }
        else if (a[k] ~ /^--chdir=/) { x = substr(a[k], 9); hadx = ad[k]; k++ }
        else if (a[k] ~ /^-S|^--split-string/) {
          for (j = k; j <= m; j++) if (a[j] ~ /push/) { unparse("env -S splits a string the gate cannot read"); return }
          return
        }
        else if (a[k] ~ /^-[uP]$/) { k += 2; continue }
        else { k++; continue }
        if (hadx) { lk = 0; lkwhy = "env -C names an expansion" }
        else if (x != "") { lst = lst SUBSEP x; if (x ~ /^\//) lk = 1 }
      }
      continue
    }
    break
  }
  if (k > m) return
  cmd = a[k]; b = base(cmd)
  if (ad[k]) {
    for (j = k + 1; j <= m; j++) if (a[j] == "push") { unparse("the command word is an expansion"); return }
    return
  }
  if (b == "cd" || b == "pushd") {
    for (j = k + 1; j <= m && a[j] ~ /^-[LPe@]+$/; j++) ;
    if (j > m) { steps[lv] = HOMEV; known[lv] = 1; return }
    if (a[j] == "-") { known[lv] = 0; kwhy[lv] = "an earlier `cd -` leaves the directory unknown"; return }
    if (a[j] ~ /^[+-][0-9]/) { known[lv] = 0; kwhy[lv] = "an earlier " b " " a[j] " leaves the directory unknown"; return }
    if (ad[j]) { known[lv] = 0; kwhy[lv] = "an earlier cd names an expansion"; return }
    if (a[j] ~ /^\//) known[lv] = 1
    addstep(lv, a[j]); return
  }
  if (b == "popd") { known[lv] = 0; kwhy[lv] = "an earlier popd leaves the directory unknown"; return }
  if (b ~ /^(bash|sh|zsh|dash|ksh)$/) {
    hasc = 0; hass = 0; script = 0
    for (j = k + 1; j <= m; j++) {
      if (a[j] ~ /^[-+]o$/ || a[j] ~ /^[-+]O$/ || a[j] == "--rcfile" || a[j] == "--init-file") { j++; continue }
      if (a[j] ~ /^--/) continue
      if (a[j] ~ /^[-+]/) { if (a[j] ~ /^-[A-Za-z]*c/) hasc = 1; if (a[j] ~ /^-[A-Za-z]*s/) hass = 1; continue }
      script = j; break
    }
    if (hasc) {
      if (!script) return
      if (ad[script]) { if (loosepush(a[script])) unparse(b " -c script with an expansion"); return }
      queue(a[script], lv, lst, lk); return
    }
    if (script && !hass) return
    # No -c and no script file: the shell runs whatever arrives on stdin.
    if (src == "hd") { queue(hdbody[srcid], lv, lst, lk); return }
    if (src == "hs") {
      if (srcd) { if (loosepush(srct)) unparse(b " reads a here-string with an expansion"); return }
      queue(srct, lv, lst, lk); return
    }
    if (src == "file") { unparse(b " runs a script read from a file"); return }
    if (src == "pipe") { unparse(b " runs a script read from a pipe"); return }
    return
  }
  if (b == "eval") {
    x = ""; hadx = 0
    for (j = k + 1; j <= m; j++) { x = x (j > k + 1 ? " " : "") a[j]; if (ad[j]) hadx = 1 }
    if (hadx) { if (loosepush(x)) unparse("eval with an expansion"); return }
    queue(x, lv, lst, lk); return
  }
  if (b != "git") {
    for (j = k + 1; j <= m; j++) {
      if (!inert(b) && base(a[j]) == "git") {
        for (o = j + 1; o <= m; o++) if (a[o] == "push") { unparse("a push behind " b ", which the gate cannot read through"); return }
      }
      if (b ~ /^(xargs|sudo|doas|timeout|gtimeout|watch|parallel|find|flock|chronic|unbuffer|script)$/ && loosepush(a[j])) {
        unparse("a push behind " b ", which the gate cannot read through"); return
      }
    }
    return
  }
  Cs = ""; gd = ""; wt = ""; gdd = 0; wtd = 0; alias = 0; why = ""; ck = lk
  for (j = 1; j <= nas; j++) {
    if (an[j] == "GIT_DIR") { gd = av[j]; gdd = avd[j] }
    if (an[j] == "GIT_WORK_TREE") { wt = av[j]; wtd = avd[j] }
  }
  j = k + 1
  while (j <= m) {
    o = a[j]
    if (o == "-C") {
      if (ad[j + 1]) why = "-C names an expansion"
      else if (a[j + 1] != "") { Cs = Cs SUBSEP a[j + 1]; if (a[j + 1] ~ /^\//) ck = 1 }
      j += 2; continue
    }
    if (o == "-c") { x = a[j + 1]; if (x ~ /^alias\./ && x ~ /push/) alias = 1; j += 2; continue }
    if (o == "--config-env" || o == "--namespace" || o == "--attr-source") { j += 2; continue }
    if (o == "--git-dir") { gd = a[j + 1]; gdd = ad[j + 1]; j += 2; continue }
    if (o == "--work-tree") { wt = a[j + 1]; wtd = ad[j + 1]; j += 2; continue }
    if (o ~ /^--git-dir=/) { gd = substr(o, 11); gdd = ad[j]; j++; continue }
    if (o ~ /^--work-tree=/) { wt = substr(o, 13); wtd = ad[j]; j++; continue }
    if (o ~ /^(-h|--help|-v|--version|--exec-path|--html-path|--man-path|--info-path)$/) return
    if (o ~ /^(-p|--paginate|-P|--no-pager|--bare|--no-replace-objects|--no-lazy-fetch|--no-optional-locks|--no-advice|--literal-pathspecs|--glob-pathspecs|--noglob-pathspecs|--icase-pathspecs)$/ \
        || o ~ /^--(exec-path|namespace|config-env|attr-source|list-cmds)=/) { j++; continue }
    if (o ~ /^-/) {
      for (x = j + 1; x <= m; x++) if (a[x] == "push") { unparse("unknown git option " o " before push"); return }
      return
    }
    break
  }
  if (j > m) return
  sub1 = a[j]
  if (ad[j]) { unparse("the git subcommand is an expansion"); return }
  if (sub1 != "push" && alias) { unparse("a -c alias names push"); return }
  if (sub1 == "submodule") {
    for (x = j + 1; x <= m; x++) if (a[x] == "push" || loosepush(a[x])) { unparse("git submodule foreach runs a push"); return }
    return
  }
  if (sub1 != "push") return
  if (why != "") { unparse(why); return }
  if (wt ~ /^\// || gd ~ /^\//) ck = 1
  if (!ck) { unparse(lkwhy != "" ? lkwhy : "the starting directory is unknown"); return }
  if (gdd || wtd) { unparse("--git-dir or --work-tree names an expansion"); return }
  np++
  pu = np
  x = steps[lv] lst Cs
  if (x ~ /[\t\n]/ || gd ~ /[\t\n]/ || wt ~ /[\t\n]/) { unparse("a path holds a tab or newline"); return }
  print "P\t" pu
  nsp = split(x, sparts, SUBSEP)
  for (o = 1; o <= nsp; o++) if (sparts[o] != "") print "S\t" pu "\t" sparts[o]
  if (gd != "") print "G\t" pu "\t" gd
  if (wt != "") print "T\t" pu "\t" wt
  for (o = 1; o <= nas; o++) if (av[o] !~ /[\t\n]/) print "A\t" pu "\t" an[o] "=" av[o]
}
function newlevel(lv, from) {
  cnt[lv] = 0; skip[lv] = 0; hsnext[lv] = 0; cin[lv] = ""; pipein[lv] = 0
  steps[lv] = steps[from]; known[lv] = known[from]; kwhy[lv] = kwhy[from]
}
function walk(st, kn, wh,    i, lv) {
  lv = 1; steps[0] = st; known[0] = kn; kwhy[0] = wh; newlevel(1, 0)
  for (i = 1; i <= nt; i++) {
    if (tt[i] == "W") {
      if (hsnext[lv]) { hsnext[lv] = 0; cin[lv] = "hs"; cint[lv] = tv[i]; cind[lv] = td[i]; continue }
      if (skip[lv]) { skip[lv] = 0; continue }
      cnt[lv]++; cw[lv, cnt[lv]] = tv[i]; cdy[lv, cnt[lv]] = td[i]; continue
    }
    if (tt[i] == "REDIR") { skip[lv] = 1; continue }
    if (tt[i] == "RIN") { skip[lv] = 1; cin[lv] = "file"; continue }
    if (tt[i] == "HS") { hsnext[lv] = 1; continue }
    if (tt[i] == "HD") { cin[lv] = "hd"; cinid[lv] = tv[i]; continue }
    if (tt[i] == "SEP") { analyze(lv); continue }
    if (tt[i] == "PIPE") { analyze(lv); pipein[lv] = 1; continue }
    if (tt[i] == "OPEN" || tt[i] == "SOPEN") {
      if (tt[i] == "OPEN") analyze(lv)
      lv++; newlevel(lv, lv - 1); continue
    }
    if (tt[i] == "CLOSE" || tt[i] == "SCLOSE") {
      analyze(lv)
      if (lv > 1) lv--
      continue
    }
  }
  while (lv >= 1) { analyze(lv); lv-- }
}
# The whole command is one record: RS is a byte no command holds, so the text
# is read in one go rather than rebuilt line by line (quadratic, round 2).
BEGIN { HOMEV = ENVIRON["HOME"]; RS = "\001" }
{ text = (NR == 1 ? $0 : text "\001" $0) }
END {
  nq = 1; qtext[1] = text; qsteps[1] = ""; qknown[1] = 1; qwhy[1] = ""
  for (qi = 1; qi <= nq && qi <= 16; qi++) {
    if (!lex(qtext[qi])) {
      if (loosepush(qtext[qi])) unparse("the command could not be parsed: " lexwhy)
      continue
    }
    walk(qsteps[qi], qknown[qi], qwhy[qi])
  }
  if (unres) print "U\t" unres
  print "END"
}
'

_PUSH_TAB=$(printf '\t')
_PUSH_NL='
'

# _push_scan_finish — folds the steps of one push into its target directory.
# Reads and writes git_push_scan's locals (bash scoping is dynamic): d, gd, wt,
# dirs, n. Returns 1, with PUSH_REASON set, when the target cannot be read.
_push_scan_finish() {
  local g target top
  [ "$n" -eq 0 ] && return 0
  if [ -n "$wt" ]; then
    case "$wt" in /*) d="$wt" ;; *) d="$d/$wt" ;; esac
  elif [ -n "$gd" ]; then
    g="${gd%/}"
    case "$g" in
      .git) ;;
      */.git) g="${g%/.git}"; case "$g" in /*) d="$g" ;; *) d="$d/$g" ;; esac ;;
      *) PUSH_REASON="--git-dir $gd does not name a .git directory"; return 1 ;;
    esac
  fi
  target=$(cd "$d" 2>/dev/null && pwd -P) || target="$d"
  top=$(git -C "$target" rev-parse --show-toplevel 2>/dev/null) || top="$target"
  case "$_PUSH_NL$dirs$_PUSH_NL" in
    *"$_PUSH_NL$top$_PUSH_NL"*) ;;
    *) dirs="${dirs:+$dirs$_PUSH_NL}$top" ;;
  esac
  PUSH_DIR="$target"
  gd=""; wt=""
  return 0
}

git_push_scan() {
  local cmd="$1" cwd="$2" out line kind rest idx d="" gd="" wt="" dirs="" n=0
  PUSH_SCAN=none; PUSH_DIR=""; PUSH_REASON=""; PUSH_ENV=""; PUSH_COUNT=0
  # Cheap exit for the common case: no `git` or no `push` anywhere in the text.
  case "$cmd" in *git*) ;; *) return 0 ;; esac
  case "$cmd" in *push*) ;; *) return 0 ;; esac
  # The parse is NOT linear on token-dense text (measured 2026-12-11: 1.0 MB in
  # 13 s, 4.4 MB in 135 s, 5.9 MB in 252 s), and the hook has a 180 s ceiling
  # that must also cover the build; a hook killed by it does not block. The
  # largest real command in 60 days of transcripts was ~70 kB. Past this bound,
  # block.
  if [ "${#cmd}" -gt "${PUSH_SCAN_MAX_BYTES:-1000000}" ]; then
    PUSH_SCAN=unparseable
    PUSH_REASON="the command is too large to parse in time (${#cmd} characters)"
    return 0
  fi
  [ -z "$cwd" ] && cwd="$PWD"

  # A parser that did not finish (awk missing, killed, crashed) cannot say
  # whether this pushes: the END marker is the proof it ran to the end.
  # LC_ALL=C: bytes, not characters. In a UTF-8 locale this awk splits by
  # character but substr() then fails on a multibyte one ("towc: multibyte
  # conversion failure"); byte semantics keep every path byte-exact.
  out=$(printf '%s' "$cmd" | LC_ALL=C awk "$_PUSH_SCAN_AWK" 2>/dev/null)
  case "$out" in
    *END) ;;
    *) PUSH_SCAN=unparseable; PUSH_REASON="the push parser did not run"; return 0 ;;
  esac

  # Each P record is followed by its S (cd and -C steps, in order), G (git
  # dir), T (work tree) and A (env assignment) records, tab-separated.
  while IFS= read -r line; do
    kind="${line%%"$_PUSH_TAB"*}"
    rest="${line#*"$_PUSH_TAB"}"
    case "$kind" in
      P) _push_scan_finish || { PUSH_SCAN=unparseable; PUSH_DIR=""; return 0; }
         n=$((n + 1)); d="$cwd" ;;
      S) rest="${rest#*"$_PUSH_TAB"}"
         case "$rest" in /*) d="$rest" ;; *) d="$d/$rest" ;; esac ;;
      G) gd="${rest#*"$_PUSH_TAB"}" ;;
      T) wt="${rest#*"$_PUSH_TAB"}" ;;
      A) idx="${rest%%"$_PUSH_TAB"*}"
         PUSH_ENV="${PUSH_ENV}${idx} ${rest#*"$_PUSH_TAB"}$_PUSH_NL" ;;
      U) PUSH_SCAN=unparseable; PUSH_REASON="$rest"; PUSH_DIR=""; return 0 ;;
    esac
  done <<EOF
$out
EOF
  _push_scan_finish || { PUSH_SCAN=unparseable; PUSH_DIR=""; return 0; }
  PUSH_COUNT=$n
  [ "$n" -eq 0 ] && return 0
  case "$dirs" in
    *"$_PUSH_NL"*) PUSH_SCAN=unparseable; PUSH_DIR=""
                   PUSH_REASON="this call pushes more than one repo"; return 0 ;;
  esac
  PUSH_SCAN=push
}

# push_env_enabled <NAME>
# True when EVERY push in the last scan carries NAME=1 or NAME=true (any case)
# as an environment prefix of its own simple command: shell semantics for an
# env prefix, nothing looser. A mention in another command (`echo NAME=1 &&
# git push`), or on only one of two pushes, does not count.
push_env_enabled() {
  local want="$1" i=1 line ok val
  [ "${PUSH_COUNT:-0}" -gt 0 ] || return 1
  while [ "$i" -le "$PUSH_COUNT" ]; do
    ok=1
    while IFS= read -r line; do
      case "$line" in
        "$i $want="*)
          val=$(printf '%s' "${line#"$i $want="}" | tr '[:upper:]' '[:lower:]')
          case "$val" in 1|true) ok=0 ;; *) ok=1 ;; esac ;;
      esac
    done <<EOF
$PUSH_ENV
EOF
    [ "$ok" -eq 0 ] || return 1
    i=$((i + 1))
  done
  return 0
}

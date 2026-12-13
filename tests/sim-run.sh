#!/usr/bin/env bash
# End-to-end simulation of `cw run`: real tmux (private socket), real git (a local bare repo as GitHub), the real cw and
# hooks; fake gh (tests/sim/ghsim.py: PRs, CI with a delay, BEHIND/CLEAN, auto-merge) and fake claude (tests/sim/claude.py:
# a build session that commits, runs cw review/pr/ci and stays open). Zero model tokens.
# Usage: bash tests/sim-run.sh [max2|full|failstart ...]   (default: all three, about 3 minutes). Run it as a non-root user.
# Prints one verdict line per scenario (ok/FAIL); exit 1 on any FAIL. SIM_KEEP=1 keeps the temp dirs; a failing one is kept.
set -u
P=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" = 0 ] && echo "note: running as root; tests/sim-run.sh is meant for a non-root user" >&2
for t in tmux git script python3; do command -v "$t" >/dev/null || { echo "FAIL sim: $t not on PATH"; exit 1; }; done
REALGIT=$(command -v git); fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; keep=1; }
probe() { python3 "$P/tests/sim/probe.py" "$@"; }
feed() { exec sleep "$FEED" 2>/dev/null; }   # keeps a pty's stdin open; teardown kills it by its unique length
until_() { # timeout-seconds command...: poll until the command succeeds
  local end=$(( $(date +%s) + $1 )); shift
  while ! "$@" >/dev/null 2>&1; do [ "$(date +%s)" -ge "$end" ] && return 1; sleep 0.5; done
}
has() { [ -n "$(probe "$1")" ] && [ "$(probe "$1" | tr ' ' '\n' | sort | tr '\n' ' ')" = "$(echo "$2" | tr ' ' '\n' | sort | tr '\n' ' ')" ]; }
merged_all() { has merged "$1"; }
loop_ended() { ! tmux list-windows -t "$SESS" -F '#W' 2>/dev/null | grep -qx cw-run || tmux capture-pane -p -t "$SESS:cw-run" | grep -q "cw run ended"; }

ticket() { # NNN "Blocked by" title
  printf '# %s: %s\nBlocked by: %s\nBuilder: claude\nSpec: docs/specs/sim.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' \
    "$1" "$3" "$2" > "docs/tickets/$1-sim.md"
}

setup() { # a fresh world: fake bin, bare origin, the pilot clone, the fake GitHub server and the probe
  SIM=$(mktemp -d /tmp/cw-sim.XXXXXX); keep=${SIM_KEEP:-}; FEED=99999.$RANDOM$RANDOM
  export SIM_DIR=$SIM SIM_ORIGIN=$SIM/origin.git SIM_PLUGIN=$P SIM_REPO=$SIM/cw-pilot SIM_GH=$SIM/gh.json
  export HOME=$SIM/home GIT_CONFIG_GLOBAL=$SIM/gitconfig GIT_CONFIG_NOSYSTEM=1 TMUX_TMPDIR=$SIM/tmux TERM=xterm-256color
  export CW_CONFIG_DIR=$SIM/cfg CW_PLUGIN_CACHE=$SIM/nocache CW_RUN_POLL=1 CW_RUN_RETRY=3 CW_WATCH_POLL=0.5 CW_CI_POLL=1 SIM_CI_DELAY=${SIM_CI_DELAY:-3}
  unset TMUX TMUX_PANE CLAUDE_CODE_DISABLE_ADVISOR_TOOL DISABLE_TELEMETRY CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC
  mkdir -p "$SIM/bin" "$HOME" "$TMUX_TMPDIR" "$CW_CONFIG_DIR"; chmod 700 "$TMUX_TMPDIR"
  printf '#!/bin/sh\nexec python3 %q/tests/sim/ghsim.py "$@"\n' "$P" > "$SIM/bin/gh"
  printf '#!/bin/sh\nexec python3 %q/tests/sim/claude.py "$@"\n' "$P" > "$SIM/bin/claude"
  printf '#!/bin/sh\necho "$*" >> "$SIM_DIR/notes"\n' > "$SIM/bin/notify-send"   # every desktop notification, for the verdicts
  # git: real git, except an injected one-time failure of `git worktree add` for ticket $SIM_FAIL_WT (a failed cw start)
  printf '#!/bin/sh\nif [ "$1 $2" = "worktree add" ] && [ -n "${SIM_FAIL_WT:-}" ] && echo "$*" | grep -q "ticket-$SIM_FAIL_WT" && [ ! -e "$SIM_DIR/failed-wt" ]; then\n  : > "$SIM_DIR/failed-wt"; echo "fatal: sim: injected failure of git worktree add" >&2; exit 128\nfi\nexec %q "$@"\n' "$REALGIT" > "$SIM/bin/git"
  chmod +x "$SIM/bin/"*; export PATH="$SIM/bin:$PATH"
  git config --global user.email sim@sim; git config --global user.name sim; git config --global init.defaultBranch main
  git init -q --bare "$SIM_ORIGIN"
  git init -q "$SIM_REPO" && cd "$SIM_REPO" || exit 1
  mkdir -p docs/tickets docs/specs src .github/workflows; echo "# sim" > docs/specs/sim.md; echo "# cw-pilot" > README.md
  printf 'on: pull_request\njobs:\n  check:\n    runs-on: ubuntu-latest\n    steps: [{run: ./check}]\n' > .github/workflows/check.yml
  ticket 001 none "one"; ticket 002 none "two"; ticket 003 none "three"
  ticket 004 "#001" "four, stacked on 001"; ticket 005 "#002, #003" "five, blocked by 002 and 003"; ticket 006 none "six, added mid-run"
  git add -A && git commit -qm "pilot tickets" && git remote add origin "$SIM_ORIGIN" && git push -q origin main && git fetch -q origin
  SESS=cw-cw-pilot
  python3 "$P/tests/sim/ghsim.py" daemon & DAEMON=$!
  probe sample & SAMPLER=$!
}

teardown() { # $1 scenario name
  : > "$SIM/stop"; wait "$DAEMON" "$SAMPLER" 2>/dev/null
  tmux kill-server 2>/dev/null; pkill -f "^sleep $FEED\$" 2>/dev/null
  cd /; if [ -n "$keep" ]; then echo "     ($1 kept: $SIM)"; else rm -rf "$SIM"; fi
}

start_run() { # cw run from a plain terminal (a pty), like the user: the loop goes to window cw-run, the terminal attaches
  feed | script -qfec "cd $SIM_REPO && python3 $P/scripts/cw run $*" "$SIM/attach-$(date +%s%N).tty" >/dev/null 2>&1 &
  disown
  until_ 20 tmux has-session -t "$SESS"
}
said() { grep -q "$1" "$SIM_REPO/.git/coding-workflow/state/run.log" 2>/dev/null; }   # the loop's own log

clients() { tmux list-clients -t "$SESS" 2>/dev/null | wc -l; }
attached() { [ "$(clients)" -ge 1 ]; }
any_pr() { [ -n "$(probe merged)$(probe open-prs)" ]; }
building() { probe phases | grep -qE '"(red|green|checks)"'; }

summary_check() { # name tickets: common end-of-run checks
  local name=$1 want=$2 dead openp
  until_ 60 loop_ended || bad "$name: the cw run loop did not end after the merges ($(tmux capture-pane -p -t "$SESS:cw-run" 2>/dev/null | tail -3 | tr '\n' ' '))"
  openp=$(probe open-prs); [ -z "$openp" ] || bad "$name: PRs left open: $openp"
  [ ! -s "$SIM/gh.unknown" ] || bad "$name: cw made gh calls the fake does not know: $(sort -u "$SIM/gh.unknown" | head -3 | tr '\n' ';')"
  sleep 2; dead=$(probe dead); [ -z "$dead" ] || bad "$name: dead windows left: $dead"
}

sc_max() { # scenario 1: five tickets (3 independent, 004 stacked on 001, 005 blocked by 002 and 003) at --max $1
  local m=$1 name="1: 5 tickets --max $1"
  setup
  start_run 001 002 003 004 005 --max "$m"
  until_ 20 tmux has-session -t "$SESS" || bad "$name: no tmux session"
  sleep 3; tmux detach-client -s "$SESS" 2>/dev/null
  if until_ 300 merged_all "001 002 003 004 005"; then
    local mx w4 p1 w5 why=""
    mx=$(probe max-running); [ "$mx" -le "$m" ] && [ "$mx" -ge 2 ] && [ -z "$(probe starts-over "$m")" ] || why="$why max running $mx, started at the limit: $(probe starts-over "$m");"
    w4=$(probe first 004 window); p1=$(probe first 001 pr)
    python3 -c "import sys; sys.exit(not ($w4 >= $p1))" 2>/dev/null || why="$why 004 started at $w4 before 001 reached pr at $p1;"
    w5=$(probe first 005 window)
    python3 -c "import sys; a,b=$(probe merged-at 002 || echo 0),$(probe merged-at 003 || echo 0); sys.exit(not ($w5 >= min(a,b)))" 2>/dev/null || why="$why 005 started before 002 or 003 merged;"
    summary_check "$name" "001 002 003 004 005"
    [ -z "$why" ] && ok "$name: 5/5 merged, max running $mx, 004 waited for 001's PR, 005 for 002/003" || bad "$name:$why"
  else
    bad "$name: merged only '$(probe merged)' in 300 s; open PRs: $(probe open-prs); windows: $(probe windows)"
  fi
  teardown "max$m"
}

sc_full() { # the done criterion: started once at --max 3, with 006 added mid-run, a ref-lock collision, a CI failure,
            # sessions left open after ci-pass, and a detach and reattach
  setup
  echo 003 > "$SIM/ci-fail"   # 003's first CI run fails
  # the three first starts fetch a new origin/main while the ref is locked for 2.5 s: they collide and must retry
  git clone -q "$SIM_ORIGIN" "$SIM/other" && (cd "$SIM/other" && echo x > notes.md && git add notes.md && git commit -qm "main moves" && git push -q origin main)
  : > "$SIM_REPO/.git/refs/remotes/origin/main.lock"; local lock_at; lock_at=$(date +%s.%N)
  start_run 001 002 003 004 005 --max 3
  ( sleep 2.5; rm -f "$SIM_REPO/.git/refs/remotes/origin/main.lock"; date +%s.%N > "$SIM/lock-released" ) &
  until_ 20 tmux has-session -t "$SESS"
  until_ 20 attached && attached=yes || attached=no
  tmux detach-client -s "$SESS" 2>/dev/null; sleep 1
  local detached=no; [ "$(clients)" = 0 ] && tmux list-windows -t "$SESS" -F '#W' | grep -qx cw-run && detached=yes
  # 2: a ticket added with a second cw run once the first PR is open
  until_ 120 any_pr
  feed | script -qfec "cd $SIM_REPO && python3 $P/scripts/cw run 006" "$SIM/second.tty" >/dev/null 2>&1 & disown
  sleep 3; tmux detach-client -s "$SESS" 2>/dev/null; sleep 1
  grep -q "added 006" "$SIM/second.tty" 2>/dev/null; local handed=$?
  # 7: reattach mid-run, then detach again
  feed | script -qfec "tmux attach -t $SESS" "$SIM/reattach.tty" >/dev/null 2>&1 & disown
  until_ 10 attached && reattached=yes || reattached=no
  tmux detach-client -s "$SESS" 2>/dev/null; sleep 1
  if until_ 360 merged_all "001 002 003 004 005 006"; then
    summary_check "full" "001 002 003 004 005 006"
    local mx over; mx=$(probe max-running); over=$(probe starts-over 3)   # a CI fix after pr may re-enter the running set: cw cannot pause it
    [ -z "$over" ] && ok "1: 5 tickets --max 3 (plus 006): all merged, no start at the limit (max building $mx, CI fixes included)" || bad "1: --max 3: started $over while 3 ran"
    [ $handed = 0 ] && ok "2: a second cw run added 006 to the running loop; it merged" || bad "2: the second cw run did not hand 006 to the loop: $(tr -d '\r' < "$SIM/second.tty" | tail -2)"
    local w1 rel s1; rel=$(cat "$SIM/lock-released"); w1=$(probe first 001 window)
    s1=$(sed -n '1s/^\([0-9:]*\) .*/\1/p' "$SIM/claude-001.log")
    if [ ! -e "$SIM_REPO/.git/coding-workflow/state/001.runfail" ] && python3 -c "import sys; sys.exit(not ($w1 < $rel))"; then
      ok "3: starts that met a locked ref retried and went on (lock held 2.5 s while 001-003 started)"
    else bad "3: ref-lock collision: window 001 at $w1, lock released $rel, runfail $(ls "$SIM_REPO/.git/coding-workflow/state/"*.runfail 2>/dev/null)"; fi
    [ "$(probe ci-failed 003)" = yes ] && ok "4: 003's injected CI failure was fixed by its session and merged" || bad "4: no CI failure was injected for 003"
    local live; live=$(probe live-sessions)
    [ -n "$live" ] && ok "6: sessions left open after ci-pass ($live) did not hold the sync; every PR merged" || ok "6: every PR merged (no session left open at the end)"
    [ "$attached/$detached/$reattached" = yes/yes/yes ] && ok "7: attached, detached (loop kept going), reattached and detached again" || bad "7: attach $attached, detach $detached, reattach $reattached"
  else
    bad "full: merged only '$(probe merged)' in 360 s; open PRs: $(probe open-prs); windows: $(probe windows)"
    tmux capture-pane -p -t "$SESS:cw-run" 2>/dev/null | grep -v '^$' | tail -8 | sed 's/^/     /'
  fi
  teardown full
}

sc_afk() { # AFK: 002 stops at a permission prompt, 004's session crashes mid-build; you are pinged and the rest goes on
  setup
  export SIM_WAIT=002 SIM_CRASH=004
  start_run 001 002 003 004 005 --max 3; tmux detach-client -s "$SESS" 2>/dev/null
  local why=""
  if until_ 120 grep -qx "002 waiting" "$SIM/notes"; then
    until_ 10 said "002 waiting" || why="$why the loop did not say 002 waits;"
    until_ 10 eval 'tmux list-windows -t "$SESS" -F "#W" | grep -qx "002!"' || why="$why window 002 not marked 002!;"
    sleep 2; : > "$SIM/answer-002"
  else why="$why no '002 waiting' notification;"; fi
  if until_ 300 merged_all "001 002 003 004 005"; then
    summary_check "afk" "001 002 003 004 005"
    said "004: its session ended (exit 9) at phase green; starting it again" || why="$why 004's crash was not restarted;"
    grep -qx "cw run: 5/5 merged" "$SIM/notes" || why="$why no 'cw run: 5/5 merged' notification ($(tail -2 "$SIM/notes" | tr '\n' ';'));"
    [ -z "$why" ] && ok "8: AFK: a session waiting at a prompt pinged '002 waiting' and was marked 002!; a crashed session restarted; the end pinged 5/5 merged" || bad "8: AFK:$why"
  else bad "8: AFK: merged only '$(probe merged)';$why loop: $(tail -3 "$SIM_REPO/.git/coding-workflow/state/run.log" | tr '\n' ' ')"; fi
  unset SIM_WAIT SIM_CRASH
  teardown afk
}

sc_reboot() { # the machine reboots mid-run (tmux server killed: every session, the loop and cw watch die); you run cw run again
  setup
  start_run 001 002 003 004 005 --max 3; tmux detach-client -s "$SESS" 2>/dev/null
  until_ 120 building; sleep 0.5   # cut off while builds are in progress
  local before; before=$(probe merged)
  tmux kill-server; sleep 2
  start_run 001 002 003 004 005 --max 3; tmux detach-client -s "$SESS" 2>/dev/null
  if until_ 300 merged_all "001 002 003 004 005"; then
    summary_check "reboot" "001 002 003 004 005"
    said "resuming" && ok "9: after a reboot mid-run, cw run again resumed the cut-off builds; 5/5 merged (merged before: ${before:-none})" || bad "9: reboot: merged, but no ticket was resumed"
  else bad "9: reboot: merged only '$(probe merged)'; windows $(probe windows); loop: $(tail -4 "$SIM_REPO/.git/coding-workflow/state/run.log" | tr '\n' ' ')"; fi
  teardown reboot
}

sc_failstart() { # scenario 5: 002's cw start fails once (git worktree add); the others go on, and 002 starts again
  setup
  export SIM_FAIL_WT=002
  start_run 001 002 003 --max 3
  until_ 20 tmux has-session -t "$SESS"; sleep 2; tmux detach-client -s "$SESS" 2>/dev/null
  if until_ 300 merged_all "001 002 003"; then
    summary_check "5" "001 002 003"
    ok "5: a failed cw start (002) was started again without a manual step; all merged"
  else
    local w; w=$(probe windows)
    if echo "$w" | grep -q ':002!'; then
      bad "5: 002's failed start waits for you to close its window (windows: $w; merged: $(probe merged))"
    else bad "5: merged only '$(probe merged)'; windows: $w"; fi
  fi
  unset SIM_FAIL_WT
  teardown failstart
}

for s in "${@:-max2 full failstart afk reboot}"; do
  for x in $s; do
    case $x in
      max2) sc_max 2 ;; max3) sc_max 3 ;; full) sc_full ;; failstart) sc_failstart ;; afk) sc_afk ;; reboot) sc_reboot ;;
      *) echo "usage: bash tests/sim-run.sh [max2|max3|full|failstart|afk|reboot ...]"; exit 2 ;;
    esac
  done
done
exit $fails

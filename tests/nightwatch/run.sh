#!/bin/bash
# Regression tests for sp-nightwatch.sh. Usage: run.sh [script]  (default: bin/sp-nightwatch.sh
# from this repo). About 4 minutes. Runs on a PRIVATE tmux server, so no
# real pane is ever typed into. Each case shows a made-up screen in a throwaway pane
# (fake-pane.sh) and records the first line nightwatch types into it.
# Expect: orch = the orchestrator nudge, panel = the worker nudge, none = nothing typed.
D="$(cd "$(dirname "$0")" && pwd)"
NW="${1:-$D/../../bin/sp-nightwatch.sh}"
# Physical path: on macOS /var is a link to /private/var and tmux reports the real path, so a
# /var/... NW_MAIN_REPO would never equal the pane's cwd and every case would type nothing.
W="$(cd "$(mktemp -d)" && pwd -P)" || exit 1
# Clean-up names the private server explicitly, so it can never reach your real tmux.
trap 'env -u TMUX TMUX_TMPDIR="$W/sock" tmux kill-server 2>/dev/null; rm -rf "$W"' EXIT
mkdir -p "$W/main" "$W/wt5" "$W/wt6" "$W/wt7" "$W/out" "$W/sock"
unset TMUX; export TMUX_TMPDIR="$W/sock"
export ORCH_SESSION=nw-test NW_MAIN_REPO="$W/main" NW_WT_GLOB="$W/wt" NW_INTERVAL=2 NW_COOLDOWN=1
fails=0

verdict() {  # id expect typed alive
  local got=none
  case "$3" in "You stopped on"*) got=orch ;; "Continue where"*) got=panel ;; ?*) got="other: $3" ;; esac
  if [ "$got" = "$2" ] && [ "$4" = exited ]; then printf 'PASS  %-24s %s\n' "$1" "$2"
  else printf 'FAIL  %-24s expected %s, got %s, after the session: %s\n' "$1" "$2" "$got" "$4"; fails=$((fails+1)); fi
}

run() {  # id screen dir expect
  local id=$1 out="$W/out/$1.txt" pid alive=exited
  tmux new-session -d -s nw-test -x 150 -y 40 -c "$W/$3" "$D/fake-pane.sh $D/screens/$2 $out"
  sleep 1
  NW_LOG="$W/$id.log" "$NW" >/dev/null 2>&1 & pid=$!
  sleep 9; tmux kill-session -t nw-test 2>/dev/null; sleep 5
  kill -0 "$pid" 2>/dev/null && { alive="still running"; kill "$pid"; }
  verdict "$id" "$4" "$(head -1 "$out" 2>/dev/null)" "$alive"
}

run real-limit          orch_real.txt          main orch
run report-mentions     report_fp.txt          main none
run old-limit-far-up    old_far.txt            main none
run dropped-connection  orch_netdrop.txt       main orch
run login-expired       orch_login.txt         main none
run codex-limit         codex_worker.txt       wt5  panel
run agy-limit           agy_worker.txt         wt6  panel
run org-monthly-limit   orch_org_monthly.txt   main orch
run task-list-below     orch_tasklist.txt      main orch
run after-nudge-worked  orch_after_nudge.txt   main none
run still-limited       orch_still_limited.txt main orch
run codex-after-nudge   codex_after_nudge.txt  wt7  none

# Started before its session exists, as `orkestrator` does it: must wait and still nudge.
id=late-session; out="$W/out/$id.txt"; alive=exited
NW_LOG="$W/$id.log" NW_START_WAIT=10 "$NW" >/dev/null 2>&1 & pid=$!
sleep 4
tmux new-session -d -s nw-test -x 150 -y 40 -c "$W/main" "$D/fake-pane.sh $D/screens/orch_real.txt $out"
sleep 9; tmux kill-session -t nw-test 2>/dev/null; sleep 5
kill -0 "$pid" 2>/dev/null && { alive="still running"; kill "$pid"; }
verdict "$id" orch "$(head -1 "$out" 2>/dev/null)" "$alive"

# Orchestrator found through @orch_dir (what the `orkestrator` command stores), no NW_MAIN_REPO.
id=orch-dir-option; out="$W/out/$id.txt"; alive=exited
tmux new-session -d -s nw-test -x 150 -y 40 -c "$W/main" "$D/fake-pane.sh $D/screens/orch_real.txt $out"
tmux set-option -t nw-test @orch_dir "$W/main"
sleep 1
env -u NW_MAIN_REPO NW_LOG="$W/$id.log" "$NW" >/dev/null 2>&1 & pid=$!
sleep 9; tmux kill-session -t nw-test 2>/dev/null; sleep 5
kill -0 "$pid" 2>/dev/null && { alive="still running"; kill "$pid"; }
verdict "$id" orch "$(head -1 "$out" 2>/dev/null)" "$alive"

# Nothing to watch at all: must give up after NW_START_WAIT with exit code 1.
t0=$(date +%s); NW_LOG="$W/nothing.log" NW_START_WAIT=4 "$NW" >/dev/null 2>&1; rc=$?; dt=$(( $(date +%s) - t0 ))
if [ "$rc" = 1 ] && [ "$dt" -ge 4 ] && [ "$dt" -le 9 ]; then printf 'PASS  %-24s exit 1 after %ss\n' nothing-to-watch "$dt"
else printf 'FAIL  %-24s exit %s after %ss\n' nothing-to-watch "$rc" "$dt"; fails=$((fails+1)); fi

echo "$fails failed"; [ "$fails" = 0 ]

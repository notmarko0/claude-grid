#!/bin/bash
# sp-nightwatch.sh — nudge stalled Claude Grid panels AND the orchestrator back to work.
#
# No hardcoded pane list: every pane whose cwd is a pool worktree (a path with a
# "-wtN" folder, made by sp-setup) is a panel; the pane of tmux session "$ORCH_SESSION"
# (default "orkestrator") sitting in that session's @orch_dir is the main session and
# gets an orchestrator-specific nudge. The `orkestrator` command starts this script.
# Start by hand:   nohup ~/.local/bin/sp-nightwatch.sh >/dev/null 2>&1 &
# Morning report:  grep -c "gurnut" ~/.local/state/claudegrid/nightwatch.log
#
# A panel that hits
# the usage limit stops dead and stays stopped; the limit lifting does not restart
# it. This watches each pane and re-sends a short "continue" once the pane is
# genuinely stuck, so the work resumes on its own when the window rolls over.
#
# Deliberately timid. It types into live sessions, so a false positive costs real
# work. FOUR conditions must ALL hold before it sends anything:
#   1. a real limit or dropped-connection message is near the bottom of the pane (limit_visible),
#   2. the pane content hash is unchanged since the previous check (it is idle, not
#      thinking — a working pane repaints its spinner every second),
#   3. the composer is EMPTY (see below),
#   4. at least NUDGE_COOLDOWN has passed since this pane was last nudged.
# While the limit is still active the nudge is simply ignored by the CLI, so retrying
# every cycle is harmless and self-correcting: the first attempt after the reset lands.
#
# WHY CONDITION 3 EXISTS (added 2026-08-27)
# Once this script had to be killed by hand: every task had finished, but
# unsent text was sitting in the panels' composers. A nudge would have been appended
# to that text and submitted together with it, sending something nobody wrote. The
# composer check makes that impossible, and it fails CLOSED — a composer it cannot
# read confidently counts as non-empty, so the pane is skipped and the reason logged.
#
# SESSION DISCOVERY
# claude-grid-tmux.sh names its session "claudegrid-$$", so the name changes every
# run. This finds the session that actually holds the most worktree panes.
# Pass a name to override.
#
# It never spawns panes, never touches git, and only ever sends one plain sentence.
# Kill it with:  pkill -f sp-nightwatch.sh

set -uo pipefail

# NW_* environment variables override the defaults. tests/nightwatch/run.sh uses them to run
# against a throwaway tmux session without touching any real pane or the real log.
WT_GLOB="${NW_WT_GLOB:-}"               # empty = any path with a "-wtN" folder
LOG="${NW_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/claudegrid/nightwatch.log}"
command -v sha1sum >/dev/null 2>&1 && HASHCMD=sha1sum || HASHCMD=shasum
STATE="$(mktemp -d)"
INTERVAL="${NW_INTERVAL:-300}"          # 5 min between checks
NUDGE_COOLDOWN="${NW_COOLDOWN:-900}"    # 15 min minimum between nudges to the same pane
# No time cap (0 = none): it runs while there is something to watch, and exits once the
# orkestrator session and every worktree panel are gone (see the loop).
MAX_RUNTIME="${NW_MAX_RUNTIME:-0}"
ORCH_SESSION="${ORCH_SESSION:-orkestrator}"
ORCH_NUDGE='You stopped on a usage limit or a dropped connection, and it has cleared. Continue as the orchestrator: check every panel, merge finished branches after the gate, give out the next job in the chain and re-arm the monitors. Do not start over.'
NUDGE='Continue where you left off. If you stopped at a limit or a dropped connection, just continue the task from the brief. Do not start over and do not redo commits you already made.'

# What counts as a limit: only the CLIs' real limit messages, and only near the bottom of the
# pane (the last LIMIT_WINDOW non-blank lines), where a CLI prints them. A looser pattern
# ("resets [0-9]" anywhere) also matched the orchestrator's own reports about workers, e.g. a
# Codex usage table with "(resets 3 Jan)", and nearly nudged a busy orchestrator.
# Claude Code: "You've hit your session limit · resets 5:40pm" (also weekly, org's monthly usage).
# Codex: "You've hit your usage limit. ... try again at 3:05 PM". agy/Gemini: RESOURCE_EXHAUSTED or
# quota wording. The orchestrator is always Claude, so it gets only the Claude patterns.
# Also a dropped connection ("Can't reach the API server ... (ENOTFOUND)", "Server error
# mid-response"): continuing fixes both. Not included on purpose: "Login expired" and
# "Prompt is too long", which a nudge cannot fix.
ORCH_LIMIT_RE="you('|’)?ve hit your ([^ ]+ ){0,4}limit|rate_limit_error|can('|’)?t reach the api server|server error mid-response"
LIMIT_RE="$ORCH_LIMIT_RE|resource_exhausted|out of quota|quota (exceeded|exhausted)|try again at"
# 20 non-blank lines: room for a task list between the message and the composer.
LIMIT_WINDOW="${NW_LIMIT_WINDOW:-20}"

# A prompt line: the composer, or a message already sent, which every CLI echoes with the same
# marker ("❯ text" in Claude Code). The composer is
# the last one on screen.
PROMPT_RE='^[[:space:]]*[│|]?[[:space:]]*(❯|›|>)'

# Returns 0 when the bottom of the pane shows a real limit message for this role and nothing
# was sent after it.
# "Nothing was sent after it" = below the newest limit line the only prompt line is
# the composer. After a nudge that worked, the nudge's own echo sits below the old message; if
# the reply was short, the old message would still be inside the window and the pane would be
# nudged again and again. Still limited = a new limit line under the echo, so it is retried.
limit_visible() {
  local role="$1" text="$2" re="$LIMIT_RE" win n prompts
  [ "$role" = orkestrator ] && re="$ORCH_LIMIT_RE"
  win=$(grep -v '^[[:space:]]*$' <<<"$text" | tail -n "$LIMIT_WINDOW")
  n=$(grep -niE -- "$re" <<<"$win" | tail -1 | cut -d: -f1)
  [ -n "$n" ] || return 1
  prompts=$(tail -n +"$((n + 1))" <<<"$win" | grep -cE -- "$PROMPT_RE")
  [ "$prompts" -le 1 ]
}

# Is this path inside a pool worktree?
is_wt() {
  if [ -n "$WT_GLOB" ]; then case "$1" in "$WT_GLOB"*) return 0 ;; esac; return 1; fi
  case "$1/" in *-wt[0-9]/*|*-wt[0-9][0-9]/*) return 0 ;; esac
  return 1
}

# The orchestrator's folder: NW_MAIN_REPO, else what `orkestrator` stored in @orch_dir.
main_repo() {
  if [ -n "${NW_MAIN_REPO:-}" ]; then printf '%s' "$NW_MAIN_REPO"; return; fi
  tmux has-session -t "=$ORCH_SESSION" 2>/dev/null || return 0
  tmux show-options -qv -t "$ORCH_SESSION" @orch_dir 2>/dev/null
}

# Find the tmux session holding the most worktree panes. Argument overrides.
discover_session() {
  if [ -n "${1:-}" ]; then printf '%s' "$1"; return; fi
  local s p
  tmux list-panes -a -F '#{session_name} #{pane_current_path}' 2>/dev/null \
    | while IFS=' ' read -r s p; do is_wt "$p" && printf '%s\n' "$s"; done \
    | sort | uniq -c | sort -rn | head -1 | awk '{print $2}'
}

# Drop trailing blank rows. agy (Antigravity CLI) draws inline from the top of the pane
# and leaves the bottom empty, so a plain `tail` sees only blank lines.
trim_tail() { awk 'NF{last=NR} {l[NR]=$0} END{for(i=1;i<=last;i++) print l[i]}'; }

# Read the composer. Prints nothing and returns 0 when it is empty (safe to type);
# prints what it found and returns 1 otherwise.
#
# Claude Code's prompt marker is "❯" (U+276F), NOT ASCII ">"; matching only ">" finds no
# prompt line on any Claude pane and the watchdog never nudges anything. All are accepted
# here so a future CLI restyling cannot silently disarm the whole script.
composer_is_empty() {
  local pane="$1" line
  line=$(tmux capture-pane -p -t "$pane" 2>/dev/null | trim_tail | tail -12 \
         | grep -E -- "$PROMPT_RE" | tail -1)
  # No prompt line visible at all: the CLI may not be at a prompt. Fail closed.
  [ -n "$line" ] || { printf 'nema-prompta'; return 1; }
  # The padding after the prompt is U+00A0, not a plain space, and the box drawing is
  # multibyte too. `tr -d` is byte-oriented and mangles both, so this is done in
  # Python where "is this character whitespace" is a real question with a real answer.
  printf '%s' "$line" | python3 -c '
import sys
s = sys.stdin.read()
i = s.find("❯")                     # Claude Code prompt marker
if i < 0: i = s.find("›")                # Codex prompt marker (U+203A)
if i < 0: i = s.find(">")                # agy prompt / plain ASCII restyling
rest = s[i + 1:] if i >= 0 else s
BOX = set("│|╭╮╰╯─█▌")
rest = "".join(c for c in rest if not c.isspace() and c not in BOX)
# Grey hint text an EMPTY Codex/agy composer shows.
# Exact known prefixes only; anything else still counts as typed text (fail closed).
HINTS = ("AskCodextodoanything", "Askafollow-upquestion",
         "Automode:", "Accept-editsmode:", "Planmode:", "Defaultmode:")
if rest.startswith(HINTS):
    rest = ""
if rest:
    sys.stdout.write(rest[:40])
    sys.exit(1)
sys.exit(0)
'
}

started=$(date +%s)
mkdir -p "$(dirname "$LOG")"
SESSION=$(discover_session "${1:-}")
# The orchestrator alone is enough to watch. The `orkestrator` command starts this script,
# often before any grid panel exists; the loop below rescans every pane on each pass, so
# panels opened later are picked up without a restart.
# Wait up to NW_START_WAIT seconds (default 30) for something to watch: `orkestrator` starts
# this script just before it creates its tmux session, so the first look can find nothing.
START_WAIT="${NW_START_WAIT:-30}"
while [ -z "$SESSION" ] && ! tmux has-session -t "$ORCH_SESSION" 2>/dev/null \
      && [ $(( $(date +%s) - started )) -lt "$START_WAIT" ]; do
  sleep 2
  SESSION=$(discover_session "${1:-}")
done
if [ -z "$SESSION" ] && ! tmux has-session -t "$ORCH_SESSION" 2>/dev/null; then
  echo "[$(date '+%F %T')] nema tmux sesije s panelima u stolovima ni sesije $ORCH_SESSION, izlazim" >>"$LOG"
  exit 1
fi
echo "[$(date '+%F %T')] nightwatch start, paneli=${SESSION:-nema} orkestrator=$ORCH_SESSION interval=${INTERVAL}s" >>"$LOG"

while true; do
  now=$(date +%s)
  [ "$MAX_RUNTIME" -gt 0 ] && [ $((now - started)) -ge "$MAX_RUNTIME" ] && { echo "[$(date '+%F %T')] max runtime, izlazim" >>"$LOG"; exit 0; }
  # Nothing left to watch -> exit.
  if ! tmux has-session -t "$ORCH_SESSION" 2>/dev/null && [ -z "$(discover_session "")" ]; then
    echo "[$(date '+%F %T')] nema vise sesije $ORCH_SESSION ni panela u stolovima, izlazim" >>"$LOG"
    exit 0
  fi


  MAIN_REPO=$(main_repo)
  while IFS=' ' read -r pane cwd; do
    sess=$(tmux display-message -p -t "$pane" '#{session_name}' 2>/dev/null)
    role=panel
    if [ "$sess" = "$ORCH_SESSION" ] && [ -n "$MAIN_REPO" ] && [ "$cwd" = "$MAIN_REPO" ]; then
      role=orkestrator                    # the main session's own pane (main repo); grid panels in its windows stay panels
    else
      is_wt "$cwd" || continue            # never type into anything outside a worktree
    fi
    name=$(basename "$cwd"); [ "$role" = orkestrator ] && name=ORKESTRATOR

    text=$(tmux capture-pane -p -t "$pane" 2>/dev/null | trim_tail | tail -40)
    [ -n "$text" ] || continue

    hash=$(printf '%s' "$text" | $HASHCMD | cut -d' ' -f1)
    prev=$(cat "$STATE/$name.hash" 2>/dev/null || echo '')
    printf '%s' "$hash" >"$STATE/$name.hash"

    limit_visible "$role" "$text" || continue               # (1) real limit message at the bottom
    [ "$hash" = "$prev" ] || {                              # (2) genuinely idle
      echo "[$(date '+%F %T')] $name: limit vidljiv ali se panel jos mijenja, cekam" >>"$LOG"
      continue
    }

    if ! leftover=$(composer_is_empty "$pane"); then        # (3) composer empty
      echo "[$(date '+%F %T')] $name: PRESKACEM, composer nije prazan ($leftover)" >>"$LOG"
      continue
    fi

    lastfile="$STATE/$name.nudged"
    last=$(cat "$lastfile" 2>/dev/null || echo 0)
    [ $((now - last)) -ge "$NUDGE_COOLDOWN" ] || continue    # (4) cooldown

    msg="$NUDGE"; [ "$role" = orkestrator ] && msg="$ORCH_NUDGE"
    tmux send-keys -t "$pane" -l "$msg" 2>/dev/null && sleep 1 && tmux send-keys -t "$pane" Enter 2>/dev/null
    printf '%s' "$now" >"$lastfile"
    echo "[$(date '+%F %T')] $name: gurnut dalje" >>"$LOG"
  done < <(tmux list-panes -a -F "#{pane_id} #{pane_current_path}" 2>/dev/null)

  sleep "$INTERVAL"
done

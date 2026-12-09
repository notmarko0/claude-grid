#!/bin/bash
# claude-grid-add.sh [WINDOW_ID] [CILJ]
# Otvori NOVU Claude (ili agy/Codex, vidi CG_TOOL) sesiju kao panel u zadanom (ili trenutnom) prozoru,
# pa presloži prozor u ClaudeGrid raspored (redovi po najviše 4).
# Veže se na: prefix + n  (vidi ~/.tmux.conf)
#
# CILJ (opcionalno) = određeni stol: wtN, ime grane ili putanja worktreeja.
# Bez cilja: panel uzme prvi slobodan stol (sp-claim), kao dosad.
# S ciljem:  panel ide na TAJ stol (sp-open — zaključa, NE resetira granu).
# Birač na prefix + o (claude-grid-pick.sh) poziva ovu skriptu s ciljem.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

WIN="${1:-}"
case "$WIN" in ''|*'#'*|*'{'*) WIN=$(tmux display-message -p '#{window_id}') ;; esac
TARGET="${2:-}"

# Postavke (opcionalno): ~/.config/claudegrid/config — CLAUDE_BIN, CLAUDE_GRID_FLAGS
[ -f "$HOME/.config/claudegrid/config" ] && . "$HOME/.config/claudegrid/config"
CLAUDE="${CLAUDE_BIN:-$(command -v claude 2>/dev/null || echo "$HOME/.local/bin/claude")}"
SHELL_BIN="${SHELL:-/bin/bash}"

# Alat po panelu: CG_TOOL=claude (zadano) | agy (Gemini, Antigravity CLI) | codex.
# Model i effort po panelu (orkestrator ih postavlja); vrijede samo za tu sesiju:
#   claude: CG_MODEL=opus|sonnet|haiku          CG_EFFORT=low|medium|high|xhigh|max
#   agy:    CG_MODEL=ID iz `agy models`         CG_EFFORT=low..max
#   codex:  CG_MODEL=ID modela                  CG_EFFORT=low|medium|high|xhigh
# agy i codex se pale u svom "auto" načinu (sami rade, pitaju za rizične stvari);
# Claude dobiva CLAUDE_GRID_FLAGS iz configa. Primjer iz panela orkestratora:
#   CG_TOOL=codex CG_EFFORT=high claude-grid-add.sh
CG_TOOL="${CG_TOOL:-claude}"
case "$CG_TOOL" in
	agy)
		BIN="${AGY_BIN:-$(command -v agy 2>/dev/null || echo "$HOME/.local/bin/agy")}"; CG_FLAGS=" --mode auto"
		[ -n "${CG_MODEL:-}" ] && CG_FLAGS="$CG_FLAGS --model $CG_MODEL"
		[ -n "${CG_EFFORT:-}" ] && CG_FLAGS="$CG_FLAGS --effort $CG_EFFORT" ;;
	codex)
		BIN="${CODEX_BIN:-$(command -v codex 2>/dev/null || echo codex)}"; CG_FLAGS=" --approve-for-me"
		[ -n "${CG_MODEL:-}" ] && CG_FLAGS="$CG_FLAGS -m $CG_MODEL"
		[ -n "${CG_EFFORT:-}" ] && CG_FLAGS="$CG_FLAGS -c model_reasoning_effort=$CG_EFFORT" ;;
	*)
		BIN="$CLAUDE"; CG_FLAGS="${CLAUDE_GRID_FLAGS:+ $CLAUDE_GRID_FLAGS}"
		[ -n "${CG_MODEL:-}" ] && CG_FLAGS="$CG_FLAGS --model $CG_MODEL"
		[ -n "${CG_EFFORT:-}" ] && CG_FLAGS="$CG_FLAGS --effort $CG_EFFORT" ;;
esac
# CG_EXTRA = dodatni flagovi alatu, već navodnicima zaštićeni (npr. --name '1 tema').
[ -n "${CG_EXTRA:-}" ] && CG_FLAGS="$CG_FLAGS $CG_EXTRA"
RUN="\"$BIN\"$CG_FLAGS; exec \"$SHELL_BIN\" -l"

# --- radni direktorij novog panela: "korijen grida" (@grid_dir) -> path
#     trenutnog panela -> $HOME. Tako novi panel padne u isti projekt kao grid. ---
SES=$(tmux display-message -t "$WIN" -p '#{session_id}')
DIR=$(tmux show-options -qv -t "$SES" @grid_dir 2>/dev/null)
[ -z "$DIR" ] && DIR=$(tmux display-message -t "$WIN" -p '#{pane_current_path}')
[ -d "$DIR" ] || DIR="$HOME"

# --- session-pool: ako je grid enrolled (@grid_pool), novi panel claima svoj worktree ---
POOL=$(tmux show-options -qv -t "$SES" @grid_pool 2>/dev/null)

# CG_DIR = točna mapa novog panela; tada nema stola ni poola.
if [ -n "${CG_DIR:-}" ] && [ -d "$CG_DIR" ]; then DIR="$CG_DIR"; POOL=""; TARGET=""; fi

# agy (Gemini) u stolu: git podaci stola su u .git glavnog repoa, izvan stola, a agy-jev
# sandbox dopušta pisanje samo u svoj workspace. Bez ovoga git ne radi i agy pita svaki put.
if [ "$CG_TOOL" = agy ] && { [ -n "$TARGET" ] || [ -n "$POOL" ]; }; then
	CG_FLAGS="$CG_FLAGS --add-dir \"\$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || pwd)\""
fi
if [ -n "$TARGET" ]; then
	# Izričit cilj radi i kad @grid_pool nije postavljen (npr. grid pokrenut
	# prije ove promjene) — sp-open sam razrješava pool iz ciljne mape.
	RUN="cd \"\$('$HOME/.local/bin/sp-open' $(printf '%q' "$TARGET"))\" 2>/dev/null || cd \"$DIR\"; \"$BIN\"$CG_FLAGS; exec \"$SHELL_BIN\" -l"
elif [ -n "$POOL" ]; then
	RUN="cd \"\$('$HOME/.local/bin/sp-claim')\" 2>/dev/null || cd \"$DIR\"; \"$BIN\"$CG_FLAGS; exec \"$SHELL_BIN\" -l"
fi

tmux set-option -t "$SES" mouse on >/dev/null 2>&1   # i za sesije otvorene mimo grida
tmux split-window -h -t "$WIN" -c "$DIR" "$RUN" >/dev/null 2>&1
"$HOME/.local/bin/claude-grid-relayout.sh" "$WIN"

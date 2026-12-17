#!/bin/bash
# claude-grid-ai.sh [WINDOW_ID] [CLIENT]
# prefix + n: izbornik "koji AI pokrenuti" u novom panelu. Slovo bira odmah, Enter = Claude
# Code (prvi na popisu), Esc = odustani. Sam panel otvara claude-grid-add.sh (CG_TOOL).
# Novi alat: grana u "case" u claude-grid-add.sh + jedan redak "item" ovdje.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

WIN="${1:-}"; CLIENT="${2:-}"
case "$WIN" in ''|*'#'*|*'{'*) WIN=$(tmux display-message -p '#{window_id}') ;; esac
case "$CLIENT" in *'#'*|*'{'*) CLIENT="" ;; esac

M=()
item() {  # <natpis> <slovo> <CG_TOOL> <program>   (nije instaliran -> prigušeno)
	if command -v "$4" >/dev/null 2>&1; then
		M+=("$1" "$2" "run-shell \"CG_TOOL=$3 '$HOME/.local/bin/claude-grid-add.sh' '$WIN'\"")
	else
		M+=("-$1 (nije instaliran)" "" "")
	fi
}

item "Claude Code"   c claude claude
item "Gemini (agy)"  g agy    agy
item "Codex"         x codex  codex

# Okvir u istom stilu kao prefix + ? (čita se uživo, prati promjene teme).
BORDER=$(tmux show -gwv pane-active-border-style 2>/dev/null)
LINES=$(tmux show -gwv pane-border-lines 2>/dev/null)

args=(-x C -y C -T "#[align=centre] Koji AI? " -t "$WIN")
[ -n "$CLIENT" ] && args+=(-c "$CLIENT")
# -C, -S i -b postoje tek od tmux 3.4 (Ubuntu 22.04 ima 3.2a)
TV=$(tmux -V | sed -E 's/[^0-9]*([0-9]+)\.([0-9]+).*/\1\2/')
if [ "${TV:-0}" -ge 34 ] 2>/dev/null; then
	args+=(-C 0)
	[ -n "$BORDER" ] && args+=(-S "$BORDER")
	[ -n "$LINES" ] && args+=(-b "$LINES")
fi

tmux display-menu "${args[@]}" "${M[@]}"

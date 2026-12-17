#!/bin/bash
# claude-grid-merge.sh [TARGET_SESSION_ID] [TARGET_WINDOW_ID]
#
# Spaja (join) žive Claude panele iz DRUGIH tmux sesija/prozora u trenutni
# (ciljani) prozor, BEZ gašenja/restartanja (kontekst ostaje). Bira se fzf-om
# po imenu Claude sesije i raspored se posloži u grid.
#
# Poziva se:
#   1) Direktno u panelu:        claude-grid-merge.sh
#   2) Iz tmux hotkeya (prefix+j): claude-grid-popup.sh merge
#
# Pomoćni načini:
#   claude-grid-merge.sh --gen <SESSION_ID>   # ispiši kandidate (pid<TAB>label), za fzf reload
#   claude-grid-merge.sh --list               # ljudski čitljiv popis (test)

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
TAB=$'\t'

# --- enumeracija kandidata: svi paneli koji NISU u ciljanoj sesiji ---
# Izlaz: pane_id <TAB> natpis (ime Claude sesije + gdje je). Orkestrator se ne nudi.
# Natpise slaže claude-grid-label.sh (isti popis koristi i prefix + E).
gen_candidates() {
	"$HOME/.local/bin/claude-grid-label.sh" --other "$1"
}

# --- skriveni način za fzf reload ---
if [ "$1" = "--gen" ]; then
	gen_candidates "$2"
	exit 0
fi

LIST_ONLY=0
if [ "$1" = "--list" ]; then LIST_ONLY=1; shift; fi

# --- ciljani prozor (gdje spajamo) ---
TARGET_SES="$1"
TARGET_WIN="$2"
case "$TARGET_SES" in *'#'*|*'{'*) TARGET_SES="" ;; esac
case "$TARGET_WIN" in *'#'*|*'{'*) TARGET_WIN="" ;; esac
[ -z "$TARGET_SES" ] && TARGET_SES=$(tmux display-message -p '#{session_id}')
[ -z "$TARGET_WIN" ] && TARGET_WIN=$(tmux display-message -t "$TARGET_SES" -p '#{window_id}')
export TARGET_SES TARGET_WIN

# --- ima li uopće kandidata? ---
if [ -z "$(gen_candidates "$TARGET_SES")" ]; then
	echo "Nema Claude sesija u drugim prozorima za spojiti."
	[ "$LIST_ONLY" -eq 1 ] && exit 0
	echo "(Enter za izlaz)"; read -r _; exit 0
fi

# --- test/ne-interaktivni popis ---
if [ "$LIST_ONLY" -eq 1 ]; then
	echo "=== Claude sesije iz DRUGIH prozora ==="
	gen_candidates "$TARGET_SES" | awk -F"$TAB" '{printf "  %s\n", $2}'
	exit 0
fi

# --- fzf birač ---
if ! command -v fzf >/dev/null 2>&1; then
	echo "fzf nije pronađen u PATH-u. Instaliraj ga (Ubuntu/WSL: sudo apt install fzf · Mac: brew install fzf) ili koristi stari način."
	echo "(Enter za izlaz)"; read -r _; exit 1
fi

SELF="$HOME/.local/bin/claude-grid-merge.sh"
. "$HOME/.local/bin/claude-grid-fzf-style.sh"
grid_fzf_style "Spoji u ovaj prozor" "TAB označi više · Enter spoji · Ctrl-X ugasi · Esc"
sel=$(gen_candidates "$TARGET_SES" | fzf "${GRID_FZF[@]}" \
	--multi --ansi \
	--delimiter="$TAB" --with-nth=2.. \
	--bind="ctrl-x:execute-silent(tmux kill-pane -t {1})+reload($SELF --gen $TARGET_SES)")

[ -z "$sel" ] && exit 0

# --- spoji odabrane panele u ciljani prozor ---
cnt=0
while IFS="$TAB" read -r pid label; do
	[ -z "$pid" ] && continue
	if tmux join-pane -h -d -s "$pid" -t "$TARGET_WIN" 2>/dev/null; then
		cnt=$((cnt + 1))
	else
		:  # već premješten ili ugašen
	fi
done <<< "$sel"

# --- presloži ciljani prozor u ClaudeGrid raspored ---
"$HOME/.local/bin/claude-grid-relayout.sh" "$TARGET_WIN"

tmux display-message -d 2000 "spojeno: $cnt"

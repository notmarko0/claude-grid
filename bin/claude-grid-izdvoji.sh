#!/bin/bash
# claude-grid-izdvoji.sh [WINDOW_ID]
# prefix + E: odaberi VIŠE Claude sesija (fzf, isti izgled kao prefix + j) i izdvoji ih
# ZAJEDNO u novi prozor terminala. Paneli iz ovog prozora su na vrhu popisa; ponuđeni su i
# paneli iz drugih prozora. Claude radi dalje bez prekida (isti procesi, isti pane_id).
# Natpisi = imena Claude sesija (claude-grid-label.sh). Orkestrator se ne nudi.
# Samo seljenje radi claude-grid-solo.sh --panes, pokrenut kroz tmux server (run-shell -b),
# da ga ne prekine zatvaranje ovog popupa ako se isprazni prozor iz kojeg je otvoren.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
TAB=$'\t'

WIN="${1:-}"
case "$WIN" in ''|*'#'*|*'{'*) WIN=$(tmux display-message -p '#{window_id}') ;; esac

LABEL="$HOME/.local/bin/claude-grid-label.sh"
if [ -z "$("$LABEL" --all "$WIN")" ]; then
	echo "Nema panela za izdvojiti."; echo "(Enter za izlaz)"; read -r _; exit 0
fi
if ! command -v fzf >/dev/null 2>&1; then
	echo "fzf nije pronađen (Ubuntu/WSL: sudo apt install fzf · Mac: brew install fzf)."; echo "(Enter za izlaz)"; read -r _; exit 1
fi

. "$HOME/.local/bin/claude-grid-fzf-style.sh"
grid_fzf_style "Izdvoji u novi prozor" "TAB označi više · Enter izdvoji · Esc · broj = traka panela"
sel=$("$LABEL" --all "$WIN" | fzf "${GRID_FZF[@]}" \
	--multi --ansi \
	--delimiter="$TAB" --with-nth=2..)

[ -z "$sel" ] && exit 0

ids=$(printf '%s\n' "$sel" | cut -f1 | tr '\n' ' ')
tmux run-shell -b "$HOME/.local/bin/claude-grid-solo.sh --panes '$ids'"

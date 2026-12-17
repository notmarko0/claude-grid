#!/bin/bash
# claude-grid-popup.sh <merge|izdvoji> <SESSION_ID> <WINDOW_ID> <CLIENT>
# Otvara birač (prefix + j / prefix + E) u prozorčiću TOČNO po mjeri popisa: visina prema
# broju sesija, bez praznog prostora. Kad nema što ponuditi, samo kratka poruka.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
KIND="$1"; SES="$2"; WIN="$3"; CLIENT="$4"
case "$CLIENT" in *'#'*|*'{'*) CLIENT="" ;; esac
B="$HOME/.local/bin"

if [ "$KIND" = izdvoji ]; then
	n=$("$B/claude-grid-label.sh" --count --all "$WIN"); W=74
	CMD="$B/claude-grid-izdvoji.sh '$WIN'"; EMPTY="nema panela za izdvojiti"
else
	n=$("$B/claude-grid-label.sh" --count --other "$SES"); W=62
	CMD="$B/claude-grid-merge.sh '$SES' '$WIN'"; EMPTY="nema Claude sesija u drugim prozorima"
fi

cargs=(); [ -n "$CLIENT" ] && cargs=(-c "$CLIENT")
if [ "${n:-0}" -eq 0 ]; then
	tmux display-message "${cargs[@]}" -d 2500 "$EMPTY"; exit 0
fi

H=$((n + 7)); [ "$H" -gt 30 ] && H=30
# -B (bez tmuxovog okvira, fzf crta svoj) postoji tek od tmux 3.3
TV=$(tmux -V | sed -E 's/[^0-9]*([0-9]+)\.([0-9]+).*/\1\2/')
[ "${TV:-0}" -ge 33 ] 2>/dev/null && cargs+=(-B)
tmux display-popup "${cargs[@]}" -E -w "$W" -h "$H" "$CMD"

#!/bin/bash
# claude-grid-menu.sh [--print] [PANE_ID] [CLIENT]
# Izbornik svih Grid naredbi na hrvatskom — prefix + ?. Klik mišem ili slovo -> izvrši.
# Naredbe se ovdje NE prepisuju: za svako slovo izbornik pita tmux što je trenutno na
# toj tipki (list-keys), pa uvijek radi točno isto što i prečac — i kad se tmux.conf
# promijeni. Slovo bez prečaca prikaže se prigušeno (ne može se odabrati).
# Tmuxov stari popis svih tipki (engleski, bivši prefix + ?) je zadnja stavka.
# --print: samo ispiši stavke (tipka<TAB>natpis<TAB>naredba), za provjeru.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

PRINT=0
[ "${1:-}" = "--print" ] && { PRINT=1; shift; }

PANE="${1:-}"; CLIENT="${2:-}"
case "$PANE" in ''|*'#'*|*'{'*) PANE=$(tmux display-message -p '#{pane_id}') ;; esac
case "$CLIENT" in *'#'*|*'{'*) CLIENT="" ;; esac

# Naredba vezana na prefix + <tipka>, točno kako ju tmux pamti.
cmd_for() {
	tmux list-keys -T prefix -- "$1" 2>/dev/null | head -n1 |
		sed -E 's/^bind-key[[:space:]]+(-r[[:space:]]+)?-T[[:space:]]+prefix[[:space:]]+[^[:space:]]+[[:space:]]+//'
}

M=()
item() {  # <natpis> <tipka>
	local c; c=$(cmd_for "$2")
	if [ -n "$c" ]; then M+=("$1" "$2" "$c"); else M+=("-$1" "" ""); fi
}
info() { M+=("-$1" "" ""); }   # prigušen redak s uputom, ne bira se
sep()  { M+=(""); }            # crta

item "Novi panel (Claude/Gemini/Codex)"  n
item "Novi panel na odabranom stolu"    o
item "Ugasi ovaj panel"                 x
sep
item "Izdvoji panel u novi prozor"      e
item "Izdvoji odabrane u novi prozor"   E
item "Vrati izdvojeno u ovaj grid"      j
sep
item "Povećaj / vrati ovaj panel"       z
item "Popis svih prozora i sesija"      w
info "Prebaci prozor: Ctrl-b 0, 1, 2 …"
info "Odaberi panel: klik ili Ctrl-b + strelica"
sep
M+=("Sve tmux tipke (engleski)" "?" "list-keys -N")

if [ "$PRINT" -eq 1 ]; then
	i=0
	while [ "$i" -lt "${#M[@]}" ]; do
		if [ -z "${M[i]}" ]; then echo "---"; i=$((i + 1)); continue; fi
		printf '%s\t%s\t%s\n' "${M[i+1]}" "${M[i]}" "${M[i+2]}"
		i=$((i + 3))
	done
	exit 0
fi

# Okvir u istom stilu kao obrubi panela (čita se uživo, prati promjene teme).
BORDER=$(tmux show -gwv pane-active-border-style 2>/dev/null)
LINES=$(tmux show -gwv pane-border-lines 2>/dev/null)

args=(-x C -y C -T "#[align=centre] Claude Grid · Ctrl-b + slovo " -t "$PANE")
[ -n "$CLIENT" ] && args+=(-c "$CLIENT")
# -S i -b postoje tek od tmux 3.4 (Ubuntu 22.04 ima 3.2a)
TV=$(tmux -V | sed -E 's/[^0-9]*([0-9]+)\.([0-9]+).*/\1\2/')
if [ "${TV:-0}" -ge 34 ] 2>/dev/null; then
	[ -n "$BORDER" ] && args+=(-S "$BORDER")
	[ -n "$LINES" ] && args+=(-b "$LINES")
fi

tmux display-menu "${args[@]}" "${M[@]}"

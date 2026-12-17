#!/bin/bash
# claude-grid-solo.sh [--window] [PANE_ID] [WINDOW_ID]
# claude-grid-solo.sh --panes "%1 %5 %7"      (prefix + E: odabrani paneli ZAJEDNO u novi prozor)
# Izdvoji panel (prefix + e), odabrane panele ili CIJELI tmux prozor sa svim panelima
# (--window) u ZASEBNU tmux sesiju i otvori je u NOVOM prozoru terminala — samostalno,
# neovisno o ostalima. Mac: Ghostty ili Terminal; WSL: Windows Terminal; inače poruka
# s naredbom `tmux attach -t <ime>` za ručno otvaranje.
#   panel:  preostali paneli se preslože natrag u grid.
#   prozor: ostali prozori sesije (Ctrl-b 0, 1, ...) ostaju gdje jesu; raspored se čuva.
# Claude u panelima radi dalje bez prekida: isti procesi i isti pane_id, pa sp-* lock
# na stolu (meta: pane=%N) ostaje valjan.
# Zaštita: orkestrator se NE seli. sp-nightwatch.sh ga prepoznaje točno po sesiji
# "orkestrator" + panelu u mapi @orch_dir; izvan te sesije ga ne bi gurao nakon limita.
# Veže se na: prefix + e / prefix + E  (vidi tmux.conf).  Natrag u grid: prefix + j.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

MODE=pane
[ "${1:-}" = "--window" ] && { MODE=window; shift; }
if [ "${1:-}" = "--panes" ]; then
	MODE=panes
	read -r -a PICKED <<< "${2:-}"
	[ "${#PICKED[@]}" -eq 0 ] && exit 0
	set -- "${PICKED[0]}"
fi

PANE="${1:-}"; WIN="${2:-}"
case "$PANE" in ''|*'#'*|*'{'*) PANE=$(tmux display-message -p '#{pane_id}') ;; esac
case "$WIN" in ''|*'#'*|*'{'*) WIN=$(tmux display-message -p -t "$PANE" '#{window_id}') ;; esac

msg() { tmux display-message -d 3000 "$1"; }

# Isti kriterij kao sp-nightwatch.sh (ORCH_SESSION + mapa @orch_dir te sesije).
ORCH_SESSION="${ORCH_SESSION:-orkestrator}"
ORCH_DIR=""
tmux has-session -t "=$ORCH_SESSION" 2>/dev/null && ORCH_DIR=$(tmux show-options -qv -t "$ORCH_SESSION" @orch_dir 2>/dev/null)
is_orch_pane() {
	[ -n "$ORCH_DIR" ] &&
	[ "$(tmux display-message -p -t "$1" '#{session_name}')" = "$ORCH_SESSION" ] &&
	[ "$(tmux display-message -p -t "$1" '#{pane_current_path}')" = "$ORCH_DIR" ]
}
ORCH_MSG="orkestrator se ne izdvaja — nightwatch ga traži u sesiji $ORCH_SESSION"

SES=$(tmux display-message -p -t "$PANE" '#{session_id}')
NPANES=$(tmux list-panes -t "$WIN" 2>/dev/null | wc -l | tr -d ' ')
NWINS=$(tmux list-windows -t "$SES" 2>/dev/null | wc -l | tr -d ' ')

if [ "$MODE" = window ]; then
	if [ "$NWINS" -le 1 ]; then msg "prozor je već samostalan"; exit 0; fi
	for p in $(tmux list-panes -t "$WIN" -F '#{pane_id}'); do
		is_orch_pane "$p" && { msg "$ORCH_MSG"; exit 0; }
	done
	NAME="solo-w${WIN#@}"
elif [ "$MODE" = panes ]; then
	for p in "${PICKED[@]}"; do
		is_orch_pane "$p" && { msg "$ORCH_MSG"; exit 0; }
	done
	# Prozori iz kojih paneli odlaze -> poslije ih presloži u grid.
	SRC_WINS=$(for p in "${PICKED[@]}"; do tmux display-message -p -t "$p" '#{window_id}'; done | sort -u)
	NAME="solo-${PANE#%}"
else
	if [ "$NPANES" -le 1 ] && [ "$NWINS" -le 1 ]; then msg "panel je već samostalan"; exit 0; fi
	is_orch_pane "$PANE" && { msg "$ORCH_MSG"; exit 0; }
	NAME="solo-${PANE#%}"
fi

# Ime namjerno BEZ prefiksa "claudegrid-": sp-gridwatch uzima prvu claudegrid-* sesiju
# kao grid i ne smije umjesto njega uhvatiti izdvojeni panel/prozor.
tmux has-session -t "=$NAME" 2>/dev/null && NAME="$NAME-$$"

DIR=$(tmux display-message -p -t "$PANE" '#{pane_current_path}')
[ -d "$DIR" ] || DIR="$HOME"
W=$(tmux display-message -p -t "$WIN" '#{window_width}')
H=$(tmux display-message -p -t "$WIN" '#{window_height}')

# Nova sesija s privremenim prozorom (sleep). Veličina = veličina grida, da se Claude
# ne stisne na 80x24 dok se Ghostty ne spoji.
NEWS=$(tmux new-session -d -P -F '#{session_id}' -s "$NAME" -c "$DIR" -x "$W" -y "$H" 'sleep 600') || exit 1
TMPW=$(tmux list-windows -t "$NEWS" -F '#{window_id}' | head -n1)

if [ "$MODE" = window ]; then
	# Cijeli prozor (svi paneli + raspored) prelazi u novu sesiju, privremeni ide van.
	if ! tmux move-window -s "$WIN" -t "$NEWS:" 2>/dev/null; then
		tmux kill-session -t "$NEWS" 2>/dev/null
		msg "izdvajanje nije uspjelo — prozor je ostao gdje je"
		exit 1
	fi
	tmux kill-window -t "$TMPW"
	tmux move-window -r -t "$NEWS" 2>/dev/null   # prenumeriraj -> prozor 0
elif [ "$MODE" = panes ]; then
	# Prvi odabrani zamijeni privremeni panel, ostali se dodaju uz njega.
	TMP=$(tmux list-panes -t "$TMPW" -F '#{pane_id}' | head -n1)
	if ! tmux join-pane -d -s "$PANE" -t "$TMP" 2>/dev/null; then
		tmux kill-session -t "$NEWS" 2>/dev/null
		msg "izdvajanje nije uspjelo — paneli su ostali gdje su bili"
		exit 1
	fi
	tmux kill-pane -t "$TMP"
	moved=1
	for p in "${PICKED[@]:1}"; do
		tmux join-pane -h -d -s "$p" -t "$TMPW" 2>/dev/null && moved=$((moved + 1))
	done
	"$HOME/.local/bin/claude-grid-relayout.sh" "$TMPW"
	[ "$moved" -lt "${#PICKED[@]}" ] && msg "izdvojeno $moved od ${#PICKED[@]} (neki panel je u međuvremenu nestao)"
else
	# Panel uđe u privremeni prozor, privremeni panel se ugasi.
	TMP=$(tmux list-panes -t "$TMPW" -F '#{pane_id}' | head -n1)
	if ! tmux join-pane -d -s "$PANE" -t "$TMP" 2>/dev/null; then
		tmux kill-session -t "$NEWS" 2>/dev/null
		msg "izdvajanje nije uspjelo — panel je ostao u gridu"
		exit 1
	fi
	tmux kill-pane -t "$TMP"
fi

# Nova sesija nasljeđuje projekt grida -> prefix+n u njoj otvara panel u istom
# folderu / poolu kao grid.
for opt in @grid_dir @grid_pool; do
	v=$(tmux show-options -qv -t "$SES" "$opt" 2>/dev/null)
	[ -n "$v" ] && tmux set-option -t "$NEWS" "$opt" "$v"
done
# Miš kao u gridu: claude-grid-tmux.sh ga pali PO SESIJI (globalno je off), pa ga nova
# sesija ne nasljeđuje. Bez ovoga klik ne bira panel (samo Ctrl-b + strelice) i kotačić
# ne scrolla. (destroy-unattached se NE kopira — hook ga postavi tek kad se Ghostty spoji,
# inače bi sesija mogla nestati prije spajanja.)
tmux set-option -t "$NEWS" mouse on

# Panel-mod: preostali paneli natrag u grid (ako prozor još postoji).
if [ "$MODE" = pane ] && tmux list-panes -t "$WIN" >/dev/null 2>&1; then
	"$HOME/.local/bin/claude-grid-relayout.sh" "$WIN"
fi
# Panes-mod: svaki prozor iz kojeg su paneli otišli (ako još postoji) natrag u grid.
if [ "$MODE" = panes ]; then
	for w in $SRC_WINS; do
		tmux list-panes -t "$w" >/dev/null 2>&1 && "$HOME/.local/bin/claude-grid-relayout.sh" "$w"
	done
fi

# Novi prozor terminala spojen na izdvojenu sesiju.
TMUXBIN=$(command -v tmux)
open_window() {
	case "$(uname)" in
	Darwin)
		if [ -d /Applications/Ghostty.app ] || [ -d "$HOME/Applications/Ghostty.app" ]; then
			open -na Ghostty --args -e "$TMUXBIN" attach -t "=$NAME"
		else
			osascript -e "tell application \"Terminal\" to do script \"$TMUXBIN attach -t '=$NAME'\"" >/dev/null
		fi ;;
	*)
		if grep -qi microsoft /proc/version 2>/dev/null && command -v wt.exe >/dev/null 2>&1; then
			wt.exe -w new wsl.exe -d "${WSL_DISTRO_NAME:-Ubuntu}" -- "$TMUXBIN" attach -t "=$NAME" >/dev/null 2>&1 &
		else
			return 1
		fi ;;
	esac
}
if ! open_window; then
	msg "izdvojeno u sesiju $NAME — otvori novi terminal i upiši: tmux attach -t $NAME"
fi

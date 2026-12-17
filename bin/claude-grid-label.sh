#!/bin/bash
# claude-grid-label.sh — zajednički popis panela za birače (prefix + j i prefix + E).
#
# Ispis: pane_id <TAB> natpis. Natpis je IME CLAUDE SESIJE: Claude Code ga upisuje kao
# naslov terminala (tmux #{pane_title}), npr. "✳ ZICER" dok miruje ili "⠐ ZICER" dok radi.
# Znak ispred imena se skida; dok Claude radi, ispred imena je narančasta točka.
# Ime je ono iz /rename, a ako ga nisi dao, ono koje Claude sam smisli. Panel bez Claudea
# (naslov = ime računala) dobije "mapa · naredba".
# Orkestrator se nikad ne nudi: sp-nightwatch.sh ga traži točno u sesiji "orkestrator".
#
#   claude-grid-label.sh --other <SESSION_ID>   # svi paneli IZVAN te sesije (za j)
#   claude-grid-label.sh --all <WINDOW_ID>      # svi paneli; oni iz tog prozora prvi, s
#                                               # brojem kao na traci panela (za E)
#   claude-grid-label.sh --count ...            # samo broj redaka (za veličinu prozorčića)

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
COUNT=0
[ "${1:-}" = "--count" ] && { COUNT=1; shift; }
MODE="${1:-}"; ARG="${2:-}"
TAB=$'\t'
# Orkestratora naredba `orkestrator` zapiše u tmux opciju @orch_dir svoje sesije.
ORCH_SESSION="${ORCH_SESSION:-orkestrator}"
ORCH_DIR=""
tmux has-session -t "=$ORCH_SESSION" 2>/dev/null && ORCH_DIR=$(tmux show-options -qv -t "$ORCH_SESSION" @orch_dir 2>/dev/null)

out=$(tmux list-panes -a -F "#{pane_id}${TAB}#{session_id}${TAB}#{session_name}${TAB}#{window_id}${TAB}#{pane_index}${TAB}#{pane_title}${TAB}#{pane_current_path}${TAB}#{pane_current_command}" |
	MODE="$MODE" ARG="$ARG" HOSTN="$(hostname)" ORCH_SESSION="$ORCH_SESSION" \
	ORCH_DIR="$ORCH_DIR" perl -CSDA -ne '
	chomp;
	my ($pid, $sid, $sname, $wid, $pidx, $title, $path, $cmd) = split /\t/, $_, -1;
	next if $ENV{ORCH_DIR} ne "" && $sname eq $ENV{ORCH_SESSION} && $path eq $ENV{ORCH_DIR};
	next if $ENV{MODE} eq "--other" && $sid eq $ENV{ARG};
	my $busy = ($title =~ /^\s*[\x{2800}-\x{28FF}]/) ? 1 : 0;   # Claude spinner = radi
	(my $name = $title) =~ s/^[^\p{L}\p{N}]+//;
	$name =~ s/\s+$//;
	my $short_host = $ENV{HOSTN}; $short_host =~ s/\..*//;
	if ($name eq "" || $name eq $ENV{HOSTN} || $name eq $short_host) {
		(my $dir = $path) =~ s{.*/}{};
		$name = ($dir eq "" ? $path : $dir) . " \x{00B7} " . $cmd;
	}
	$name = substr($name, 0, 42) . "\x{2026}" if length($name) > 43;
	my $dot = $busy ? "\e[38;2;217;119;87m●\e[0m" : " ";
	my ($line, $order);
	if ($ENV{MODE} eq "--all") {
		my $here = $wid eq $ENV{ARG};
		my $num  = $here ? sprintf("\e[38;2;251;255;0m%2d\e[0m", $pidx) : "  ";
		my $tag  = $here ? "" : "\e[2mdrugi prozor\e[0m";
		$line  = sprintf "%s  %s %-44s %s", $num, $dot, $name, $tag;
		$order = $here ? sprintf("0 %04d", $pidx) : sprintf("1 %s %04d", $sname, $pidx);
	} else {
		$line  = sprintf "%s %s", $dot, $name;
		$order = sprintf("%s %04d", $sname, $pidx);
	}
	print "$order\t$pid\t$line\n";
' | sort -t "$TAB" -k1,1 -s | cut -f2,3)

if [ "$COUNT" -eq 1 ]; then
	[ -z "$out" ] && echo 0 || printf '%s\n' "$out" | wc -l | tr -d ' '
else
	[ -n "$out" ] && printf '%s\n' "$out"
fi

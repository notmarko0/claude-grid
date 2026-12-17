# claude-grid-fzf-style.sh — zajednički izgled birača (prefix + j i prefix + E). Učitava se
# s "source". grid_fzf_style <naslov> <upute> puni polje GRID_FZF.
# Boje prate Grid: koraljna (#d97757) okvir i ime, žuta (#fbff00) odabrani redak i kvačice.
grid_fzf_style() {
	GRID_FZF=(
		--layout=reverse --border=rounded --border-label=" $1 " --border-label-pos=3
		--footer="$2" --footer-border=none --gutter=' ' --info=inline-right --no-scrollbar --highlight-line
		--pointer='▶' --marker='✓' --prompt='  traži: ' --ghost='upiši dio imena'
		--color='border:#d97757,label:#d97757:bold,footer:#7c6f64,prompt:#d97757,pointer:#fbff00,marker:#fbff00,hl:#d97757,hl+:#d97757,fg+:#ffffff:bold,bg+:#3a2a20,info:#7c6f64,ghost:#5a5048'
	)
	# Stariji fzf (Ubuntu 22.04/24.04) nema sve ove opcije: tada jednostavniji izgled.
	if ! echo x | fzf "${GRID_FZF[@]}" --filter=x >/dev/null 2>&1; then
		GRID_FZF=(
			--layout=reverse --border --prompt='  traži: ' --header="$1: $2"
			--color='hl:#d97757,hl+:#d97757,pointer:#fbff00,marker:#fbff00,prompt:#d97757'
		)
	fi
}

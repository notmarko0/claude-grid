#!/bin/bash
# sp-common.sh — zajednička biblioteka za sp-* (session pool) helpere.
# SAMO se source-a:  . "$HOME/.local/bin/sp-common.sh"   (ne izvršava se direktno)
#
# Model: worktree pool sa siblings mapama <parent>/<prefix>N.
# Stanje "slobodan/zauzet" u atomskim mkdir lockovima, NE u imenu grane.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

SP_CFG_DIR="$HOME/.config/claudegrid"
SP_POOLS_DIR="$SP_CFG_DIR/pools"
SP_LOCKS_DIR="$SP_CFG_DIR/locks"

# --- čitanje key=value ---
sp_pool_get_file() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n1; }   # <file> <key>
sp_pool_get()      { sp_pool_get_file "$SP_POOLS_DIR/$1" "$2"; }         # <label> <key>

# --- repo root: dirname(git-common-dir); isti iz glavnog repoa i svih worktreejeva ---
sp_repo_root() {                                                          # [dir]
  # pwd -P: fizička (canonical) putanja — usklađeno s tim kako `git worktree list`
  # prijavljuje putanje (git razrješava symlinkove, npr. /var -> /private/var).
  local d="${1:-$PWD}" gd
  gd=$(cd "$d" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || return 1
  dirname "$gd"
}

# --- rezolucija poola ---
sp_find_pool_for_root() {                                                 # <root> -> label
  local root="$1" f
  [ -d "$SP_POOLS_DIR" ] || return 1
  for f in "$SP_POOLS_DIR"/*; do
    [ -f "$f" ] || continue
    [ "$(sp_pool_get_file "$f" repo)" = "$root" ] && { basename "$f"; return 0; }
  done
  return 1
}
sp_label_for() {                                                          # [dir] -> label
  local root; root=$(sp_repo_root "${1:-$PWD}") || return 1
  sp_find_pool_for_root "$root"
}

# --- integracijska grana i njen ref (origin ako postoji) ---
sp_integ()     { sp_pool_get "$1" integ; }                                # <label>
sp_integ_ref() {                                                          # <label> -> baza za grananje/reset i merged-check
  # Prednost LOKALNOJ integracijskoj grani (odražava lokalne merge-ove prije pusha);
  # fallback na origin/<integ> samo ako lokalna ne postoji.
  local integ root; integ=$(sp_integ "$1"); root=$(sp_pool_get "$1" repo)
  if git -C "$root" show-ref --verify --quiet "refs/heads/$integ"; then
    echo "$integ"
  elif git -C "$root" rev-parse --verify --quiet "origin/$integ" >/dev/null 2>&1; then
    echo "origin/$integ"
  else
    echo "$integ"
  fi
}

# --- worktree enumeracija (samo <parent>/<prefix>N; glavni repo isključen) ---
sp_worktrees() {                                                          # <label> -> "N\tpath" sort -n
  local root prefix parent n
  root=$(sp_pool_get "$1" repo); prefix=$(sp_pool_get "$1" prefix); parent=$(dirname "$root")
  git -C "$root" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | while IFS= read -r p; do
    case "$p" in
      "$parent/$prefix"[0-9]*)
        n="${p##*"$prefix"}"
        case "$n" in ''|*[!0-9]*) continue ;; esac
        printf '%s\t%s\n' "$n" "$p"
      ;;
    esac
  done | sort -n
}
sp_wt_index() { local prefix; prefix=$(sp_pool_get "$2" prefix); echo "${1##*"$prefix"}"; }  # <path> <label>

# --- lock (atomski mkdir) ---
sp_lock_dir()  { echo "$SP_LOCKS_DIR/$1/wt$2"; }                          # <label> <N>
sp_is_locked() { [ -d "$(sp_lock_dir "$1" "$2")" ]; }                     # <label> <N>
sp_lock_meta() { sp_pool_get_file "$(sp_lock_dir "$1" "$2")/meta" "$3"; } # <label> <N> <key>
sp_unlock()    { rm -rf "$(sp_lock_dir "$1" "$2")"; }                     # <label> <N>
sp_lock() {                                                               # <label> <N> <slug> -> 0 zaključano sad
  local ld; ld=$(sp_lock_dir "$1" "$2"); mkdir -p "$SP_LOCKS_DIR/$1"
  if mkdir "$ld" 2>/dev/null; then
    { echo "slug=${3:-}"; echo "pane=${TMUX_PANE:-}"; echo "pid=${PPID:-$$}"; echo "claimed_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } >"$ld/meta"
    return 0
  fi
  return 1
}
sp_lock_is_stale() {                                                      # <label> <N> -> 0=stale
  local ld pane pid; ld=$(sp_lock_dir "$1" "$2"); [ -d "$ld" ] || return 1
  pane=$(sp_pool_get_file "$ld/meta" pane); pid=$(sp_pool_get_file "$ld/meta" pid)
  [ -n "$pane" ] && tmux list-panes -a -F '#{pane_id}' 2>/dev/null | grep -qx "$pane" && return 1
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && return 1
  return 0
}
sp_reap_stale() {                                                         # <label>
  local n path
  while IFS=$'\t' read -r n path; do
    sp_lock_is_stale "$1" "$n" && sp_unlock "$1" "$n"
  done < <(sp_worktrees "$1")
  return 0   # side-effect fn: uvijek 0 (inače set -e u pozivatelju puca na zadnjem 'not stale')
}

# --- git stanje worktreeja ---
sp_wt_clean()  { [ -z "$(git -C "$1" status --porcelain 2>/dev/null)" ]; }        # <path>
sp_wt_branch() { git -C "$1" symbolic-ref --short -q HEAD 2>/dev/null || true; }  # <path> (detached HEAD -> prazno, rc 0; inače set -e u pozivatelju puca)
sp_wt_ahead()  { git -C "$1" rev-list --count "$2..HEAD" 2>/dev/null || echo 0; } # <path> <ref>

# --- mirror za brz pregled ---
sp_regen_mirror() {                                                       # <label>
  local out="$SP_CFG_DIR/$1-map" n path br state slug
  : >"$out"
  while IFS=$'\t' read -r n path; do
    br=$(sp_wt_branch "$path"); [ -z "$br" ] && br="-"
    if sp_is_locked "$1" "$n"; then slug=$(sp_lock_meta "$1" "$n" slug); state="ZAUZET(${slug:-?})"; else state="slobodan"; fi
    printf 'wt%s\t%s\t%s\n' "$n" "$br" "$state" >>"$out"
  done < <(sp_worktrees "$1")
  return 0
}

# --- disk: klonirane biblioteke, pospremanje stola, gornja granica stolova ---
# Sve je uključeno samo ako pool marker (~/.config/claudegrid/pools/<label>) ima ključ:
#   max=6                      najviše stolova; prazan scratch stol iznad toga sp-release makne
#   tidy=ios android           mape (relativno u stolu) koje sp-release obriše AKO ih git ignorira
#   artifacts=e2e/.artifacts   snimke testova: sp-release ih premjesti u staging
#   staging=~/.cache/x         red za slanje; arhiva=host:/putanja (rsync preko ssh), arhiva_rez=rezerva
SP_ARHIVA_LOG="$SP_CFG_DIR/sp-arhiva.log"

# node_modules iz glavnog repoa → stol kao kopija koja ne troši mjesto (Mac: APFS klon cp -c;
# Linux: --reflink=always, radi na btrfs/xfs; na ext4 se preskoči pa vrijedi obični npm install).
# Samo kad je package-lock isti i glavni node_modules svjež. Nikad ne ruši sp-claim. Ništa na stdout.
sp_clone_deps() {                                                         # <root> <wt>
  local root="$1" wt="$2" src="$1/node_modules" tmp
  [ -f "$src/.package-lock.json" ] && [ -f "$root/package-lock.json" ] || return 0
  cmp -s "$root/package-lock.json" "$wt/package-lock.json" || return 0
  [ "$src/.package-lock.json" -nt "$root/package-lock.json" ] || return 0
  if [ -f "$wt/node_modules/.sp-klon" ] && cmp -s "$src/.package-lock.json" "$wt/node_modules/.package-lock.json"; then
    return 0                                                              # već klon istog stanja
  fi
  tmp="$wt/.node_modules.klon.$$"
  rm -rf "$tmp"
  if [ "$(uname)" = Darwin ]; then cp -cR "$src" "$tmp" 2>/dev/null || { rm -rf "$tmp"; return 0; }
  else cp -R --reflink=always "$src" "$tmp" 2>/dev/null || { rm -rf "$tmp"; return 0; }; fi
  rm -rf "$tmp/.cache"
  date -u +%Y-%m-%dT%H:%M:%SZ >"$tmp/.sp-klon"
  if [ -e "$wt/node_modules" ]; then
    mv "$wt/node_modules" "$wt/.node_modules.staro.$$" && ( rm -rf "$wt/.node_modules.staro.$$" & )
  fi
  mv "$tmp" "$wt/node_modules"
  return 0
}

# Pošalji sve što čeka u staging na arhivu. U pozadini; uspjeh → lokalno obrisano;
# neuspjeh → ostaje i šalje se idući put.
sp_ship_pending() {                                                       # <label>
  local arhiva staging; arhiva=$(sp_pool_get "$1" arhiva); staging=$(sp_pool_get "$1" staging)
  staging="${staging/#\~/$HOME}"
  [ -n "$arhiva" ] && [ -n "$staging" ] && [ -d "$staging" ] || return 0
  [ -n "$(ls -A "$staging" 2>/dev/null)" ] || return 0
  command -v rsync >/dev/null 2>&1 || return 0
  nohup bash -c '
    s="$1"; a="$2"; log="$3"
    mkdir "$s/.salje" 2>/dev/null || exit 0                       # već šalje druga instanca
    trap "rmdir \"$s/.salje\" 2>/dev/null" EXIT
    for d in "$s"/*/; do
      d="${d%/}"; [ -d "$d" ] || continue
      if rsync -a -e "ssh -o ConnectTimeout=5" "$d" "$a/" >>"$log" 2>&1 || { [ -n "$4" ] && rsync -a "$d" "$4/" >>"$log" 2>&1; }; then
        rm -rf "$d"; echo "$(date "+%F %T") poslano: $(basename "$d") -> $a" >>"$log"
      else
        echo "$(date "+%F %T") NIJE poslano (ostaje lokalno): $(basename "$d")" >>"$log"
      fi
    done
  ' _ "$staging" "$arhiva" "$SP_ARHIVA_LOG" "$(sp_pool_get "$1" arhiva_rez)" >/dev/null 2>&1 &
  return 0
}

# Očisti stol od onoga što se samo ponovno napravi. Briše samo mape koje git ignorira. Ništa na stdout.
sp_tidy_desk() {                                                          # <label> <wt>
  local label="$1" wt="$2" p staging art name dd ws
  for p in $(sp_pool_get "$label" tidy); do
    case "$p" in /*|*..*) continue ;; esac                               # samo unutar stola
    [ -d "$wt/$p" ] && git -C "$wt" check-ignore -q "$wt/$p/" 2>/dev/null && rm -rf "${wt:?}/$p"
  done
  staging=$(sp_pool_get "$label" staging); staging="${staging/#\~/$HOME}"
  art=$(sp_pool_get "$label" artifacts)
  if [ -n "$staging" ] && [ -n "$art" ] && [ -d "$wt/$art" ] && [ -n "$(ls -A "$wt/$art" 2>/dev/null)" ]; then
    name="$(basename "$wt")-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$staging" && mv "$wt/$art" "$staging/$name" && mkdir -p "$wt/$art"
  fi
  # Mac: Xcode build cache tog stola
  if [ "$(uname)" = Darwin ]; then
    for dd in "$HOME/Library/Developer/Xcode/DerivedData"/*; do
      [ -f "$dd/info.plist" ] || continue
      ws=$(plutil -extract WorkspacePath raw "$dd/info.plist" 2>/dev/null) || continue
      case "$ws" in "$wt"/*) rm -rf "$dd" ;; esac
    done
  fi
  return 0
}

# Stol iznad gornje granice (pool ključ max=N) makni ako je scratch, čist i bez rada izvan integ grane.
sp_prune_desk() {                                                         # <label> <N> <wt> -> 0 maknut
  local label="$1" n="$2" wt="$3" max root
  max=$(sp_pool_get "$label" max); [ -n "$max" ] || return 1
  [ "$n" -gt "$max" ] 2>/dev/null || return 1
  [ "$(sp_wt_branch "$wt")" = "scratch/wt$n" ] || return 1
  sp_wt_clean "$wt" || return 1
  [ "$(sp_wt_ahead "$wt" "$(sp_integ_ref "$label")")" = 0 ] || return 1
  root=$(sp_pool_get "$label" repo)
  git -C "$root" worktree remove --force "$wt" >/dev/null 2>&1 || return 1
  git -C "$root" branch -D "scratch/wt$n" >/dev/null 2>&1 || true
  return 0
}

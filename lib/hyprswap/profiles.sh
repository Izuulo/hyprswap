# hyprswap modules, profiles: names, keys, roots, entries and the checks on them; add, remove, sandbox, preflight

# --- profiles ---------------------------------------------------------------------------------------------------
pname_ok() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && $1 != *..* ]]; }
key() { sed -n "s/^$2=//p" "$1" | tail -1 | tr -d '\r' | sed 's/[[:space:]]*$//'; }   # key <file> <key> (CRLF, trailing blanks dropped)
pfile() {  # the profile's file; the base needs none (it owns no paths), so it may be /dev/null
  pname_ok "$1" || die "'$1' is not a profile name"
  if [ -f "$PROFILES/$1" ]; then echo "$PROFILES/$1"
  elif [ "$1" = "$BASE" ]; then echo /dev/null
  else die "no profile '$1' (hyprswap list)"; fi
}
title() {
  local t=""
  pname_ok "$1" && [ -f "$PROFILES/$1" ] && t=$(key "$PROFILES/$1" name)
  [ -z "$t" ] && [ "$1" = "$BASE" ] && [ ! -f "$PROFILES/$1" ] && t="Your setup"
  echo "${t:-$1}"
}
shell_of() {  # shell_of <profile>: its desktop shell, from shell=, else caelestia/noctalia named in ready= or requires=
  local f=$PROFILES/$1 s=""
  pname_ok "$1" && [ -f "$f" ] || return 0
  s=$(key "$f" shell)
  [ -n "$s" ] || s=$(printf '%s %s\n' "$(key "$f" ready)" "$(key "$f" requires)" | grep -oiE 'caelestia|noctalia' | head -1 | tr 'A-Z' 'a-z')
  echo "$s"
}

load_config() {  # BASE and SECRETS_WANT from ~/.config/hyprswap/config (base=<name>, secrets=<owner>)
  local b="" sw=""
  if [ -f "$CONFD/config" ]; then b=$(key "$CONFD/config" base); sw=$(key "$CONFD/config" secrets); fi
  [ -n "$b" ] || b=home   # no config yet: the base is "home" (Your setup)
  pname_ok "$b" || die "base=$b in $CONFD/config is not a profile name"
  if [ -f "$PROFILES/$b" ] && [ -n "$(entries "$PROFILES/$b")" ]; then
    die "base=$b in $CONFD/config: that profile owns paths, so it can't be your own setup (fix the config)"
  fi
  BASE=$b
  SECRETS_WANT=$sw
}

root_find() {  # root_find <file>: work out the profile's root into ROOTS[<resolved file>] (in this shell: no output)
  local f d r
  f=$(readlink -f -- "$1") || f=$1
  [ -z "${ROOTS[$f]+x}" ] || return 0
  d=$(dirname -- "$f")
  r=$(key "$f" root) || r=""
  if [ -n "$r" ]; then
    case $r in "~/"*) r=$HOME/${r#"~/"} ;; /*) ;; *) r=$d/$r ;; esac
  else
    r=$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$d" rev-parse --show-toplevel 2>/dev/null) || r=$d
    [ -n "$r" ] || r=$d
  fi
  ROOTS[$f]=$(realpath -m -- "$r")
}
root_of() {  # root_of <file>: the folder this profile's sources must stay inside (absolute, resolved, no trailing /)
  local f
  root_find "$1"
  f=$(readlink -f -- "$1") || f=$1
  printf '%s\n' "${ROOTS[$f]}"
}
key_problems() {  # key_problems <file>: one line per key line whose key hyprswap doesn't know (a key line: its first
  # word has a =; entries skips those, so each must be a known key, written at the start of the line)
  awk -v keys="$KEYS" '
    $1 ~ /^#/ || index($1, "=") == 0 { next }
    { k = $1; sub(/=.*/, "", k) }
    /^[ \t]/ { printf "line %d: key '"'"'%s'"'"' must start the line\n", NR, k; next }
    index(keys, " " k " ") == 0 { printf "line %d: unknown key '"'"'%s'"'"'\n", NR, k }' "$1"
}
entries() {  # entries <file>: "<dest>\t<source>", source absolute; "?<raw>" for a form that isn't allowed
  local f=$1 dest src root
  root=$(root_of "$f")
  while read -r dest src; do
    case $dest in ''|\#*|*=*) continue ;; esac
    case $src in
      '') ;;
      '$HYPRSWAP_HOME/'*) src=$HYPRSWAP_HOME/${src#'$HYPRSWAP_HOME/'} ;;
      '$KIGAE_HOME/'*) src=$HYPRSWAP_HOME/${src#'$KIGAE_HOME/'} ;;   # hyprswap's old name (one release)
      /*|*'$'*|'~'*) src="?$src" ;;
      *) src=$root/$src ;;
    esac
    printf '%s\t%s\n' "$dest" "$src"
  done < "$f"
}
load_roots() {  # fill ROOTS_ALL (and the root_of cache) in this shell; an unreadable profile makes dest_problem refuse
  local f
  ROOTS_ALL=() ROOTS_ERR=""
  for f in "$PROFILES"/*; do
    pname_ok "${f##*/}" && [ -f "$f" ] || continue
    if [ ! -r "$f" ]; then ROOTS_ERR="can't read the profile $f, so its root is unknown"; continue; fi
    root_find "$f"
    ROOTS_ALL+=("${ROOTS[$(readlink -f -- "$f")]}")
  done
  ROOTS_READY=1
}
all_roots() {  # every installed profile's root, sorted, one per line
  [ -n "$ROOTS_READY" ] || load_roots
  [ ${#ROOTS_ALL[@]} -eq 0 ] || printf '%s\n' "${ROOTS_ALL[@]}" | LC_ALL=C sort -u
}
add_profile() {  # add_profile <file|folder> [name]: check a profile and link it into $PROFILES
  local src=$1 name=${2:-} f cands=() why old lost d
  if [ -d "$src" ]; then
    if [ -f "$src/hyprswap.profile" ]; then f=$src/hyprswap.profile
    elif [ -f "$src/kigae.profile" ]; then f=$src/kigae.profile          # hyprswap's old name (one release)
    else
      d=hyprswap; [ -d "$src/hyprswap" ] || [ ! -d "$src/kigae" ] || d=kigae
      mapfile -t cands < <(find "$src/$d" -maxdepth 1 -name '*.profile' 2>/dev/null | sort)
      [ ${#cands[@]} -eq 1 ] || die "$src has ${#cands[@]} profiles in $d/; add one file: hyprswap add <file>"
      f=${cands[0]}
    fi
  else f=$src; fi
  [ -f "$f" ] || die "no profile file at $src"
  f=$(readlink -f -- "$f")
  if [ -z "$name" ]; then
    case ${f##*/} in
      hyprswap.profile|kigae.profile) name=$(basename -- "$(root_of "$f")") ;;
      *.profile) name=${f##*/}; name=${name%.profile} ;;
      *) name=${f##*/} ;;
    esac
  fi
  pname_ok "$name" || die "'$name' is not a usable profile name (letters, digits, _ . -; use --as <name>)"
  [ "$name" != "$BASE" ] || [ -z "$(entries "$f")" ] || die "$name is your base: the base can't own paths"
  if exists "$PROFILES/$name"; then
    die "a profile named $name exists already ($(readlink -f -- "$PROFILES/$name")); hyprswap remove $name first, or use --as"
  fi
  why=$(key_problems "$f" | head -1); [ -z "$why" ] || die "$f: $why"
  mkdir -p "$PROFILES" || die "can't create $PROFILES"
  lock   # one hyprswap run at a time: no other add, and no switch reading the profiles, while the link appears
  old=$(all_dests)
  ln -sT -- "$f" "$PROFILES/$name" || die "can't link $PROFILES/$name (a profile of that name appeared meanwhile?)"
  load_roots   # the roots were read before this link existed: read them again, so the new root counts in the overlap checks
  if ! ( validate "$name" ); then rm -f -- "$PROFILES/$name"; die "not added: $name doesn't pass the checks (above)"; fi
  lost=$(LC_ALL=C comm -23 <(printf '%s\n' "$old") <(all_dests) | grep -v '^$' || true)
  if [ -n "$lost" ]; then   # its root covers another profile's paths: they would become invalid, and drop out of backups
    rm -f -- "$PROFILES/$name"
    die "not added: $name's root $(tl "$(root_of "$f")") would make $(owners_of "$lost")'s paths invalid ($(tr '\n' ' ' <<<"$lost" | sed 's/ $//'))"
  fi
  echo "added $name: $(tl "$f") (root $(tl "$(root_of "$f")"))"
}
owners_of() {  # owners_of <dests>: the installed profiles that list any of these paths, comma-separated
  local f d
  for f in "$PROFILES"/*; do
    pname_ok "${f##*/}" && [ -f "$f" ] || continue
    for d in $1; do entries "$f" | cut -f1 | grep -qxF -- "$d" && { echo "${f##*/}"; break; }; done
  done | paste -sd, - | sed 's/,/, /g'
}
remove_profile() {  # remove_profile <name>: drop the link (never the file), not while it is active
  local p=$1 target
  pname_ok "$p" || die "'$p' is not a profile name"
  if [ ! -L "$PROFILES/$p" ]; then
    [ ! -e "$PROFILES/$p" ] || die "$PROFILES/$p is a file, not a link; delete it yourself if you mean to"
    die "no profile $p"
  fi
  lock
  unfinished && die "a switch is unfinished; hyprswap repair first"
  [ "$(current)" != "$p" ] || die "$p is active; switch to $BASE first"
  target=$(readlink -f -- "$PROFILES/$p" 2>/dev/null) || target="?"
  rm -f -- "$PROFILES/$p" || die "can't remove $PROFILES/$p"
  echo "removed $p (its file stays: $(tl "$target"))"
}
hypr_last() { awk -F'\t' '$1 == ".config/hypr" { h = $0; next } { print } END { if (h) print h }'; }  # Hyprland reloads on every change it sees there

dest_problem() {  # dest_problem <dest> [noroots]: says why <dest> can't be a profile path (nothing when it can)
  # noroots: only its shape and hyprswap's own folders and files, not the installed profiles' roots (restore-backup)
  local d=$1 r rs=()
  case $d in */|*//*|*$'\t'*|*$'\n'*) echo "'$d' is not a clean relative path"; return ;; esac
  [[ $d == .config/?* || $d == .local/share/?* ]] || { echo "'$d' is not under .config/ or .local/share/"; return; }
  case /$d/ in */../*|*/./*) echo "'$d' has a . or .. part"; return ;; esac
  for r in "$S" "$CONFD" "$HYPRSWAP_HOME" "${HYPRSWAP_OWN[@]}"; do rs+=("$(realpath -m -- "$r")"); done
  if [ -z "${2:-}" ]; then
    [ -n "$ROOTS_READY" ] || load_roots
    [ -z "$ROOTS_ERR" ] || { echo "$ROOTS_ERR"; return; }
    rs+=(${ROOTS_ALL[@]+"${ROOTS_ALL[@]}"})
  fi
  for r in "${rs[@]}"; do
    overlaps "$H/$d" "$r" && { echo "'$d' overlaps $r"; return; }
  done
  return 0
}

src_problem() {  # src_problem <source> <root>: says why <source> (as entries prints it) can't be linked to
  local s=$1 root=$2 r
  [[ $s != \?* ]] || { echo "source '${s#\?}' must be relative to the profile's root ($root) or start with \$HYPRSWAP_HOME/"; return; }
  [[ $s == /* ]] || { echo "source '$s' is not an absolute path"; return; }
  [[ $s != *$'\t'* && $s != *$'\n'* ]] || { echo "source '$s' has a tab or newline"; return; }
  [ -e "$s" ] || { echo "$s is missing"; return; }
  r=$(realpath -e -- "$s") || { echo "$s can't be resolved"; return; }
  under "$r" "$(realpath -m -- "$HYPRSWAP_HOME")" || under "$r" "$(realpath -m -- "$root")" \
    || { echo "source $s is outside the profile's root ($root) and \$HYPRSWAP_HOME"; return; }
  return 0
}

validate() {  # validate <profile>: every path and source line is safe to act on, else die naming the first problem
  local p=$1 f dest src why e pat root seen=()
  f=$(pfile "$p") || exit 1
  why=$(key_problems "$f" | head -1); [ -z "$why" ] || die "$p: $why (known keys:$KEYS)"
  if [ "$p" = "$BASE" ] && [ -n "$(entries "$f")" ]; then die "$p is the base (your own setup): it can't own paths"; fi
  root=$(root_of "$f")
  [ -d "$root" ] || die "$p: its root $root is not a folder"
  while IFS=$'\t' read -r dest src; do
    why=$(dest_problem "$dest"); [ -z "$why" ] || die "$p: $why"
    [ -n "$src" ] || die "$p: '$dest' has no source"
    why=$(src_problem "$src" "$root"); [ -z "$why" ] || die "$p: $why (try: hyprswap install $p)"
    for e in "${seen[@]}"; do overlaps "$H/$dest" "$H/$e" && die "$p: '$dest' and '$e' overlap (the same path, or one inside the other)"; done
    seen+=("$dest")
  done < <(entries "$f")
  while IFS= read -r pat; do
    [ ${#pat} -ge 6 ] || die "$p: stop=$pat is too short a pattern; it could end unrelated apps"
  done < <(sed -n 's/^stop=//p' "$f")
}

target() {  # target <dest>: prints $H/<dest> when no folder on the way there is a symlink or a file
  local p=$H rest=$1
  while [[ $rest == */* ]]; do
    p=$p/${rest%%/*}; rest=${rest#*/}
    [ ! -L "$p" ] || { warn "$p is a symlink; not writing through it (it could lead into the repo or anywhere)"; return 1; }
    [ ! -e "$p" ] || [ -d "$p" ] || { warn "$p is not a folder"; return 1; }
  done
  echo "$H/$1"
}

move_problem() {  # move_problem <abs>: says why what is at <abs> couldn't be moved to the stash or replaced
  local abs=$1 p=${1%/*} st=$S/stash
  while [ ! -e "$p" ]; do p=${p%/*}; done
  [ -w "$p" ] || { echo "$p is not writable"; return; }
  [ -e "$st" ] || st=$S
  if [ -e "$abs" ] && [ ! -L "$abs" ]; then
    [ ! -d "$abs" ] || [ -w "$abs" ] || { echo "$abs can't be moved (no write permission on the folder itself)"; return; }
    [ "$(stat -c %d -- "$abs")" = "$(stat -c %d -- "$st")" ] \
      || { echo "$abs is on another filesystem than $S (moving it would be a copy, not a rename)"; return; }
  fi
  return 0
}

sandbox() {  # sandbox <profile> <dir>: a throwaway $HOME holding the profile's links (preflight, tests/hyprswap-nested.sh)
  local dest src
  validate "$1"
  while IFS=$'\t' read -r dest src; do mkdir -p "$(dirname "$2/$dest")"; ln -s "$src" "$2/$dest"; done < <(entries "$(pfile "$1")")
}

preflight() {  # preflight <profile>: refuse before touching anything (DRY: create nothing either)
  local p=$1 f dest src c abs why missing="" sb out root rc
  f=$(pfile "$p") || exit 1
  # The way back to the base is never refused: it owns no paths (load_config makes sure), so there is nothing to
  # check, and a typo in its own file must not keep you on another profile.
  [ "$p" = "$BASE" ] && return 0
  validate "$p"
  for c in $(key "$f" requires); do command -v "$c" >/dev/null || missing+=" $c"; done
  [ -z "$missing" ] || die "$p needs:$missing (try: hyprswap install $p)"
  [ -n "$DRY" ] || mkdir -p "$S/stash" 2>/dev/null || true
  [ -w "$S" ] && { [ ! -e "$S/stash" ] || [ -w "$S/stash" ]; } || die "the state folder $S is not writable"
  while IFS=$'\t' read -r dest src; do
    abs=$(target "$dest") || die "$p: refusing to touch ~/$dest"
    why=$(move_problem "$abs"); [ -z "$why" ] || die "$p: $why"
    if [ -L "$abs" ] && [ "$(readlink -- "$abs")" = "$src" ] && [ "$(current)" != "$p" ]; then
      die "$p: $abs already points at $src, but hyprswap has no record of linking it, so it can't know what was there before. Put the original back by hand (see $S/history.log and $S/stash)"
    fi
  done < <(entries "$f")
  [ -n "${HYPRSWAP_NO_CHECKS:-}" ] && return 0
  out=$(secrets_problem); [ -z "$out" ] || die "not switching while $out"
  # The profile's Hyprland config must parse, read through its links in a throwaway $HOME.
  sb=$(mktemp -d)
  sandbox "$p" "$sb"
  if [ -f "$sb/.config/hypr/hyprland.lua" ] && command -v Hyprland >/dev/null; then
    out=$(cd "$sb" && HOME=$sb timeout 20 Hyprland --verify-config -c "$sb/.config/hypr/hyprland.lua" 2>&1 9>&-) || true
    rm -rf "$sb"
    grep -q '^config ok' <<<"$out" || { echo "$out" | tail -5 >&2; die "$p: its Hyprland config doesn't load"; }
  else rm -rf "$sb"; fi
  # check=<command> lines: each must exit 0 (e.g. the profile's shell starts with the installed Quickshell). They run
  # from the profile's root, with HYPRSWAP_ROOT set to it, and each gets $HYPRSWAP_CHECK_TIMEOUT s (30): between two Hyprland
  # runs there is no compositor, and a check waiting for one must not keep the next Hyprland from starting.
  root=$(root_of "$f")
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    out=$(cd "$root" && HYPRSWAP_ROOT=$root KIGAE_ROOT=$root HYPRSWAP_HOME=$HYPRSWAP_HOME \
      timeout -k 5 "${HYPRSWAP_CHECK_TIMEOUT:-30}" sh -c "$c" 2>&1 9>&-) || {
      rc=$?; echo "$out" | tail -5 >&2
      [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ] && die "$p: check timed out after ${HYPRSWAP_CHECK_TIMEOUT:-30} s: $c"
      die "$p: check failed: $c"
    }
  done < <(sed -n 's/^check=//p' "$f")
}

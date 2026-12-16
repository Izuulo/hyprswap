# hyprswap modules, backup: manifests and backups of your setup, verify, restore-backup, forget, init

# --- your setup: manifests and backups --------------------------------------------------------------------------
# A manifest lists every path the installed profiles can take over, plus the folders on the way to them, one line
# per path (and per file inside a real folder): path, type, mode, link target, sha256, as snap() in
# tests/hyprswap-safety.test.sh. A backup is a tar (xattrs kept, links stored as links) of some of those paths.
all_dests() {  # every path any installed profile can take over (only valid ones)
  local f p dest src
  for f in "$PROFILES"/*; do
    p=${f##*/}; pname_ok "$p" && [ -f "$f" ] || continue
    while IFS=$'\t' read -r dest src; do [ -n "$(dest_problem "$dest")" ] || echo "$dest"; done < <(entries "$f")
  done | LC_ALL=C sort -u
}
mtree() {  # mtree <rel> [-maxdepth 0]: manifest lines for ~/<rel> (and what is inside, links not followed)
  local line p y
  (cd "$H" && find "$1" ${2:+-maxdepth 0} -printf '%p\t%y\t%m\t%l\n') | while IFS= read -r line; do
    p=${line%%$'\t'*}; y=${line#*$'\t'}; y=${y%%$'\t'*}
    h=-; if [ "$y" = f ]; then h=$(sha256sum < "$H/$p" 2>/dev/null | cut -d' ' -f1); [ -n "$h" ] || h=unreadable; fi
    printf '%s\t%s\n' "$line" "$h"
  done
}
manifest_of() {  # manifest_of <rel>: the folders on the way to ~/<rel>, then <rel> itself and everything in it
  local rest=$1 a=""
  while [[ $rest == */* ]]; do
    a=${a:+$a/}${rest%%/*}; rest=${rest#*/}
    if ! exists "$H/$a"; then printf '%s\t-\t-\t-\t-\n' "$a"; return 0; fi
    mtree "$a" 0
    { [ -L "$H/$a" ] || [ ! -d "$H/$a" ]; } && return 0     # a link or a file on the way: nothing below to record
  done
  if exists "$H/$1"; then mtree "$1"; else printf '%s\t-\t-\t-\t-\n' "$1"; fi
}
manifest_now() { local d; while IFS= read -r d; do [ -n "$d" ] && manifest_of "$d"; done | LC_ALL=C sort -u; }

snapshot() {  # snapshot <label> <root>...: a manifest of every profile path + a tar of the <root>s; prints its name
  local label=$1 d e stem n=1 out rc=0 roots=() keep=()
  shift
  mkdir -p "$S/backups" && chmod 700 "$S/backups" || { warn "can't create $S/backups"; return 1; }
  d=$(date +%Y%m%d-%H%M%S); stem=$S/backups/$d-$label
  while exists "$stem.tar" || exists "$stem.manifest"; do n=$((n + 1)); stem=$S/backups/$d.$n-$label; done
  for d in "$@"; do
    for e in "$@"; do [ "$e" != "$d" ] && under "$d" "$e" && continue 2; done   # inside another root: tarred with it
    target "$d" >/dev/null 2>&1 || continue                                       # through a link: not ours to keep
    keep+=("$d"); exists "$H/$d" && roots+=("$d")
  done
  ( umask 077
    { echo "# hyprswap manifest: your setup as it was (hyprswap verify compares the home with it)"
      printf '# label=%s base=%s date=%s\n' "$label" "$BASE" "$(date '+%F %T')"
      all_dests | sed 's/^/#root\t/'
      for d in "${keep[@]}"; do if exists "$H/$d"; then printf '#backup\t%s\tpresent\n' "$d"; else printf '#backup\t%s\tabsent\n' "$d"; fi; done
      all_dests | manifest_now
    } > "$stem.manifest.tmp" && mv -f -- "$stem.manifest.tmp" "$stem.manifest"
  ) || { rm -f -- "$stem.manifest.tmp"; warn "couldn't write the manifest $stem.manifest"; return 1; }
  if [ ${#roots[@]} -eq 0 ]; then
    out=$( (umask 077; tar -cf "$stem.tar.tmp" -T /dev/null) 2>&1) || rc=$?
  else
    out=$( (umask 077; printf '%s\0' "${roots[@]}" | tar --xattrs --null -C "$H" -cpf "$stem.tar.tmp" -T -) 2>&1) || rc=$?
  fi
  if [ "$rc" -ge 2 ]; then
    rm -f -- "$stem.tar.tmp" "$stem.manifest"; echo "$out" | tail -5 >&2; warn "the backup failed"; return 1
  fi
  [ "$rc" -eq 0 ] || warn "some files changed while they were backed up: $out"
  mv -f -- "$stem.tar.tmp" "$stem.tar" || return 1
  put "$S/backups/latest" "${stem##*/}"
  log "backup $label: $stem.tar (${#roots[@]} paths)"
  echo "$stem"
}
needs_first_use() { ! compgen -G "$S/backups/*-first-$1.tar" >/dev/null; }
first_use() {  # first_use <profile>: before its first switch, back up the paths it takes over
  local st ds=()
  warn "first switch to $(title "$1"): backing up the paths it takes over"
  mapfile -t ds < <(entries "$(pfile "$1")" | cut -f1)
  st=$(snapshot "first-$1" "${ds[@]}") || return 1
  warn "backup: $(tl "$st.tar")"
}
latest_manifest() {
  local l; l=$(cat "$S/backups/latest" 2>/dev/null || true)
  if [ -n "$l" ] && [ -f "$S/backups/$l.manifest" ]; then echo "$S/backups/$l.manifest"; return; fi
  l=$(ls -1 "$S"/backups/*.manifest 2>/dev/null | LC_ALL=C sort | tail -1)
  [ -n "$l" ] && echo "$l"
}
compare_manifest() {  # compare_manifest <old> <new>: one line per difference, sorted (nothing when they match)
  awk -F'\t' '
    function what(t) { return t == "f" ? "a file" : t == "d" ? "a folder" : t == "l" ? "a link" : t == "-" ? "nothing" : "a special file" }
    /^#/ { next }
    FNR == NR { old[$1] = $2 "\t" $3 "\t" $4 "\t" $5; all[$1] = 1; next }
    { new[$1] = $2 "\t" $3 "\t" $4 "\t" $5; all[$1] = 1 }
    END {
      for (p in all) {
        if (!(p in old)) { split(new[p], b, "\t"); if (b[1] != "-") print "~/" p ": new (" what(b[1]) ")"; continue }
        if (!(p in new)) { split(old[p], a, "\t"); if (a[1] != "-") print "~/" p ": gone (was " what(a[1]) ")"; continue }
        if (old[p] == new[p]) continue
        split(old[p], a, "\t"); split(new[p], b, "\t")
        if (a[1] != b[1]) print "~/" p ": now " what(b[1]) " (was " what(a[1]) ")"
        else if (a[1] == "l" && a[3] != b[3]) print "~/" p ": link now to " b[3] " (was " a[3] ")"
        else {
          if (a[2] != b[2]) print "~/" p ": mode now " b[2] " (was " a[2] ")"
          if (a[4] != b[4]) print "~/" p ": content changed"
        }
      }
    }' "$1" "$2" | LC_ALL=C sort
}

restore_backup() {  # restore_backup <file> <yes>
  local file=$1 yes=$2 m d st aside n=0 out lines=() present=()
  [ -f "$file" ] || file=$S/backups/${1##*/}
  [ -f "$file" ] && [[ $file == *.tar ]] || die "no backup '$1' (they are in $(tl "$S/backups"))"
  m=${file%.tar}.manifest
  [ -f "$m" ] || die "$m is missing: can't tell which paths the backup holds"
  mapfile -t lines < <(sed -n 's/^#backup\t//p' "$m")
  [ ${#lines[@]} -gt 0 ] || die "the backup holds no paths"
  # Only the paths' shape and hyprswap's own folders: a root added since may cover a backed-up path, and this is the last
  # resort, so it must still work then (it shows every path and asks first).
  for d in "${lines[@]}"; do [ -z "$(dest_problem "${d%%$'\t'*}" noroots)" ] || die "the manifest names '${d%%$'\t'*}', which hyprswap would never back up"; done
  [ -z "$(applied)" ] && ! unfinished || die "you are on $(current), not $(title "$BASE"); switch back first (hyprswap switch $BASE), then restore"
  echo "This puts these paths back as they are in $(tl "$file"):"
  for d in "${lines[@]}"; do
    st=${d#*$'\t'}; d=${d%%$'\t'*}
    if exists "$H/$d"; then now="what is there now ($(disk_st "$H/$d" | sed 's/\t/ to /')) moves to the stash"; else now="nothing there now"; fi
    if [ "$st" = present ]; then echo "  ~/$d: the backup's copy; $now"
    elif exists "$H/$d"; then echo "  ~/$d: wasn't there at the time; $now"; fi
  done
  if [ -z "$yes" ]; then                       # only an explicit --yes: HYPRSWAP_YES is for switches from key binds
    [ -t 0 ] || die "not restoring without a terminal to ask at; add --yes to do it anyway"
    ask "Restore?" || { echo "nothing restored"; exit 1; }
  fi
  lock
  recover || die "an earlier switch couldn't be undone (hyprswap repair)"
  [ -z "$(applied)" ] || die "you are on $(current) now; switch back first"
  mkdir -p "$S/stash" && aside=$(mktemp -d "$S/stash/$(date +%Y%m%d-%H%M%S)-restore.XXXXXX") || die "can't create a stash folder"
  for d in "${lines[@]}"; do
    st=${d#*$'\t'}; d=${d%%$'\t'*}
    target "$d" >/dev/null || die "not restoring ~/$d through a symlinked folder; what was moved so far is in $aside"
    if exists "$H/$d"; then
      mkdir -p -- "$aside/${d%/*}" && mv -T -- "$H/$d" "$aside/$d" || die "couldn't move ~/$d aside; what was moved so far is in $aside"
      n=$((n + 1))
    fi
    [ "$st" = present ] && present+=("$d")
  done
  if [ ${#present[@]} -gt 0 ]; then
    out=$(printf '%s\0' "${present[@]}" | tar --xattrs --null -C "$H" -xpf "$file" -T - 2>&1) \
      || { echo "$out" | tail -5 >&2; die "extracting $file failed; what was there before is in $aside"; }
  fi
  log "restored ${#present[@]} paths from $file (what was there: $aside)"
  [ "$n" -gt 0 ] || rmdir -- "$aside"            # nothing was moved aside (never touch what was: empty folders count)
  echo "restored ${#present[@]} path(s) from $(tl "$file")"
  [ "$n" -eq 0 ] || echo "what was there before ($n path(s)) is in $(tl "$aside")"
  out=$(compare_manifest \
    <(awk -F'\t' 'NR == FNR { r[$1] = 1; next } /^#/ { next } { for (x in r) if ($1 == x || index($1, x "/") == 1) { print; next } }' \
        <(printf '%s\n' "${lines[@]}" | cut -f1) "$m") \
    <(printf '%s\n' "${lines[@]}" | cut -f1 | while IFS= read -r d; do mtree_or_absent "$d"; done | LC_ALL=C sort -u))
  if [ -z "$out" ]; then echo "they match the backup's manifest exactly"; else echo "$out"; warn "some paths differ from the manifest (above)"; exit 1; fi
}
mtree_or_absent() { if exists "$H/$1"; then mtree "$1"; else printf '%s\t-\t-\t-\t-\n' "$1"; fi; }

forget() {  # forget <profile> <yes>: stop tracking a profile whose paths something else (its own installer, a hand
  # edit) has relinked since. Nothing on disk changes: every path stays as it is, stashed originals stay in the stash,
  # and the record moves to forgotten/ so it can still be read. Switching back would only "keep" those paths anyway.
  local p=$1 yes=$2 rec dest kind orig src cur n=0 still=0
  pname_ok "$p" || die "'$p' is not a profile name"
  rec=$S/applied-$p.tsv
  [ -f "$rec" ] || die "there is no record for '$p' (hyprswap status)"
  echo "hyprswap stops tracking $(title "$p"); nothing on disk changes:"
  while IFS=$'\t' read -r dest kind orig src; do
    [ -n "$dest" ] && [ "$kind" != mkdir ] || continue
    n=$((n + 1)); cur=$(disk_st "$H/$dest")
    if [ "$cur" = "link"$'\t'"$src" ]; then still=$((still + 1)); echo "  ~/$dest: still $(title "$p")'s link to $(tl "$src") (stays)"
    else echo "  ~/$dest: now $(sed 's/\t/ to /' <<<"$cur")"; fi
    if [ "$kind" = stash ] && exists "$orig"; then echo "    its original stays in $(tl "$orig")"; fi
  done < "$rec"
  [ "$still" -eq 0 ] || echo "($still path(s) still point at $(title "$p"); remove them by hand if you don't want them)"
  if [ -z "$yes" ]; then
    [ -t 0 ] || die "not forgetting without a terminal to ask at; add --yes to do it anyway"
    ask "Forget the record of $(title "$p")?" || { echo "nothing changed"; exit 1; }
  fi
  lock
  [ ! -e "$S/txn" ] || die "a switch is unfinished; run hyprswap repair first"
  [ -f "$rec" ] || die "the record for '$p' is gone (another hyprswap run?)"
  mkdir -p "$S/forgotten" && mv -- "$rec" "$S/forgotten/$(date +%Y%m%d-%H%M%S)-applied-$p.tsv" || die "couldn't move $rec"
  rm -f -- "$S/just-switched" "$S/switched-at"
  log "forgot the record of $p ($n paths; kept as they were)"
  echo "forgot $p; now on $(title "$(current)") (the old record is in $(tl "$S/forgotten"))"
}

init() {  # init [--base <name>]
  local b="" st c ds=()
  while [ $# -gt 0 ]; do
    case $1 in --base) [ $# -ge 2 ] || die "usage: hyprswap init [--base <name>]"; b=$2; shift 2 ;; *) die "unknown option $1" ;; esac
  done
  for c in tar sha256sum flock find; do command -v "$c" >/dev/null || die "hyprswap needs $c"; done
  for c in "${HYPRSWAP_OWN[@]}"; do
    overlaps "$(realpath -m -- "$CONFD")" "$(realpath -m -- "$c")" && die "$CONFD leads into $c; not writing the config there"
  done
  lock
  recover || die "an earlier switch couldn't be undone (hyprswap repair)"
  [ -z "$(applied)" ] || die "you are on $(current): hyprswap init records your own setup, so switch back first (hyprswap switch $BASE)"
  if [ -n "$b" ] || [ ! -f "$CONFD/config" ]; then
    b=${b:-$BASE}
    pname_ok "$b" || die "'$b' is not a profile name"
    if [ -f "$PROFILES/$b" ] && [ -n "$(entries "$PROFILES/$b")" ]; then die "$b owns paths, so it can't be the base (your own setup)"; fi
    mkdir -p "$CONFD" || die "can't create $CONFD"
    put "$CONFD/config" "$(printf '# hyprswap settings (written by hyprswap init)\n# base: the name of your own setup, what switching back and recovery return to\nbase=%s' "$b")" \
      || die "can't write $CONFD/config"
    BASE=$b
    echo "config: $(tl "$CONFD/config") (base=$b)"
  fi
  mkdir -p "$S/stash" "$S/backups" && chmod 700 "$S/backups" || die "can't create the state folders in $S"
  mapfile -t ds < <(all_dests)
  st=$(snapshot init "${ds[@]}") || die "the first backup failed"
  echo "manifest: $(tl "$st.manifest") ($(grep -vc '^#' "$st.manifest") lines)"
  echo "backup:   $(tl "$st.tar") ($(du -k -- "$st.tar" | cut -f1) KB)"
  echo "your setup ($(title "$BASE")) is recorded; hyprswap verify compares the home with it"
}

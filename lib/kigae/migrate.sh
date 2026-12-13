# kigae modules, migrate: moving dots' state and config to kigae's (once)

# --- moving dots' state and config (once) -----------------------------------------------------------------------
# dots kept its state in ~/.local/state/yomichi/dots. The only paths inside it that it wrote down are the stashed
# originals in its records (the third field of a "stash" line in applied-*.tsv and forgotten/*.tsv); manifests name
# home paths, backups/latest a file name. The move, under dots' lock: rewritten copies of those records are written
# next to them (*.kigae-mig) with a marker and synced, the folder is renamed (one rename), a link is left at the old
# path, then the copies replace the records. A failure before the link puts everything back as it was; from the link
# on, every record resolves (through the link while it isn't rewritten yet), and the marker makes the next run finish.

mig_clean() { rm -f -- "$1"/applied-*.tsv.kigae-mig "$1"/forgotten/*.tsv.kigae-mig "$1/$MIG_MARK"; }   # mig_clean <dir>
mig_lines() { awk 'END { print NR }' "$1"; }         # records, counting a last line without its newline
mig_prepare() {  # the rewritten copies of dots' records that change (in its folder still); 1 when one can't be written
  local f phys
  MIG_COPIES=()
  phys=$(cd "$OLD_S" && pwd -P) || return 1
  for f in "$OLD_S"/applied-*.tsv "$OLD_S"/forgotten/*.tsv; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    KIGAE_MIG_A=$OLD_S/ KIGAE_MIG_B=$phys/ KIGAE_MIG_N=$S/ awk -F'\t' -v OFS='\t' '
      $2 == "stash" { a = ENVIRON["KIGAE_MIG_A"]; b = ENVIRON["KIGAE_MIG_B"]; n = ENVIRON["KIGAE_MIG_N"]
                      if (index($3, a) == 1) $3 = n substr($3, length(a) + 1)
                      else if (index($3, b) == 1) $3 = n substr($3, length(b) + 1) }
      { print }' "$f" > "$f.kigae-mig" || return 1
    if cmp -s -- "$f" "$f.kigae-mig"; then rm -f -- "$f.kigae-mig" || return 1
    else chmod --reference="$f" -- "$f.kigae-mig" && MIG_COPIES+=("$f.kigae-mig") || return 1; fi
  done
}
mig_reclaim() {  # (marker in $S) old dots makes its folder again on every run (mkdir -p, unlocked). When the old path is
  # such a folder holding nothing but dots' lock, session.log and session.pid, its session.log is added to ours and
  # the folder removed (under its lock, so never under a dots run). 0 when the old path is no real folder (any more)
  local e
  [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ] || return 0
  for e in "$OLD_S"/* "$OLD_S"/.[!.]* "$OLD_S"/..?*; do
    exists "$e" || continue
    case ${e##*/} in lock|session.log|session.pid) [ -f "$e" ] && [ ! -L "$e" ] || return 1 ;; *) return 1 ;; esac
  done
  ( exec 7>>"$OLD_S/lock" && flock -n 7 || exit 1
    if [ -s "$OLD_S/session.log" ]; then cat -- "$OLD_S/session.log" >> "$S/session.log" || exit 1; fi
    rm -f -- "$OLD_S/session.log" "$OLD_S/session.pid" "$OLD_S/lock" && rmdir -- "$OLD_S" ) 2>/dev/null || return 1
  warn "removed the folder dots made again at $(tl "$OLD_S") (only its lock and session files; its log went to $(tl "$S/session.log"))"
}
mig_link() {  # the link at the old path; once more after mig_reclaim when dots made its folder again meanwhile
  exists "$OLD_S" || ln -sT -- "$S" "$OLD_S" || { mig_reclaim && ! exists "$OLD_S" && ln -sT -- "$S" "$OLD_S"; }
}
mig_finish() {  # (locked, after the rename) the link at the old path, then the rewritten records; idempotent; 1 on failure
  local t r
  mig_reclaim || return 1
  mig_link || return 1
  [ -L "$OLD_S" ] && [ "$(readlink -- "$OLD_S")" = "$S" ] || { warn "$(tl "$OLD_S") is not the link to $(tl "$S") it should be"; return 1; }
  sync -- "${OLD_S%/*}" "${S%/*}" 2>/dev/null || true   # the link, and the rename that put $S in place
  fault || return 1                                  # tests: a record that can't be rewritten
  for t in "$S"/applied-*.tsv.kigae-mig "$S"/forgotten/*.tsv.kigae-mig; do
    [ -f "$t" ] || continue
    r=${t%.kigae-mig}
    if [ -s "$t" ] && [ -f "$r" ] && [ "$(mig_lines "$t")" = "$(mig_lines "$r")" ]; then
      mv -f -- "$t" "$r" || return 1
    else                                             # damaged (a power cut before it reached the disk): keep the record
      rm -f -- "$t" || return 1
      warn "kept $(tl "$r") as dots wrote it (its rewritten copy was damaged); its stash paths resolve through $(tl "$OLD_S")"
    fi
  done
  sync -- "$S/forgotten" "$S" 2>/dev/null || true
  rm -f -- "$S/$MIG_MARK"
}
mig_move() {  # (holding dots' lock) move dots' state to $S, or die saying why not (nothing changed then)
  if exists "$S"; then
    die "both $(tl "$OLD_S") (dots' state) and $(tl "$S") exist, and no move into $(tl "$S") was under way; $(tl "$S") holds: $(ls -A -- "$S" 2>/dev/null | head -5 | paste -sd ' '). Move one aside by hand, then run kigae again"
  fi
  [ ! -e "$OLD_S/txn" ] || die "dots has an unfinished switch; run: dots repair (then kigae again)"
  [ ! -e "$OLD_S/pending" ] || die "dots has a switch pending: log out and in once, or remove $(tl "$OLD_S/pending"), then run kigae again"
  if compgen -G "$OLD_S/applied-*.tsv" >/dev/null; then
    die "dots has a profile active ($(cd "$OLD_S" && ls applied-*.tsv | sed 's/^applied-//; s/\.tsv$//' | paste -sd ' ')); switch dots back to your base first, then run kigae again"
  fi
  mkdir -p -- "${S%/*}" || die "can't create $(tl "${S%/*}")"
  [ "$(stat -c %d -- "$OLD_S")" = "$(stat -c %d -- "${S%/*}")" ] \
    || die "$(tl "$OLD_S") and $(tl "${S%/*}") are on different filesystems (a move would copy); move it by hand"
  mig_clean "$OLD_S"                                 # leftovers of an attempt that stopped before the rename
  local dirs=("$OLD_S"); [ ! -d "$OLD_S/forgotten" ] || dirs+=("$OLD_S/forgotten")
  if ! { mig_prepare && put "$OLD_S/$MIG_MARK" "$OLD_S -> $S" \
         && sync -- "${MIG_COPIES[@]}" "$OLD_S/$MIG_MARK" "${dirs[@]}" && fault; }; then   # on disk before the rename
    mig_clean "$OLD_S"; die "couldn't prepare dots' records for the move; nothing changed"
  fi
  if ! mv -T --no-copy -- "$OLD_S" "$S"; then mig_clean "$OLD_S"; die "couldn't move $(tl "$OLD_S") to $(tl "$S"); nothing changed"; fi
  if ! { fault && mig_link; }; then                  # fault: tests, a link that can't be made
    if ! exists "$OLD_S" && mv -T --no-copy -- "$S" "$OLD_S"; then
      mig_clean "$OLD_S"; die "couldn't leave a link at $(tl "$OLD_S"), so dots' state was moved back; nothing changed"
    fi
    die "moved dots' state to $(tl "$S") (its data is there now) but could neither leave a link at $(tl "$OLD_S") nor move it back; see what is at $(tl "$OLD_S"), move it aside, then run kigae again (it finishes the move)"
  fi
  mig_finish || die "moved dots' state to $(tl "$S") (a link stays at $(tl "$OLD_S"), so everything in it still resolves), but couldn't rewrite all of its records yet; run kigae again to finish"
  MIGRATED=1
  echo "kigae: moved dots' state to $(tl "$S") (a link stays at $(tl "$OLD_S"))" >&2
}
migrate_old() {  # move dots' state and config to kigae's, once. Quiet when there is nothing to do; dies when it can't
  if [ -f "$S/$MIG_MARK" ]; then                     # first: a move that didn't get to the end (killed, a record left)
    { exec 8>>"$S/lock"; } 2>/dev/null && flock -w "${KIGAE_LOCK_WAIT:-60}" 8 || die "another kigae run is still busy; try again"
    if [ -f "$S/$MIG_MARK" ]; then
      mig_finish || die "a move of dots' state into $(tl "$S") was interrupted; its data is in $(tl "$S"), but it couldn't be finished: $(tl "$OLD_S") $( { [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ] && echo "is a folder again and holds more than dots' lock and session files ($(ls -A -- "$OLD_S" | head -5 | paste -sd ' ')); move it aside by hand"; } || echo "is not the expected link (see above)"), then run kigae again (it finishes the move)"
      MIGRATED=1
      echo "kigae: finished moving dots' state to $(tl "$S") (a link stays at $(tl "$OLD_S"))" >&2
    fi
    exec 8>&-
  fi
  if [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then
    if ! { exec 8>>"$OLD_S/lock"; } 2>/dev/null; then
      if [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then die "can't open $(tl "$OLD_S/lock")"; fi   # else: another run moved it
    elif ! flock -w "${KIGAE_LOCK_WAIT:-60}" 8; then
      die "dots is still busy (its lock is held; waited ${KIGAE_LOCK_WAIT:-60} s); try again"
    elif [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then   # still there now that we hold the lock (no other run moved it)
      mig_move
    fi
    exec 8>&-                                        # kigae's own lock() takes the same file on another descriptor
  fi
  if [ -f "$OLD_CONFD/config" ] && ! exists "$CONFD/config"; then   # copied (never moved): dots still reads it
    mkdir -p -- "$CONFD" && cp -p -- "$OLD_CONFD/config" "$CONFD/config.kigae-mig" || die "couldn't copy $(tl "$OLD_CONFD/config")"
    ln -T -- "$CONFD/config.kigae-mig" "$CONFD/config" 2>/dev/null || exists "$CONFD/config" \
      || { rm -f -- "$CONFD/config.kigae-mig"; die "couldn't write $(tl "$CONFD/config")"; }
    rm -f -- "$CONFD/config.kigae-mig"
    MIGRATED=1
    echo "kigae: copied dots' config to $(tl "$CONFD/config")" >&2
  fi
  return 0
}

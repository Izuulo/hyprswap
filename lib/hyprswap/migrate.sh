# hyprswap modules, migrate: moving kigae's state and config to hyprswap's (once)

# --- moving kigae's state and config (once) ---------------------------------------------------------------------
# hyprswap was called kigae, which kept its state in ~/.local/state/kigae. The only paths inside it that it wrote down
# are the stashed originals in its records (the third field of a "stash" line in applied-*.tsv and forgotten/*.tsv);
# manifests name home paths, backups/latest a file name, txn and pending profile names. The move, under kigae's lock:
# rewritten copies of those records are written next to them (*.hyprswap-mig) with a marker and synced, the folder is
# renamed (one rename), a link is left at the old path, then the copies replace the records. A failure before the link
# puts everything back as it was; from the link on, every record resolves (through the link while it isn't rewritten
# yet), and the marker makes the next run finish. It moves with a profile active or a switch unfinished or pending
# too: this same program carries on with them, and a kigae session loop still running reaches them through the link.
# The config folder (config and profiles/) moves the same way, a link left at ~/.config/kigae.

mig_clean() { rm -f -- "$1"/applied-*.tsv.hyprswap-mig "$1"/forgotten/*.tsv.hyprswap-mig "$1/$MIG_MARK"; }   # mig_clean <dir>
mig_lines() { awk 'END { print NR }' "$1"; }         # records, counting a last line without its newline
mig_prepare() {  # the rewritten copies of kigae's records that change (in its folder still); 1 when one can't be written
  local f phys
  MIG_COPIES=()
  phys=$(cd "$OLD_S" && pwd -P) || return 1
  for f in "$OLD_S"/applied-*.tsv "$OLD_S"/forgotten/*.tsv; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    HYPRSWAP_MIG_A=$OLD_S/ HYPRSWAP_MIG_B=$phys/ HYPRSWAP_MIG_N=$S/ awk -F'\t' -v OFS='\t' '
      $2 == "stash" { a = ENVIRON["HYPRSWAP_MIG_A"]; b = ENVIRON["HYPRSWAP_MIG_B"]; n = ENVIRON["HYPRSWAP_MIG_N"]
                      if (index($3, a) == 1) $3 = n substr($3, length(a) + 1)
                      else if (index($3, b) == 1) $3 = n substr($3, length(b) + 1) }
      { print }' "$f" > "$f.hyprswap-mig" || return 1
    if cmp -s -- "$f" "$f.hyprswap-mig"; then rm -f -- "$f.hyprswap-mig" || return 1
    else chmod --reference="$f" -- "$f.hyprswap-mig" && MIG_COPIES+=("$f.hyprswap-mig") || return 1; fi
  done
}
mig_reclaim() {  # (marker in $S) an old kigae (a session loop still running, the greeter's user-session.sh) may make its
  # folder again (mkdir -p, unlocked). When the old path is such a folder holding nothing but its lock, session.log and
  # session.pid, its session.log is added to ours and
  # the folder removed (under its lock, so never under a kigae run). 0 when the old path is no real folder (any more)
  local e
  [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ] || return 0
  for e in "$OLD_S"/* "$OLD_S"/.[!.]* "$OLD_S"/..?*; do
    exists "$e" || continue
    case ${e##*/} in lock|session.log|session.pid) [ -f "$e" ] && [ ! -L "$e" ] || return 1 ;; *) return 1 ;; esac
  done
  ( exec 7>>"$OLD_S/lock" && flock -n 7 || exit 1
    if [ -s "$OLD_S/session.log" ]; then cat -- "$OLD_S/session.log" >> "$S/session.log" || exit 1; fi
    rm -f -- "$OLD_S/session.log" "$OLD_S/session.pid" "$OLD_S/lock" && rmdir -- "$OLD_S" ) 2>/dev/null || return 1
  warn "removed the folder kigae made again at $(tl "$OLD_S") (only its lock and session files; its log went to $(tl "$S/session.log"))"
}
mig_link() {  # the link at the old path; once more after mig_reclaim when kigae made its folder again meanwhile
  exists "$OLD_S" || ln -sT -- "$S" "$OLD_S" || { mig_reclaim && ! exists "$OLD_S" && ln -sT -- "$S" "$OLD_S"; }
}
mig_finish() {  # (locked, after the rename) the link at the old path, then the rewritten records; idempotent; 1 on failure
  local t r
  mig_reclaim || return 1
  mig_link || return 1
  [ -L "$OLD_S" ] && [ "$(readlink -- "$OLD_S")" = "$S" ] || { warn "$(tl "$OLD_S") is not the link to $(tl "$S") it should be"; return 1; }
  sync -- "${OLD_S%/*}" "${S%/*}" 2>/dev/null || true   # the link, and the rename that put $S in place
  fault || return 1                                  # tests: a record that can't be rewritten
  for t in "$S"/applied-*.tsv.hyprswap-mig "$S"/forgotten/*.tsv.hyprswap-mig; do
    [ -f "$t" ] || continue
    r=${t%.hyprswap-mig}
    if [ -s "$t" ] && [ -f "$r" ] && [ "$(mig_lines "$t")" = "$(mig_lines "$r")" ]; then
      mv -f -- "$t" "$r" || return 1
    else                                             # damaged (a power cut before it reached the disk): keep the record
      rm -f -- "$t" || return 1
      warn "kept $(tl "$r") as kigae wrote it (its rewritten copy was damaged); its stash paths resolve through $(tl "$OLD_S")"
    fi
  done
  sync -- "$S/forgotten" "$S" 2>/dev/null || true
  rm -f -- "$S/$MIG_MARK"
}
mig_move() {  # (holding kigae's lock) move kigae's state to $S, or die saying why not (nothing changed then)
  if exists "$S"; then
    die "both $(tl "$OLD_S") (kigae's state) and $(tl "$S") exist, and no move into $(tl "$S") was under way; $(tl "$S") holds: $(ls -A -- "$S" 2>/dev/null | head -5 | paste -sd ' '). Move one aside by hand, then run hyprswap again"
  fi
  mkdir -p -- "${S%/*}" || die "can't create $(tl "${S%/*}")"
  [ "$(stat -c %d -- "$OLD_S")" = "$(stat -c %d -- "${S%/*}")" ] \
    || die "$(tl "$OLD_S") and $(tl "${S%/*}") are on different filesystems (a move would copy); move it by hand"
  mig_clean "$OLD_S"                                 # leftovers of an attempt that stopped before the rename
  local dirs=("$OLD_S"); [ ! -d "$OLD_S/forgotten" ] || dirs+=("$OLD_S/forgotten")
  if ! { mig_prepare && put "$OLD_S/$MIG_MARK" "$OLD_S -> $S" \
         && sync -- "${MIG_COPIES[@]}" "$OLD_S/$MIG_MARK" "${dirs[@]}" && fault; }; then   # on disk before the rename
    mig_clean "$OLD_S"; die "couldn't prepare kigae's records for the move; nothing changed"
  fi
  if ! mv -T --no-copy -- "$OLD_S" "$S"; then mig_clean "$OLD_S"; die "couldn't move $(tl "$OLD_S") to $(tl "$S"); nothing changed"; fi
  if ! { fault && mig_link; }; then                  # fault: tests, a link that can't be made
    if ! exists "$OLD_S" && mv -T --no-copy -- "$S" "$OLD_S"; then
      mig_clean "$OLD_S"; die "couldn't leave a link at $(tl "$OLD_S"), so kigae's state was moved back; nothing changed"
    fi
    die "moved kigae's state to $(tl "$S") (its data is there now) but could neither leave a link at $(tl "$OLD_S") nor move it back; see what is at $(tl "$OLD_S"), move it aside, then run hyprswap again (it finishes the move)"
  fi
  mig_finish || die "moved kigae's state to $(tl "$S") (a link stays at $(tl "$OLD_S"), so everything in it still resolves), but couldn't rewrite all of its records yet; run hyprswap again to finish"
  MIGRATED=1
  echo "hyprswap: moved kigae's state to $(tl "$S") (a link stays at $(tl "$OLD_S"))" >&2
}
migrate_old() {  # move kigae's state and config to hyprswap's, once. Quiet when there is nothing to do; dies when it can't
  if [ -f "$S/$MIG_MARK" ]; then                     # first: a move that didn't get to the end (killed, a record left)
    { exec 8>>"$S/lock"; } 2>/dev/null && flock -w "${HYPRSWAP_LOCK_WAIT:-60}" 8 || die "another hyprswap run is still busy; try again"
    if [ -f "$S/$MIG_MARK" ]; then
      mig_finish || die "a move of kigae's state into $(tl "$S") was interrupted; its data is in $(tl "$S"), but it couldn't be finished: $(tl "$OLD_S") $( { [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ] && echo "is a folder again and holds more than kigae's lock and session files ($(ls -A -- "$OLD_S" | head -5 | paste -sd ' ')); move it aside by hand"; } || echo "is not the expected link (see above)"), then run hyprswap again (it finishes the move)"
      MIGRATED=1
      echo "hyprswap: finished moving kigae's state to $(tl "$S") (a link stays at $(tl "$OLD_S"))" >&2
    fi
    exec 8>&-
  fi
  if [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then
    if ! { exec 8>>"$OLD_S/lock"; } 2>/dev/null; then
      if [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then die "can't open $(tl "$OLD_S/lock")"; fi   # else: another run moved it
    elif ! flock -w "${HYPRSWAP_LOCK_WAIT:-60}" 8; then
      die "kigae is still busy (its lock is held; waited ${HYPRSWAP_LOCK_WAIT:-60} s); try again"
    elif [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then   # still there now that we hold the lock (no other run moved it)
      mig_move
    fi
    exec 8>&-                                        # hyprswap's own lock() takes the same file on another descriptor
  fi
  if [ -d "$OLD_CONFD" ] && [ ! -L "$OLD_CONFD" ]; then   # config and profiles/ (links to the profiles' files)
    if exists "$CONFD"; then
      warn "both $(tl "$OLD_CONFD") (kigae's config) and $(tl "$CONFD") exist; using $(tl "$CONFD"). Move $(tl "$OLD_CONFD") aside once you have taken what you need from it"
    else
      mkdir -p -- "${CONFD%/*}" || die "can't create $(tl "${CONFD%/*}")"
      mv -T --no-copy -- "$OLD_CONFD" "$CONFD" || die "couldn't move $(tl "$OLD_CONFD") to $(tl "$CONFD"); nothing changed"
      if ! ln -sT -- "$CONFD" "$OLD_CONFD"; then
        exists "$OLD_CONFD" || ! mv -T --no-copy -- "$CONFD" "$OLD_CONFD" \
          || die "couldn't leave a link at $(tl "$OLD_CONFD"), so kigae's config was moved back; nothing changed"
        die "moved kigae's config to $(tl "$CONFD") but couldn't leave a link at $(tl "$OLD_CONFD"); hyprswap uses the new one"
      fi
      MIGRATED=1
      echo "hyprswap: moved kigae's config to $(tl "$CONFD") (a link stays at $(tl "$OLD_CONFD"))" >&2
    fi
  fi
  return 0
}

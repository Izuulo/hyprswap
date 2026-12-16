# hyprswap modules, txn: the state, the lock, faults, and carrying out the plan (activate, deactivate, recover, apply)

# --- state ------------------------------------------------------------------------------------------------------

applied() { local f; for f in "$S"/applied-*.tsv; do [ -e "$f" ] || continue; f=${f##*/applied-}; echo "${f%.tsv}"; done; }
current() { local a; a=$(applied | head -1); echo "${a:-$BASE}"; }   # the profile whose record exists, else the base
unfinished() { [ -e "$S/txn" ] || [ "$(applied | wc -l)" -gt 1 ]; }

lock() {  # one hyprswap run at a time changes anything (a double key press, the overlay's watchdog, the session loop)
  [ -z "$LOCKED" ] || return 0
  mkdir -p "$S" && exec 9>>"$S/lock" || die "can't open $S/lock"
  flock -w "${HYPRSWAP_LOCK_WAIT:-60}" 9 || die "another hyprswap run is still busy (waited ${HYPRSWAP_LOCK_WAIT:-60} s)"
  LOCKED=1
  # put()'s temp files that a kill mid-write left behind (harmless, as only txn and pending themselves count; holding
  # the lock, no put of them is running now)
  local t; for t in "$S"/txn.?????? "$S"/pending.??????; do if [ -f "$t" ] && [ ! -L "$t" ]; then rm -f -- "$t"; fi; done
}
unlock() { exec 9>&-; LOCKED=""; }

on_signal() {  # SIGINT/TERM/HUP while switching: put everything back before going
  trap - INT TERM HUP
  if [ -n "$LOCKED" ] && unfinished; then warn "interrupted; putting things back"; recover || true; fi
  exit 143
}

fault() {  # a numbered step where tests inject trouble: HYPRSWAP_FAULT=fail@N | kill@N | term@N | slow
  [ -n "${HYPRSWAP_FAULT:-}" ] || return 0
  FAULT_N=$((FAULT_N + 1))
  case ,$HYPRSWAP_FAULT, in *,slow,*) sleep 0.05 ;; esac
  case ,$HYPRSWAP_FAULT, in
    *,fail@$FAULT_N,*) warn "injected failure at step $FAULT_N"; return 1 ;;
    *,kill@$FAULT_N,*) kill -KILL $$ ;;
    *,term@$FAULT_N,*) kill -TERM $$ ;;
  esac
  return 0
}

# --- carrying out the plan --------------------------------------------------------------------------------------
relink() {  # relink <target> <path>: point <path> at <target> in one rename (never a moment without it)
  local t
  if [ -e "$2" ] && [ ! -L "$2" ]; then warn "$2 is a real file or folder; not replacing it"; return 1; fi
  t=$(mktemp -u "$2.hyprswap-tmp.XXXXXX")
  ln -sT -- "$1" "$t" || return 1
  mv -fT -- "$t" "$2" || { rm -f -- "$t"; return 1; }
}
clean_tmp() {  # clean_tmp <abs>: remove temporary links a killed run left next to <abs> (only links, never data)
  local t; for t in "$1".hyprswap-tmp.?????? "$1".dots-tmp.?????? "$1".dots-new; do [ -L "$t" ] && rm -f -- "$t"; done; return 0
}
wal() {  # wal <record> <dest> <kind> <orig> <src>: append a step, on disk before the step is made
  printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" >> "$1" || return 1
  sync -d -- "$1" 2>/dev/null || true
}

activate() {  # activate <profile>: carry out plan_enter's lines, each recorded before it is made
  local p=$1 rec pl stash line op a b c d abs orig
  rec=$S/applied-$p.tsv
  [ ! -e "$rec" ] || { warn "$rec already exists"; return 1; }
  pl=$(VIEW=(); plan_enter "$p") || true
  line=$(grep -m1 '^refuse' <<<"$pl" || true)
  [ -z "$line" ] || { warn "${line#refuse$'\t'}"; return 1; }    # refused: nothing is touched
  mkdir -p "$S/stash" && stash=$(mktemp -d "$S/stash/$(date +%Y%m%d-%H%M%S)-$p.XXXXXX") || return 1
  : > "$rec" || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    IFS=$'\t' read -r op a b c d <<<"$line"
    case $op in
      refuse) warn "$a"; return 1 ;;
      mkdir)                                      # new parent folders are recorded too, so going back removes them
        target "$a" >/dev/null || return 1
        ! exists "$H/$a" || { warn "~/$a appeared after the plan was made"; return 1; }
        wal "$rec" "$a" mkdir - - || return 1
        mkdir -- "$H/$a" || return 1
        fault || return 1 ;;
      stash)
        abs=$(target "$a") || return 1
        clean_tmp "$abs"
        [ -e "$abs" ] && [ ! -L "$abs" ] || { warn "$abs changed after the plan was made"; return 1; }
        orig=$stash/$a
        wal "$rec" "$a" stash "$orig" "$b" || return 1
        fault || return 1
        mkdir -p -- "${orig%/*}" && mv -T -- "$abs" "$orig" || return 1
        fault || return 1 ;;
      link)
        abs=$(target "$a") || return 1
        clean_tmp "$abs"
        case $b in
          link)   [ -L "$abs" ] && [ "$(readlink -- "$abs")" = "$c" ] || { warn "$abs changed after the plan was made"; return 1; }
                  wal "$rec" "$a" link "$c" "$d" || return 1
                  fault || return 1 ;;
          absent) ! exists "$abs" || { warn "$abs appeared after the plan was made"; return 1; }
                  wal "$rec" "$a" absent - "$d" || return 1
                  fault || return 1 ;;
          stash)  ! exists "$abs" || { warn "$abs came back after it was put aside"; return 1; } ;;  # recorded by its stash line
          *)      warn "unknown kind '$b' in the plan"; return 1 ;;
        esac
        relink "$d" "$abs" || return 1
        fault || return 1 ;;
      *) warn "unknown plan line '$op'"; return 1 ;;
    esac
    trace "$line"
  done <<<"$pl"
}

restore_entry() {  # restore_entry <dest> <kind> <orig> <src>: 0 restored (or nothing to do), 2 kept a change made since, 1 failed
  local dest=$1 kind=$2 orig=$3 src=$4 abs aside            # OUTCOME: what it did, in plan_leave's words
  OUTCOME=fail
  abs=$(target "$dest") || return 1
  clean_tmp "$abs"
  if [ "$kind" = mkdir ]; then
    OUTCOME=none
    [ -d "$abs" ] && [ ! -L "$abs" ] || return 0
    [ -z "$(ls -A -- "$abs")" ] || return 0                    # something new is inside: keep the folder
    OUTCOME=rmdir
    rmdir -- "$abs" || return 1
    fault || return 1
    return 0
  fi
  if [ -L "$abs" ] && [ "$(readlink -- "$abs")" = "$src" ]; then   # still the profile's link: put the original back
    case $kind in
      link)   OUTCOME=relink; relink "$orig" "$abs" || return 1 ;;
      absent) OUTCOME=remove; rm -f -- "$abs" || return 1 ;;
      stash)
        exists "$orig" || { OUTCOME=fail; warn "$abs: its original ($orig) is gone from the stash; leaving the link"; return 1; }
        OUTCOME=unstash
        aside=$(mktemp -u "$abs.hyprswap-tmp.XXXXXX")
        mv -T -- "$abs" "$aside" || return 1
        fault || return 1
        mv -T -- "$orig" "$abs" || { mv -T -- "$aside" "$abs"; return 1; }
        rm -f -- "$aside" ;;
      *) warn "unknown record '$kind' for $dest"; return 1 ;;
    esac
    fault || return 1
    return 0
  fi
  # Not the profile's link: the step was never made (an interrupted run), or the path was changed since.
  case $kind in
    link)   if [ -L "$abs" ] && [ "$(readlink -- "$abs")" = "$orig" ]; then OUTCOME=none; return 0; fi
            if ! exists "$abs"; then OUTCOME=relink; relink "$orig" "$abs" || return 1; return 0; fi ;;
    absent) exists "$abs" || { OUTCOME=none; return 0; } ;;
    stash)  exists "$orig" || { OUTCOME=none; return 0; }                                        # never moved away
            if ! exists "$abs"; then OUTCOME=unstash; mv -T -- "$orig" "$abs" || return 1; return 0; fi   # moved away, link never made
            OUTCOME=keep
            warn "$abs was changed while the profile was active; left as it is. Its original is in $orig"
            return 2 ;;
  esac
  OUTCOME=keep
  warn "$abs was changed while the profile was active; left as it is"
  return 2
}

deactivate() {  # deactivate <profile>: carry out plan_leave's lines. 0 done, 1 some paths are still recorded
  local p=$1 rec=$S/applied-$1.tsv pl line op dest kind orig src rc t left=()
  [ -f "$rec" ] || return 0
  pl=$(VIEW=(); CLEANED=(); plan_leave "$p")
  while IFS= read -r line; do
    IFS=$'\t' read -r op dest kind orig src _ <<<"$line"
    [ "$op" = restore ] || continue
    rc=0; restore_entry "$dest" "$kind" "$orig" "$src" || rc=$?
    [ "$kind" != stash ] || [ "$rc" = 1 ] || prune_stash "$orig"
    trace "$(printf 'restore\t%s\t%s\t%s\t%s\t%s' "$dest" "$kind" "$orig" "$src" "$OUTCOME")"
    case $rc in
      0) ;;
      2) DRIFT=1; log "kept ~/$dest as changed while $p was active (original: $orig)" ;;
      *) left+=("$(printf '%s\t%s\t%s\t%s' "$dest" "$kind" "$orig" "$src")") ;;
    esac
  done <<<"$pl"
  if [ ${#left[@]} -gt 0 ]; then
    t=$(mktemp "$rec.XXXXXX") && printf '%s\n' "${left[@]}" | tac > "$t" && mv -f -- "$t" "$rec"
    warn "couldn't restore ${#left[@]} path(s) of $p; they stay recorded in $rec. Fix the cause, then run: hyprswap repair"
    return 1
  fi
  rm -f -- "$rec"
  prune_stash
}

prune_stash() {  # prune_stash [<orig>]: remove the empty folders hyprswap made in the stash (the ones on the way to
  # <orig>, and empty stash folders of past switches). Never a folder inside a stashed original: empty folders are data.
  local d
  if [ -n "${1:-}" ]; then
    d=${1%/*}
    while [[ $d == "$S/stash/"?* ]]; do rmdir -- "$d" 2>/dev/null || break; d=${d%/*}; done
  fi
  find "$S/stash" -mindepth 1 -maxdepth 1 -type d -empty -delete 2>/dev/null || true
}

recover() {  # (locked) undo whatever an interrupted or failed run left: back to the base, the known-good state
  local p rc=0
  unfinished || return 0
  log "recovering an unfinished switch ($(cat "$S/txn" 2>/dev/null || echo 'several records'))"
  for p in $(applied); do deactivate "$p" || rc=1; stop_apps "$p"; done
  prune_stash
  [ $rc -eq 0 ] || return 1
  rm -f -- "$S/txn"
  log "recovered: back on $BASE"
}

ancestors() {  # this process and its parents: stop= patterns never end the hyprswap run itself or what started it
  local p=$$
  while [ -n "$p" ] && [ "$p" -gt 1 ]; do echo "$p"; p=$(awk '/^PPid:/ { print $2 }' "/proc/$p/status" 2>/dev/null); done
}
stop_apps() {  # stop_apps <profile>: end the background apps only that profile starts (stop=<pgrep -f pattern>)
  local f pats pat pid me
  [ -n "${HYPRSWAP_NO_STOP:-}" ] && return 0
  pname_ok "$1" && f=$PROFILES/$1 && [ -f "$f" ] || return 0
  pats=$(sed -n 's/^stop=//p' "$f"); [ -n "$pats" ] || return 0
  me=" $(ancestors | tr '\n' ' ') "
  while IFS= read -r pat; do
    [ ${#pat} -ge 6 ] || continue
    for pid in $(pgrep -u "$(id -u)" -f -- "$pat" 2>/dev/null); do
      [[ $me == *" $pid "* ]] || kill -- "$pid" 2>/dev/null || true
    done
  done <<<"$pats"
}

apply() {  # apply <profile> [checked]: from the current profile to <profile>, via the base
  local to=$1 from
  lock
  recover || die "an earlier switch couldn't be undone completely (see above); fix that, then run: hyprswap repair"
  from=$(current)
  [ "$to" = "$from" ] && return 0
  [ "${2:-}" = checked ] || preflight "$to"
  if [ "$from" != "$BASE" ]; then
    put "$S/txn" "leave $from" || die "can't write $S/txn"
    sync -- "$S/txn" "$S" 2>/dev/null || true   # on disk before any record: after a power cut, recovery sees it
    deactivate "$from" || die "couldn't fully leave $from (see above). Fix the cause, then run: hyprswap repair"
    stop_apps "$from"
  fi
  if [ "$to" != "$BASE" ]; then
    if needs_first_use "$to" && ! first_use "$to"; then   # the home is on the base here, as it should be backed up
      rm -f -- "$S/txn"; die "not switched to $to: couldn't back up its paths first (see above); you are on $BASE"
    fi
    put "$S/txn" "enter $to" || die "can't write $S/txn"
    sync -- "$S/txn" "$S" 2>/dev/null || true
    if ! activate "$to"; then
      warn "switching to $to failed; putting everything back"
      recover || die "couldn't put everything back (see above); fix the cause, then run: hyprswap repair"
      die "not switched to $to; you are on $BASE"
    fi
  fi
  rm -f -- "$S/txn"
  log "switched $from -> $to"
  put "$S/just-switched" "$to"; put "$S/switched-at" "$(date +%s)"
}

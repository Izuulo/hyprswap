# hyprswap modules, plan: the only place that decides the steps of a switch, and how they are shown

# --- the plan: the only place that decides the steps of a switch ------------------------------------------------
# A plan is tab-separated lines:
#   restore <dest> <kind> <orig> <src> <outcome>   undo one record line; outcome = what it will do:
#                                                   relink | remove | unstash | rmdir | keep | none | fail
#   mkdir <dir>   stash <dest> <src>   link <dest> <kind> <orig> <src>   enter a profile, in this order
#   recover | leave <p> | stop <p> <patterns> | backup <p> <n> | enter <p> | checks <n> | same <p> | refuse <why>
#                                                   headings and notes, for people
# The planners read the disk as it will be after the lines before them (VIEW), so the dry run of a switch from one
# profile to another also gets the second half right. activate/deactivate carry out nothing but these lines and,
# with HYPRSWAP_TRACE=<file>, log each one they carried out in the same format (the tests compare the two).
disk_st() {  # disk_st <abs>: absent | dir | file | link<TAB><target>
  if [ -L "$1" ]; then printf 'link\t%s\n' "$(readlink -- "$1")"
  elif [ -d "$1" ]; then echo dir
  elif [ -e "$1" ]; then echo file
  else echo absent; fi
}
vst() {  # vst <rel>: what will be at ~/<rel> once the plan lines so far have run (VIEW: rel -> absent|dir|link..|real<TAB><abs>)
  local r=$1 a v
  if [ -n "${VIEW[$r]+x}" ]; then
    v=${VIEW[$r]}
    case $v in real$'\t'*) disk_st "${v#real$'\t'}" ;; *) echo "$v" ;; esac
    return
  fi
  a=$r
  while [[ $a == */* ]]; do
    a=${a%/*}
    [ -n "${VIEW[$a]+x}" ] || continue
    v=${VIEW[$a]}
    case $v in
      real$'\t'*) disk_st "${v#real$'\t'}/${r#"$a"/}" ;;
      link$'\t'*) echo via-link ;;
      dir) disk_st "$H/$r" ;;
      *) echo absent ;;
    esac
    return
  done
  disk_st "$H/$r"
}
way_ok() {  # way_ok <rel>: no folder on the way to ~/<rel> is (or will be) a symlink or a file
  local a=$1
  while [[ $a == */* ]]; do a=${a%/*}; case $(vst "$a") in link*|file|via-link) return 1 ;; esac; done
}

view_empty() {  # view_empty <rel>: the folder will be empty (leftover temp links next to restored paths don't count)
  local d=$1 e k
  while IFS= read -r e; do
    if [ -L "$H/$d/$e" ] && [[ $e == *.hyprswap-tmp.?????? || $e == *.dots-tmp.?????? || $e == *.dots-new ]]; then
      k=${e%.hyprswap-tmp.*}; k=${k%.dots-*}
      [ -n "${CLEANED[$d/$k]+x}" ] && continue
    fi
    [ "$(vst "$d/$e")" = absent ] || return 1
  done < <(ls -A -- "$H/$d" 2>/dev/null)
  for k in "${!VIEW[@]}"; do [[ $k == "$d"/* ]] && [ "${VIEW[$k]}" != absent ] && return 1; done
  return 0
}

plan_leave() {  # plan_leave <profile>: undo its record, last line first (what restore_entry will do with each)
  local rec=$S/applied-$1.tsv dest kind orig src cur out
  [ -f "$rec" ] || return 0
  while IFS=$'\t' read -r dest kind orig src; do
    [ -n "$dest" ] || continue
    out=fail
    if way_ok "$dest"; then
      CLEANED[$dest]=1
      cur=$(vst "$dest")
      if [ "$kind" = mkdir ]; then
        out=none
        if [ "$cur" = dir ] && view_empty "$dest"; then out=rmdir; VIEW[$dest]=absent; fi
      elif [ "$cur" = "link"$'\t'"$src" ]; then             # still the profile's link: the original goes back
        case $kind in
          link)   out=relink; VIEW[$dest]=link$'\t'$orig ;;
          absent) out=remove; VIEW[$dest]=absent ;;
          stash)  if exists "$orig"; then out=unstash; VIEW[$dest]=real$'\t'$orig; fi ;;
        esac
      else                                                  # the step never happened, or the path was changed since
        case $kind in
          link)   if [ "$cur" = "link"$'\t'"$orig" ]; then out=none
                  elif [ "$cur" = absent ]; then out=relink; VIEW[$dest]=link$'\t'$orig
                  else out=keep; fi ;;
          absent) if [ "$cur" = absent ]; then out=none; else out=keep; fi ;;
          stash)  if ! exists "$orig"; then out=none
                  elif [ "$cur" = absent ]; then out=unstash; VIEW[$dest]=real$'\t'$orig
                  else out=keep; fi ;;
          *)      out=keep ;;
        esac
      fi
    fi
    printf 'restore\t%s\t%s\t%s\t%s\t%s\n' "$dest" "$kind" "$orig" "$src" "$out"
  done < <(tac -- "$rec")
}

plan_enter() {  # plan_enter <profile>: link its paths (~/.config/hypr last); a refuse line and 1 when it can't
  local f dest src a rest v kind orig
  f=$(pfile "$1") || return 1
  while IFS=$'\t' read -r dest src; do
    a="" rest=$dest
    while [[ $rest == */* ]]; do
      a=${a:+$a/}${rest%%/*}; rest=${rest#*/}
      v=$(vst "$a")
      case $v in
        dir) ;;
        absent) printf 'mkdir\t%s\n' "$a"; VIEW[$a]=dir ;;
        link*|via-link) printf 'refuse\t%s\n' "~/$a is a symlink; not writing through it"; return 1 ;;
        *) printf 'refuse\t%s\n' "~/$a is not a folder"; return 1 ;;
      esac
    done
    v=$(vst "$dest")
    case $v in
      "link"$'\t'"$src") printf 'refuse\t%s\n' "~/$dest already points at $src without a record; not recording it as the original"; return 1 ;;
      link$'\t'*) kind=link orig=${v#link$'\t'}
        [[ $orig != *$'\t'* && $orig != *$'\n'* ]] || { printf 'refuse\t%s\n' "~/$dest's link target has a tab or newline; can't record it"; return 1; } ;;
      absent) kind=absent orig=- ;;
      dir|file) kind=stash orig=-; printf 'stash\t%s\t%s\n' "$dest" "$src" ;;
      *) printf 'refuse\t%s\n' "~/$dest: a folder on the way will be a link"; return 1 ;;
    esac
    printf 'link\t%s\t%s\t%s\t%s\n' "$dest" "$kind" "$orig" "$src"
    VIEW[$dest]=link$'\t'$src
  done < <(entries "$f" | hypr_last)
}

stop_line() { local pats; [ -f "$PROFILES/$1" ] || return 0; pats=$(sed -n 's/^stop=//p' "$PROFILES/$1" | paste -sd ',' | sed 's/,/, /g'); [ -z "$pats" ] || printf 'stop\t%s\t%s\n' "$1" "$pats"; }

plan_switch() {  # plan_switch <profile>: every line of a switch to <profile>, from what is on disk now
  local to=$1 from p n
  VIEW=(); CLEANED=()
  if unfinished; then
    printf 'recover\n'
    for p in $(applied); do printf 'leave\t%s\n' "$p"; plan_leave "$p"; stop_line "$p"; done
    from=$BASE
  else
    from=$(current)
    if [ "$to" = "$from" ]; then printf 'same\t%s\n' "$to"; return 0; fi
    if [ "$from" != "$BASE" ]; then printf 'leave\t%s\n' "$from"; plan_leave "$from"; stop_line "$from"; fi
  fi
  [ "$to" != "$BASE" ] || return 0
  needs_first_use "$to" && printf 'backup\t%s\t%s\n' "$to" "$(entries "$(pfile "$to")" | wc -l)"
  printf 'enter\t%s\n' "$to"
  plan_enter "$to" || return 1
  n=$(grep -c '^check=' "$(pfile "$to")" || true)
  [ "${n:-0}" -eq 0 ] || printf 'checks\t%s\n' "$n"
}

describe() {  # describe <abs>: "real folder, 42 files, 180 KB" / "real file, 4 KB"
  local n
  if [ -d "$1" ] && [ ! -L "$1" ]; then
    n=$(find "$1" -type f 2>/dev/null | wc -l)
    printf 'real folder, %s file%s, %s KB' "$n" "$([ "$n" = 1 ] || echo s)" "$(du -sk -- "$1" 2>/dev/null | cut -f1)"
  else printf 'real file, %s KB' "$(du -sk -- "$1" 2>/dev/null | cut -f1)"; fi
}

render_plan() {  # plan lines (stdin) in plain words
  local line op a b c d e now
  declare -A unst=()
  while IFS= read -r line; do
    IFS=$'\t' read -r op a b c d e <<<"$line"
    case $op in
      recover) echo "An earlier switch didn't finish; it is undone first (back to $(title "$BASE")):" ;;
      leave)   echo "Put back what $(title "$a") changed:" ;;
      restore) case $e in
          relink)  echo "  will put back ~/$a → $(tl "$c") (link)" ;;
          remove)  echo "  will remove ~/$a (nothing was there before)" ;;
          unstash) echo "  will put back ~/$a from the stash ($(describe "$c"))"; unst[$a]=$c ;;
          rmdir)   echo "  will remove the empty folder ~/$a/" ;;
          keep)    if [ "$b" = stash ]; then echo "  will keep ~/$a as it is now (changed since; its original stays in $(tl "$c"))"
                   else echo "  will keep ~/$a as it is now (changed since it was linked)"; fi ;;
          fail)    echo "  can't put back ~/$a (a folder on the way changed, or its original is gone from the stash)" ;;
        esac ;;
      stop)    echo "  will stop: $b" ;;
      backup)  echo "Back up first (the first switch to $(title "$a")): its $b path(s) → $(tl "$S/backups")/" ;;
      enter)   echo "Link $(title "$a"):" ;;
      mkdir)   echo "  will create ~/$a/" ;;
      stash)   echo "  will put aside ~/$a ($(describe "${unst[$a]:-$H/$a}")) → stash" ;;
      link)    case $b in link) now="now: link to $(tl "$c")" ;; absent) now="now: nothing there" ;; *) now="now: the real one, put aside above" ;; esac
               echo "  will link ~/$a → $(tl "$d") ($now)" ;;
      checks)  echo "will run checks: $a" ;;
      same)    echo "already on $(title "$a"); nothing to do" ;;
      refuse)  echo "won't switch: $a" ;;
    esac
  done
}

show_plan() {  # show_plan <profile> <raw> [checked]: print the plan; 1 when the switch would be refused
  local to=$1 raw=$2 err pl rc=0
  if [ "$to" = "$(current)" ] && ! unfinished; then pl=$(printf 'same\t%s' "$to")
  elif [ "${3:-}" != checked ] && ! err=$(DRY=1 preflight "$to" 2>&1); then
    pl=$(printf 'refuse\t%s' "$(tail -1 <<<"$err" | sed 's/^hyprswap: //')"); rc=1
  else
    pl=$(plan_switch "$to") || rc=1
    grep -q $'\tfail$' <<<"$pl" && rc=1
  fi
  if [ -n "$raw" ]; then printf '%s\n' "$pl"; else render_plan <<<"$pl"; fi
  return $rc
}

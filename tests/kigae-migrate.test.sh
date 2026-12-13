#!/usr/bin/env bash
# Moving dots' state (~/.local/state/yomichi/dots) and config (~/.config/dots) to kigae's, once. Sandboxed.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
kigae() { "$K/bin/kigae" "$@"; }
export KIGAE_NO_SPLASH=1 KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_YES=1 KIGAE_LOCK_WAIT=2
REC=forgotten/20261212-221605-applied-caelestia.tsv
STASHED=stash/20261209-171606-caelestia.abc/.config/starship.toml

old() {  # a home with dots' old state and config
  rm -rf "$T/home"; export HOME=$T/home
  O=${XDG_STATE_HOME:-$HOME/.local/state}/yomichi/dots; N=${XDG_STATE_HOME:-$HOME/.local/state}/kigae
  C=${XDG_CONFIG_HOME:-$HOME/.config}
  mkdir -p "$HOME" "$O/stash/20261209-171606-caelestia.abc/.config" "$O/forgotten" "$O/backups" "$C/dots" "$C/kigae/profiles"
  echo starship > "$O/$STASHED"
  # a stashed original that happens to be a .tsv holding the old path: user data, never rewritten
  printf 'x\tstash\t%s\ty\n' "$O/$STASHED" > "$O/stash/20261209-171606-caelestia.abc/.config/mine.tsv"
  printf '.config/starship.toml\tstash\t%s\t/x/src\n.config/hypr\tlink\t/x/old\t/x/src2\n.config/z\tlink\t%s\t/x/src3\n' \
    "$O/$STASHED" "$O/$STASHED" > "$O/$REC"
  printf '#root\t.config/hypr\n' > "$O/backups/20261209-171606-first-caelestia.manifest"
  echo log > "$O/history.log"; echo caelestia > "$O/current"; : > "$O/lock"; echo 123 > "$O/session.pid"
  printf 'base=tsukiyo\n' > "$C/dots/config"
}
real_old() { [ -d "$O" ] && [ ! -L "$O" ]; }
migrated() { [ -d "$N" ] && [ ! -L "$N" ] && [ -L "$O" ] && [ "$(readlink -f "$O")" = "$N" ]; }
rewritten() { [ "$(head -1 "$N/$REC" | cut -f3)" = "$N/$STASHED" ]; }
no_temps() { [ -z "$(find "$T/home" -name '*.kigae-mig' -o -name migrating-from-dots)" ]; }

old
check '[ "$(kigae help | head -1)" != "" ] && real_old && [ ! -e "$N" ]' "kigae help works and migrates nothing"
check 'kigae migrate >/dev/null 2>&1' "migrate succeeds"
check 'migrated' "state moved, old path is a link to it"
check 'rewritten' "stash paths in records rewritten"
check '[ "$(sed -n 2p "$N/$REC" | cut -f3)" = /x/old ]' "other paths in records untouched"
check '[ "$(sed -n 3p "$N/$REC" | cut -f3)" = "$O/$STASHED" ]' "only stash lines are rewritten"
check '[ -f "$(head -1 "$N/$REC" | cut -f3)" ]' "the rewritten stash path exists"
check '[ "$(cut -f3 "$N/stash/20261209-171606-caelestia.abc/.config/mine.tsv")" = "$O/$STASHED" ]' "a .tsv inside the stash (user data) untouched"
check '[ "$(cat "$N/backups/20261209-171606-first-caelestia.manifest")" = "$(printf "#root\t.config/hypr")" ]' "backups untouched"
check '[ "$(cat "$N/history.log" "$N/current" "$N/session.pid")" = "$(printf "log\ncaelestia\n123")" ]' "logs and the rest moved as they were"
check 'no_temps' "no temporary files or marker left"
check '[ "$(sed -n "s/^base=//p" "$HOME/.config/kigae/config")" = tsukiyo ]' "config copied"
check '[ -f "$HOME/.config/dots/config" ]' "old config left in place"
check '[ "$(kigae status --base)" = tsukiyo ]' "kigae reads the migrated config"
check 'kigae migrate >/dev/null 2>&1' "running it again is a no-op"
check 'migrated && [ "$(kigae migrate 2>&1)" = "kigae: nothing to migrate" ]' "still migrated after the second run, and says so"

old; out=$(kigae status --name 2>"$T/err")
check '[ "$out" = tsukiyo ] && grep -q "moved dots" "$T/err" && migrated' "auto-migration: message on stderr, stdout stays clean"

old; printf '.config/x\tlink\t-\t/x\n' > "$O/applied-yomichi.tsv"
kigae migrate >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && grep -q "profile active (yomichi)" "$T/err"' "refused while a profile is active"
kigae status >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$N" ] && [ ! -e "$HOME/.config/kigae/config" ]' "other commands stop with the same refusal"
old; echo "enter x" > "$O/txn"
kigae migrate >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && grep -q "unfinished switch" "$T/err"' "refused while a switch is unfinished"
old; mkdir -p "$N"
kigae migrate >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ -d "$N" ] && [ -z "$(ls -A "$N")" ] && grep -q "both" "$T/err"' "refused when both old and new state exist"
old; (flock 9; sleep 4) 9>>"$O/lock" & sleep 0.5
kigae migrate >/dev/null 2>"$T/err"; rc=$?; wait
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && grep -q "busy" "$T/err"' "refused while dots holds its lock"

# fail closed: a failure at each step leaves either the old state as it was, or a moved state that still works
old; KIGAE_FAULT=fail@1 kigae migrate >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && no_temps && [ "$(head -1 "$O/$REC" | cut -f3)" = "$O/$STASHED" ]' "failure before the move: nothing changed"
old; KIGAE_FAULT=fail@2 kigae migrate >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && no_temps && [ "$(head -1 "$O/$REC" | cut -f3)" = "$O/$STASHED" ] && grep -q "moved back" "$T/err"' "no link after the move: moved back, nothing changed"
old; KIGAE_FAULT=fail@3 kigae migrate >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && migrated && [ -f "$(head -1 "$N/$REC" | cut -f3)" ]' "a record not rewritten yet: moved and linked, its stash path still resolves"
check 'kigae migrate >/dev/null 2>&1 && migrated && rewritten && no_temps' "the next run finishes the rewrite"
old; KIGAE_FAULT=kill@2 kigae migrate >/dev/null 2>&1
check '[ ! -e "$O" ] && [ -f "$N/migrating-from-dots" ] && [ "$(head -1 "$N/$REC" | cut -f3)" = "$O/$STASHED" ]' "killed right after the move: moved, no link yet, marker left"
check 'kigae status --name >/dev/null 2>&1 && migrated && rewritten && no_temps' "killed right after the move: the next run finishes it"

# review fixes: durability, a folder old dots made again, a pending dots switch, no copying rename
mkdir -p "$T/stubs"; RSYNC=$(command -v sync); RMV=$(command -v mv); RLN=$(command -v ln)
printf '#!/bin/sh\nreal=0; [ -d "$O" ] && [ ! -L "$O" ] && real=1\necho "sync real=$real $*" >> "$T/calls"\nexec %s "$@"\n' "$RSYNC" > "$T/stubs/sync"
printf '#!/bin/sh\necho "mv $*" >> "$T/calls"\nexec %s "$@"\n' "$RMV" > "$T/stubs/mv"
printf '#!/bin/sh\nif [ "$1" = -sT ] && [ ! -e "$T/ln-once" ]; then : > "$T/ln-once"; mkdir -p "$O"; : > "$O/lock"; exit 1; fi\nexec %s "$@"\n' "$RLN" > "$T/stubs/ln"
chmod +x "$T/stubs/"*; mkdir -p "$T/stubs-sm"; ln -s "$T/stubs/sync" "$T/stubs-sm/sync"; ln -s "$T/stubs/mv" "$T/stubs-sm/mv"
old; rm -f "$T/calls"; O=$O T=$T PATH="$T/stubs-sm:$PATH" kigae migrate >/dev/null 2>&1
check 'migrated && rewritten && grep -qF "sync real=1 -- $O/$REC.kigae-mig $O/migrating-from-dots $O $O/forgotten" "$T/calls"' "copies, marker and their folders synced before the rename"
check 'grep -qxF "mv -T --no-copy -- $O $N" "$T/calls"' "the folder rename never falls back to copying"
old; KIGAE_FAULT=kill@2 kigae migrate >/dev/null 2>&1; : > "$N/$REC.kigae-mig"
kigae status --name >/dev/null 2>"$T/err"
check 'migrated && no_temps && [ "$(head -1 "$N/$REC" | cut -f3)" = "$O/$STASHED" ] && [ "$(wc -l < "$N/$REC")" = 3 ] && [ -f "$(head -1 "$N/$REC" | cut -f3)" ] && grep -q damaged "$T/err"' "an empty copy (power cut) never replaces the record"
old; KIGAE_FAULT=kill@2 kigae migrate >/dev/null 2>&1; head -1 "$N/$REC.kigae-mig" > "$T/short"; mv "$T/short" "$N/$REC.kigae-mig"
kigae status --name >/dev/null 2>&1
check 'migrated && no_temps && [ "$(wc -l < "$N/$REC")" = 3 ] && [ "$(head -1 "$N/$REC" | cut -f3)" = "$O/$STASHED" ]' "a short copy never replaces the record"
old; KIGAE_FAULT=kill@2 kigae migrate >/dev/null 2>&1
mkdir -p "$O"; : > "$O/lock"; echo "dots line" > "$O/session.log"; echo 9 > "$O/session.pid"
out=$(kigae status --name 2>/dev/null)
check '[ "$out" = tsukiyo ] && migrated && rewritten && no_temps && grep -q "dots line" "$N/session.log"' "old dots made its folder again (lock and session files only): removed, its log kept, move finished"
old; KIGAE_FAULT=kill@2 kigae migrate >/dev/null 2>&1; mkdir -p "$O"; echo x > "$O/history.log"
kigae status --name >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ -f "$O/history.log" ] && [ -f "$N/migrating-from-dots" ] && grep -q "its data is in" "$T/err" && grep -q history.log "$T/err"' "old folder back with other files: refused, says where the data is, touches nothing"
rm -rf "$O"
check 'kigae migrate >/dev/null 2>&1 && migrated && rewritten && no_temps' "once it is moved aside, the next run finishes"
old; rm -f "$T/ln-once"; O=$O T=$T PATH="$T/stubs:$PATH" kigae migrate >/dev/null 2>&1
check '[ -e "$T/ln-once" ] && migrated && rewritten && no_temps' "old dots made its folder in the moment before the link: cleaned once, linked"
old; echo other > "$O/pending"
kigae migrate >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && real_old && [ ! -e "$N" ] && grep -q "switch pending" "$T/err"' "refused while dots has a switch pending"

# XDG_STATE_HOME and XDG_CONFIG_HOME: old and new both derive from them
export XDG_STATE_HOME=$T/xs XDG_CONFIG_HOME=$T/xc; rm -rf "$T/xs" "$T/xc"
old
check 'kigae migrate >/dev/null 2>&1 && migrated && [ "$N" = "$T/xs/kigae" ] && rewritten' "XDG_STATE_HOME: moved within it"
check '[ "$(kigae status --base)" = tsukiyo ] && [ -f "$T/xc/kigae/config" ] && [ ! -e "$HOME/.config/kigae/config" ]' "XDG_CONFIG_HOME: config copied within it"
unset XDG_STATE_HOME XDG_CONFIG_HOME; rm -rf "$T/xs" "$T/xc"

# the session loop: it migrates before it writes anything, or keeps its files with dots' state when that is refused
mkdir -p "$T/bin"; printf '#!/bin/sh\nexit 0\n' > "$T/bin/start-hyprland"; chmod +x "$T/bin/start-hyprland"
old; PATH="$T/bin:$PATH" KIGAE_QUICK=0 "$K/bin/kigae-session" >/dev/null 2>&1
check 'migrated && rewritten && [ "$(cat "$N/session.pid")" != 123 ] && grep -q "moved dots" "$N/session.log"' "session loop: migrates first"
check '[ "$(grep -n "moving dots" "$N/session.log" | cut -d: -f1)" -lt "$(grep -n "moved dots" "$N/session.log" | cut -d: -f1)" ]' "session loop: logs that it is migrating before it waits"
old; printf '.config/x\tlink\t-\t/x\n' > "$O/applied-yomichi.tsv"
PATH="$T/bin:$PATH" KIGAE_QUICK=0 "$K/bin/kigae-session" >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && real_old && [ ! -e "$N" ] && grep -q "profile active" "$O/session.log"' "session loop: a refused migration never creates the new state (Hyprland still starts)"

# after migrating, a switch round trip restores the home byte for byte
old; kigae migrate >/dev/null 2>&1
mkdir -p "$T/khome/fish" "$HOME/.config/fish"; echo mine > "$HOME/.config/fish/config.fish"
printf '.config/fish   $KIGAE_HOME/fish\n' > "$HOME/.config/kigae/profiles/p"
before=$(cd "$HOME" && find .config -printf '%p %y %m %l\n' | sort; cat .config/fish/config.fish)
KIGAE_HOME=$T/khome KIGAE_NO_CHECKS=1 kigae switch p --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.config/fish")" = "$T/khome/fish" ] && [ -f "$N/applied-p.tsv" ]' "switch after migrating lands in the new state"
KIGAE_HOME=$T/khome kigae switch tsukiyo --now >/dev/null 2>&1
check '[ "$(cd "$HOME" && find .config -printf "%p %y %m %l\n" | sort; cat .config/fish/config.fish)" = "$before" ]' "round trip after migrating restores the home"

echo "migrate: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]

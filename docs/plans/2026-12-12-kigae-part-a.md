# kigae part A Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the extracted `dots` code into kigae: it runs from its own checkout, finds profiles that live in
their desktops' repos, and has been moved onto Finn's machine without a lockout.

**Architecture:** A bash command (`bin/kigae`) plus a session loop (`bin/kigae-session`). The switch engine (plan,
write-ahead record, stash, lock, recovery) moves over unchanged. Profiles become links in
`~/.config/kigae/profiles/` to files in each desktop's repo. Each profile's sources are confined to its *root* (its
repo) or `$KIGAE_HOME`. After the behaviour work, the 1070-line script is split into `lib/kigae/*.sh` modules with no
behaviour change.

**Tech Stack:** bash 5, coreutils, flock, tar, jq, bubblewrap ≥ 0.9 (overlays), Hyprland 0.57 (Lua config),
Quickshell (`qs`) for the overlay.

Spec: `docs/specs/2026-12-12-kigae-design.md`. Background (not committed): `docs/private/`.

## Global Constraints

- **Every test runs sandboxed.** Nothing a test does may touch the live home, the live desktop or the live login.
  - Suites source `tests/lib/sandbox.sh`: bubblewrap, real home hidden and read-only, fresh `/tmp` and
    `/run/user`, own PID/IPC/net/UTS namespaces, desktop tools stubbed.
  - Anything that must *read* the real home (`kigae check` of a real profile, rehearsing the migration, the nested
    tier) runs under `tests/lib/overlay.sh`: bubblewrap with a throwaway overlay over `$HOME`, so every write lands
    in an invisible tmpfs and vanishes.
  - Never run `bin/kigae` or `bin/dots` against the live home outside those wrappers, except the live steps in
    Task 12, which Finn approves one by one.
- Never do a real switch or logout. Finn does those. Before he does, all of these must pass: `kigae plan <p>`,
  `kigae check <p>` and `tests/kigae-safe.sh --nested` (ending with "unchanged").
- Never test wrong passwords against real PAM. Root steps go through `pkexec`.
- Saved logins stay on KWallet's ksecretd. Never start gnome-keyring.
- The login hook always falls back to plain `start-hyprland`.
- Committed files use `$HOME` or `~`, never a literal home path, user name, email or LAN IP. The pre-commit hook
  enforces this: enable it once with `git config core.hooksPath .githooks`.
- Commits: `git commit -- <paths>` with named paths only (never `git add -A` or a bare commit). Messages look like
  `Area: what changed`. Run the suites before each commit, and push after each commit.
- Tasks 1–11 go on branch `feat/standalone` (PR into `main`). Merge only with Finn's OK.
- Another agent session may be working in `~/tsukiyo`. Changes there go in a `git worktree` on a branch. Never
  leave that checkout on another branch, and never sweep in its uncommitted files.
- Names: command `kigae`; loop `kigae-session`; state `${XDG_STATE_HOME:-~/.local/state}/kigae`; config
  `${XDG_CONFIG_HOME:-~/.config}/kigae/config`; profiles `~/.config/kigae/profiles/`; fetched sources
  `$KIGAE_HOME` (default `~/.local/share/kigae/sources`); session marker `KIGAE_SESSION`; every test/env variable
  `KIGAE_*`.

## File structure (after part A)

| File | Responsibility |
|---|---|
| `bin/kigae` | entry point: options, command table; sources `lib/kigae/*.sh` (after Task 11) |
| `bin/kigae-session` | the Hyprland loop the login screen runs |
| `lib/kigae/{common,profiles,plan,txn,backup,session}.sh` | modules (Task 11) |
| `share/kigae/switcher/shell.qml` | "Switching to …" overlay |
| `share/kigae/session/user-session.sh` | login hook with the fallback to `start-hyprland` |
| `share/kigae/session/kigae-hyprland.desktop` | session entry for display managers |
| `examples/minimal/kigae.profile` | commented example profile |
| `tests/lib/sandbox.sh` | bubblewrap sandbox for the suites (real home hidden) |
| `tests/lib/overlay.sh` | bubblewrap with a throwaway overlay over the real home |
| `tests/kigae.test.sh` | commands, loop, overlay env (was `dots.test.sh`) |
| `tests/kigae-safety.test.sh` | filesystem safety, faults, plans (was `dots-safety.test.sh`) |
| `tests/kigae-profiles.test.sh` | roots, sources, keys, add/remove/which, secrets gate |
| `tests/kigae-migrate.test.sh` | moving the old state and config |
| `tests/session.test.sh` | the login hook |
| `tests/kigae-nested.sh` | a profile's whole Hyprland, nested and inside the overlay sandbox |
| `tests/kigae-safe.sh` | everything above plus a live fingerprint; run before a real switch |
| `Makefile`, `README.md`, `LICENSE` | install, docs, MIT |

Variables inside `bin/kigae` that later tasks rely on (set in Task 2, extended in Task 3):

```
K          kigae's checkout (was Y): $(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
CONFD      ${XDG_CONFIG_HOME:-$HOME/.config}/kigae
PROFILES   ${KIGAE_PROFILES:-$CONFD/profiles}
S          ${XDG_STATE_HOME:-$HOME/.local/state}/kigae
KIGAE_HOME ${KIGAE_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/kigae/sources}   (exported; was .../kigae until the final review)
OLD_S      ${XDG_STATE_HOME:-$HOME/.local/state}/yomichi/dots   (Task 7 only)
OLD_CONFD  ${XDG_CONFIG_HOME:-$HOME/.config}/dots               (Task 7 only)
SECRETS_WANT  secrets= from $CONFD/config, empty = gate off      (Task 6)
```

---

### Task 1: Move files to the kigae layout

Only file moves and the path references that depend on them. Names inside the files stay as they are until Task 2.

**Files:**
- Move: `bin/dots` → `bin/kigae`, `bin/yomichi-session` → `bin/kigae-session`,
  `shell/switcher/shell.qml` → `share/kigae/switcher/shell.qml`, `tests/dots.test.sh` → `tests/kigae.test.sh`,
  `tests/dots-safety.test.sh` → `tests/kigae-safety.test.sh`, `tests/dots-nested.sh` → `tests/kigae-nested.sh`,
  `tests/dots-safe.sh` → `tests/kigae-safe.sh`
- Modify: the moved files, wherever they name each other

- [ ] **Step 1: Branch and enable the hook**

```bash
cd ~/Documents/projects/kigae
git switch -c feat/standalone
git config core.hooksPath .githooks
```

- [ ] **Step 2: Run the suites on the untouched code (baseline)**

Run: `tests/dots.test.sh; tests/dots-safety.test.sh`
Expected: `61 passed, 0 failed` and `128 passed, 0 failed` (the last line of each). Both re-run themselves inside
bubblewrap. If the sandbox probe aborts, stop and report.

- [ ] **Step 3: Move the files**

```bash
mkdir -p share/kigae/switcher
git mv bin/dots bin/kigae
git mv bin/yomichi-session bin/kigae-session
git mv shell/switcher/shell.qml share/kigae/switcher/shell.qml
git mv tests/dots.test.sh tests/kigae.test.sh
git mv tests/dots-safety.test.sh tests/kigae-safety.test.sh
git mv tests/dots-nested.sh tests/kigae-nested.sh
git mv tests/dots-safe.sh tests/kigae-safe.sh
```

- [ ] **Step 4: Fix the references to moved paths**

```bash
sed -i 's|\$Y/bin/dots|$Y/bin/kigae|g; s|\$Y/bin/yomichi-session|$Y/bin/kigae-session|g; s|tests/dots\.test\.sh|tests/kigae.test.sh|g; s|tests/dots-safety\.test\.sh|tests/kigae-safety.test.sh|g; s|tests/dots-nested\.sh|tests/kigae-nested.sh|g; s|tests/dots-safe\.sh|tests/kigae-safe.sh|g' tests/*.sh
sed -i 's|\$Y/shell/switcher/shell\.qml|$Y/share/kigae/switcher/shell.qml|; s|DOTS_BIN=\$Y/bin/dots|DOTS_BIN=$Y/bin/kigae|' bin/kigae
sed -i 's|dirname "\$(readlink -f "\$0")")/dots$|dirname "$(readlink -f "$0")")/kigae|' bin/kigae-session
grep -rn 'bin/dots\|yomichi-session"\|shell/switcher' bin tests | grep -v '^\S*:[0-9]*:#'
```

Expected: the last `grep` prints nothing. Comments may still say `dots`; Task 2 renames them.

- [ ] **Step 5: Run the suites**

Run: `tests/kigae.test.sh; tests/kigae-safety.test.sh`
Expected: `61 passed, 0 failed` and `128 passed, 0 failed`.

- [ ] **Step 6: Commit and push**

```bash
git commit -m "Layout: bin/kigae, bin/kigae-session, share/kigae/switcher, tests/kigae-*" -- bin share shell tests
git push -u origin feat/standalone
```

---

### Task 2: Rename to kigae (state, config, variables, messages); base defaults to `home`

**Files:**
- Modify: `bin/kigae`, `bin/kigae-session`, `share/kigae/switcher/shell.qml`, `tests/*.sh`, `tests/lib/sandbox.sh`

**Interfaces:**
- Produces: the names in the Global Constraints, the `K`/`CONFD`/`PROFILES`/`S` variables above, and
  `KIGAE_TMP_SUFFIX` behaviour: temp links are named `<path>.kigae-tmp.XXXXXX`; `clean_tmp` also removes the old
  `.dots-tmp.XXXXXX` and `.dots-new` leftovers.

- [ ] **Step 1: Change the tests first (they will fail)**

In `tests/kigae.test.sh`, `tests/kigae-safety.test.sh` and `tests/lib/sandbox.sh`:

```bash
sed -i 's/DOTS_/KIGAE_/g; s/YOMICHI_SESSION/KIGAE_SESSION/g; s|/yomichi/dots|/kigae|g; s|\.config/dots/config|.config/kigae/config|g; s|dots-sandbox-probe|kigae-sandbox-probe|g' tests/kigae.test.sh tests/kigae-safety.test.sh tests/lib/sandbox.sh
sed -i 's/\bdots()/kigae()/; s/^\(\s*\)dots /\1kigae /' tests/kigae.test.sh tests/kigae-safety.test.sh
sed -i "s/\([;(|&] *\|'\|\"\|\$(\)dots \(switch\|status\|repair\|plan\|check\|init\|verify\|forget\|restore-backup\|confirm\|secrets\|apply-pending\|fallback\|list\|install\|splash\|sandbox\)/\1kigae \2/g" tests/kigae.test.sh tests/kigae-safety.test.sh
sed -i 's/\.dots-tmp\./.kigae-tmp./g' tests/kigae.test.sh tests/kigae-safety.test.sh
grep -nw 'dots' tests/kigae.test.sh tests/kigae-safety.test.sh | grep -v '^\S*:[0-9]*:\s*#'
```

Go through what the last `grep` prints by hand. Each remaining `dots` call becomes `kigae`. Labels and comments can
keep the word.

Base default: the suites rely on a pathless profile named `yomichi` being the base when there is no config. Make
that explicit. In `tests/kigae.test.sh` `setup()`, and in `fresh()` in `tests/kigae-safety.test.sh`, add after the
profiles are written:

```bash
  mkdir -p "$HOME/.config/kigae" && printf 'base=yomichi\n' > "$HOME/.config/kigae/config"
```

Then change the one safety check that tested the old fallback (it was "dots init writes the config (base=yomichi
where that profile exists)"):

```bash
rm -f "$HOME/.config/kigae/config"
kigae init >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(sed -n "s/^base=//p" "$HOME/.config/kigae/config")" = home ]' "kigae init without a config writes base=home (no yomichi fallback any more)"
printf 'base=yomichi\n' > "$HOME/.config/kigae/config"
```

The leftover-temp-link check now looks for `*.kigae-tmp.*`. Add a check that old `.dots-tmp.` leftovers are
cleaned too, after the first `kigae switch other --now` in `tests/kigae.test.sh`:

```bash
ln -s /nonexistent "$HOME/.config/foot.dots-tmp.abcdef"
kigae switch yomichi --now >/dev/null 2>&1
check '[ ! -L "$HOME/.config/foot.dots-tmp.abcdef" ]' "an old .dots-tmp leftover is cleaned"
kigae switch other --now >/dev/null 2>&1
```

- [ ] **Step 2: Run the suites and see them fail**

Run: `tests/kigae.test.sh | tail -3`
Expected: many FAILs (state is still written under `yomichi/dots`, and the variables are still `DOTS_*`).

- [ ] **Step 3: Rename in the code**

```bash
sed -i 's/DOTS_/KIGAE_/g; s/YOMICHI_SESSION/KIGAE_SESSION/g' bin/kigae bin/kigae-session share/kigae/switcher/shell.qml
sed -i 's|/yomichi/dots$|/kigae|; s|/yomichi/dots\b|/kigae|g' bin/kigae bin/kigae-session
sed -i 's|CONFD=\${XDG_CONFIG_HOME:-\$HOME/.config}/dots|CONFD=${XDG_CONFIG_HOME:-$HOME/.config}/kigae|' bin/kigae
sed -i 's/\.dots-tmp\./.kigae-tmp./' bin/kigae
sed -i 's/yomichi-session/kigae-session/g' bin/kigae bin/kigae-session
sed -i 's/"name:dots-/"name:kigae-/; s/notify-send -a dots "dots"/notify-send -a kigae "kigae"/; s/^die()  { echo "dots: /die()  { echo "kigae: /; s/^warn() { echo "dots: /warn() { echo "kigae: /; s/  echo "dots: \$\*" >&2/  echo "kigae: $*" >\&2/' bin/kigae
sed -i 's/namespace: "dots-switch"/namespace: "kigae-switch"/; s|/.local/bin/dots"|/.local/bin/kigae"|' share/kigae/switcher/shell.qml
```

Then edit by hand in `bin/kigae`:
- Lines 1–45 (the help header) and every user-facing string: `dots <cmd>` becomes `kigae <cmd>`, "dots" in
  sentences becomes "kigae". Leave `dots` only where it names the old tool in a migration message (Task 7).
- `Y=` becomes `K=`, and every `$Y` becomes `$K` (`sed -i 's/\$Y\b/$K/g; s/^Y=/K=/' bin/kigae`).
- `PROFILES=${DOTS_PROFILES:-$Y/config/dots/profiles}` (now `KIGAE_PROFILES`) becomes
  `PROFILES=${KIGAE_PROFILES:-$CONFD/profiles}`. Move the line *below* the `CONFD=` line.
- `export DOTS_HOME=… YOMICHI=$Y` becomes `export KIGAE_HOME=${KIGAE_HOME:-$HOME/.local/share/kigae}`. Every
  `$DOTS_HOME` becomes `$KIGAE_HOME` (already done by the sed). Remove `YOMICHI` from `entries()` and from
  `preflight()`'s `check=` environment (Task 3 replaces both).
- `load_config()`: drop the `yomichi` fallback. With no `base=`, `b=home`.
- `clean_tmp()`:

```bash
clean_tmp() {  # clean_tmp <abs>: remove temporary links a killed run left next to <abs> (only links, never data)
  local t; for t in "$1".kigae-tmp.?????? "$1".dots-tmp.?????? "$1".dots-new; do [ -L "$t" ] && rm -f -- "$t"; done; return 0
}
```

- `in_loop()`: the loop may still be the old `yomichi-session` until Task 12 is done. Use exactly this and keep the
  comment:

```bash
in_loop() {  # is a kigae-session loop running for this login?
  [ -n "${KIGAE_SESSION:-}" ] && return 0
  local pid; pid=$(cat "$S/session.pid" 2>/dev/null) || return 1
  # yomichi-session: the loop's name before kigae; the shim in ~/.local/bin still runs under it until the login hook
  # calls kigae-session. Remove once no machine runs the old loop.
  tr '\0' ' ' 2>/dev/null < "/proc/$pid/cmdline" | grep -qE 'kigae-session|yomichi-session'
}
```

In `bin/kigae-session`: `D=…/kigae`, `export KIGAE_SESSION=1`, `S=${XDG_STATE_HOME:-$HOME/.local/state}/kigae`, and
the comments say kigae.

In `tests/lib/sandbox.sh`, the `--unsetenv` list becomes: `KIGAE_SESSION XDG_STATE_HOME XDG_CONFIG_HOME KIGAE_HOME
KIGAE_PROFILES KIGAE_YES KIGAE_TRACE`, plus `YOMICHI_SESSION DOTS_HOME DOTS_PROFILES DOTS_YES DOTS_TRACE` (old names
still set in a live session must not leak in). The guard variable becomes `KIGAE_IN_SANDBOX`.

- [ ] **Step 4: Run the suites**

Run: `tests/kigae.test.sh | tail -1; tests/kigae-safety.test.sh | tail -1`
Expected: `62 passed, 0 failed` (61 plus the `.dots-tmp` check) and `128 passed, 0 failed`.
Then: `grep -n 'yomichi\|YOMICHI\|DOTS_' bin/kigae bin/kigae-session share/kigae/switcher/shell.qml`
Expected: only the `in_loop` compat line and its comment.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Names: kigae state, config, KIGAE_* variables and messages; base defaults to home" -- bin share tests
git push
```

---

### Task 3: Profiles with roots (relative sources, known keys, `install=`, `check=` from the root)

**Files:**
- Modify: `bin/kigae` (`entries`, `src_problem`, `dest_problem`, `validate`, `preflight`, `sandbox`, `install`
  command; new `root_of`, `all_roots`, `key_problems`)
- Create: `tests/kigae-profiles.test.sh`
- Modify: `tests/kigae-safety.test.sh` (the refusal list)

**Interfaces:**
- Produces:
  - `root_of <file>` prints the absolute root of a profile file.
  - `entries <file>` prints `<dest>\t<abs source>`. Relative sources are resolved against the root,
    `$KIGAE_HOME/…` is expanded, and any other form is printed as `?<raw>`.
  - `src_problem <source> <root>` prints why the source is unusable (nothing when it is fine).
  - `all_roots` prints one root per installed profile (sorted, unique).
  - `key_problems <file>` prints `line N: unknown key 'x'` for each unknown key.

- [ ] **Step 1: Write the failing test file**

Create `tests/kigae-profiles.test.sh` (mode 755):

```bash
#!/usr/bin/env bash
# Profiles that live in their desktops' repos: roots, sources, keys, install=, add/remove/which, the secrets gate.
# Runs in the sandbox (tests/lib/sandbox.sh): real home hidden and read-only, nothing live reachable.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { if eval "$1"; then ok; else bad "$2"; fi; }
kigae() { "$K/bin/kigae" "$@"; }

fresh() {  # a home with a base config, a desktop repo (git) holding a profile, and an empty profiles folder
  rm -rf "$T/home" "$T/desk" "$T/khome"
  mkdir -p "$T/home/.config/kigae/profiles" "$T/desk/config/foot" "$T/desk/kigae" "$T/khome/extra"
  export HOME=$T/home XDG_STATE_HOME=$T/home/.local/state KIGAE_HOME=$T/khome
  export KIGAE_NO_SPLASH=1 KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_NO_CHECKS=1 KIGAE_YES=1
  unset KIGAE_PROFILES KIGAE_SECRETS_OWNER
  printf 'base=home\n' > "$HOME/.config/kigae/config"
  echo 'font=x' > "$T/desk/config/foot/foot.ini"
  git -C "$T/desk" init -q
  cat > "$T/desk/kigae.profile" <<'EOF'
name=Desk
ready=^desk$
.config/foot   config/foot
.local/share/extra   $KIGAE_HOME/extra
EOF
}
link_profile() { ln -s "$T/desk/kigae.profile" "$HOME/.config/kigae/profiles/${1:-desk}"; }

# --- roots and sources ---
fresh; link_profile
check '[ "$(kigae which desk | cut -f2)" = "$T/desk" ]' "root is the git toplevel of the linked file"
check 'kigae switch desk --now >/dev/null 2>&1' "a profile with a relative source switches"
check '[ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "relative source resolved against the root"
check '[ "$(readlink "$HOME/.local/share/extra")" = "$T/khome/extra" ]' "\$KIGAE_HOME source expanded"
kigae switch home --now >/dev/null 2>&1
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "back to the base"

refused() {  # refused <label> <profile body>: the switch is refused and nothing in the home changed
  local label=$1 before; fresh; printf '%s\n' "$2" > "$T/desk/kigae.profile"; link_profile
  before=$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)
  kigae switch desk --now >/dev/null 2>&1 && { bad "not refused: $label"; return; }
  [ "$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)" = "$before" ] && ok || bad "home changed: $label"
}
refused "a source climbing out of the root"   '.config/foot   ../outside'
refused "an absolute source"                  ".config/foot   $T/desk/config/foot"
refused "a \$HOME source"                     '.config/foot   $HOME/x'
refused "an unknown variable"                 '.config/foot   $YOMICHI/config/foot'
refused "a missing relative source"           '.config/foot   config/nope'
refused "an unknown key"                      $'nmae=typo\n.config/foot   config/foot'
fresh; ln -s /etc "$T/desk/config/escape"; printf '.config/foot   config/escape\n' > "$T/desk/kigae.profile"; link_profile
kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a source that is a link out of the root"

# unknown key names its line
fresh; printf 'name=Desk\nnmae=typo\n' > "$T/desk/kigae.profile"; link_profile
out=$(kigae check desk 2>&1); check 'grep -q "line 2: unknown key .nmae." <<<"$out"' "unknown key reported with its line"

# root= override, relative to the profile file
fresh; mkdir -p "$T/elsewhere"; mv "$T/desk/kigae.profile" "$T/elsewhere/desk.profile"
printf 'root=../desk\n.config/foot   config/foot\n' > "$T/elsewhere/desk.profile"
ln -s "$T/elsewhere/desk.profile" "$HOME/.config/kigae/profiles/desk"
check '[ "$(kigae which desk | cut -f2)" = "$T/desk" ]' "root= overrides the toplevel"
check 'kigae switch desk --now >/dev/null 2>&1 && [ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "root= sources resolve"
kigae switch home --now >/dev/null 2>&1

# a plain file (no repo): its root is its own folder
fresh; mkdir -p "$HOME/.config/kigae/profiles/../plainsrc"
printf '.config/foot   ../plainsrc\n' > "$HOME/.config/kigae/profiles/plain"
check '[ "$(kigae which plain | cut -f2)" = "$HOME/.config/kigae/profiles" ]' "a plain profile's root is its folder"
kigae switch plain --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "a plain profile can't reach outside its folder"

# a profile path overlapping any profile's root is refused
fresh; mkdir -p "$HOME/.config/deskrepo"; git -C "$HOME/.config/deskrepo" init -q; mkdir -p "$HOME/.config/deskrepo/x"
printf '.config/foot   x\n' > "$HOME/.config/deskrepo/kigae.profile"
ln -s "$HOME/.config/deskrepo/kigae.profile" "$HOME/.config/kigae/profiles/inner"
printf '.config/deskrepo/y   config/foot\n' > "$T/desk/kigae.profile"; link_profile
kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a path inside another profile's root"

# install= runs from the root; a script outside the root is refused
fresh; printf '#!/bin/sh\npwd > "%s/ran"\n' "$T" > "$T/desk/get.sh"; chmod +x "$T/desk/get.sh"
printf 'install=get.sh\n.config/foot   config/foot\n' > "$T/desk/kigae.profile"; link_profile
check 'kigae install desk >/dev/null 2>&1 && [ "$(cat "$T/ran")" = "$T/desk" ]' "install= runs from the root"
printf 'install=../evil.sh\n' > "$T/desk/kigae.profile"
kigae install desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "install= outside the root refused"

# check= runs from the root with KIGAE_ROOT set
fresh; printf 'check=[ "$(pwd)" = "$KIGAE_ROOT" ] && [ -f kigae.profile ]\n.config/foot   config/foot\n' > "$T/desk/kigae.profile"; link_profile
check 'KIGAE_NO_CHECKS= kigae check desk >/dev/null 2>&1' "check= runs from the root"

echo "profiles: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
```

- [ ] **Step 2: Run it and see it fail**

Run: `tests/kigae-profiles.test.sh | tail -3`
Expected: FAILs, starting with "root is the git toplevel" (`kigae which` doesn't exist yet), and the last line
shows a non-zero failure count.

- [ ] **Step 3: Implement roots, sources and keys in `bin/kigae`**

Replace `entries`, `src_problem`, the root part of `dest_problem`, and add the helpers (all in the profiles
section):

```bash
KEYS=" name requires ready check stop root install "
declare -A ROOTS=()
root_of() {  # root_of <file>: the folder this profile's sources must stay inside (absolute, no trailing /)
  local f r d
  f=$(readlink -f -- "$1"); d=$(dirname -- "$f")
  [ -n "${ROOTS[$f]+x}" ] && { echo "${ROOTS[$f]}"; return; }
  r=$(key "$f" root)
  if [ -n "$r" ]; then
    case $r in "~/"*) r=$HOME/${r#"~/"} ;; /*) ;; *) r=$d/$r ;; esac
    r=$(realpath -m -- "$r")
  else
    r=$(git -C "$d" rev-parse --show-toplevel 2>/dev/null) || r=$d
  fi
  ROOTS[$f]=$r; echo "$r"
}
key_problems() {  # key_problems <file>: one line per key line whose key kigae doesn't know
  awk -v keys="$KEYS" '/^[A-Za-z_][A-Za-z0-9_]*=/ { k = $0; sub(/=.*/, "", k); if (index(keys, " " k " ") == 0) printf "line %d: unknown key '"'"'%s'"'"'\n", NR, k }' "$1"
}
entries() {  # entries <file>: "<dest>\t<source>", source absolute; "?<raw>" for a form that isn't allowed
  local f=$1 dest src root
  root=$(root_of "$f")
  while read -r dest src; do
    case $dest in ''|\#*|*=*) continue ;; esac
    case $src in
      '') ;;
      '$KIGAE_HOME/'*) src=$KIGAE_HOME/${src#'$KIGAE_HOME/'} ;;
      /*|*'$'*|'~'*) src="?$src" ;;
      *) src=$root/$src ;;
    esac
    printf '%s\t%s\n' "$dest" "$src"
  done < "$f"
}
all_roots() {  # every installed profile's root
  local f; for f in "$PROFILES"/*; do pname_ok "${f##*/}" && [ -f "$f" ] && root_of "$f"; done | LC_ALL=C sort -u
}
```

```bash
src_problem() {  # src_problem <source> <root>: says why <source> can't be linked to
  local s=$1 root=$2 r
  [[ $s != \?* ]] || { echo "source '${s#\?}' must be relative to the profile's root ($root) or start with \$KIGAE_HOME/"; return; }
  [[ $s != *$'\t'* && $s != *$'\n'* ]] || { echo "source '$s' has a tab or newline"; return; }
  [ -e "$s" ] || { echo "$s is missing"; return; }
  r=$(realpath -e -- "$s")
  under "$r" "$(realpath -m -- "$KIGAE_HOME")" || under "$r" "$(realpath -m -- "$root")" \
    || { echo "source $s is outside the profile's root ($root) and \$KIGAE_HOME"; return; }
  return 0
}
```

In `dest_problem`, the loop over forbidden folders becomes (one `all_roots` call, cached in a global array filled
once):

```bash
  [ -n "${ROOTS_ALL+x}" ] || mapfile -t ROOTS_ALL < <(all_roots)
  for r in "$(realpath -m -- "$S")" "$(realpath -m -- "$CONFD")" "$(realpath -m -- "$KIGAE_HOME")" "$(realpath -m -- "$K")" "${ROOTS_ALL[@]}"; do
    overlaps "$H/$d" "$r" && { echo "'$d' overlaps $r"; return; }
  done
```

`ROOTS_ALL` must be filled in the main shell before the first call (a call from `$(dest_problem …)` runs in a
subshell). Add `mapfile -t ROOTS_ALL < <(all_roots)` right after `load_config` in the main program, and declare
`ROOTS_ALL=()` near the other globals.

In `validate`, first check keys, then pass the root to `src_problem`:

```bash
  why=$(key_problems "$f" | head -1); [ -z "$why" ] || die "$p: $why (known keys:$KEYS)"
  root=$(root_of "$f")
  ...
    why=$(src_problem "$src" "$root"); [ -z "$why" ] || die "$p: $why (try: kigae install $p)"
```

(add `root` to its `local` line). For the base (`/dev/null`), `root_of` returns `/dev`. It is never used, because
the base has no entries.

In `preflight`, the `check=` loop runs from the root:

```bash
    out=$(cd "$(root_of "$f")" && KIGAE_ROOT=$(root_of "$f") KIGAE_HOME=$KIGAE_HOME sh -c "$c" 2>&1 9>&-) || { echo "$out" | tail -5 >&2; die "$p: check failed: $c"; }
```

The `install` command:

```bash
  install)
    [ $# -ge 1 ] || die "usage: kigae install <profile> [args]"
    f=$(pfile "$1"); r=$(root_of "$f"); s=$(key "$f" install)
    [ -n "$s" ] || die "$1 has nothing to install (no install= line)"
    case $s in /*|*..*) die "$1: install=$s must be a path inside the profile's root" ;; esac
    [ -x "$r/$s" ] || die "$1: $r/$s is not an executable file"
    (cd "$r" && KIGAE_ROOT=$r "./$s" "${@:2}") ;;
```

New command `which` (used by tests and later by `kigae-nested.sh`), in the command table:

```bash
  which)
    [ $# -ge 1 ] || die "usage: kigae which <profile>"
    f=$(pfile "$1"); [ "$f" = /dev/null ] && { printf '%s\t-\n' "$f"; exit 0; }
    printf '%s\t%s\n' "$(readlink -f -- "$f")" "$(root_of "$f")" ;;
```

`pname_ok`: drop the `*.install` exclusion (profiles no longer have sibling `.install` files).

- [ ] **Step 4: Update the safety suite's refusal list**

In `tests/kigae-safety.test.sh`, the test profiles live in `$T/profiles` (not a git repo), so their root is
`$T/profiles`. Change two refusal lines:

```bash
refused "a source outside the allowed roots"   '.config/foot /etc'
refused "a relative source missing under the root" '.config/foot alpha/foot'
```

Also add `refused "an unknown key" 'nmae=typo' '.config/foot $KIGAE_HOME/alpha/foot'` next to them. Then run
`grep -n '\$HOME/' tests/kigae.test.sh tests/kigae-safety.test.sh | grep -v "HOME/.config\|HOME/.local"` and
change any profile body that uses a `$HOME/…` source to `$KIGAE_HOME/…` (`$HOME` sources are now refused).

- [ ] **Step 5: Run all suites**

Run: `tests/kigae-profiles.test.sh | tail -1; tests/kigae.test.sh | tail -1; tests/kigae-safety.test.sh | tail -1`
Expected: `profiles: 22 passed, 0 failed`, `62 passed, 0 failed`, `129 passed, 0 failed`. If a count differs
because a check was split, that's fine as long as the failure count is 0. Write the new counts in the commit
message.

- [ ] **Step 6: Commit and push**

```bash
git commit -m "Profiles: roots (git toplevel or root=), relative sources, known keys only, install= and check= from the root, kigae which" -- bin/kigae tests/kigae-profiles.test.sh tests/kigae-safety.test.sh tests/kigae.test.sh
git push
```

---

### Task 4: `kigae add`, `kigae remove`, `kigae list --names`

**Files:**
- Modify: `bin/kigae` (new `add_profile`, `remove_profile`; `list` command)
- Modify: `tests/kigae-profiles.test.sh` (append before the summary line)

**Interfaces:**
- Consumes: `root_of`, `key_problems`, `validate` (Task 3).
- Produces: `kigae add <file|folder> [--as <name>]`, `kigae remove <name>`, `kigae list --names` (the base first,
  then one profile name per line).
  - Profile name for `<repo>/kigae.profile`: the root's folder name.
  - Profile name for `<repo>/kigae/<n>.profile`: `<n>`.

- [ ] **Step 1: Append the failing tests**

```bash
# --- add / remove / list ---
fresh
check 'kigae add "$T/desk" >/dev/null 2>&1' "add a repo folder"
check '[ "$(readlink "$HOME/.config/kigae/profiles/desk")" = "$T/desk/kigae.profile" ]' "add links kigae.profile under the repo's name"
check '[ "$(kigae list --names | tr "\n" " ")" = "home desk " ]' "list --names: base first, then profiles"
kigae add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ]' "adding the same name twice refused"
check 'kigae add "$T/desk/kigae.profile" --as desk2 >/dev/null 2>&1 && [ -L "$HOME/.config/kigae/profiles/desk2" ]' "add a file under another name"
fresh; mkdir -p "$T/multi/kigae"; git -C "$T/multi" init -q; mkdir -p "$T/multi/a"
printf '.config/a   a\n' > "$T/multi/kigae/one.profile"; printf '.config/b   a\n' > "$T/multi/kigae/two.profile"
kigae add "$T/multi" >/dev/null 2>&1; check '[ $? -ne 0 ]' "a folder with several profiles needs a file"
check 'kigae add "$T/multi/kigae/two.profile" >/dev/null 2>&1 && [ -L "$HOME/.config/kigae/profiles/two" ]' "kigae/<n>.profile is added as <n>"
fresh; printf 'nmae=typo\n' > "$T/desk/kigae.profile"
kigae add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$HOME/.config/kigae/profiles/desk" ]' "add refuses an invalid profile"
fresh; kigae add "$T/desk" >/dev/null 2>&1; kigae switch desk --now >/dev/null 2>&1
kigae remove desk >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -L "$HOME/.config/kigae/profiles/desk" ]' "remove refused while the profile is active"
kigae switch home --now >/dev/null 2>&1
check 'kigae remove desk >/dev/null 2>&1 && [ ! -e "$HOME/.config/kigae/profiles/desk" ] && [ -f "$T/desk/kigae.profile" ]' "remove drops the link, keeps the file"
fresh; printf 'name=x\n' > "$HOME/.config/kigae/profiles/plain"
kigae remove plain >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -f "$HOME/.config/kigae/profiles/plain" ]' "remove never deletes a plain profile file"
```

- [ ] **Step 2: Run and see them fail**

Run: `tests/kigae-profiles.test.sh | tail -3`
Expected: FAIL on "add a repo folder" and the checks after it.

- [ ] **Step 3: Implement**

```bash
add_profile() {  # add_profile <file|folder> [name]: check a profile and link it into $PROFILES
  local src=$1 name=${2:-} f cands=() why tmp
  if [ -d "$src" ]; then
    if [ -f "$src/kigae.profile" ]; then f=$src/kigae.profile
    else
      mapfile -t cands < <(find "$src/kigae" -maxdepth 1 -name '*.profile' 2>/dev/null | sort)
      [ ${#cands[@]} -eq 1 ] || die "$src has ${#cands[@]} profiles in kigae/; add one file: kigae add <file>"
      f=${cands[0]}
    fi
  else f=$src; fi
  [ -f "$f" ] || die "no profile file at $src"
  f=$(readlink -f -- "$f")
  if [ -z "$name" ]; then
    case ${f##*/} in kigae.profile) name=$(basename -- "$(root_of "$f")") ;; *.profile) name=${f##*/}; name=${name%.profile} ;; *) name=${f##*/} ;; esac
  fi
  pname_ok "$name" || die "'$name' is not a usable profile name (letters, digits, _ . -; use --as <name>)"
  [ "$name" != "$BASE" ] || [ -z "$(entries "$f")" ] || die "$name is your base: the base can't own paths"
  exists "$PROFILES/$name" && die "a profile named $name exists already ($(readlink -f -- "$PROFILES/$name")); kigae remove $name first, or use --as"
  why=$(key_problems "$f" | head -1); [ -z "$why" ] || die "$f: $why"
  mkdir -p "$PROFILES" || die "can't create $PROFILES"
  tmp=$(mktemp -u "$PROFILES/.$name.XXXXXX"); ln -sT -- "$f" "$tmp" && mv -T -- "$tmp" "$PROFILES/$name" || die "can't link $PROFILES/$name"
  ( validate "$name" ) || { rm -f -- "$PROFILES/$name"; die "not added: $name doesn't pass the checks (above)"; }
  echo "added $name: $(tl "$f") (root $(tl "$(root_of "$f")"))"
}
remove_profile() {  # remove_profile <name>: drop the link (never the file), not while it is active
  local p=$1
  pname_ok "$p" || die "'$p' is not a profile name"
  [ -L "$PROFILES/$p" ] || { [ -e "$PROFILES/$p" ] && die "$PROFILES/$p is a file, not a link; delete it yourself if you mean to"; die "no profile $p"; }
  lock
  unfinished && die "a switch is unfinished; kigae repair first"
  [ "$(current)" != "$p" ] || die "$p is active; switch to $BASE first"
  rm -f -- "$PROFILES/$p" && echo "removed $p (its file stays: $(tl "$(readlink -f -- "$PROFILES/$p" 2>/dev/null || echo "?")"))"
}
```

Command table:

```bash
  add)
    [ $# -ge 1 ] || die "usage: kigae add <file|folder> [--as <name>]"
    s=$1; shift; n=""
    while [ $# -gt 0 ]; do case $1 in --as) n=${2:?--as needs a name}; shift 2 ;; *) die "unknown option $1" ;; esac; done
    add_profile "$s" "$n" ;;
  remove)
    [ $# -eq 1 ] || die "usage: kigae remove <name>"
    remove_profile "$1" ;;
```

In `list`, before the table, add `--names`:

```bash
    if [ "${1:-}" = --names ]; then
      echo "$BASE"; for f in "$PROFILES"/*; do p=${f##*/}; pname_ok "$p" && [ -f "$f" ] && [ "$p" != "$BASE" ] && echo "$p"; done; exit 0
    fi
```

The default table also prints each profile's root: `printf '%s %-12s %-24s %s\n' "$m" "$p" "$(title "$p")" "$(tl "$(root_of "$f")")"`.
Add `add`, `remove`, `which` and `list --names` to the help header.

- [ ] **Step 4: Run all suites**

Run: `tests/kigae-profiles.test.sh | tail -1; tests/kigae.test.sh | tail -1; tests/kigae-safety.test.sh | tail -1`
Expected: every suite ends with `0 failed`.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Profiles: kigae add/remove link profiles from their repos, list shows roots, list --names" -- bin/kigae tests/kigae-profiles.test.sh
git push
```

---

### Task 5: `tests/lib/overlay.sh` (run something against the real home with all writes thrown away)

**Files:**
- Create: `tests/lib/overlay.sh`, `tests/overlay.test.sh`

**Interfaces:**
- Produces: `in_overlay <cmd> [args…]` (after sourcing `tests/lib/overlay.sh`). It runs `<cmd>` in bubblewrap:
  - `/` read-only.
  - `$HOME` as an overlay whose writes go to an invisible tmpfs.
  - Fresh `/tmp`, its own PID namespace, `--die-with-parent`.
  - `XDG_STATE_HOME` and `XDG_CONFIG_HOME` unset, `KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_NO_SPLASH=1` set.
  - `/run/user` hidden unless `OVERLAY_WAYLAND=1` (Task 9 binds the parent Wayland socket).

  The exit status is `<cmd>`'s.

- [ ] **Step 1: Write the failing test**

`tests/overlay.test.sh` (mode 755). It creates a scratch "home" in `/tmp` and points `HOME` at it, so this test
itself never involves the real home:

```bash
#!/usr/bin/env bash
# tests/lib/overlay.sh: writes inside never reach the real files; the processes inside can't see the outside ones.
set -uo pipefail
K=$(cd "$(dirname "$0")/.." && pwd)
. "$K/tests/lib/overlay.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
mkdir -p "$T/home/.config"; echo orig > "$T/home/.config/f"
export HOME=$T/home
check 'in_overlay sh -c "echo changed > \$HOME/.config/f; rm -f \$HOME/.config/f; mkdir \$HOME/new; [ -d \$HOME/new ]"' "writes work inside"
check '[ "$(cat "$T/home/.config/f")" = orig ] && [ ! -e "$T/home/new" ]' "nothing reached the real files"
check '[ "$(in_overlay sh -c "cat \$HOME/.config/f")" = orig ]' "the real files are visible inside"
check '[ "$(in_overlay sh -c "ls -A /run/user | wc -l")" = 0 ]' "/run/user hidden"
check '[ "$(in_overlay pgrep -c .)" -lt 5 ]' "own PID namespace"
check '! in_overlay sh -c "exit 3"; [ "$(in_overlay sh -c "exit 3"; echo $?)" = 3 ]' "exit status passed through"
echo "overlay: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
```

- [ ] **Step 2: Run and see it fail**

Run: `tests/overlay.test.sh`
Expected: `tests/lib/overlay.sh: No such file or directory`.

- [ ] **Step 3: Implement `tests/lib/overlay.sh`**

```bash
# Source this, then: in_overlay <cmd> [args...]
# Runs <cmd> against the real home with every write thrown away: bubblewrap mounts an overlay on $HOME whose upper
# layer is an invisible tmpfs, the rest of / is read-only, /tmp is fresh, and the PID namespace is its own (kill and
# pkill can't reach real processes). /run/user is hidden (no session bus, no Hyprland socket) unless
# OVERLAY_WAYLAND=1, which binds only the parent Wayland socket (for the nested tier). Needs bubblewrap >= 0.9.
in_overlay() {
  command -v bwrap >/dev/null || { echo "overlay: bwrap (bubblewrap) is needed" >&2; return 2; }
  local h; h=$(cd "$HOME" && pwd -P)
  local args=(--ro-bind / / --dev-bind /dev /dev --proc /proc --tmpfs /tmp
              --overlay-src "$h" --tmp-overlay "$h"
              --tmpfs /run/user --unshare-pid --unshare-ipc --die-with-parent
              --unsetenv XDG_STATE_HOME --unsetenv XDG_CONFIG_HOME --unsetenv DBUS_SESSION_BUS_ADDRESS
              --setenv KIGAE_NO_EXIT 1 --setenv KIGAE_NO_NOTIFY 1 --setenv KIGAE_NO_SPLASH 1 --setenv KIGAE_IN_OVERLAY 1)
  if [ "${OVERLAY_WAYLAND:-}" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    local w=$WAYLAND_DISPLAY; [[ $w == /* ]] || w=$XDG_RUNTIME_DIR/$w
    args+=(--dir "$(dirname "$w")" --bind "$w" "$w")
  else
    args+=(--unsetenv WAYLAND_DISPLAY --unsetenv HYPRLAND_INSTANCE_SIGNATURE --unsetenv DISPLAY)
  fi
  bwrap "${args[@]}" -- "$@"
}
```

- [ ] **Step 4: Run it**

Run: `tests/overlay.test.sh`
Expected: `overlay: 6 passed, 0 failed`.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Tests: lib/overlay.sh runs a command against the real home with every write thrown away" -- tests/lib/overlay.sh tests/overlay.test.sh
git push
```

---

### Task 6: The secrets gate becomes opt-in (`secrets=` in the config)

**Files:**
- Modify: `bin/kigae` (`load_config`, `secrets_problem`, `secrets_fix`, `secrets` command)
- Modify: `tests/kigae.test.sh` (its secrets checks need the config line), `tests/kigae-profiles.test.sh`

**Interfaces:**
- Produces: `SECRETS_WANT` (the expected owner's process name from `secrets=`; empty means the gate is off).

- [ ] **Step 1: Write the failing tests**

Append to `tests/kigae-profiles.test.sh`:

```bash
# --- secrets gate: off unless the config names an owner ---
fresh; link_profile
check 'KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=gnome-keyring-d kigae switch desk --now >/dev/null 2>&1' "no secrets= line: gnome-keyring doesn't block a switch"
kigae switch home --now >/dev/null 2>&1
check '[ "$(kigae secrets 2>&1)" = "saved-logins check: off (set secrets=<owner> in ~/.config/kigae/config to turn it on)" ]' "kigae secrets says the check is off"
printf 'base=home\nsecrets=ksecretd\n' > "$HOME/.config/kigae/config"
KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=gnome-keyring-d kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets=ksecretd: gnome-keyring blocks a switch"
check 'KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=ksecretd kigae switch desk --now >/dev/null 2>&1' "secrets=ksecretd: ksecretd lets it through"
kigae switch home --now >/dev/null 2>&1
printf 'base=home\nsecrets=other-owner\n' > "$HOME/.config/kigae/config"
KIGAE_SECRETS_OWNER=x kigae secrets --fix >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets --fix only knows how to hand back to ksecretd"
```

In `tests/kigae.test.sh` `setup()`, the config line becomes `printf 'base=yomichi\nsecrets=ksecretd\n'` so its
existing secrets checks keep testing the gate turned on.

- [ ] **Step 2: Run and see them fail**

Run: `tests/kigae-profiles.test.sh | tail -3`
Expected: FAIL on "no secrets= line: gnome-keyring doesn't block a switch".

- [ ] **Step 3: Implement**

`load_config`: after reading `base`, add `SECRETS_WANT=$( [ -f "$CONFD/config" ] && key "$CONFD/config" secrets || true )`
and declare `SECRETS_WANT=""` with the globals.

```bash
secrets_problem() {  # prints what is wrong, nothing when all is well (or the check is off)
  [ -n "$SECRETS_WANT" ] || return 0
  local o; o=$(secrets_owner)
  [ -z "$o" ] && [ -n "${BETWEEN_RUNS:-}" ] && return 0
  [ "$o" = "$SECRETS_WANT" ] || { echo "saved logins are served by '${o:-nobody (not answering)}', not $SECRETS_WANT (fix: kigae secrets --fix)"; return; }
  [ "$SECRETS_WANT" = ksecretd ] && [ -z "${KIGAE_SECRETS_OWNER+x}" ] && pgrep -u "$(id -u)" -x gnome-keyring-d >/dev/null \
    && echo "gnome-keyring is running next to KWallet (fix: kigae secrets --fix)"
  return 0
}
```

`secrets_fix` starts with:
`[ "$SECRETS_WANT" = ksecretd ] || { echo "kigae: secrets --fix only hands saved logins back to KWallet (secrets=ksecretd)" >&2; return 1; }`

The `secrets` command:

```bash
  secrets)
    if [ -z "$SECRETS_WANT" ]; then echo "saved-logins check: off (set secrets=<owner> in ~/.config/kigae/config to turn it on)"; exit 0; fi
    if [ "${1:-}" = --fix ]; then secrets_fix; exit; fi
    p=$(secrets_problem); [ -z "$p" ] && echo "saved logins: $SECRETS_WANT" || { echo "kigae: $p" >&2; exit 1; } ;;
```

The existing test "dots secrets passes with ksecretd" now expects the output `saved logins: ksecretd`. Update its
check if it compares the text.

- [ ] **Step 4: Run all suites**

Run: `tests/kigae-profiles.test.sh | tail -1; tests/kigae.test.sh | tail -1; tests/kigae-safety.test.sh | tail -1`
Expected: every suite ends with `0 failed`.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Secrets: the saved-logins gate is opt-in (secrets=<owner> in the config)" -- bin/kigae tests/kigae.test.sh tests/kigae-profiles.test.sh
git push
```

---

### Task 7: Migration from `dots` (`kigae migrate`, also run automatically once)

**Files:**
- Modify: `bin/kigae` (new `migrate_old`; called before `load_config`; `migrate` command)
- Create: `tests/kigae-migrate.test.sh`

**Interfaces:**
- Produces: `kigae migrate`. Exit 0 when it migrated or had nothing to do; 1 when it refused (with the reason).
  Every other command runs the same step first, and stops with that reason if it refuses.

- [ ] **Step 1: Write the failing test**

`tests/kigae-migrate.test.sh` (mode 755). The fixture copies the shape of the real old state: a `forgotten/` record
whose stash paths point into the old folder, a stash, backups, logs and a stale `current` file.

```bash
#!/usr/bin/env bash
# Moving dots' state (~/.local/state/yomichi/dots) and config (~/.config/dots) to kigae's, once. Sandboxed.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
kigae() { "$K/bin/kigae" "$@"; }
export KIGAE_NO_SPLASH=1 KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_YES=1

old() {  # a home with dots' old state and config
  rm -rf "$T/home"; export HOME=$T/home
  O=$HOME/.local/state/yomichi/dots; N=$HOME/.local/state/kigae
  mkdir -p "$O/stash/20261209-171606-caelestia.abc/.config" "$O/forgotten" "$O/backups" "$HOME/.config/dots" "$HOME/.config/kigae/profiles"
  echo starship > "$O/stash/20261209-171606-caelestia.abc/.config/starship.toml"
  printf '.config/starship.toml\tstash\t%s\t/x/src\n.config/hypr\tlink\t/x/old\t/x/src2\n' \
    "$O/stash/20261209-171606-caelestia.abc/.config/starship.toml" > "$O/forgotten/20261212-221605-applied-caelestia.tsv"
  echo log > "$O/history.log"; echo caelestia > "$O/current"; : > "$O/lock"
  printf 'base=tsukiyo\n' > "$HOME/.config/dots/config"
}

old
check 'kigae migrate >/dev/null 2>&1' "migrate succeeds"
check '[ -d "$N" ] && [ ! -L "$N" ] && [ -L "$O" ] && [ "$(readlink -f "$O")" = "$N" ]' "state moved, old path is a link to it"
check '[ "$(cut -f3 "$N/forgotten/20261212-221605-applied-caelestia.tsv" | head -1)" = "$N/stash/20261209-171606-caelestia.abc/.config/starship.toml" ]' "stash paths in records rewritten"
check '[ "$(sed -n 2p "$N/forgotten/20261212-221605-applied-caelestia.tsv" | cut -f3)" = /x/old ]' "other paths in records untouched"
check '[ -f "$(cut -f3 "$N/forgotten/20261212-221605-applied-caelestia.tsv" | head -1)" ]' "the rewritten stash path exists"
check '[ "$(sed -n "s/^base=//p" "$HOME/.config/kigae/config")" = tsukiyo ]' "config copied"
check '[ -f "$HOME/.config/dots/config" ]' "old config left in place"
check '[ "$(kigae status --base)" = tsukiyo ]' "kigae reads the migrated config"
check 'kigae migrate >/dev/null 2>&1' "running it again is a no-op"
check '[ -L "$O" ] && [ -d "$N" ]' "still migrated after the second run"

old; printf '.config/x\tlink\t-\t/x\n' > "$O/applied-yomichi.tsv"
kigae migrate >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -d "$O" ] && [ ! -L "$O" ] && [ ! -e "$N" ]' "refused while a profile is active"
kigae status >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$N" ]' "other commands stop with the same refusal"
old; echo "enter x" > "$O/txn"
kigae migrate >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -L "$O" ]' "refused while a switch is unfinished"
old; mkdir -p "$N"
kigae migrate >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -d "$O" ] && [ ! -L "$O" ]' "refused when both old and new state exist"

# after migrating, a switch round trip restores the home byte for byte
old; kigae migrate >/dev/null 2>&1
mkdir -p "$T/khome/fish" "$HOME/.config/fish"; echo mine > "$HOME/.config/fish/config.fish"
printf '.config/fish   $KIGAE_HOME/fish\n' > "$HOME/.config/kigae/profiles/p"
before=$(cd "$HOME" && find .config -printf '%p %y %m %l\n' | sort; cat .config/fish/config.fish)
KIGAE_HOME=$T/khome KIGAE_NO_CHECKS=1 kigae switch p --now >/dev/null 2>&1
KIGAE_HOME=$T/khome kigae switch tsukiyo --now >/dev/null 2>&1
check '[ "$(cd "$HOME" && find .config -printf "%p %y %m %l\n" | sort; cat .config/fish/config.fish)" = "$before" ]' "round trip after migrating restores the home"

echo "migrate: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
```

- [ ] **Step 2: Run and see it fail**

Run: `tests/kigae-migrate.test.sh | tail -3`
Expected: FAIL on "migrate succeeds" (unknown command).

- [ ] **Step 3: Implement**

Globals near `S=`:

```bash
OLD_S=${XDG_STATE_HOME:-$HOME/.local/state}/yomichi/dots   # dots' state before kigae (migrated once)
OLD_CONFD=${XDG_CONFIG_HOME:-$HOME/.config}/dots
```

```bash
migrate_old() {  # move dots' state and config to kigae's, once. Quiet when there is nothing to do; dies when it can't
  local f
  if [ -d "$OLD_S" ] && [ ! -L "$OLD_S" ]; then
    exists "$S" && die "both $(tl "$OLD_S") (dots) and $(tl "$S") exist; move one aside by hand, then run kigae again"
    exec 8>>"$OLD_S/lock" && flock -w "${KIGAE_LOCK_WAIT:-60}" 8 || die "dots is still busy (its lock is held)"
    [ ! -e "$OLD_S/txn" ] || die "dots has an unfinished switch; run: dots repair (then kigae again)"
    compgen -G "$OLD_S/applied-*.tsv" >/dev/null && die "dots has a profile active ($(cd "$OLD_S" && ls applied-*.tsv | sed 's/^applied-//; s/\.tsv$//' | head -1)); switch dots back to your base first, then run kigae again"
    mkdir -p "$(dirname "$S")" || die "can't create $(dirname "$S")"
    mv -T -- "$OLD_S" "$S" || die "couldn't move $(tl "$OLD_S") to $(tl "$S")"
    ln -sT -- "$S" "$OLD_S" || warn "moved the state, but couldn't leave a link at $(tl "$OLD_S")"
    while IFS= read -r -d '' f; do   # stash paths recorded under the old folder now live under the new one
      awk -F'\t' -v OFS='\t' -v o="$OLD_S/" -v n="$S/" 'index($3, o) == 1 { $3 = n substr($3, length(o) + 1) } { print }' "$f" > "$f.kigae-mig" \
        && mv -f -- "$f.kigae-mig" "$f" || die "couldn't rewrite $(tl "$f")"
    done < <(find "$S" -name '*.tsv' -print0)
    exec 8>&-
    echo "kigae: moved dots' state to $(tl "$S") (a link stays at $(tl "$OLD_S"))" >&2
  fi
  if [ -f "$OLD_CONFD/config" ] && [ ! -f "$CONFD/config" ]; then
    mkdir -p "$CONFD" && cp -p -- "$OLD_CONFD/config" "$CONFD/config" || die "couldn't copy $(tl "$OLD_CONFD/config")"
    echo "kigae: copied dots' config to $(tl "$CONFD/config")" >&2
  fi
  return 0
}
```

In the main program, call `migrate_old` right after `home_ok` and before `load_config`. Add a command
`migrate) exit 0 ;;` (the work already ran before the table). Add `kigae migrate` to the help header with a one-line
explanation.

- [ ] **Step 4: Run all suites**

Run: `for t in tests/kigae-migrate.test.sh tests/kigae-profiles.test.sh tests/kigae.test.sh tests/kigae-safety.test.sh; do $t | tail -1; done`
Expected: every line ends with `0 failed`.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Migrate: kigae moves dots' state and config once (stash paths in records rewritten, link left behind)" -- bin/kigae tests/kigae-migrate.test.sh
git push
```

---

### Task 8: Login hook and session entry

**Files:**
- Create: `share/kigae/session/user-session.sh`, `share/kigae/session/kigae-hyprland.desktop`, `tests/session.test.sh`

- [ ] **Step 1: Write the failing test**

`tests/session.test.sh` (mode 755):

```bash
#!/usr/bin/env bash
# The login hook (share/kigae/session/user-session.sh), run the way greetd runs it, with fake kigae-session and
# start-hyprland. Sandboxed: nothing real is started.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
H=$K/share/kigae/session/user-session.sh
fake() {  # fake <kigae-session body or "">: a home with that loop, and a start-hyprland that logs it ran
  rm -rf "$T/home" "$T/bin"; mkdir -p "$T/home/.local/bin" "$T/bin"
  printf '#!/bin/sh\necho ran >> "%s/started"\n' "$T" > "$T/bin/start-hyprland"; chmod +x "$T/bin/start-hyprland"
  rm -f "$T/started"
  if [ -n "$1" ]; then printf '#!/bin/sh\n%s\n' "$1" > "$T/home/.local/bin/kigae-session"; chmod +x "$T/home/.local/bin/kigae-session"; fi
}
run() { env -i HOME=$T/home PATH="$T/bin:/usr/bin:/bin" KIGAE_HOOK_QUICK=1 sh -c "$H"; }   # greetd: one word, through sh

fake 'exit 0';                  run; check '[ ! -e "$T/started" ]' "loop ran and ended: no plain Hyprland"
fake '';                        run; check '[ "$(cat "$T/started")" = ran ]' "no loop installed: plain Hyprland"
fake 'exit 7';                  run; check '[ "$(cat "$T/started")" = ran ]' "loop failed at once: plain Hyprland"
check 'grep -q "failed at once (7)" "$T/home/.local/state/kigae/session.log"' "the fallback is logged"
fake 'sleep 1.2; exit 7';       run; rc=$?; check '[ $rc -eq 7 ] && [ ! -e "$T/started" ]' "loop ran a while, then failed: its status, no restart"
check '[ "$(grep -c "^Exec=kigae-session$" "$K/share/kigae/session/kigae-hyprland.desktop")" = 1 ]' "session entry runs kigae-session"
echo "session: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
```

- [ ] **Step 2: Run and see it fail**

Run: `tests/session.test.sh | tail -2`
Expected: FAILs (the hook doesn't exist yet).

- [ ] **Step 3: Write the hook and the entry**

`share/kigae/session/user-session.sh` (mode 755):

```sh
#!/bin/sh
# The command a login screen should run for kigae: the kigae-session loop (so `kigae switch` can restart Hyprland
# with another desktop without logging out), or plain start-hyprland when the loop is missing or fails at once.
# A broken loop can never lock you out.
# greetd: copy this somewhere the greeter can run it and use that path as the session command. Keep it one word:
# greetd 0.10 joins the command with plain spaces before handing it to sh, so `sh -c '<script>'` falls apart.
LOG=${XDG_STATE_HOME:-$HOME/.local/state}/kigae/session.log
S=$HOME/.local/bin/kigae-session
if [ -x "$S" ]; then
    t0=$(date +%s)
    "$S" && exit 0
    rc=$?
    [ $(( $(date +%s) - t0 )) -ge "${KIGAE_HOOK_QUICK:-5}" ] && exit "$rc"   # it ran: a real session that ended badly
    mkdir -p "$(dirname "$LOG")"
    echo "$(date '+%F %T') user-session: kigae-session failed at once ($rc), starting plain Hyprland" >> "$LOG"
fi
exec start-hyprland
```

`share/kigae/session/kigae-hyprland.desktop`:

```ini
[Desktop Entry]
Name=Hyprland (kigae)
Comment=Hyprland in kigae's session loop: kigae switch changes desktops without logging out
Exec=kigae-session
Type=Application
DesktopNames=Hyprland
```

- [ ] **Step 4: Run it**

Run: `tests/session.test.sh | tail -1`
Expected: `session: 6 passed, 0 failed`.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Session: login hook with the start-hyprland fallback, and a session entry for display managers" -- share/kigae/session tests/session.test.sh
git push
```

---

### Task 9: Nested tier and `kigae-safe.sh`, generic and fully sandboxed

**Files:**
- Modify: `tests/kigae-nested.sh`, `tests/kigae-safe.sh`

**Interfaces:**
- Consumes: `kigae list --names`, `kigae which <p>` (Tasks 3–4), `in_overlay` (Task 5).
- Produces:
  - `tests/kigae-nested.sh <profile>` finds the profile through `kigae which` and gets its monitors from the live
    `hyprctl monitors -j`. The nested Hyprland and every `--exec` command run inside `in_overlay` with
    `OVERLAY_WAYLAND=1`.
  - `tests/kigae-safe.sh [--nested]` runs every profile check inside `in_overlay`, then any `safe_check=<command>`
    lines from `~/.config/kigae/config`, and fingerprints the roots of all installed profiles.

- [ ] **Step 1: Nested: profile lookup and monitors**

In `tests/kigae-nested.sh`:
- `Y=` becomes `K=`, and every `$Y` becomes `$K`.
- Replace `PF=$Y/config/dots/profiles/$p` and its check with:

```bash
PF=$("$K/bin/kigae" which "$p" 2>/dev/null | cut -f1) || { echo "no profile $p (kigae list)" >&2; exit 2; }
```

- Before creating fake monitors, capture the live ones. Run this *before* `HYPRLAND_INSTANCE_SIGNATURE` is changed
  to the nested instance:

```bash
live_mons=$(hyprctl monitors -j)   # the real monitors: the nested instance gets headless ones with the same names
names=$(jq -r '.[].name' <<<"$live_mons")
```

  and delete the `names=$(sed … hyprland.lua)` line.
- Replace `check_monitors` with a comparison against the live values. A difference is a warning, not a failure:

```bash
warn_n=0
check_monitors() {  # each fake monitor against the live monitor of the same name; differences are warnings
  local mons n want got
  mons=$(hyprctl monitors -j)
  for n in $names; do
    want=$(jq -r --arg n "$n" '.[] | select(.name == $n) | "\(.width)x\(.height)@\(.refreshRate|floor) at \(.x)x\(.y) scale \(.scale) transform \(.transform)"' <<<"$live_mons")
    got=$(jq -r --arg n "$n" '.[] | select(.name == $n) | "\(.width)x\(.height)@\(.refreshRate|floor) at \(.x)x\(.y) scale \(.scale) transform \(.transform)"' <<<"$mons")
    if [ -z "$got" ]; then bad "$n: no such monitor in the nested instance"
    elif [ "$got" = "$want" ]; then ok "$n: $got"
    else echo "  warn  $n: $got (live: $want; the profile sets it differently)"; warn_n=$((warn_n + 1)); fi
  done
}
```

- [ ] **Step 2: Nested: run inside the overlay**

Add `. "$K/tests/lib/overlay.sh"` at the top. The `--inner` branch starts the nested Hyprland. Wrap its `exec env -i
…` so the whole nested session runs in the overlay. The parent Wayland socket is the only thing bound from
`/run/user`, and `$SB` (the sandbox home and runtime dir) is bound read-write so the outer script can reach the
nested instance's socket:

```bash
if [ "${1:-}" = --inner ]; then   # run by the outer Hyprland's exec_cmd: become the nested session, in the overlay
  SB=$2
  export WAYLAND_DISPLAY; WAYLAND_DISPLAY=$(cat "$SB/parent-wayland")
  OVERLAY_WAYLAND=1 OVERLAY_EXTRA_BIND=$SB in_overlay env -i HOME="$SB/home" XDG_RUNTIME_DIR="$SB/r" WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
    PATH="$SB/stub:$(cat "$SB/path")" LANG="${LANG:-C.UTF-8}" XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Hyprland \
    KIGAE_NESTED=1 KIGAE_NESTED_LOG="$SB/execs.log" QS_UPSTREAM="$(cat "$SB/qs-upstream")" \
    dbus-run-session -- Hyprland -c "$SB/nested.lua" > "$SB/hyprland.log" 2>&1
  exit
fi
```

Extend `in_overlay` in `tests/lib/overlay.sh` with an optional read-write bind (put it after the `--tmpfs /tmp`
argument, since `$SB` lives in `/tmp`):

```bash
  [ -n "${OVERLAY_EXTRA_BIND:-}" ] && args+=(--bind "$OVERLAY_EXTRA_BIND" "$OVERLAY_EXTRA_BIND")
```

and add a check to `tests/overlay.test.sh`:

```bash
mkdir -p "$T/rw"; OVERLAY_EXTRA_BIND=$T/rw in_overlay sh -c "echo kept > $T/rw/f"
check '[ "$(cat "$T/rw/f")" = kept ]' "OVERLAY_EXTRA_BIND is writable through"
```

The `--exec CMD` step (where the script runs `CMD` against the nested instance) must run it the same way:
`OVERLAY_WAYLAND=1 OVERLAY_EXTRA_BIND=$SB in_overlay env HOME="$SB/home" XDG_RUNTIME_DIR="$SB/r" HYPRLAND_INSTANCE_SIGNATURE="$HYPRLAND_INSTANCE_SIGNATURE" NESTED_HOME="$SB/home" sh -c "cd \$HOME && $then"`.
Rename `DOTS_*`/`dots` to `KIGAE_*`/`kigae` in the file as in Task 2. The workspace for the nested window stays
5, with no focus.

- [ ] **Step 3: `kigae-safe.sh`: generic profile list, sandboxed checks, configurable extra checks**

In `tests/kigae-safe.sh`:
- `Y=` becomes `K=`, and every `$Y` becomes `$K`. Add `. "$K/tests/lib/overlay.sh"`.
- `live_fp()`: walk the profiles through kigae and fingerprint every root's git status:

```bash
live_fp() {
  local p f r d S=${XDG_STATE_HOME:-$HOME/.local/state}/kigae
  for p in $("$K/bin/kigae" list --names); do
    IFS=$'\t' read -r f r < <("$K/bin/kigae" which "$p")
    [ "$f" = /dev/null ] && continue
    while read -r d _; do
      case $d in ''|\#*|*=*) continue ;; esac
      [ -e "$HOME/$d" ] || [ -L "$HOME/$d" ] || { echo "$d absent"; continue; }
      find "$HOME/$d" -maxdepth 3 -printf '%p %y %m %l\n' 2>/dev/null | sort
      find "$HOME/$d" -maxdepth 3 -type f -exec sha256sum {} + 2>/dev/null | sort
    done < "$f"
    git -C "$r" status --porcelain 2>/dev/null | sed "s|^|$p: |"
  done
  find "$HOME/.config" -maxdepth 1 -printf '%P %y %l\n' | sort
  find "$S/" -path "$S/session.log" -prune -o -printf '%P %y %m %s\n' 2>/dev/null | sort
  git -C "$K" status --porcelain 2>/dev/null
}
```

- Replace the greeter steps (they named tsukiyo's repo and `yomichi-session`) with `safe_check=` lines from the
  config, each run as a step:

```bash
cfg=${XDG_CONFIG_HOME:-$HOME/.config}/kigae/config
while IFS= read -r c; do
  [ -n "$c" ] || continue
  step "safe_check: $c"
  sh -c "$c" || rc=1
done < <(sed -n 's/^safe_check=//p' "$cfg" 2>/dev/null)
```

- The suite steps run every `tests/*.test.sh` (each sandboxes itself): `for t in "$K"/tests/*.test.sh; do step "${t##*/}"; "$t" || rc=1; done`.
- `kigae secrets` and each `kigae check <p>` (every name from `list --names` except the base) run as
  `in_overlay "$K/bin/kigae" …`, so the state folder they create is thrown away.
- The `--nested` loops iterate `$("$K/bin/kigae" list --names)` instead of the profiles folder. The round trip's
  `--exec` script uses `$K/bin/kigae` and `KIGAE_*` variables. It also checks for `*.kigae-tmp.*` leftovers.
- Help header: say that every step runs sandboxed (suites in `sandbox.sh`, everything touching real files in
  `overlay.sh`) and that `safe_check=` lines come from the config.

- [ ] **Step 4: Verify the headless parts**

These steps need Finn's real profiles in `~/.config/kigae/profiles`, which only exist after Task 12. Until then,
verify on a scratch home inside the overlay. It reads the real home and writes nothing:

Run: `tests/overlay.test.sh | tail -1`
Expected: `overlay: 7 passed, 0 failed`.
Run: `bash -n tests/kigae-safe.sh && bash -n tests/kigae-nested.sh && echo syntax ok`
Expected: `syntax ok`.
Run (all writes go to the overlay's tmpfs):
`. tests/lib/overlay.sh && in_overlay sh -c 'mkdir -p ~/.config/kigae/profiles && printf "base=tsukiyo\n" > ~/.config/kigae/config && '"$PWD"'/bin/kigae add ~/yomichi/config/dots/profiles/yomichi --as yomichi-old; '"$PWD"'/bin/kigae list'`
Expected: `add` refuses with "source '$YOMICHI/…' must be relative to the profile's root". The old profile format is
rejected, which proves validation runs against real files. `list` shows `tsukiyo` as the base. Afterwards,
`ls ~/.config/kigae` on the live system still says "No such file or directory".

The nested tier needs a desktop session and is run in Task 12 (Step 6) after the profiles exist.

- [ ] **Step 5: Commit and push**

```bash
git commit -m "Tests: nested tier and kigae-safe run inside the overlay sandbox, find profiles through kigae, monitors from the live session" -- tests/kigae-nested.sh tests/kigae-safe.sh tests/lib/overlay.sh tests/overlay.test.sh
git push
```

---

### Task 10: README, LICENSE, Makefile, example profile; drop Finn's profiles from this repo

**Files:**
- Create: `README.md`, `LICENSE`, `Makefile`, `examples/minimal/kigae.profile`
- Delete: `config/dots/profiles/tsukiyo`, `config/dots/profiles/yomichi`, `config/dots/README.md`. The content of the
  README moves into `README.md`, and the profiles move to their repos in Task 12.

- [ ] **Step 1: LICENSE**

Copy `~/yomichi/LICENSE` (MIT). Change the copyright line to `Copyright (c) 2026 Izuulo`.

- [ ] **Step 2: Makefile**

```make
PREFIX ?= $(HOME)/.local
BIN := kigae kigae-session

.PHONY: link install test
link:  ## development: symlink the commands into ~/.local/bin and enable the pre-commit hook
	mkdir -p $(HOME)/.local/bin
	for b in $(BIN); do ln -sfn "$(CURDIR)/bin/$$b" "$(HOME)/.local/bin/$$b"; done
	git config core.hooksPath .githooks

install:  ## copy into $(PREFIX)
	install -Dm755 bin/kigae $(PREFIX)/bin/kigae
	install -Dm755 bin/kigae-session $(PREFIX)/bin/kigae-session
	install -Dm644 share/kigae/switcher/shell.qml $(PREFIX)/share/kigae/switcher/shell.qml
	install -Dm755 share/kigae/session/user-session.sh $(PREFIX)/share/kigae/session/user-session.sh
	install -Dm644 share/kigae/session/kigae-hyprland.desktop $(PREFIX)/share/kigae/session/kigae-hyprland.desktop

test:  ## every suite, each in its own sandbox
	for t in tests/*.test.sh; do $$t || exit 1; done
```

`bin/kigae` finds `share/` as `$K/share/kigae`, which matches both layouts: the checkout, and `$PREFIX` (where `bin/`
and `share/` are siblings).

Run: `make -n link install test`
Expected: the commands print and nothing runs.

- [ ] **Step 3: Example profile**

`examples/minimal/kigae.profile`:

```
# A kigae profile: the desktop this repo holds, laid over your own setup (the base).
# Put this file at the top of your desktop's repo and run: kigae add <repo>
# Sources are relative to the repo (the profile's root), or start with $KIGAE_HOME/ for files fetched elsewhere.
name=Minimal example
# commands that must exist before a switch (kigae check tells you which are missing)
requires=Hyprland
# the layer namespace that shows the desktop is up (a regex); the overlay waits for it, then confirms the switch
ready=^waybar$
# apps that outlive Hyprland and belong only to this desktop; ended when you leave it (pgrep -f, 6+ characters)
#stop=my-wallpaper-daemon
# a command that must succeed before switching here (runs from the root)
#check=test -f hypr/hyprland.lua
# fetches what the desktop needs (kigae install <name>), relative to the root
#install=install-deps.sh
# <path under your home>   <source>
.config/waybar   waybar
.config/hypr     hypr
```

Also add `examples/minimal/waybar/config.jsonc` (`{}`) and `examples/minimal/hypr/hyprland.lua`
(`-- example: your Hyprland config`) so the example passes `kigae add`.

- [ ] **Step 4: README.md**

Write it for strangers. Use these sections, carrying over the content of `config/dots/README.md` with kigae names.
Machine-specific parts (Caelestia, tsukiyo, KWallet as a requirement, the shared keybinds) become one short
"Example: a base and a profile" paragraph.
1. What it does (one paragraph and the four commands: `add`, `plan`, `switch`, `switch <base>`)
2. Install (`git clone`, `make link` or `make install PREFIX=…`; needs bash, flock, tar, jq, bubblewrap for the
   tests, `qs` optional for the overlay)
3. Login: the session loop. Cover greetd (copy `share/kigae/session/user-session.sh`, one word), other display
   managers (`sudo install -m644 share/kigae/session/kigae-hyprland.desktop /usr/share/wayland-sessions/`), and tty
   (`kigae-session`). Without the loop: `--relogin`.
4. Profiles: where they live, roots, the format (every key, with the example), `add`/`remove`/`which`/`list`
5. Your setup is the base (from the old README: base, `init`, manifest, backup, `verify`, `restore-backup`)
6. Safety model (plans, write-ahead record, stash, lock, recovery, validation, checks, `stop=`, the opt-in secrets
   gate, `forget`)
7. Testing (all sandboxed: `make test`, `tests/kigae-safe.sh [--nested]`, `safe_check=` lines, overlay sandbox)
8. Migrating from dots (`kigae migrate`)
9. License

Run: `grep -nE '/home/|yomichi/dots|DOTS_' README.md`
Expected: nothing.

- [ ] **Step 5: Remove Finn's profiles and the old README; run every suite**

```bash
git rm -q config/dots/profiles/tsukiyo config/dots/profiles/yomichi config/dots/README.md
for t in tests/*.test.sh; do $t | tail -1; done
```

Expected: every line ends with `0 failed`.

- [ ] **Step 6: Commit and push**

```bash
git commit -m "Docs: README for strangers, MIT license, Makefile (link/install/test), minimal example profile; Finn's profiles move to their repos" -- README.md LICENSE Makefile examples config
git push
```

---

### Task 11: Split `bin/kigae` into modules (no behaviour change)

**Files:**
- Create: `lib/kigae/common.sh`, `lib/kigae/profiles.sh`, `lib/kigae/plan.sh`, `lib/kigae/txn.sh`,
  `lib/kigae/backup.sh`, `lib/kigae/session.sh`
- Modify: `bin/kigae` (keeps the header, globals, `migrate_old` call, `load_config` call and the command table)
- Modify: `Makefile` (`install` copies `lib/kigae/*.sh` to `$(PREFIX)/lib/kigae/`)

**Interfaces:**
- `bin/kigae` sources the modules in this order, from `$K/lib/kigae`:
  `for m in common profiles plan txn backup session; do . "$K/lib/kigae/$m.sh"; done`.
  The modules only define functions. Globals stay in `bin/kigae`, and so does the `trap on_signal` line, set after
  sourcing.

Module contents (functions move verbatim):

| Module | Functions |
|---|---|
| `common.sh` | `die warn log exists under overlaps tl trace yes_given home_ok put ask` |
| `profiles.sh` | `pname_ok key pfile title load_config root_of key_problems entries all_roots hypr_last dest_problem src_problem validate target move_problem sandbox preflight add_profile remove_profile migrate_old` |
| `plan.sh` | `disk_st vst way_ok view_empty plan_leave plan_enter stop_line plan_switch describe render_plan show_plan` |
| `txn.sh` | `applied current unfinished lock unlock on_signal fault relink clean_tmp wal activate restore_entry deactivate prune_stash recover ancestors stop_apps apply` |
| `backup.sh` | `all_dests mtree manifest_of manifest_now snapshot needs_first_use first_use latest_manifest compare_manifest restore_backup mtree_or_absent forget init` |
| `session.sh` | `secrets_owner secrets_problem secrets_fix fly_away splash in_loop exit_hyprland say` |

- [ ] **Step 1: One module per step**

For each module, in the order of the table:
1. Cut its functions out of `bin/kigae` into `lib/kigae/<module>.sh`. The file starts with a one-line comment
   saying what it holds, and has no shebang and no `set` line.
2. Add the `.` line for it in `bin/kigae`, above the command table and after the globals.
3. Run: `for t in tests/*.test.sh; do $t | tail -1; done`
   Expected: every suite ends with `0 failed`, with the same counts as before the split.
4. Commit: `git commit -m "Split: lib/kigae/<module>.sh (<what it holds>), no behaviour change" -- bin/kigae lib/kigae/<module>.sh`, then `git push`.

- [ ] **Step 2: The help text**

`kigae help` printed the header of `$0` up to `# A profile`. That still works, since the header stays in
`bin/kigae`. Check: `bin/kigae help | head -3` prints the first usage lines.

- [ ] **Step 3: Makefile install and the sandbox**

Add `install -Dm644 -t $(PREFIX)/lib/kigae lib/kigae/*.sh` to `install`. Run `make -n install` and check the line
appears.

- [ ] **Step 4: Check the split is clean**

Run: `grep -c '^[a-z_]*() *{' bin/kigae`
Expected: `0` (no functions left in the entry point).
Run: `wc -l bin/kigae lib/kigae/*.sh`
Expected: no module over ~350 lines.

- [ ] **Step 5: Open the PR**

```bash
gh pr create --base main --head feat/standalone --title "kigae part A: standalone, profiles with roots, migration, sandboxed tests" --body "$(cat <<'EOF'
Implements docs/specs/2026-12-12-kigae-design.md (part A) following docs/plans/2026-12-12-kigae-part-a.md.

- kigae runs from its own checkout: kigae/kigae-session names, ~/.local/state/kigae, ~/.config/kigae, KIGAE_* variables, base defaults to home
- profiles live in their desktops' repos (kigae.profile), linked by kigae add; sources confined to the profile's root or $KIGAE_HOME; unknown keys refused; install= and check= run from the root
- secrets gate opt-in (secrets=<owner>)
- kigae migrate moves dots' state and config once
- login hook + session entry; nested tier and kigae-safe.sh run inside a bubblewrap overlay over $HOME
- bin/kigae split into lib/kigae/*.sh

All suites pass in their sandboxes (counts in the commit messages). No live switch was done.
EOF
)"
```

Then use the ccd_pr tools (`get_status`, `bind_pr`), and ask Finn to review. Do not merge without his OK.

---

### Task 12: Move Finn's machine onto kigae (live; each step with Finn's OK)

Only after the PR is merged. Every step says what it changes, and Finn approves it before it runs. Each step is
rehearsed in `in_overlay` first. Real switches and logouts are Finn's.

Fetched sources (`$KIGAE_HOME`) default to `~/.local/share/kigae/sources`, not `~/.local/share/kigae` (that is where
`make install` puts kigae's own share files). Any `$KIGAE_HOME/...` source a profile names, and anything an
`install=` script fetches, goes there; nothing exists at either path on this machine yet.

**Files (other repos, on branches with PRs):**
- `~/tsukiyo`: create `kigae.profile`. Modify `hypr/hypr-user.lua` (keybind calls `kigae`, the layer rule
  `kigae-switch` next to `dots-switch`), `login/greeter/user-session.sh` (calls `kigae-session`),
  `tests/greeter.test.sh` (expects `kigae-session`).
- `~/yomichi`: create `kigae.profile`. Modify `config/hypr/hyprland.lua` (the `splash in` exec, the
  `kigae-switch` layer rule, the Super+Ctrl+Alt+T bind call `~/.local/bin/kigae`). Delete `bin/dots`,
  `bin/yomichi-session`, `config/dots/`, and the dots tests, and add a pointer in the README.

- [ ] **Step 1: Rehearse the migration on a throwaway copy**

```bash
cd ~/Documents/projects/kigae && git switch main && git pull --ff-only
. tests/lib/overlay.sh
# bwrap's overlay can't rename a folder from the real home (EXDEV), so give the overlay its own copy of dots' state
# first (the same prelude overlay_kigae uses); the real rename is only exercised by the live step below.
in_overlay sh -c 'o=$HOME/.local/state/yomichi/dots; cp -a "$o" "$o.c" && rm -rf "$o" && mv -T "$o.c" "$o" &&
  '"$PWD"'/bin/kigae migrate && '"$PWD"'/bin/kigae status && ls -la ~/.local/state/yomichi/ && cut -f3 ~/.local/state/kigae/forgotten/*.tsv | head -3'

ls -d ~/.local/state/kigae 2>&1
```

Expected: inside the overlay, the migration reports the move, `status` says `profile: tsukiyo`, the old path is a
link, and the stash paths in the forgotten record start with `~/.local/state/kigae/stash/`. The last `ls` (outside
the overlay) says "No such file or directory": nothing real changed.

- [ ] **Step 2: Write the two profiles as plain files (temporary), rehearse, then for real**

The profiles' final home is their repos (Step 5). Until those PRs merge, plain files with `root=` lines work the
same way. `~/.config/kigae/profiles/tsukiyo`:

```
# temporary: replaced by ~/tsukiyo/kigae.profile (kigae add ~/tsukiyo) once tsukiyo's PR is merged
root=~/tsukiyo
name=tsukiyo
ready=^caelestia-
```

`~/.config/kigae/profiles/yomichi` is yomichi's current profile with `root=~/yomichi` added, each `$YOMICHI/` prefix
dropped (e.g. `.config/hypr   config/hypr`), and its comment block kept. Generate it, then compare:

```bash
{ echo '# temporary: replaced by ~/yomichi/kigae.profile once yomichi'"'"'s PR is merged'; echo 'root=~/yomichi'; sed 's|\$YOMICHI/||' ~/yomichi/config/dots/profiles/yomichi; } > /tmp/claude-yomichi.profile
diff <(sed 's|\$YOMICHI/||' ~/yomichi/config/dots/profiles/yomichi) <(tail -n +3 /tmp/claude-yomichi.profile) && echo same
```

Rehearse in the overlay (with the same copy prelude as Step 1): write both files, `kigae migrate`, add the config lines, then
`kigae list; kigae plan yomichi; kigae check yomichi`.
Expected: the plan lists the same 20 paths as `dots plan yomichi`, and `check` says `yomichi: ready to switch`.

**Ask Finn**, then for real: `kigae migrate` (moves the live state, leaves the link), put the two files into
`~/.config/kigae/profiles/`, and append `secrets=ksecretd` and
`safe_check=~/tsukiyo/tests/greeter.test.sh` to `~/.config/kigae/config`. Run `kigae status` and
`kigae plan yomichi`.

- [ ] **Step 3: Shims**

**Ask Finn**, then:

```bash
cd ~/Documents/projects/kigae && make link
printf '#!/bin/sh\n# dots became kigae: https://github.com/Izuulo/kigae\nexec "$HOME/.local/bin/kigae" "$@"\n' > ~/.local/bin/dots.new
printf '#!/bin/sh\n# yomichi-session became kigae-session: https://github.com/Izuulo/kigae\nexec "$HOME/.local/bin/kigae-session" "$@"\n' > ~/.local/bin/yomichi-session.new
chmod +x ~/.local/bin/dots.new ~/.local/bin/yomichi-session.new
mv -T ~/.local/bin/dots.new ~/.local/bin/dots && mv -T ~/.local/bin/yomichi-session.new ~/.local/bin/yomichi-session
dots status; tests/session.test.sh | tail -1; ~/tsukiyo/tests/greeter.test.sh | tail -1
```

Expected: `dots status` prints kigae's status (`profile: tsukiyo`, `session loop: …`), and both tests pass. The
greeter's installed hook still calls `yomichi-session`, which now execs `kigae-session`.

- [ ] **Step 4: The full safe run (Finn at the desk)**

Run: `tests/kigae-safe.sh --nested`
Expected: every step passes and the last lines are `unchanged` and `all safe checks passed`. Then
`git -C ~/tsukiyo status --porcelain` and `git -C ~/yomichi status --porcelain` match what they showed before the
run (note them first).

- [ ] **Step 5: Profiles into their repos (two PRs)**

tsukiyo, in a worktree (another session may be using the checkout):

```bash
git -C ~/tsukiyo worktree add -b kigae/feat/profile ~/tsukiyo-kigae origin/main
```

In `~/tsukiyo-kigae`:
- Add `kigae.profile` (the plain file from Step 2 without the `root=` and "temporary" lines).
- In `hypr/hypr-user.lua`, change the Super+Ctrl+Alt+Y bind from `.local/bin/dots switch yomichi` to
  `.local/bin/kigae switch yomichi`.
- Add `hl.layer_rule({ match = { namespace = "kigae-switch" }, blur = true, animation = "fade" })` next to any
  `dots-switch` rule.
- In `login/greeter/user-session.sh`: `S=$HOME/.local/bin/kigae-session`, the log path
  `…/kigae/session.log`, and the message says kigae-session.
- In `tests/greeter.test.sh`: replace `yomichi-session` with `kigae-session`.

Run `tests/run.sh`, then commit with named paths, push, open the PR, and remove the worktree.

yomichi, on a branch `kigae/feat/profile` in `~/yomichi` (no other session works there):
- Add `kigae.profile` (from Step 2 without the `root=` and "temporary" lines).
- In `config/hypr/hyprland.lua`: `.local/bin/dots splash in` becomes `.local/bin/kigae splash in`, add the
  `kigae-switch` layer rule, and the T bind calls `kigae switch tsukiyo`.
- `git rm` `bin/dots bin/yomichi-session config/dots tests/dots.test.sh tests/dots-safety.test.sh
  tests/dots-nested.sh tests/dots-safe.sh`. Keep `tests/lib/sandbox.sh` if other yomichi tests source it
  (`grep -l sandbox.sh tests/*`).
- Add a README line: "The desktop switcher moved to github.com/Izuulo/kigae".

Commit with named paths, push, and open the PR.

Both PRs merge only with Finn's OK. After merging, update both checkouts (`git pull --ff-only` on `main`,
without touching uncommitted files), then **ask Finn** and run:

```bash
kigae remove tsukiyo; rm ~/.config/kigae/profiles/tsukiyo 2>/dev/null; kigae add ~/tsukiyo
kigae remove yomichi; rm ~/.config/kigae/profiles/yomichi 2>/dev/null; kigae add ~/yomichi
sh ~/tsukiyo/login/greeter/sync.sh && grep -c kigae-session /var/lib/qs-greeter/user-session.sh
kigae list; tests/kigae-safe.sh
```

`kigae remove` refuses on plain files by design, so the `rm` removes them. Expected: `kigae list` shows both with
their repo roots, the installed hook names `kigae-session`, and the safe run ends with "unchanged".

- [ ] **Step 6: Remove the shims (after Finn has logged in once through the new hook)**

`kigae status` should say `session loop: yes`, and `cat ~/.local/state/kigae/session.pid` should name a process
whose command line contains `kigae-session`. Then **ask Finn**, and run
`rm ~/.local/bin/dots ~/.local/bin/yomichi-session`. On a kigae branch, remove the `yomichi-session` alternative
from `in_loop` (with its comment) and run the suites, then open a small PR.

- [ ] **Step 7: Memory**

Update `dots-switcher.md` (rename the memory to `kigae.md` and fix the `MEMORY.md` line): the paths, the commands,
the PRs and that the shims are gone.

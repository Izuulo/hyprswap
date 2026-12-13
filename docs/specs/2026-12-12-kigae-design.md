# kigae: its own repo, generic names, profiles that live with their desktops

Date: 2026-12-12 · Status: agreed in chat, awaiting review of this write-up.

kigae (着替え, "changing clothes") is the `dots` desktop switcher from the yomichi repo, moved into its own public
repo so anyone can install it, describe their desktops as profiles and switch between them safely. This spec covers
**part A: the move and the generic core**. Two follow-ups get their own specs:
- **B, adopt:** taking over a desktop that brings its own installer (the way tsukiyo's `install.sh` relinked paths
  behind dots' back, which today only `dots forget` can clean up).
- **C, Noctalia:** a `noctalia` profile, the first new desktop on kigae.

Background, kept in the gitignored `docs/private/`: the original switch design (2026-12-08), "dots for everyone"
(2026-12-09, the long-term roadmap this builds on), the failure report, the safety audit, the base-and-plan notes
and the secrets-service incident.

## Goals
1. kigae works from its own checkout with nothing from yomichi: no `$YOMICHI`, no yomichi state folder, no profile
   files inside kigae.
2. A profile lives in its desktop's own repo and can only link files from that repo (its *root*) or `$KIGAE_HOME`.
3. Everything the safety audit established keeps holding, proven by the same sandboxed suites under their new names.
4. The machine this came from moves over once, with no switch and no logout needed, and its login keeps working
   throughout.

## Non-goals (for part A)
- Adopting installer-managed desktops (B), the Noctalia profile (C).
- The roadmap items of "dots for everyone" that are not needed to stand on its own: `preview`, `doctor`, recipes,
  `add <git-url>` cloning, local/generated files, uwsm, CI. They stay on the roadmap.
- Any change to how a switch works. The engine (plan, write-ahead record, stash, lock, recovery) moves as it is.

## 1. Repo and names
`~/Documents/projects/kigae`, `github.com/Izuulo/kigae`, MIT (dots came from MIT yomichi). The history of the dots
files is kept: yomichi was cloned to a scratch folder and filtered with `git filter-repo` to the dots paths
(never run on yomichi itself). The private dots docs were copied, not committed, into `docs/private/`.

Layout once part A is done:
```
bin/kigae                     the command (was bin/dots)
bin/kigae-session             the session loop (was bin/yomichi-session)
lib/kigae/*.sh                modules, after the split (§6)
share/kigae/switcher/shell.qml          the "Switching to …" overlay (was shell/switcher/shell.qml)
share/kigae/session/user-session.sh     example greetd hook (from tsukiyo's login/greeter/user-session.sh)
share/kigae/session/kigae-hyprland.desktop   session entry for other display managers
examples/minimal/kigae.profile          a commented example profile
tests/                         kigae.test.sh, kigae-safety.test.sh, kigae-nested.sh, kigae-safe.sh,
                               session.test.sh, lib/sandbox.sh
Makefile                       `make link` (symlinks into ~/.local/bin, for development), `make install PREFIX=…`
README.md, LICENSE, .githooks/pre-commit, .gitignore (.claude/, docs/private/)
docs/specs/, docs/plans/       public design docs
```

Renames:

| Was | Now |
|---|---|
| `dots`, `yomichi-session` | `kigae`, `kigae-session` |
| `~/.local/state/yomichi/dots` | `${XDG_STATE_HOME:-~/.local/state}/kigae` |
| `~/.config/dots/config` | `${XDG_CONFIG_HOME:-~/.config}/kigae/config` |
| `$DOTS_HOME` (`~/.local/share/dots`) | `$KIGAE_HOME` (`${XDG_DATA_HOME:-~/.local/share}/kigae/sources`) |
| `YOMICHI_SESSION` | `KIGAE_SESSION` |
| `$YOMICHI` in profiles | gone: sources are relative to the profile's root (§2) |
| every `DOTS_*` variable (`DOTS_YES`, `DOTS_FAULT`, `DOTS_TRACE`, …) | `KIGAE_*` |
| default base `yomichi` when no config | always `home` ("Your setup") when no config |

User-facing messages say `kigae`. Help text and the README describe kigae on its own; yomichi and tsukiyo appear
only as an example of a base plus a profile.

## 2. Profiles and their roots
**Where a profile file lives:** in its desktop's own repo, as `kigae.profile` at the top, or as
`kigae/<name>.profile` when one repo holds several desktops.

**How kigae finds it:** only through `~/.config/kigae/profiles/<name>`, a symlink to that file (a plain file there
also works, for profiles that have no repo).
- `kigae add <file|folder>` checks the profile (format, name, paths, sources, as `validate` does today), refuses
  a name that is taken, and creates the link. Given a folder, it looks for `kigae.profile`, then
  `kigae/*.profile` (and asks which when there are several).
- `kigae remove <name>` removes the link (never the file), refused while that profile is active.
- `kigae list` shows each profile with its root.

**Root:** the folder a profile's sources must stay inside.
- Default: the git toplevel of the profile file after resolving the link; the file's own folder when it is not in a
  git repo.
- `root=<path>` overrides it (relative to the profile file, or `~/…`). Used when a profile sits apart from its
  files.
- A source is either relative (`config/hypr`, resolved against the root) or starts with `$KIGAE_HOME/`. No other
  absolute form and no other variable is accepted. Whatever a source resolves to (after following links) must be
  inside the root or `$KIGAE_HOME`, else the profile is refused, as today.
- Path validation is unchanged except "the repo" becomes "any installed profile's root": a profile path may not
  overlap its own root, another profile's root, `$KIGAE_HOME`, kigae's state or its config, or kigae itself: a
  checkout as a whole (it has `.git`), an install only its own files (`$PREFIX/bin/kigae`, `bin/kigae-session`,
  `lib/kigae`, `share/kigae`), since `PREFIX=~/.local` holds `~/.local/share`.
- `kigae add` takes the lock, creates the link with `ln -sT` (never over a name that appeared meanwhile), and
  refuses a profile whose root would make another installed profile's paths invalid. `restore-backup` checks a
  manifest's paths by their shape and kigae's own folders only, not today's roots.

**Format:** today's `key=value` lines plus `<path under $HOME>  <source>` lines, with three changes:
- Keys: `name`, `requires`, `ready`, `check`, `stop`, `root`, `install`. **Any other key is an error** naming the
  line, so a typo can't pass silently.
- `install=<script>` (relative to the root) replaces the `profiles/<name>.install` file next to the profile;
  `kigae install <p> [args]` runs it.
- `check=` lines and the install script run from the root as the working folder. Each `check=` line gets
  `$KIGAE_CHECK_TIMEOUT` seconds (30); between two Hyprland runs there is no compositor to wait for.

**The base** stays "your own setup": it owns no paths. It may have a profile file (pathless, for its `ready=` and
title), as tsukiyo's will, or none (`home`).

**Secrets gate becomes opt-in.** The check that saved logins (`org.freedesktop.secrets`) are served by KWallet's
ksecretd is specific to one machine. It runs only when `~/.config/kigae/config` has `secrets=ksecretd` (the
expected owner's process name). `kigae secrets [--fix]` stays as a command. The machine this came from gets
`secrets=ksecretd` in its config during the migration (§4), so its behaviour doesn't change.

## 3. Session and login
- `bin/kigae-session` is today's loop with the new names: repair before every start, apply a pending switch, fall
  back to the base after a quick crash right after a switch, give up after three instant exits. Every kigae call it
  makes runs under `timeout -k 30 900` (`KIGAE_STEP_TIMEOUT`, `KIGAE_STEP_KILL`), so Hyprland always starts.
- `share/kigae/session/user-session.sh` is the hook a login screen should run: `~/.local/bin/kigae-session`
  (`make install` rewrites that to `$PREFIX/bin`), else the one on `PATH`, and plain `start-hyprland` if there is
  none or it fails within 5 s. The README shows it for greetd (one word on purpose: greetd
  0.10 joins the command with spaces), the `.desktop` entry for other display managers (installing it into
  `/usr/share/wayland-sessions/` needs root once; the README prints the line), and running `kigae-session` from a
  tty.
- Without the loop, `kigae switch` refuses and points at `--relogin` (unchanged).
- `tests/session.test.sh`: the loop with a fake Hyprland (pending switch applied, quick crash falls back, three
  quick exits give up, clean logout ends it) and the hook's fallback to `start-hyprland`, inside the sandbox.

## 4. Migration on the machine this came from
Order matters: the login must work at every step.
1. **kigae works on its own**: tests green from its checkout (§5). Nothing live changes yet.
2. **State and config move**, once, by `kigae migrate` (also run by any kigae command that finds the old state and
   no new one): under the old lock, and only when nothing is unfinished and no profile is active (no `applied-*.tsv`),
   rename `~/.local/state/yomichi/dots` to `~/.local/state/kigae` and leave a symlink at the old path; copy
   `~/.config/dots/config` to `~/.config/kigae/config`. Otherwise it refuses and says why (`dots repair` or switch to
   the base first). Records store the stash location of each original as an absolute path inside the state folder,
   so migration rewrites the old prefix to the new one in every record left on disk (`forgotten/` holds one, the
   retired caelestia record, whose stash is kept); the symlink at the old path is a second safety net for anything
   missed. Active records can't exist at that point (refused above).
3. **Commands repointed**: `make link` puts `kigae` and `kigae-session` into `~/.local/bin`. `~/.local/bin/dots`
   and `~/.local/bin/yomichi-session` become one-line shims that exec the kigae commands, so the keybinds
   (Super+Ctrl+Alt+Y/T, which call `dots`) and tsukiyo's current greeter hook (which calls `yomichi-session`) keep
   working.
4. **Profiles move**, each in a PR in its own repo:
   - tsukiyo: `kigae.profile` (pathless base, `ready=^caelestia-`), keybind calls `kigae`, greeter hook
     `login/greeter/user-session.sh` calls `kigae-session` with the same fallback, `login/greeter/sync.sh` run
     after merging.
   - yomichi: `kigae.profile` with its 20 paths as root-relative sources, keybind calls `kigae`, `bin/dots` and
     `bin/yomichi-session` replaced by pointers to kigae (and the dots tests removed from yomichi).
   - `kigae add ~/tsukiyo` and `kigae add ~/yomichi`; `base=tsukiyo` and `secrets=ksecretd` in the config.
5. **Shims removed** once both PRs are merged and the greeter is synced.

Before any real switch after the migration, Finn runs `kigae plan yomichi`, `kigae check yomichi` and
`tests/kigae-safe.sh --nested`, which must end with "unchanged". Real switches and logouts are only done by Finn.

## 5. Testing
- The suites move under their new names and must pass at today's counts at least: kigae (was dots) 61/61, safety
  128/128, plus the greeter hook. They run in the bubblewrap sandbox (`tests/lib/sandbox.sh`: real home hidden and
  read-only, no session bus or Hyprland socket, own PID namespace) as now.
- New checks:
  - `add`/`remove`: links created and removed, names taken refused, a folder with several profiles, removing the
    active profile refused.
  - Roots: relative sources resolve against the root; a source escaping the root (`../`, a symlink out of it) is
    refused; `root=` honoured; a profile path overlapping any profile's root refused.
  - Format: an unknown key refused with its line; `install=` run from the root.
  - Secrets gate: off without `secrets=`, on with it.
  - Migration: old state moved and linked; refused while a profile is active or a switch is unfinished; run twice
    is a no-op; a switch round trip after migrating restores the fake home byte for byte.
  - Session loop and hook (§3).
- `tests/kigae-nested.sh` no longer reads yomichi's `hyprland.lua`: the fake monitors take their names, modes,
  scales and positions from the live session's `hyprctl monitors -j`, and the check reports where the nested
  profile sets them differently (a warning, since a profile may want that).
- `tests/kigae-safe.sh` fingerprints the live setup before and after (every profile path, the top of `~/.config`,
  the state folder, and `git status` of every installed profile's root) and fails if anything changed.

## 6. The split (after the move, separate commits)
`bin/kigae` stays the entry point (argument parsing and the command table) and sources modules from
`lib/kigae/` (found next to the script, or `$PREFIX/lib/kigae` when installed):

| Module | Holds |
|---|---|
| `common.sh` | messages, paths, small helpers (`die`, `under`, `exists`, `put`) |
| `profiles.sh` | finding profiles, roots, parsing, `validate`, `add`/`remove` |
| `plan.sh` | the predicted view, `plan_leave`/`plan_enter`/`plan_switch`, rendering |
| `txn.sh` | lock, write-ahead record, `activate`/`deactivate`, `restore_entry`, recovery, stash |
| `backup.sh` | manifests, backups, `verify`, `restore-backup`, `forget` |
| `session.sh` | overlay, loop detection, exiting Hyprland, `stop=` apps, the secrets gate |

One module per commit, with the full suites run before each. No behaviour changes in these commits.

## 7. Repo hygiene
- `.githooks/pre-commit` (from yomichi, adapted): refuses `docs/private/`, `.claude/` and agent files; refuses
  added lines containing the home path, the user name, the git email or private-network IPs (tests excepted); runs
  gitleaks. Enabled per clone with `git config core.hooksPath .githooks` (the README says so, `make link` does it).
- Committed files use `$HOME` or `~`, never a literal home path.
- Commits: named paths only (`git commit -- <paths>`), `Area: what changed` messages, tests before each commit.
  Risky pieces (session loop, migration) on branches with PRs; nothing is merged without Finn's OK.
- Creating `Izuulo/kigae` on GitHub is done by Finn (auto mode can't): once the local repo is ready, the line is
  `gh repo create Izuulo/kigae --public --source . --push` run from the checkout.

## Risks
- **Login lockout** during the migration: avoided by the order in §4 (shims before any profile or greeter
  change) and the hook's fallback to plain `start-hyprland`, which is never removed.
- **Records pointing into the old state folder** after the move: rewritten by the migration, with the symlink at the
  old path as a fallback; covered by the migration test and checked once more by `kigae status` right after.
- **Two copies of the code** while yomichi still has `bin/dots`: the shims in `~/.local/bin` decide which runs, and
  yomichi's copy is removed in its PR (§4.4).
- **Another agent session in `~/tsukiyo`**: changes there go on a branch in a worktree, never on the checkout's
  `main`, and never sweep in its uncommitted files.

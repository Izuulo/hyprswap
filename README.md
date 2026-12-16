# hyprswap

hyprswap switches your whole Hyprland desktop between setups with one command, and puts everything back exactly as
it was when you leave one. (It used to be called kigae; see [Renamed from kigae](#renamed-from-kigae).)

A desktop lives in its own repo and describes itself in one file, a *profile*: which of its folders replace which
paths under `~/.config` and `~/.local/share`. Your own setup (what you had before hyprswap) is the *base*. Switching
links the profile's folders into place, moves what was there aside (never deletes it), and restarts Hyprland on the
new desktop without logging out. Switching back undoes all of it.

```sh
hyprswap add <repo>         # check a desktop's profile and register it (once per desktop)
hyprswap plan <name>        # what a switch would do, in plain words; changes nothing
hyprswap switch <name>      # "Switching to ..." overlay, then Hyprland restarts on that desktop
hyprswap switch <base>      # back to your own setup
```

See `hyprswap --help` for every command (`list`, `status`, `check`, `verify`, `repair`, `forget`, ...).

## Install

Needs bash, coreutils (`timeout` included), flock, tar, find and sha256sum. Optional: `qs` (Quickshell) draws the
"Switching to ..." overlay (without it, a switch is silent), and `jq` lets the windows slide off before it.
`bubblewrap` is needed to run the tests.

```sh
git clone https://github.com/Izuulo/hyprswap
cd hyprswap
make link                      # symlinks hyprswap and hyprswap-session into ~/.local/bin
# or: make install              # copies bin/, lib/ and share/ into PREFIX (default ~/.local)
```

`make link` is for working on hyprswap: it also turns on the repo's pre-commit hook (`git config core.hooksPath
.githooks`), which refuses personal details and runs gitleaks, so contributors need gitleaks installed. Plain users
can use `make install`.

Make sure `~/.local/bin` (or `$PREFIX/bin`) is on your `PATH`. Then add your desktops' profiles and, once, record
your own setup:

```sh
hyprswap add <repo>         # one per desktop, see Profiles below
hyprswap init               # writes ~/.config/hyprswap/config, takes a manifest and a backup of your current setup
```

Run `hyprswap init` after `hyprswap add`: the manifest and the backup cover the paths the installed profiles can take
over, so a profile added later is not in them. (A profile's own paths are also backed up before its first switch.)
Re-run `hyprswap init` on your own setup after adding profiles to refresh both. `hyprswap init --base <name>` names your
own setup (default `home`, shown as "Your setup").

## Login: the session loop

`hyprswap switch` restarts Hyprland without logging out, and that needs something that runs Hyprland in a loop:
`hyprswap-session`. Your login screen starts it instead of `start-hyprland`. It repairs an interrupted switch before
every start and applies a pending switch when Hyprland exits. It goes back to your own setup when Hyprland exits
non-zero or within 5 s of starting (`HYPRSWAP_QUICK`), within 20 s (`HYPRSWAP_CRASH_WINDOW`) of a switch that
`hyprswap confirm` hasn't confirmed yet, and gives up (back to the login screen) after three instant exits in a row.
Each hyprswap call it makes has a time limit (15 min, `HYPRSWAP_STEP_TIMEOUT`), and each `check=` line one of its own
(30 s, `HYPRSWAP_CHECK_TIMEOUT`), so Hyprland always starts.

- **greetd:** copy `share/hyprswap/session/user-session.sh` somewhere the greeter can run it and use that path as the
  session command. It runs `~/.local/bin/hyprswap-session` (`make install` points it at `$PREFIX/bin` instead), else
  the `hyprswap-session` on `PATH`, and plain `start-hyprland` when there is none or it fails within 5 seconds, so a
  broken loop can't lock you out. Keep the command one word: greetd 0.10 joins it with spaces before handing it to
  `sh`, so `sh -c '...'` falls apart.
- **Other display managers:** install the session entry once (needs root):
  `sudo install -m644 share/hyprswap/session/hyprswap-hyprland.desktop /usr/share/wayland-sessions/`
  and pick "Hyprland (hyprswap)" at the login screen. It runs `hyprswap-session`, which must be on the `PATH` the login
  screen uses. This entry has no fallback of its own: if the loop is broken, pick the plain "Hyprland" entry.
- **From a tty:** run `hyprswap-session` instead of `start-hyprland`.

**If a desktop keeps failing.** The loop only goes back on its own right after a switch. A profile whose Hyprland
breaks later (or one plain `start-hyprland` keeps starting, since it uses the same links) is undone from a text
console: press Ctrl+Alt+F2 (or another free one), log in, and run `hyprswap switch <base> --now` (`hyprswap list --names`
prints the base first). It needs no compositor: it puts your own setup back and only skips the Hyprland reload. Then
log out of the console and log in at the login screen again.

Without the loop, `hyprswap switch <name>` refuses. `hyprswap switch <name> --relogin` applies the switch now and logs you
out; log back in to land on the new desktop. `hyprswap switch <name> --now` only relinks the configs and reloads
Hyprland (for repairs: the old desktop's apps keep running).

## Profiles

A profile is a file in `~/.config/hyprswap/profiles/`, usually a link to the `hyprswap.profile` at the top of its
desktop's repo (or `hyprswap/<name>.profile` when one repo holds several desktops). hyprswap finds profiles only there.

```sh
hyprswap add <file|folder> [--as <name>]   # check the profile, then link it in. A folder: its hyprswap.profile, or the
                                        # only hyprswap/*.profile.
hyprswap remove <name>                     # drop the link (the profile's file stays); refused while it is active
hyprswap list [--names]                    # profiles with their roots, * = current (--names: just the names)
hyprswap ls                                # short list, each with its shell: * noctalia (noctalia)
hyprswap which <name>                      # the profile's file and its root, tab-separated
```

**Name.** The profile's name is, unless `--as <name>` says otherwise: the name of the root's folder for a
`hyprswap.profile`, `<n>` for a file called `<n>.profile`, and the file name for any other file.

**Root.** The folder a profile's sources must stay inside: the git toplevel of the profile file (after following the
link), or the file's folder when it isn't in a git repo. `root=<path>` (relative to the file, or `~/...`) overrides
it. A source is relative to the root, or starts with `$HYPRSWAP_HOME/` for files fetched elsewhere (`$HYPRSWAP_HOME`
defaults to `~/.local/share/hyprswap/sources`). Whatever a source resolves to, after following links, must be inside
the root or `$HYPRSWAP_HOME`.

**Format.** `key=value` lines, then `<path under your home>  <source>` lines. Any other key is an error that names
the line, so a typo can't pass silently.

| Key | Meaning |
|---|---|
| `name` | the title shown in the overlay and in `hyprswap list` |
| `requires` | commands that must exist before a switch (`hyprswap check` says which are missing) |
| `ready` | regex for the layer-shell namespace that shows the desktop is up; the overlay waits 20 s for it |
| `stop` | `pgrep -f` pattern (6+ characters) for this desktop's apps that outlive Hyprland; ended when you leave |
| `check` | a command that must succeed before switching here; runs from the root, 30 s at most. May repeat |
| `install` | a script, relative to the root, that fetches what the desktop needs (`hyprswap install <name> [args]`) |
| `root` | override of the root, see above |
| `shell` | the desktop shell `hyprswap ls` shows in brackets; without it, `caelestia` or `noctalia` when `ready`/`requires` names one |

`examples/minimal/hyprswap.profile`, with every key explained (`root=.` is there because the example sits inside
hyprswap's own checkout; drop it when the file is at the top of its own repo):

```
name=Minimal example
root=.
requires=Hyprland
ready=^waybar$
.config/waybar   waybar
.config/hypr     hypr
```

When `ready=` shows up the overlay confirms the switch; when it doesn't, hyprswap goes back to your setup. `install=`
runs from the root too.

Paths must be under `~/.config/` or `~/.local/share/`, must not contain `..`, must not overlap each other, hyprswap's
state or config, hyprswap itself (a checkout as a whole; an install only its own `bin/hyprswap*`, `lib/hyprswap` and
`share/hyprswap`), `$HYPRSWAP_HOME` or any installed profile's root, and are never written through a symlinked folder.
`hyprswap add` refuses a profile whose root would cover another profile's paths.

**Example: a base and a profile.** One real arrangement: the base is a Caelestia-based desktop that its own installer
links into `~/.config`, so hyprswap's base for it is a profile with no paths (just a `ready=` and a title). A second
desktop, in its own repo, is a profile laid over it. `hyprswap switch` between the two undoes one and links the other,
and recovery always lands on the base.

## Your setup is the base

- The base is whatever you had before hyprswap. It owns no paths, switching to it undoes the active profile, and every
  recovery lands on it. Its name is in `~/.config/hyprswap/config` (`base=<name>`, written by `hyprswap init`; change it
  with `hyprswap init --base <name>`). Without a config the base is `home`, shown as "Your setup". A profile that owns
  paths can't be the base. It may have a pathless profile file, for its `ready=` and title.
- `hyprswap init` writes the config, creates the state folders, and takes a **manifest** of every path the installed
  profiles can take over (and the folders on the way to them): one line per path and per file inside a real
  folder, with its type, mode, link target and sha256. It also makes a **backup**: a `tar --xattrs` of those paths,
  links stored as links, in `~/.local/state/hyprswap/backups/<date>-init.tar` (folder mode 700). Before a profile's
  first switch, its paths get the same treatment (`<date>-first-<profile>.tar`). Backups are kept.
- `hyprswap verify` (on the base) compares your home with the latest manifest and lists every difference: your own
  edits show up there, and so would a hyprswap bug. Exit 0 when nothing differs, 1 when something does.
- `hyprswap restore-backup <file>` is the last resort, for when the stash itself is lost: on the base, it lists the
  paths, asks, moves what is there now into the stash (never deletes it) and unpacks the backup's copies, then checks
  them against the manifest. Without a terminal it refuses unless given `--yes`.

## Safety model

- **Plans.** One function, `plan`, decides every step of a switch from what is on disk now: put back what the current
  profile changed (relink, remove, move back from the stash, remove an empty folder, or keep a path you changed
  since), create missing folders, put real files and folders aside, link. The switch only carries out those lines,
  so `hyprswap plan <name>` and `hyprswap switch <name> --dry-run` show exactly what will happen, including the second
  half of a switch from one profile to another, and say why when the switch would be refused (non-zero exit).
  `plan --raw` prints one tab-separated line per step. From a terminal, `hyprswap switch` shows the plan and asks
  `Switch? [y/N]`; `--yes` (or `HYPRSWAP_YES=1`) skips that. Key binds, the overlay and the session loop have no
  terminal, so they never ask.
- **Write-ahead record.** Each change to a path is first appended to `applied-<profile>.tsv` in the state folder
  (path, what was there, where the original went, the link's source), then made. Every step is a single rename, and
  undoing a record is idempotent: it works whether the step it describes happened or not.
- **Stash.** Originals that are real files or folders are moved, never copied or deleted, into
  `~/.local/state/hyprswap/stash`, and moved back when you leave the profile.
- **Lock.** One lock serializes every run, so a double key press can't overlap two switches.
- **Recovery.** While a switch runs, a `txn` marker exists. If it is still there later (crash, kill, power cut, an
  error), the next hyprswap run puts everything back to the base first, as does the session loop before it starts
  Hyprland. `hyprswap repair` does it on the spot and `hyprswap status` says when a switch is unfinished.
- **Validation.** Profile paths and sources are checked before anything moves (see Profiles). A path that can't be
  moved (permissions, another filesystem) refuses the switch, and so does a path that already points at the profile
  without a record (a lost state file), so a profile's own links can never be saved as "originals".
- **Checks.** Every switch first runs `hyprswap check <profile>`: `requires=` commands exist, the profile's Hyprland
  config parses in a throwaway `$HOME`, and every `check=` line passes. A refused switch changes nothing. After the
  switch the overlay waits for the `ready=` layer; if it doesn't show up in 20 s, hyprswap goes back to your setup after
  10 s (Esc stays). Hyprland exiting non-zero or within 5 s of starting, within 20 s of a switch that isn't
  confirmed yet, also goes back, and three instant exits in a row end the loop instead of spinning (see Login).
- **`stop=`.** Apps a profile starts that outlive Hyprland are ended when you leave that profile.
- **Saved logins gate (opt-in).** With `secrets=<owner>` in `~/.config/hyprswap/config` (for example
  `secrets=ksecretd`), a switch is refused while anything else than that process, or nothing, serves
  `org.freedesktop.secrets`; `hyprswap confirm` warns after a switch, `hyprswap secrets` shows who serves them, and for
  `ksecretd` `hyprswap secrets --fix` stops the other owner and starts KWallet's daemon directly (the wallet is then
  locked until an app asks for your password). Without that line, the check is off.
- **`hyprswap forget <profile>`.** When something else (a desktop's own installer, say) has relinked a profile's
  paths, `forget` stops tracking it. It changes nothing on disk; the stash and the old record are kept, in
  `forgotten/` in the state folder.

## Testing

Every test sandboxes itself with bubblewrap, so nothing a test does can reach your live home, desktop or login.

```sh
make test                        # every tests/*.test.sh, each in its own sandbox
tests/hyprswap-safe.sh              # all of that, plus checks against your real profiles (read-only, see below)
tests/hyprswap-safe.sh --nested     # also starts each profile's whole Hyprland as a nested window
```

- **The suites** (`tests/*.test.sh`) source `tests/lib/sandbox.sh`: the real home is hidden behind an empty tmpfs
  (read-only), `/tmp` and `/run/user` are fresh (no session bus, no Hyprland socket), PID, IPC, network and UTS
  namespaces are their own (`kill` and `pkill` only see the test's own processes), and hyprctl, notify-send, qs,
  systemd-run and busctl are stubs. The safety suite compares full snapshots of a realistic fake home (modes, links,
  contents) and makes every step of a switch fail, get SIGTERM and get SIGKILL in turn
  (`HYPRSWAP_FAULT=fail@N|term@N|kill@N`), checking the home ends up byte-identical. It also checks that the plan
  equals the steps carried out (`HYPRSWAP_TRACE=<file>`), that a dry run changes nothing, and that a backup restores
  the fake home byte for byte.
- **`tests/hyprswap-safe.sh`** is the one to run before a real switch. Anything that has to *read* the real home (your
  profiles' `hyprswap check`, the nested tier) runs under `tests/lib/overlay.sh`: bubblewrap with a throwaway overlay
  over `$HOME`, so every write lands in an invisible tmpfs and vanishes. A fingerprint of your live setup is taken
  before and compared after, and the script ends with "unchanged" when nothing moved. It exits non-zero if a profile
  would be refused or a test fails.
- **`safe_check=` lines.** Extra checks for your machine (a login screen's own test, say) go in
  `~/.config/hyprswap/config` as `safe_check=<command>` lines; `hyprswap-safe.sh` runs each one as a step, inside the
  overlay sandbox too. There, like each profile's `hyprswap check` (and its `check=` lines), they run with no network,
  no system or session bus, no `/run/user` and a minimal `/dev`, so a check that needs any of those fails here.
- **`--nested`** runs `tests/hyprswap-nested.sh <profile>` for each profile: its whole Hyprland as a window on
  workspace 5 (no focus), inside the overlay sandbox, with a throwaway `$HOME`, its own runtime dir and session bus,
  and a deny-list for startup commands that reach outside. It checks that the config loads, the monitor rules apply,
  the `ready=` layer shows up, every script a bind runs exists and no key is bound twice, then does a `--now` round
  trip base -> profile -> base inside it.

## Renamed from kigae

hyprswap was called kigae. Nothing needs doing by hand: the first hyprswap command (or the session loop) moves
`~/.local/state/kigae` to `~/.local/state/hyprswap` and `~/.config/kigae` to `~/.config/hyprswap`, once, leaving a
link at each old path, and rewrites the stash paths inside the records it moves. It does this with a profile active
or a switch pending too, since the same program carries on with them. A `~/.local/share/kigae/sources` folder stays
where it is and is used as `$HYPRSWAP_HOME`.

For one release the old names keep working, so desktop repos, keybinds and the login screen need no change yet:

- `kigae` and `kigae-session` are links to `hyprswap` and `hyprswap-session` (in the checkout, and from
  `make link` / `make install`); the greeter's `user-session.sh` and the "Hyprland (kigae)" session entry keep working.
- `KIGAE_*` variables count when the matching `HYPRSWAP_*` one isn't set.
- `hyprswap add <folder>` finds a `kigae.profile` (or `kigae/*.profile`), and `$KIGAE_HOME/` works in source lines.
  Check and install scripts get `KIGAE_ROOT` and `KIGAE_HOME` next to the `HYPRSWAP_*` ones.

Rename `kigae.profile` to `hyprswap.profile` and `kigae` calls to `hyprswap` in your desktops when convenient.

## License

MIT, see `LICENSE`.

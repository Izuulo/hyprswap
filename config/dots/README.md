# dots: desktop profiles

Switch the whole desktop between setups with one command. On this machine the base (your everyday desktop) is
[tsukiyo](https://github.com/Izuulo/tsukiyo), the Caelestia-based desktop linked by its own `install.sh`, and
`yomichi` (this repo) is a profile laid over it:

```sh
dots init --base tsukiyo # once: name the base and record it (a manifest and a backup of every path a profile can take over)
dots plan yomichi        # what a switch would do, in plain words; changes nothing
dots switch yomichi      # "Switching to yomichi" overlay, Hyprland restarts with its configs (Super+Ctrl+Alt+Y in tsukiyo)
dots switch tsukiyo      # back to the base (Super+Ctrl+Alt+T in yomichi)
dots forget <profile>    # a profile's paths were relinked by something else (its own installer): stop tracking it
dots list | dots status
```

The `caelestia` profile is gone: tsukiyo replaced it (its shell, hooks and `bin/qs` wrapper live there now).

Your setup is the base:
- The base is whatever you had before dots: it owns no paths, switching to it undoes the active profile, and every
  recovery lands on it. Its name is in `~/.config/dots/config` (`base=<name>`, written by `dots init`, change it
  with `dots init --base <name>`). Without a config it is `yomichi` when a profile of that name exists (installs from
  before `dots init`), otherwise `home`, shown as "Your setup". A profile that owns paths can't be the base.
- `dots init` writes the config, creates the state folders, takes a **manifest** of every path the installed profiles
  can take over (and the folders on the way to them): one line per path and per file inside a real folder, with its
  type, mode, link target and sha256. It also makes a **backup**: a `tar --xattrs` of those paths, links stored as
  links, in `~/.local/state/yomichi/dots/backups/<date>-init.tar` (folder mode 700). Before a profile's first switch,
  its paths get the same treatment (`<date>-first-<profile>.tar`). Backups are kept.
- `dots verify` (on the base) compares the home with the latest manifest and lists every difference: your own
  edits show up there, and so would a dots bug. Exit 0 when nothing differs, 1 when something does.
- `dots restore-backup <file>` is the last resort, for when the stash itself is lost: on the base, it lists the
  paths, asks, moves what is there now into the stash (never deletes it) and unpacks the backup's copies, then checks
  them against the manifest. Without a terminal it refuses unless given `--yes`.

Plans:
- One function, `plan`, decides every step of a switch from what is on disk now: put back what the current profile
  changed (relink, remove, move back from the stash, remove an empty folder, or keep a path you changed since),
  create missing folders, put real files and folders aside, link. The switch itself only carries out those lines,
  so `dots switch <p> --dry-run` and `dots plan <p>` show exactly what will happen, including the second half of a
  switch from one profile to another, and say why when the switch would be refused (exit non-zero then).
  `dots plan <p> --raw` prints the steps one tab-separated line each.
- `dots switch` from a terminal shows the plan and asks `Switch? [y/N]`; `--yes` (or `DOTS_YES=1`) skips that. Key
  binds, the overlay and the session loop have no terminal, so they never ask.

How it works:
- The login screen (tsukiyo's `login/greeter/user-session.sh`) starts `bin/yomichi-session`, which runs Hyprland in a
  loop; when the loop is missing or fails at once it starts plain Hyprland. `dots switch` asks the loop to
  swap profiles and exits Hyprland; the loop relinks the configs and starts Hyprland again, so there is no logout.
  Without the loop, `dots switch` relinks and logs out instead; log back in to land in the new profile.
- A profile (`profiles/<name>`) lists the paths under `$HOME` it takes over. The base (`tsukiyo` here) owns none: it
  is what its own installer set up. Switching remembers what each path was (link, real folder, or nothing) and restores
  exactly that when you leave. Real files are moved to `~/.local/state/yomichi/dots/stash`, never deleted.
- Every change is written to `applied-<profile>.tsv` before it is made, and each one is a single rename, so a switch
  that fails, is killed or loses power half way can always be undone: the next `dots` run (or the session loop
  before it starts Hyprland) puts everything back to the base. `dots repair` does it on the spot, and
  `dots status` says when a switch is unfinished. One lock keeps two runs (a double key press) from overlapping.
- Profile paths are checked before anything moves: only under `~/.config/` or `~/.local/share/`, no `..`, no
  overlaps with each other, the repo, `$DOTS_HOME`, dots' state or its config, never written through a symlinked folder, and
  sources only from the repo or `$DOTS_HOME`. A path that can't be moved (permissions, another filesystem) refuses
  the switch, and so does a path that already points at the profile without a record (a lost state file), so a
  profile's own links can never be saved as "originals".
- Safety nets: every switch first runs `dots check <profile>` (its Hyprland config must parse in a throwaway
  `$HOME`, and every `check=` line in the profile must pass), so a refused switch changes nothing. After the
  switch the overlay waits for the profile's `ready=` layer; if it doesn't show up in 20 s, it goes back to
  the base after 10 s (Esc stays). Hyprland exiting within 5 s of a switch also goes back, and three instant
  exits in a row end the loop instead of spinning. Without the loop, `dots switch` refuses instead of logging out.
- `stop=` lines name the apps a profile starts that outlive Hyprland; they are ended when you leave it.
- Saved logins (`org.freedesktop.secrets`) must stay with KWallet's ksecretd in every profile. A switch is refused
  while anything else (or nothing) answers for them, `dots confirm` warns after a switch, and
  `dots secrets --fix` hands the name back (it stops the other owner and starts ksecretd directly; the wallet is
  then locked until the next app asks for your password). tsukiyo's `checks/check-execs.sh` loads Caelestia's
  Hyprland config with a fake `hl` and refuses if it would start gnome-keyring or polkit-gnome.
- Caelestia's shell needs upstream Quickshell, which the system `qs` (`noctalia-qs`, needed by skwd-wall and every
  yomichi shell) is not. tsukiyo builds it (`scripts/build-quickshell.sh`) and its `bin/qs` wrapper sends
  `qs -c caelestia …` there and everything else to `/usr/bin/qs` (tested by tsukiyo's `tests/qs-wrapper.test.sh`).
- Keybinds: `config/hypr/binds-shared.lua` holds the keys every profile shares (apps, Spotlight, windows,
  workspaces, screenshots, media). yomichi's `hyprland.lua` loads it, tsukiyo keeps its own copy in `hypr/shared/`; each of its
  binds replaces the profile's own bind on the same keys, and Caelestia's features that lived there move to other keys
  in `caelestia/hypr-vars.lua` (launcher Super+Shift+Space, sidebar Super+Alt+N, Ctrl+Print, Super+Ctrl+Shift+S,
  Super+Ctrl+V, and Ctrl+Super+S/M/D/Escape for its launching special workspaces). Spotlight's guide reads the shared file too.

Testing without risking the login: `tests/dots-safe.sh` runs the greeter command the way greetd does (the test of
whichever repo `~/.config/quickshell/greeter` links into), the
session loop with a fake Hyprland, the switch safety suite, and `dots check` for every profile, then confirms a
fingerprint of the live setup didn't change. Nothing it does touches the desktop. `tests/dots.test.sh` and
`tests/dots-safety.test.sh` run inside a bubblewrap sandbox (`tests/lib/sandbox.sh`): the real home is hidden and
read-only, there is no session bus or Hyprland socket, and kill/pkill only see the test's own processes. The safety
suite compares full snapshots of a realistic fake home (modes, links, contents) and makes every step of a switch fail,
get SIGTERM and get SIGKILL in turn (`DOTS_FAULT=fail@N|term@N|kill@N`), checking the home ends up byte-identical.
It also checks that the plan equals the steps carried out (`DOTS_TRACE=<file>` logs them) for every kind of switch,
that a dry run changes nothing at all, that a backup restores the fake home byte for byte, that `dots verify` finds
injected changes, the confirm prompt (through a pseudo-terminal), and a setup with `base=home` and no yomichi profile.
`tests/dots-safe.sh --nested` adds the nested tier: `tests/dots-nested.sh <profile>` starts the profile's whole
Hyprland as a window on workspace 5 (no focus), with a throwaway `$HOME` holding the live base's links with the profile's laid over them, its own
`XDG_RUNTIME_DIR` and session bus, stub `pkill`/`systemctl`, and a deny-list for startup commands that reach outside
(keyrings, polkit, hypridle, wallpaper hooks, ...). It gives the nested instance headless monitors named like the real
ones, and checks:
  - the config loads
  - the monitor rules apply
  - the profile's `ready=` layer shows up
  - every script a bind runs exists
  - no key is bound twice

  `--shot` keeps screenshots, `--exec CMD` runs a command against the nested instance (for reproducing bugs). With
  `--nested`, `dots-safe.sh` also does a `--now` round trip base -> each profile -> base inside a nested base. The
  nested links point into the real repos, so a shell that keeps running across a `--now` relink can write generated
  files there (Caelestia's scheme into `config/hypr/scheme/`); the live-setup fingerprint at the end catches that.

The overlay is `shell/switcher/shell.qml`. Tests: `tests/dots.test.sh`.

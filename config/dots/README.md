# dots: desktop profiles

Switch the whole desktop between this repo (`yomichi`) and another setup such as
[Caelestia](https://github.com/caelestia-dots/caelestia) with one command:

```sh
dots install caelestia   # clone Caelestia into ~/.local/share/dots, list missing packages
dots switch caelestia    # "Switching to Caelestia" overlay, Hyprland restarts with its configs
dots switch yomichi      # back (Super+Ctrl+Alt+Y inside Caelestia, Super+Ctrl+Alt+C in yomichi goes there)
dots list | dots status
```

How it works:
- The login screen starts `bin/yomichi-session`, which runs Hyprland in a loop. `dots switch` asks the loop to
  swap profiles and exits Hyprland; the loop relinks the configs and starts Hyprland again, so there is no logout.
  Without the loop, `dots switch` relinks and logs out instead; log back in to land in the new profile.
- A profile (`profiles/<name>`) lists the paths under `$HOME` it takes over. `yomichi` owns none: it is what
  `install.sh` set up. Switching remembers what each path was (link, real folder, or nothing) and restores
  exactly that when you leave. Real files are moved to `~/.local/state/yomichi/dots/stash`, never deleted.
- Every change is written to `applied-<profile>.tsv` before it is made, and each one is a single rename, so a switch
  that fails, is killed or loses power half way can always be undone: the next `dots` run (or the session loop
  before it starts Hyprland) puts everything back to `yomichi`. `dots repair` does it on the spot, and
  `dots status` says when a switch is unfinished. One lock keeps two runs (a double key press) from overlapping.
- Profile paths are checked before anything moves: only under `~/.config/` or `~/.local/share/`, no `..`, no
  overlaps with each other, the repo, `$DOTS_HOME` or dots' state, never written through a symlinked folder, and
  sources only from the repo or `$DOTS_HOME`. A path that can't be moved (permissions, another filesystem) refuses
  the switch, and so does a path that already points at the profile without a record (a lost state file), so a
  profile's own links can never be saved as "originals".
- Safety nets: every switch first runs `dots check <profile>` (its Hyprland config must parse in a throwaway
  `$HOME`, and every `check=` line in the profile must pass), so a refused switch changes nothing. After the
  switch the overlay waits for the profile's `ready=` layer; if it doesn't show up in 20 s, it goes back to
  `yomichi` after 10 s (Esc stays). Hyprland exiting within 5 s of a switch also goes back, and three instant
  exits in a row end the loop instead of spinning. Without the loop, `dots switch` refuses instead of logging out.
- `stop=` lines name the apps a profile starts that outlive Hyprland; they are ended when you leave it.
- Saved logins (`org.freedesktop.secrets`) must stay with KWallet's ksecretd in every profile. A switch is refused
  while anything else (or nothing) answers for them, `dots confirm` warns after a switch, and
  `dots secrets --fix` hands the name back (it stops the other owner and starts ksecretd directly; the wallet is
  then locked until the next app asks for your password). `config/dots/caelestia/check-execs.sh` loads Caelestia's
  Hyprland config with a fake `hl` and refuses if it would start gnome-keyring or polkit-gnome.
- Caelestia's shell needs upstream Quickshell, which the system `qs` (`noctalia-qs`, needed by skwd-wall and every
  yomichi shell) is not. `dots install caelestia` builds upstream at a pinned revision into
  `~/.local/opt/quickshell-upstream` (no root; CLI11 and the Vulkan headers go into the same prefix; it prints a
  `pacman` line if build packages are missing). It rebuilds when the system Qt version changes, or with
  `dots install caelestia --rebuild-qs`. Only Caelestia's Hyprland has `caelestia/bin/qs` first on its PATH: that
  wrapper sends `qs -c caelestia …` to the upstream build and everything else to `/usr/bin/qs`, so Spotlight and the
  others keep talking to their own daemons. `caelestia/check-shell.sh` loads the shell headlessly through it.
- Keybinds: `config/hypr/binds-shared.lua` holds the keys every profile shares (apps, Spotlight, windows,
  workspaces, screenshots, media). yomichi's `hyprland.lua` and Caelestia's `hypr-user.lua` both load it; each of its
  binds replaces the profile's own bind on the same keys, and Caelestia's features that lived there move to other keys
  in `caelestia/hypr-vars.lua` (launcher Super+Shift+Space, sidebar Super+Alt+N, Ctrl+Print, Super+Ctrl+Shift+S,
  Super+Ctrl+V, and Ctrl+Super+S/M/D/Escape for its launching special workspaces). Spotlight's guide reads the shared file too.

Testing without risking the login: `tests/dots-safe.sh` runs the greeter command the way greetd does, the
session loop with a fake Hyprland, the switch safety suite, and `dots check` for every profile, then confirms a
fingerprint of the live setup didn't change. Nothing it does touches the desktop. `tests/dots.test.sh` and
`tests/dots-safety.test.sh` run inside a bubblewrap sandbox (`tests/lib/sandbox.sh`): the real home is hidden and
read-only, there is no session bus or Hyprland socket, and kill/pkill only see the test's own processes. The safety
suite compares full snapshots of a realistic fake home (modes, links, contents) and makes every step of a switch fail,
get SIGTERM and get SIGKILL in turn (`DOTS_FAULT=fail@N|term@N|kill@N`), checking the home ends up byte-identical.
`tests/dots-safe.sh --nested` adds the nested tier: `tests/dots-nested.sh <profile>` starts the profile's whole
Hyprland as a window on workspace 5 (no focus), with a throwaway `$HOME` holding the profile's links, its own
`XDG_RUNTIME_DIR` and session bus, stub `pkill`/`systemctl`, and a deny-list for startup commands that reach outside
(keyrings, polkit, hypridle, wallpaper hooks, ...). It gives the nested instance headless monitors named like the real
ones, and checks:
  - the config loads
  - the monitor rules apply
  - the profile's `ready=` layer shows up
  - every script a bind runs exists
  - no key is bound twice

  `--shot` keeps screenshots, `--exec CMD` runs a command against the nested instance (for reproducing bugs).
- `caelestia/` holds our additions loaded by Caelestia's own hooks (`~/.config/caelestia/hypr-user.lua` and
  `hypr-vars.lua`): monitors, the same apps as yomichi, the shared keybinds, Spotlight, the overlay, the key to come back.

The overlay is `shell/switcher/shell.qml`. Tests: `tests/dots.test.sh`.

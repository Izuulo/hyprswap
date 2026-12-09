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
- Safety nets: every switch first runs `dots check <profile>` (its Hyprland config must parse in a throwaway
  `$HOME`, and every `check=` line in the profile must pass), so a refused switch changes nothing. After the
  switch the overlay waits for the profile's `ready=` layer; if it doesn't show up in 20 s, it goes back to
  `yomichi` after 10 s (Esc stays). Hyprland exiting within 5 s of a switch also goes back, and three instant
  exits in a row end the loop instead of spinning. Without the loop, `dots switch` refuses instead of logging out.
- `stop=` lines name the apps a profile starts that outlive Hyprland; they are ended when you leave it.
- Caelestia needs upstream `quickshell-git`; the `noctalia-qs` build can't load its shell
  (`config/dots/caelestia/check-shell.sh` checks this headlessly).

Testing without risking the login: `tests/dots-safe.sh` runs the greeter command the way greetd does, the
session loop with a fake Hyprland, and `dots check` for every profile. Nothing it does touches the desktop.
- `caelestia/` holds our additions loaded by Caelestia's own hooks (`~/.config/caelestia/hypr-user.lua` and
  `hypr-vars.lua`): monitors, the same apps as yomichi, the overlay, the key to come back.

The overlay is `shell/switcher/shell.qml`. Tests: `tests/dots.test.sh`.

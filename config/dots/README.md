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
- If Hyprland crashes within 20 s of a switch, the loop goes back to `yomichi` by itself.
- `caelestia/` holds our additions loaded by Caelestia's own hooks (`~/.config/caelestia/hypr-user.lua` and
  `hypr-vars.lua`): monitors, the same apps as yomichi, the overlay, the key to come back.

The overlay is `shell/switcher/shell.qml`. Tests: `tests/dots.test.sh`.

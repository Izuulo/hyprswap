# Renamed from kigae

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

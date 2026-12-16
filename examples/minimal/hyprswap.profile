# A hyprswap profile: the desktop this repo holds, laid over your own setup (the base).
# Put this file at the top of your desktop's repo and run: hyprswap add <repo>
# Sources are relative to the repo (the profile's root), or start with $HYPRSWAP_HOME/ for files fetched elsewhere.
name=Minimal example
# the folder the sources below are relative to: this file's own folder. Drop this line when the file sits at the
# top of its own repo (the default root is the repo's top folder).
root=.
# commands that must exist before a switch (hyprswap check tells you which are missing)
requires=Hyprland
# the layer namespace that shows the desktop is up (a regex); the overlay waits for it, then confirms the switch
ready=^waybar$
# apps that outlive Hyprland and belong only to this desktop; ended when you leave it (pgrep -f, 6+ characters)
#stop=my-wallpaper-daemon
# a command that must succeed before switching here (runs from the root)
#check=test -f hypr/hyprland.lua
# fetches what the desktop needs (hyprswap install <name>), relative to the root
#install=install-deps.sh
# <path under your home>   <source>
.config/waybar   waybar
.config/hypr     hypr

-- Our additions to Caelestia's Hyprland config (Caelestia loads ~/.config/caelestia/hypr-user.lua last;
-- dots links it here while the caelestia profile is active).
local home = os.getenv("HOME")
local dots = home .. "/.local/bin/dots"

-- Same monitors as yomichi (config/hypr/hyprland.lua)
hl.monitor({ output = "DP-3", mode = "2560x1440@359.98", position = "0x984", scale = 1 })
hl.monitor({ output = "DP-1", mode = "2560x1440@240.08", position = "2560x0", scale = 1, transform = 3 })

hl.on("hyprland.start", function()
    hl.exec_cmd(dots .. " splash in")             -- "Welcome to Caelestia" until its bar is up (only right after a switch)
    hl.exec_cmd("/usr/lib/pam_kwallet_init")      -- Brave keeps using KWallet, as in yomichi
end)

-- The way back
hl.bind("SUPER + CTRL + ALT + Y", hl.dsp.exec_cmd(dots .. " switch yomichi"))

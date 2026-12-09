-- Our additions to Caelestia's Hyprland config (Caelestia loads ~/.config/caelestia/hypr-user.lua last;
-- dots links it here while the caelestia profile is active).
local home = os.getenv("HOME")
local dots = home .. "/.local/bin/dots"

-- Caelestia's shell needs upstream Quickshell; bin/qs sends `qs -c caelestia` there and everything else to the
-- system qs (noctalia-qs). First on PATH for everything this Hyprland starts. Guarded: reloads re-run this file.
local qsbin = home .. "/.config/caelestia/bin"
local path = os.getenv("PATH") or "/usr/local/bin:/usr/bin"
if not (":" .. path .. ":"):find(":" .. qsbin .. ":", 1, true) then hl.env("PATH", qsbin .. ":" .. path) end

-- Same monitors as yomichi (config/hypr/hyprland.lua)
hl.monitor({ output = "DP-3", mode = "2560x1440@359.98", position = "0x984", scale = 1 })
hl.monitor({ output = "DP-1", mode = "2560x1440@240.08", position = "2560x0", scale = 1, transform = 3 })

-- Caelestia's execs.lua starts gnome-keyring and polkit-gnome. Both outlive Hyprland, and gnome-keyring takes
-- org.freedesktop.secrets from KWallet: Electron apps then can't read their saved logins, in Caelestia and
-- back in yomichi. Skip them and start what yomichi starts instead (config/hypr/hyprland.lua).
local skip = { "^gnome%-keyring%-daemon", "polkit%-gnome%-authentication%-agent" }
local exec_cmd = hl.exec_cmd
hl.exec_cmd = function(cmd, ...)
    for _, pat in ipairs(skip) do
        if type(cmd) == "string" and cmd:find(pat) then return end
    end
    return exec_cmd(cmd, ...)
end

-- yomichi's hypr folder (linked here by the profile): the shared keybinds and the scripts they run. Spotlight reads
-- YOMICHI_HYPR to find its spotlight-binds.lua and the shared binds for its guide (~/.config/hypr is Caelestia's here).
local yhypr = home .. "/.config/caelestia/yomichi-hypr"
hl.env("YOMICHI_HYPR", yhypr)

hl.on("hyprland.start", function()
    hl.exec_cmd(dots .. " splash in")             -- "Welcome to Caelestia" until its bar is up (only right after a switch)
    hl.exec_cmd("/usr/lib/pam_kwallet_init")      -- unlock KWallet with the login password, as in yomichi
    hl.exec_cmd("/usr/lib/polkit-kde-authentication-agent-1")
    hl.exec_cmd(home .. "/.config/quickshell/spotlight/scripts/start.sh")   -- Spotlight daemon (Super tap, Super+V), as in yomichi
end)

-- The keys every profile shares (config/hypr/binds-shared.lua). They replace Caelestia's binds on the same keys;
-- Caelestia's own features on those keys moved to other keys in hypr-vars.lua.
dofile(yhypr .. "/binds-shared.lua")({ scripts = yhypr .. "/scripts/" })

-- ## Session
hl.bind("SUPER + CTRL + ALT + Y", hl.dsp.exec_cmd(dots .. " switch yomichi"))   -- back to the yomichi desktop (dots)

-- dots switch overlay: kitty-like glass over the wallpaper, faded in and out by Hyprland (as in yomichi)
hl.layer_rule({ match = { namespace = "dots-switch" }, blur = true, animation = "fade" })

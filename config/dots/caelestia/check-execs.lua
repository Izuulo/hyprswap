-- dots preflight for the caelestia profile: load Caelestia's Hyprland config with a fake `hl`, fire
-- hyprland.start and list what it would run. It must not start a second secret service or polkit agent
-- (gnome-keyring took org.freedesktop.secrets from KWallet on 2026-12-08 and logged apps out), and it must
-- start what yomichi starts. Run by check-execs.sh with $HOME pointing at a throwaway copy of the profile.
local home = os.getenv("HOME")
package.path = home .. "/.config/hypr/?.lua;" .. package.path

local function proxy()  -- absorbs any call or field access: hl.dsp.window.float({...}), hl.bind(...), ...
    local p
    p = setmetatable({}, { __index = function() return p end, __call = function() return p end })
    return p
end
local handlers, execs = {}, {}
hl = setmetatable({
    on = function(ev, fn) handlers[ev] = handlers[ev] or {}; table.insert(handlers[ev], fn) end,
    exec_cmd = function(cmd) table.insert(execs, tostring(cmd)) end,
}, { __index = function() return proxy() end })

dofile(home .. "/.config/hypr/hyprland.lua")
for _, fn in ipairs(handlers["hyprland.start"] or {}) do fn() end

local bad = { "gnome%-keyring", "polkit%-gnome", "keepassxc", "kwalletd", "ksecretd" }
local need = { "pam_kwallet_init", "polkit%-kde%-authentication%-agent" }
local ok = true
for _, cmd in ipairs(execs) do
    for _, pat in ipairs(bad) do
        if cmd:find(pat) then print("would start: " .. cmd); ok = false end
    end
end
for _, pat in ipairs(need) do
    local found = false
    for _, cmd in ipairs(execs) do if cmd:find(pat) then found = true end end
    if not found then print("doesn't start " .. pat:gsub("%%", "")); ok = false end
end
if not ok then os.exit(1) end

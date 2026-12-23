-- Keep only your personal keybinding overrides here. Add new bindings with
-- o.bind or replace defaults with o.rebind.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable only the preinstalled app/webapp bindings, set this in the same
-- place in ~/.config/hypr/hyprland.lua:
--   omarchy_preinstalled_bindings = false

-- Add a new binding. xdg-terminal-exec opens the default terminal.
-- o.bind("SUPER + SHIFT + R", "SSH", "xdg-terminal-exec -e ssh your-server")

-- Change an existing binding. o.rebind takes the same arguments as o.bind.
-- This example replaces the default file manager with Flea.
-- o.rebind("SUPER + SHIFT + F", "File manager", { launch = "flea" })

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, { panel = "omarchy.emojis" })

-- Also bind SUPER + SHIFT + Fn + A for Agent on the built-in MacBook keyboard
-- (keep the default SUPER + SHIFT + CTRL + A active for keyboards like the MX
-- Keys Mini whose Fn key isn't exposed to Linux).
o.bind("SUPER + SHIFT + XF86Fn + A", "Agent", "omarchy-agent --pick")

-- Send a synthetic Ctrl shortcut using Hyprland's down/up split (same pattern
-- as default/hypr/bindings/clipboard.lua so keys don't get stuck repeating).
local function send_shortcut_once(mods, key)
  return function()
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
    hl.timer(function()
      hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
    end, { timeout = 50, type = "oneshot" })
  end
end

-- Gracefully close every window owned by the focused application's PID.
local function quit_application()
  local active = hl.get_active_window()
  if not active then
    return
  end

  local pid = active.pid
  if pid and pid > 0 then
    for _, w in ipairs(hl.get_windows()) do
      if w.pid == pid then
        hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
      end
    end
  else
    hl.dispatch(hl.dsp.window.close())
  end
end

-- macOS-style quit / close tab / new tab:
-- Replaces SUPER+Q (was: Close window), SUPER+W (was: Close window),
-- and SUPER+T (was: Toggle window floating/tiling).
o.rebind("SUPER + Q", "Quit application", quit_application)
o.rebind("SUPER + W", "Close tab", send_shortcut_once("CTRL", "W"))
o.rebind("SUPER + T", "New tab", send_shortcut_once("CTRL", "T"))

-- Remove default SUPER + / (Monitor scaling up) binding.
hl.unbind("SUPER + SLASH")

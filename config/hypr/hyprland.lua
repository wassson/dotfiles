-- Learn how to configure Hyprland: https://wiki.hypr.land/Configuring/Start/

-- Omarchy's bootstrap keeps path setup out of this user config.
dofile((os.getenv("OMARCHY_PATH") or "/usr/share/omarchy") .. "/default/hypr/bootstrap.lua")

-- Disable all Omarchy default bindings. Add your own in hypr/bindings.lua.
-- omarchy_default_bindings = false
--
-- Or disable only bindings for Omarchy's preinstalled apps/web apps while
-- keeping core window-manager bindings:
-- omarchy_preinstalled_bindings = false
--
-- Disable Omarchy's default touchpad gestures. Add your own in hypr/input.lua.
-- omarchy_default_gestures = false

-- Load Omarchy defaults.
require("default.hypr.omarchy")

-- Put your personal overrides in these files. They're loaded after Omarchy's
-- defaults so package updates can improve the defaults without rewriting your
-- ~/.config/hypr files.
require("hypr.monitors")
require("hypr.input")
require("hypr.bindings")
require("hypr.workspaces")
require("hypr.looknfeel")
require("hypr.autostart")

-- Toggle config flags dynamically.
require("default.hypr.toggles")

-- Add any other personal Hyprland configuration below.
-- o.window("qemu", { workspace = "5" })

-- macOS HUD-style frosted glass (loaded after default.hypr.toggles so
-- window-glassy's defaults don't override it).
-- Keep size small (3) with 6 passes for a smooth, distraction-free HiDPI wash,
-- and full blur brightness (1.0) + 10-bit output so high opacity stays band-free.
hl.config({
  decoration = {
    blur = {
      enabled = true,
      size = 3,
      passes = 6,
      new_optimizations = true,
      ignore_opacity = true,
      xray = false,
      contrast = 0.90,
      brightness = 1.0,
      vibrancy = 0.16,
      vibrancy_darkness = 0.0,
      noise = 0.04,
      popups = true,
    },
  },
})

-- Subtle HUD opacity for general windows, while keeping terminals at full
-- window opacity so text stays 100% crisp and only foot's background alpha
-- (foot.ini) lets the blur through.
o.window(".*", { opacity = "0.93 override 0.93 override" })
o.window({ tag = "terminal" }, { opacity = "1.0 override 1.0 override" })

-- Disable Omarchy's floating-window titlebars (hyprbars loaded in default.hypr.toggles).
if hl.plugin and hl.plugin.hyprbars then
  hl.config({
    plugin = {
      hyprbars = {
        enabled = false,
      },
    },
  })
end

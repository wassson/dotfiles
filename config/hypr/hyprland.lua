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
-- and xray = true so tiled/floating windows sample the cached blurred wallpaper
-- instead of dynamically re-blurring windows underneath.
hl.config({
  decoration = {
    blur = {
      enabled = true,
      size = 3,
      passes = 6,
      new_optimizations = true,
      ignore_opacity = true,
      xray = true,
      contrast = 0.90,
      brightness = 1.0,
      vibrancy = 0.16,
      vibrancy_darkness = 0.0,
      noise = 0.04,
      popups = false,
    },
  },
})

-- Set all windows (including terminals) to 0.85 opacity so Hyprland's blur
-- comes through subtly across every window.
o.window(".*", { opacity = "0.85 override 0.85 override" })

-- Crew Raycast-inspired Command Palette: 800x500 floating window centered horizontally, 10% from top.
o.window("^crew-palette$", {
  float = true,
  size = { 800, 500 },
  move = { "((monitor_w-window_w)/2)", "(monitor_h*0.10)" },
  rounding = 16,
})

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
hl.env("FREETYPE_PROPERTIES", "cff:no-stem-darkening=0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0 autofitter:no-stem-darkening=0 truetype:no-stem-darkening=0 cff:darkening-parameters=500,325,1000,250,1667,200,2333,0 autofitter:darkening-parameters=500,325,1000,250,1667,200,2333,0 truetype:darkening-parameters=500,325,1000,250,1667,200,2333,0")
hl.env("CLEARSTEM_MODE", "coretext")
hl.env("CLEARSTEM_DARKEN", "1.0")
hl.env("CLEARSTEM_FT_GAMMA", "1.0")
hl.env("CLEARSTEM_CAIRO_GAMMA", "linear:1.8,0.25")
hl.env("CLEARSTEM_GTK_GAMMA", "linear:1.8,0.25")
hl.env("FREETYPE_MACOS_DARKEN", "1.0")
hl.env("FREETYPE_MACOS_GAMMA", "1.0")
hl.env("CAIRO_MACOS_GAMMA", "linear:1.8,0.25")
hl.env("QML_DISABLE_DISTANCEFIELD", "1")
hl.env("QT_SCALE_FACTOR_ROUNDING_POLICY", "PassThrough")

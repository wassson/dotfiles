-- Change the default Omarchy look'n'feel.

-- Opt another application in to Omarchy's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.

-- https://wiki.hypr.land/Configuring/Basics/Variables/#general
-- hl.config({
--   general = {
--     -- No gaps between windows or borders.
--     gaps_in = 0,
--     gaps_out = 0,
--     border_size = 0,
--
--     -- Change to niri-like side-scrolling layout.
--     layout = "scrolling",
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#decoration
-- hl.config({
--   decoration = {
--     -- Use round window corners.
--     rounding = 8,
--
--     -- Dim unfocused windows (0.0 = no dim, 1.0 = fully dimmed).
--     dim_inactive = true,
--     dim_strength = 0.15,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#animations
-- hl.config({
--   animations = {
--     -- Disable all animations.
--     enabled = false,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#layout
-- hl.config({
--   layout = {
--     -- Avoid overly wide single-window layouts on wide screens.
--     single_window_aspect_ratio = { 1, 1 },
--   },
-- })

-- https://wiki.hypr.land/Configuring/Layouts/Scrolling-Layout/
-- hl.config({
--   scrolling = {
--     -- See only one column per screen instead of two.
--     column_width = 0.97,
--   },
-- })

-- Remove the top outer gap, reduce inner/outer window gaps by 2px, and apply
-- 8px macOS-style squircle rounding to all corners (proled-corners overrides
-- the bottom outside corners on the PROLED XDR display with its larger
-- concentric radius).
hl.config({
  general = {
    gaps_in = 2,
    gaps_out = { top = 0, right = 6, bottom = 6, left = 6 },
  },
  decoration = {
    rounding = 8,
    rounding_power = 4.0,
  },
})

-- Round only the bottom-left corner of the bottom-left-most tiled window and
-- the bottom-right corner of the bottom-right-most tiled window to concentrically
-- match the 16-inch PROLED XDR display's physical corner radius (read from DRM
-- panel_geometry). Rebuild after Hyprland updates with:
--   make -C ~/.config/hypr/plugins/proled-corners
do
  local plugin_path = (os.getenv("HOME") or "") .. "/.config/hypr/plugins/proled-corners/libproled-corners.so"
  local f = io.open(plugin_path, "r")
  if f then
    f:close()
    hl.plugin.load(plugin_path)
  end
end

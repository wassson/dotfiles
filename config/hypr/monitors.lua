-- Scale, resolution and arrangement are set from the monitor panel in the top
-- bar, as are refresh rate and rotation, and saved for each monitor in
-- ~/.local/state/omarchy/monitors/settings. This file is for what the panel
-- doesn't cover, and it loads after Omarchy's defaults. A choice made in the
-- panel still wins for that monitor, unless the panel's choices are switched
-- off below.
--
-- See https://wiki.hypr.land/Configuring/Basics/Monitors/
-- List current monitors and supported resolutions with: hyprctl monitors all

-- Ignore the monitor panel's saved choices, so this file alone sets every
-- monitor, such as to keep the same setup in your dotfiles across machines.
-- The panel's changes then last only until Hyprland reloads. With the panel
-- off, match a monitor by its description rather than the port it's in:
-- hl.monitor({ output = "desc:Dell Inc. DELL U2723QE", mode = "preferred", position = "auto", scale = 1.5 })
-- omarchy_monitor_panel_settings = false

-- Scale every monitor without a choice of its own (Omarchy picks "auto").
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.6 })

-- GTK and XWayland scale, a whole number (Omarchy sets 2 until a scale is
-- chosen in the panel, then follows the lowest monitor scale).
-- hl.env("GDK_SCALE", "1")

-- Keep a monitor off, such as the phantom output an Apple 6K XDR can show.
-- hl.monitor({ output = "DP-3", disabled = true })

-- Run a mode the panel doesn't offer: a resolution below 1080p or of another
-- shape, a fast rate at a resolution other than the current one, or a scale
-- outside its presets.
-- hl.monitor({ output = "DP-2", mode = "2560x1440@144", position = "auto", scale = 1.5 })

local function is_apple_silicon()
  local f = io.open("/proc/device-tree/model", "r")
  if not f then
    return false
  end
  local model = f:read("*a") or ""
  f:close()
  return model:find("Mac", 1, true) ~= nil or model:find("Apple", 1, true) ~= nil
end

if is_apple_silicon() then
  local function on_ac_power()
    local f = io.open("/sys/class/power_supply/macsmc-ac/online", "r")
    if not f then
      return true
    end
    local val = (f:read("*a") or ""):match("%d+")
    f:close()
    return val == "1"
  end

  local function edp_mode(ac)
    return ac and "3472x2266@120" or "3472x2266@60"
  end

  local last_ac = on_ac_power()

  -- 10-bit color; 60 Hz on battery, 120 Hz on AC.
  hl.monitor({ output = "eDP-1", mode = edp_mode(last_ac), position = "auto", scale = 2, bitdepth = 10 })

  -- Use software cursors only when an external Apple DCP display (e.g. Studio
  -- Display) is connected, where the DRM hardware cursor plane stays invisible.
  -- Keeping hardware cursors on eDP-1 avoids full compositor/blur repaints on
  -- every pointer move.
  local function sync_cursor_mode(gone_name)
    local has_external = false
    for _, monitor in ipairs(hl.get_monitors()) do
      if monitor.name ~= "eDP-1" and monitor.name ~= gone_name then
        has_external = true
        break
      end
    end
    hl.config({
      cursor = {
        no_hardware_cursors = has_external and 1 or 0,
      },
    })
  end

  local function sync_edp_refresh()
    local ac = on_ac_power()
    if ac == last_ac then
      return
    end
    last_ac = ac
    local edp = hl.get_monitor("eDP-1")
    local pos = (edp and edp.x and edp.y) and (edp.x .. "x" .. edp.y) or "auto"
    hl.monitor({ output = "eDP-1", mode = edp_mode(ac), position = pos, scale = 2, bitdepth = 10 })
  end

  local polling = false
  local function poll_power()
    sync_edp_refresh()
    hl.timer(poll_power, { type = "oneshot", timeout = 10000 })
  end

  local function start_power_poll()
    if polling then
      return
    end
    polling = true
    hl.timer(poll_power, { type = "oneshot", timeout = 10000 })
  end

  hl.on("hyprland.start", function()
    sync_cursor_mode()
    start_power_poll()
  end)

  hl.on("config.reloaded", function()
    sync_cursor_mode()
    start_power_poll()
  end)

  hl.on("monitor.added", function()
    sync_cursor_mode()
  end)

  hl.on("monitor.removed", function(monitor)
    sync_cursor_mode(monitor and monitor.name or nil)
  end)

  -- Apply cursor mode immediately on load as well.
  sync_cursor_mode()

  -- Use Qt Quick's single-context render loop so multi-monitor omarchy-shell
  -- windows don't exhaust drm_aurora's GPU render-queue budget (ENOSPC).
  hl.env("QSG_RENDER_LOOP", "basic")
end

-- Variable refresh rate (0 = off, 1 = always, 2 = fullscreen only, 3 = fullscreen games/video).
-- hl.config({ misc = { vrr = 2 } })

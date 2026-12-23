-- Extra autostart processes.
-- o.launch_on_start("my-service")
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
  o.exec_on_start("omarchy-brightness-display --no-osd --monitor eDP-1 50%")
end

-- Default Apple Studio Display brightness to 85% at startup and when plugged in.
-- Retries briefly so the display's USB HID device has time to enumerate on hotplug.
local STUDIO_DISPLAY_DESC = "Apple Computer Inc StudioDisplay 0x4AC58FD5"
local SET_STUDIO_BRIGHTNESS = "sh -c 'for _ in 1 2 3 4 5; do omarchy-brightness-display-apple --no-osd 85% >/dev/null 2>&1 && exit 0; sleep 1; done'"

hl.on("hyprland.start", function()
  for _, monitor in ipairs(hl.get_monitors()) do
    if monitor.description == STUDIO_DISPLAY_DESC then
      hl.exec_cmd(SET_STUDIO_BRIGHTNESS)
      break
    end
  end
end)

hl.on("monitor.added", function(monitor)
  if monitor and monitor.description == STUDIO_DISPLAY_DESC then
    hl.timer(function()
      hl.exec_cmd(SET_STUDIO_BRIGHTNESS)
    end, { type = "oneshot", timeout = 1500 })
  end
end)

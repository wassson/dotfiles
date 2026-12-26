-- Split global workspaces 1-10 across displays when the Apple Studio Display is
-- plugged in:
--   - MacBook Pro (eDP-1): 1, 3, 5, 7, 9, 10 (key 0)
--   - Apple Studio Display: 2, 4, 6, 8
--
-- When the Studio Display is unplugged, all workspaces (1-10) stay on eDP-1.
-- This overrides Omarchy's default per-monitor 10-slot block behavior in
-- default/hypr/monitor-workspaces.lua while keeping o.workspaces.identities()
-- intact for monitor-settings.lua.

local MACBOOK = "eDP-1"
local STUDIO_DISPLAY_DESC = "Apple Computer Inc StudioDisplay 0x4AC58FD5"
local STUDIO_DISPLAY_RULE = "desc:" .. STUDIO_DISPLAY_DESC

local MACBOOK_WORKSPACES = { 1, 3, 5, 7, 9, 10 }
local STUDIO_WORKSPACES = { 2, 4, 6, 8 }

local function to_set(list)
  local set = {}
  for _, value in ipairs(list) do
    set[value] = true
  end
  return set
end

local MACBOOK_WORKSPACE_SET = to_set(MACBOOK_WORKSPACES)
local STUDIO_WORKSPACE_SET = to_set(STUDIO_WORKSPACES)

for _, ws in ipairs(MACBOOK_WORKSPACES) do
  hl.workspace_rule({
    workspace = tostring(ws),
    monitor = MACBOOK,
    default = ws == 1,
  })
end

for _, ws in ipairs(STUDIO_WORKSPACES) do
  hl.workspace_rule({
    workspace = tostring(ws),
    monitor = STUDIO_DISPLAY_RULE,
    default = ws == 2,
  })
end

local function regular(workspace)
  return workspace and not workspace.special and workspace.id >= 1 and workspace.id <= 10
end

local function is_studio_display(monitor)
  return monitor and monitor.description == STUDIO_DISPLAY_DESC
end

local function find_displays(gone)
  local macbook, studio = nil, nil
  for _, monitor in ipairs(hl.get_monitors()) do
    if not monitor.is_mirror and monitor.name ~= gone then
      if monitor.name == MACBOOK then
        macbook = monitor
      elseif is_studio_display(monitor) then
        studio = monitor
      end
    end
  end
  return macbook, studio
end

local function target_monitor_for(id, macbook, studio)
  if not (macbook and studio) then
    return nil
  end
  if STUDIO_WORKSPACE_SET[id] then
    return studio
  end
  if MACBOOK_WORKSPACE_SET[id] then
    return macbook
  end
  return nil
end

local function lowest_matching(monitor, workspace_set, fallback)
  local best = nil
  for _, workspace in ipairs(hl.get_workspaces()) do
    if regular(workspace) and workspace_set[workspace.id] and workspace.monitor
      and workspace.monitor.name == monitor.name and (not best or workspace.id < best) then
      best = workspace.id
    end
  end
  return best or fallback
end

local function show_on(monitor, id)
  local workspace = hl.get_workspace(id)
  if workspace and workspace.monitor and workspace.monitor.name ~= monitor.name then
    hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(id), monitor = monitor.name }))
    workspace = hl.get_workspace(id)
  end

  if workspace then
    monitor:set_workspace({ workspace = workspace.name })
  else
    hl.dispatch(hl.dsp.focus({ monitor = monitor.name }))
    hl.dispatch(hl.dsp.focus({ workspace = tostring(id) }))
  end
end

local function action(fn, expression)
  o.bind_expressions[fn] = expression
  return fn
end

local function literal(value)
  if value == nil then
    return "nil"
  end
  return string.format("%q", value)
end

-- Replace default/hypr/monitor-workspaces.lua's reconciler (its hl.on hooks
-- dispatch through M.reconcile, which is o.workspaces.reconcile).
function o.workspaces.reconcile(_added, gone)
  local macbook, studio = find_displays(gone)
  if not (macbook and studio) then
    return
  end

  local focused_window = hl.get_active_window()
  local focused_monitor = hl.get_active_monitor()
  local focused_name = focused_monitor and focused_monitor.name
  local changed = false

  for _, workspace in ipairs(hl.get_workspaces()) do
    if regular(workspace) and workspace.monitor then
      local target = target_monitor_for(workspace.id, macbook, studio)
      if target and workspace.monitor.name ~= target.name then
        hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(workspace.id), monitor = target.name }))
        changed = true
      end
    end
  end

  local refreshed_macbook = hl.get_monitor(macbook.name)
  local refreshed_studio = hl.get_monitor(studio.name)

  if refreshed_macbook then
    local active = refreshed_macbook.active_workspace
    if not regular(active) or not MACBOOK_WORKSPACE_SET[active.id] then
      show_on(refreshed_macbook, lowest_matching(refreshed_macbook, MACBOOK_WORKSPACE_SET, 1))
      changed = true
    end
  end

  if refreshed_studio then
    local active = refreshed_studio.active_workspace
    if not regular(active) or not STUDIO_WORKSPACE_SET[active.id] then
      show_on(refreshed_studio, lowest_matching(refreshed_studio, STUDIO_WORKSPACE_SET, 2))
      changed = true
    end
  end

  if changed then
    if focused_window and hl.get_window("address:" .. focused_window.address) then
      hl.dispatch(hl.dsp.focus({ window = "address:" .. focused_window.address }))
    elseif focused_name and focused_name ~= gone and hl.get_monitor(focused_name) then
      hl.dispatch(hl.dsp.focus({ monitor = focused_name }))
    end
  end
end

function o.workspaces.workspace_id(_monitor, slot)
  return slot
end

function o.workspaces.focus(slot, _monitor_name)
  return action(function()
    local macbook, studio = find_displays()
    local target = target_monitor_for(slot, macbook, studio)
    local workspace = hl.get_workspace(slot)
    if target and workspace and workspace.monitor and workspace.monitor.name ~= target.name then
      hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(slot), monitor = target.name }))
    end
    hl.dispatch(hl.dsp.focus({ workspace = tostring(slot) }))
  end, "o.workspaces.focus(" .. slot .. ")")
end

function o.workspaces.move_window(slot, follow)
  return action(function()
    local window = hl.get_active_window()
    if not window then
      return
    end

    local macbook, studio = find_displays()
    local target = target_monitor_for(slot, macbook, studio)
    local workspace = hl.get_workspace(slot)
    if target and workspace and workspace.monitor and workspace.monitor.name ~= target.name then
      hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(slot), monitor = target.name }))
    end

    hl.dispatch(hl.dsp.window.move({
      workspace = tostring(slot),
      follow = follow ~= false,
      window = "address:" .. window.address,
    }))
  end, "o.workspaces.move_window(" .. slot .. (follow == false and ", false" or "") .. ")")
end

function o.workspaces.move_to_monitor(direction)
  return action(function()
    local target = hl.get_monitor(direction)
    if target then
      hl.dispatch(hl.dsp.workspace.move({ monitor = target.name }))
    end
  end, "o.workspaces.move_to_monitor(" .. literal(direction) .. ")")
end

-- Rebind workspace keys so they use the global monitor split above instead of
-- the per-monitor block closures bound during default/hypr/bindings/tiling.lua.
for workspace = 1, 10 do
  local key = "code:" .. tostring(workspace + 9)
  o.rebind("SUPER + " .. key, "Switch to workspace " .. workspace, o.workspaces.focus(workspace))
  o.rebind("SUPER + SHIFT + " .. key, "Move window to workspace " .. workspace, o.workspaces.move_window(workspace))
  o.rebind("SUPER + SHIFT + ALT + " .. key, "Move window silently to workspace " .. workspace, o.workspaces.move_window(workspace, false))
end

o.rebind("SUPER + SHIFT + ALT + LEFT", "Move workspace to left monitor", o.workspaces.move_to_monitor("l"))
o.rebind("SUPER + SHIFT + ALT + RIGHT", "Move workspace to right monitor", o.workspaces.move_to_monitor("r"))
o.rebind("SUPER + SHIFT + ALT + UP", "Move workspace to up monitor", o.workspaces.move_to_monitor("u"))
o.rebind("SUPER + SHIFT + ALT + DOWN", "Move workspace to down monitor", o.workspaces.move_to_monitor("d"))

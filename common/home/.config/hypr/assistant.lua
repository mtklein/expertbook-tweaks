local NAME = "assistant"
local SPECIAL = "special:" .. NAME
local CLASS = "com.anthropic.Claude"
local APPS = { [CLASS] = true }
local START = "claude-app"
local CLASS_RULE = "com\\.anthropic\\.Claude"
local AFTER_RELEASE_MS = 20
local share = o.console_share
local box = o.console_box

hl.on("hyprland.start", function()
  hl.exec_cmd(o.launch(START), { workspace = "special:shelf silent" })
end)

hl.config({ decoration = { dim_special = 0.6 } })
o.window({ class = CLASS_RULE, workspace = SPECIAL }, { stay_focused = true })
o.window({ class = CLASS_RULE, workspace = SPECIAL }, { rounding = 10, square_top = true })

local beside, below = nil, nil
local function cover(side, bottom)
  if beside == side and below == bottom then
    return false
  end
  beside, below = side, bottom
  hl.workspace_rule({
    workspace = SPECIAL,
    gaps_in = 0,
    gaps_out = { top = 0, right = side, bottom = bottom, left = side },
    no_border = true,
  })
  return true
end

local function alone()
  local tiled = 0
  for _, window in ipairs(hl.get_workspace_windows(SPECIAL)) do
    if not window.floating then
      tiled = tiled + 1
    end
  end
  return tiled <= 1
end

local function fit(monitor)
  if not monitor or not monitor.scale or monitor.scale <= 0 then
    return false
  end
  local width, height = monitor.width, monitor.height
  if monitor.transform % 2 == 1 then
    width, height = height, width
  end
  local reserved = monitor.reserved
  height = height / monitor.scale - reserved.top - reserved.bottom
  width = width / monitor.scale - reserved.left - reserved.right
  local tall = math.floor(height * share)
  local wide = width
  if alone() then
    wide = math.min(width, tall * box)
  end
  return cover(math.floor((width - wide) / 2), math.floor(height - tall))
end

local function home_monitor()
  local ws = hl.get_workspace(SPECIAL)
  local mon = ws and ws.visible and ws.monitor
  if mon and mon.scale and mon.scale > 0 then
    return mon
  end
  return hl.get_active_monitor()
end

local function refit(monitor)
  if fit(monitor or home_monitor()) then
    hl.exec_scheduled_prop_refresh_immediately()
  end
end

cover(0, 0)
fit(home_monitor())

hl.on("monitor.layout_changed", function() refit() end)
hl.on("monitor.focused", function() refit() end)
local lowered = {}

local function lower_pinned(showing)
  if showing then
    for _, window in ipairs(hl.get_windows()) do
      if window.pinned and not lowered[window.address] then
        lowered[window.address] = true
        local target = "address:" .. window.address
        local home = window.monitor and window.monitor.active_workspace
        hl.dispatch(hl.dsp.window.pin({ window = target, action = "unset" }))
        if home then hl.dispatch(hl.dsp.window.move({ window = target, workspace = tostring(home.id), follow = false })) end
      end
    end
    return
  end
  for _, window in ipairs(hl.get_windows()) do
    if lowered[window.address] and window.floating and not window.pinned then
      hl.dispatch(hl.dsp.window.pin({ window = "address:" .. window.address, action = "set" }))
    end
  end
  lowered = {}
end

local function hold_focus(on)
  hl.config({ input = { follow_mouse = on and 3 or 1 }, misc = { focus_on_activate = not on } })
end

hl.on("workspace.special_active", function(ws, mon)
  if ws and ws.name == SPECIAL then refit(mon) end
  local showing = ws ~= nil and ws.name == SPECIAL
  hold_focus(showing)
  hl.timer(function() lower_pinned(showing) end, { timeout = 1, type = "oneshot" })
end)
hl.on("workspace.move_to_monitor", function(ws, mon)
  if ws and ws.name == SPECIAL then refit(mon) end
end)

local function recount()
  local ws = hl.get_workspace(SPECIAL)
  if ws and ws.visible then refit() end
end
hl.on("window.destroy", recount)
hl.on("window.move_to_workspace", recount)
hl.on("window.update_rules", recount)

hl.animation({ leaf = "specialWorkspaceIn", enabled = true, speed = 3, bezier = "easeOutQuint", style = "slide top" })
hl.animation({ leaf = "specialWorkspaceOut", enabled = true, speed = 2, bezier = "easeInOutCubic", style = "slide bottom" })

local came_from = nil

local function primary()
  local ok, monitors = pcall(hl.get_monitors)
  if not ok or not monitors then return nil end
  local first = nil
  for _, monitor in ipairs(monitors) do
    first = first or monitor.name
    if monitor.name:match("^eDP") then return monitor.name end
  end
  return first
end

local function find_window()
  for _, window in ipairs(hl.get_windows()) do
    if APPS[window.class] then return window end
  end
end

local function pulled_down()
  local ws = hl.get_workspace(SPECIAL)
  return ws ~= nil and ws.visible
end

local function shown()
  if pulled_down() then return true end
  local w = find_window()
  if not w or not w.workspace or w.workspace.name == SPECIAL then return false end
  local on = hl.get_workspace(w.workspace.name)
  return on ~= nil and on.visible
end

local function put_away(w)
  local target = "address:" .. w.address
  local shelved = w.workspace and w.workspace.name == "special:shelf"
  if w.fullscreen > 0 then hl.dispatch(hl.dsp.window.fullscreen({ window = target, action = "unset" })) end
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = SPECIAL, follow = false }))
  if shelved then
    hl.dispatch(hl.dsp.window.tag({ window = target, tag = "-shelf-tiled" }))
    hl.dispatch(hl.dsp.window.float({ window = target, action = "disable" }))
  end
end

local function pull_down_toggle()
  local showing = pulled_down()
  local ws = hl.get_workspace(SPECIAL)
  local home = showing and ws.monitor and ws.monitor.name or primary()
  local here = hl.get_active_monitor()
  if home and here and here.name ~= home then
    if not showing then came_from = here.name end
    hl.dispatch(hl.dsp.focus({ monitor = home }))
  elseif not showing then
    came_from = nil
  end
  hl.dispatch(hl.dsp.workspace.toggle_special(NAME))
  if showing and came_from then
    local back = came_from
    came_from = nil
    hl.dispatch(hl.dsp.focus({ monitor = back }))
  end
end

local beside_from = nil

local function free_monitor(here)
  local ok, monitors = pcall(hl.get_monitors)
  if not ok or not monitors then return nil end
  local free = nil
  for _, monitor in ipairs(monitors) do
    local ws = monitor.active_workspace
    if monitor.name ~= here.name and ws and not ws.has_fullscreen then
      if monitor.name:match("^eDP") then return monitor end
      free = free or monitor
    end
  end
  return free
end

local function toggle()
  if pulled_down() then return pull_down_toggle() end
  local w = find_window()
  local here = hl.get_active_monitor()
  local ws = here and here.active_workspace
  if not ws then return end
  local over = ws.has_fullscreen and not (w and w.fullscreen > 0 and w.workspace and w.workspace.name == ws.name)
  local free = over and free_monitor(here) or nil
  if free then
    if w and shown() and w.monitor and w.monitor.name ~= here.name then
      beside_from = nil
      return hl.dispatch(hl.dsp.event("shelf send " .. w.address))
    end
    beside_from = here.name
    hl.dispatch(hl.dsp.focus({ monitor = free.name }))
    here, ws, over = free, free.active_workspace, false
  end
  if not over and w and w.workspace and w.workspace.name == "special:shelf" then return hl.dispatch(hl.dsp.event("shelf return " .. w.address)) end
  if not over and w and shown() and not free then
    hl.dispatch(hl.dsp.event("shelf send " .. w.address))
    if beside_from then
      local back = beside_from
      beside_from = nil
      hl.dispatch(hl.dsp.focus({ monitor = back }))
    end
    return
  end
  if over then
    if not w then
      hl.exec_cmd(o.launch(START), { workspace = SPECIAL .. " silent" })
    elseif w.workspace and w.workspace.name ~= SPECIAL then
      put_away(w)
    end
    pull_down_toggle()
    if w then hl.dispatch(hl.dsp.focus({ window = "address:" .. w.address })) end
    return
  end
  if not w then
    hl.exec_cmd(o.launch(START), { workspace = ws.name })
    return
  end
  local target = "address:" .. w.address
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = ws.name, follow = false }))
  hl.dispatch(hl.dsp.focus({ window = target }))
end

hl.on("window.open", function(window)
  recount()
  if not window or not window.workspace or window.workspace.name ~= SPECIAL then return end
  if APPS[window.class] then return end
  local monitor = hl.get_active_monitor()
  local ws = monitor and monitor.active_workspace
  if not ws then return end
  local target = "address:" .. window.address
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = tostring(ws.id), follow = false }))
  if not pulled_down() then hl.dispatch(hl.dsp.focus({ window = target })) end
end)
hold_focus(pulled_down())

local RIGHT_ALT = 108
local alt_held, alt_chord = false, false

hl.on("input.keyboard.key", function(code, _, state)
  if code ~= RIGHT_ALT then
    if state == 1 and alt_held then alt_chord = true end
    return
  end
  if state == 1 then
    if not alt_held then alt_held, alt_chord = true, false end
  elseif state == 0 and alt_held then
    alt_held = false
    if not alt_chord then
      hl.timer(function() toggle() end, { timeout = AFTER_RELEASE_MS, type = "oneshot" })
    end
  end
end)

local SHELF = "special:shelf"
local SHELL_EVENT = "shelf"

local function tell(what)
  hl.dispatch(hl.dsp.event(SHELL_EVENT .. " " .. what))
end

local function current()
  local monitor = hl.get_active_monitor()
  return monitor and monitor.active_workspace
end

local function shelved(window)
  return window and window.workspace and window.workspace.name == SHELF
end

local tiled = {}

local function minimize(window)
  if not window or shelved(window) or not window.workspace or window.workspace.id == nil or window.workspace.id < 1 then return end
  local target = "address:" .. window.address
  if window.fullscreen and window.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ window = target, action = "unset" }))
  end
  if not window.floating then
    tiled[window.address] = true
    local x, y, w, h = window.at.x, window.at.y, window.size.x, window.size.y
    hl.dispatch(hl.dsp.window.float({ window = target, action = "enable" }))
    hl.dispatch(hl.dsp.window.resize({ window = target, x = w, y = h }))
    hl.dispatch(hl.dsp.window.move({ window = target, x = x, y = y }))
  end
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = SHELF, follow = false }))
end

local function bring(address)
  local window = hl.get_window("address:" .. address)
  if not window then return end
  local target = "address:" .. address
  if shelved(window) then
    local ws = current()
    if not ws then return end
    hl.dispatch(hl.dsp.window.move({ window = target, workspace = tostring(ws.id), follow = false }))
    if tiled[address] then
      tiled[address] = nil
      hl.dispatch(hl.dsp.window.float({ window = target, action = "disable" }))
    end
  end
  hl.dispatch(hl.dsp.focus({ window = target }))
end

local function repack()
  local ids = {}
  for _, ws in ipairs(hl.get_workspaces()) do
    if ws.id and ws.id > 0 then table.insert(ids, ws.id) end
  end
  table.sort(ids)
  for rank, id in ipairs(ids) do
    if id ~= rank then
      hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(id), id = rank }))
    end
  end
end

local pending = false
local function repack_soon()
  if pending then return end
  pending = true
  hl.timer(function()
    pending = false
    repack()
  end, { timeout = 50, type = "oneshot" })
end

hl.on("workspace.removed", repack_soon)
hl.on("workspace.created", repack_soon)
hl.on("window.move_to_workspace", function()
  repack_soon()
  tell("changed")
end)
hl.on("window.close", function() tell("changed") end)
hl.on("window.minimize", function(window, state)
  if state == nil or state == true or state == 1 then minimize(window) end
end)

local veiled = {}
local function veil(on)
  if on then
    local ws = current()
    if not ws then return end
    for _, window in ipairs(hl.get_workspace_windows(ws.name)) do
      hl.dispatch(hl.dsp.window.set_prop({ window = "address:" .. window.address, prop = "opacity", value = "0" }))
      table.insert(veiled, window.address)
    end
  else
    for _, address in ipairs(veiled) do
      if hl.get_window("address:" .. address) then
        hl.dispatch(hl.dsp.window.set_prop({ window = "address:" .. address, prop = "opacity", value = "1" }))
      end
    end
    veiled = {}
  end
end

function shelf_veil(on) veil(on) end
function shelf_bring(address) bring(address) end
function shelf_minimize() minimize(hl.get_active_window()) end
function shelf_send(address)
  minimize(hl.get_window("address:" .. address))
  hl.dispatch(hl.dsp.window.set_prop({ window = "address:" .. address, prop = "opacity", value = "1" }))
end
function shelf_hide(address, on)
  hl.dispatch(hl.dsp.window.set_prop({ window = "address:" .. address, prop = "opacity", value = on and "0" or "1" }))
end

local function track(axis)
  local total = 0
  return {
    start = function(e)
      total = 0
      tell("begin " .. string.lower(e.direction))
    end,
    update = function(e)
      if not e.delta then return end
      total = total + (axis == "x" and e.delta.x or e.delta.y)
      tell(string.format("move %.1f", total))
    end,
    finish = function(e)
      tell(string.format("end %.1f %s", total, e.cancelled and "cancelled" or "done"))
    end,
  }
end

hl.gesture({ fingers = 3, direction = "horizontal", action = track("x") })
hl.gesture({ fingers = 3, direction = "vertical", action = track("y") })

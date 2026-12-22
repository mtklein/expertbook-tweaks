hl.plugin.load("/etc/expertbook/hyprland-plugins/flight.so")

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

local TILED = "shelf-tiled"
local FULL = "shelf-full"

local function tagged(window, wanted)
  local tags = window.tags
  if type(tags) == "table" then
    for _, tag in ipairs(tags) do if tag == wanted then return true end end
    return false
  end
  return tags ~= nil and string.find(tags, wanted, 1, true) ~= nil
end

local function prop(target, name, value)
  hl.dispatch(hl.dsp.window.set_prop({ window = target, prop = name, value = value }))
end

local function minimize(window)
  if not window or shelved(window) or not window.workspace or window.workspace.id == nil or window.workspace.id < 1 then return end
  local target = "address:" .. window.address
  local monitor = keeps_full(window) and not window.floating and window.monitor
  if keeps_full(window) then hl.dispatch(hl.dsp.window.tag({ window = target, tag = "+" .. FULL })) end
  if window.fullscreen and window.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ window = target, action = "unset" }))
  end
  if not window.floating then
    hl.dispatch(hl.dsp.window.tag({ window = target, tag = "+" .. TILED }))
    local x, y, w, h = window.at.x, window.at.y, window.size.x, window.size.y
    if monitor then
      x, y, w, h = monitor.x, monitor.y, monitor.width / monitor.scale, monitor.height / monitor.scale
      if monitor.transform % 2 == 1 then w, h = h, w end
    end
    hl.dispatch(hl.dsp.window.float({ window = target, action = "enable" }))
    hl.dispatch(hl.dsp.window.resize({ window = target, x = w, y = h }))
    hl.dispatch(hl.dsp.window.move({ window = target, x = x, y = y }))
  end
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = SHELF, follow = false }))
end

local function place(window, ws, still)
  local target = "address:" .. window.address
  prop(target, "no_anim", still and "1" or "0")
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = tostring(ws.id), follow = false }))
  if tagged(window, TILED) then
    hl.dispatch(hl.dsp.window.tag({ window = target, tag = "-" .. TILED }))
    hl.dispatch(hl.dsp.window.float({ window = target, action = "disable" }))
  end
end

local function fill(target)
  local window = hl.get_window(target)
  if not window or not tagged(window, FULL) then return full_again(window) end
  hl.dispatch(hl.dsp.window.tag({ window = target, tag = "-" .. FULL }))
  hl.dispatch(hl.dsp.window.fullscreen({ window = target, mode = "fullscreen", action = "set" }))
end

local function in_the_way(target)
  local ws = shelved(target) and current() or target.workspace
  if not ws or ws.special or keeps_full(target) or tagged(target, FULL) then return {} end
  local found, any = {}, false
  for _, window in ipairs(hl.get_workspace_windows(ws) or {}) do
    if window.address ~= target.address and keeps_full(window) then
      found[#found + 1] = window.address
      any = any or window.fullscreen > 0
    end
  end
  return any and found or {}
end

local function clear_full(target)
  for _, address in ipairs(in_the_way(target)) do minimize(hl.get_window("address:" .. address)) end
end

local function bring(address, flown)
  local window = hl.get_window("address:" .. address)
  local ws = current()
  if not window or (shelved(window) and not ws) then
    if flown then tell("lost " .. address) end
    return
  end
  local target = "address:" .. address
  clear_full(window)
  if shelved(window) then place(window, ws, flown) end
  hl.dispatch(hl.dsp.focus({ window = target }))
  fill(target)
  if flown then tell("brought " .. address) end
end

hl.on("window.move_to_workspace", function() tell("changed") end)
hl.on("window.close", function() tell("changed") end)
o.window({ workspace = SHELF }, { focus_on_activate = false })
hl.on("window.urgent", function(window)
  if shelved(window) and not (window.xwayland and tagged(window, FULL)) then tell("return " .. window.address) end
end)
hl.on("window.minimize", function(window, state)
  if state == nil or state == true or state == 1 then minimize(window) end
end)

function shelf_bring(address, flown) bring(address, flown) end
function shelf_landed(address) prop("address:" .. address, "no_anim", "0") end
function shelf_ask(address)
  local window = hl.get_window("address:" .. address)
  tell("asked " .. table.concat(window and in_the_way(window) or {}, ","))
end

function shelf_pick(address)
  local window = hl.get_window("address:" .. address)
  if window then clear_full(window) end
  tell("picked " .. address)
end

local function settle_soon(target)
  hl.timer(function() if hl.get_window(target) then prop(target, "no_anim", "0") end end, { timeout = 200, type = "oneshot" })
end

function shelf_untuck(address)
  local target = "address:" .. address
  local window, ws = hl.get_window(target), current()
  if not shelved(window) or not ws then return end
  local full = tagged(window, FULL)
  place(window, ws, true)
  if full then
    hl.dispatch(hl.dsp.window.tag({ window = target, tag = "-" .. FULL }))
    cover(address)
  end
  settle_soon(target)
end

function shelf_undo(address, swapped)
  local ws = current()
  minimize(hl.get_window("address:" .. address))
  for _, back in ipairs(swapped) do
    local target = "address:" .. back
    local window = hl.get_window(target)
    if window and ws then
      if shelved(window) then place(window, ws, true) end
      hl.dispatch(hl.dsp.focus({ window = target }))
      fill(target)
      settle_soon(target)
    end
  end
  tell("undone " .. address)
end

function shelf_send(address) minimize(hl.get_window("address:" .. address)) end

local pointer_at = ""
local pointer = hl.timer(function()
  local at = hl.get_cursor_pos()
  if not at then return end
  local now = string.format("%.0f %.0f", at.x, at.y)
  if now ~= pointer_at then
    pointer_at = now
    tell("at " .. now)
  end
end, { timeout = 33, type = "repeat" })
pointer:set_enabled(false)
function shelf_watch(on)
  pointer_at = ""
  pointer:set_enabled(on)
end

local function track(axis)
  local total = 0
  return {
    start = function(e)
      total = 0
      local at = hl.get_cursor_pos() or { x = -1, y = -1 }
      tell(string.format("begin %s %.0f %.0f", string.lower(e.direction), at.x, at.y))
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

for _, fingers in ipairs({ 3, 4 }) do
  hl.gesture({ fingers = fingers, direction = "horizontal", action = track("x") })
  hl.gesture({ fingers = fingers, direction = "vertical", action = track("y") })
end

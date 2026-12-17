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

local function tagged(window)
  local tags = window.tags
  if type(tags) == "table" then
    for _, tag in ipairs(tags) do if tag == TILED then return true end end
    return false
  end
  return tags ~= nil and string.find(tags, TILED, 1, true) ~= nil
end

local function prop(target, name, value)
  hl.dispatch(hl.dsp.window.set_prop({ window = target, prop = name, value = value }))
end

local function opacity(target, value)
  for _, name in ipairs({ "opacity", "opacity_inactive", "opacity_fullscreen" }) do prop(target, name, value) end
end

local function minimize(window, quiet)
  if not window or shelved(window) or not window.workspace or window.workspace.id == nil or window.workspace.id < 1 then return end
  local target = "address:" .. window.address
  if window.fullscreen and window.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ window = target, action = "unset" }))
  end
  if not window.floating then
    hl.dispatch(hl.dsp.window.tag({ window = target, tag = "+" .. TILED }))
    local x, y, w, h = window.at.x, window.at.y, window.size.x, window.size.y
    hl.dispatch(hl.dsp.window.float({ window = target, action = "enable" }))
    hl.dispatch(hl.dsp.window.resize({ window = target, x = w, y = h }))
    hl.dispatch(hl.dsp.window.move({ window = target, x = x, y = y }))
  end
  if quiet then
    opacity(target, "0")
    prop(target, "no_anim", "1")
  end
  hl.dispatch(hl.dsp.window.move({ window = target, workspace = SHELF, follow = false }))
end

local function bring(address, quiet)
  local window = hl.get_window("address:" .. address)
  if not window then return end
  local target = "address:" .. address
  if shelved(window) then
    local ws = current()
    if not ws then return end
    if not quiet then
      opacity(target, "1")
      prop(target, "no_anim", "0")
    end
    hl.dispatch(hl.dsp.window.move({ window = target, workspace = tostring(ws.id), follow = false }))
    if tagged(window) then
      hl.dispatch(hl.dsp.window.tag({ window = target, tag = "-" .. TILED }))
      hl.dispatch(hl.dsp.window.float({ window = target, action = "disable" }))
    end
  end
  hl.dispatch(hl.dsp.focus({ window = target }))
end

local function repack()
  local full, empty = {}, {}
  for _, ws in ipairs(hl.get_workspaces()) do
    if ws.id and ws.id > 0 then table.insert(ws.windows > 0 and full or empty, ws.id) end
  end
  table.sort(full)
  table.sort(empty)
  local order = full
  for _, id in ipairs(empty) do table.insert(order, id) end
  local moves = {}
  for rank, id in ipairs(order) do
    if id ~= rank then table.insert(moves, { from = id, to = rank }) end
  end
  if #moves == 0 then return end
  local spare = 100000
  for _, ws in ipairs(hl.get_workspaces()) do
    if ws.id and ws.id >= spare then spare = ws.id + 1 end
  end
  for k, m in ipairs(moves) do
    hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(m.from), id = spare + k }))
  end
  for k, m in ipairs(moves) do
    hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(spare + k), id = m.to }))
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
hl.on("window.close", function()
  repack_soon()
  tell("changed")
end)
hl.on("window.open", repack_soon)
o.window({ workspace = SHELF }, { focus_on_activate = false })
hl.on("window.urgent", function(window)
  if shelved(window) then tell("return " .. window.address) end
end)
hl.on("window.minimize", function(window, state)
  if state == nil or state == true or state == 1 then minimize(window) end
end)

local veiled = {}
local function veil(on)
  if on then
    local ws = current()
    if not ws then return end
    for _, window in ipairs(hl.get_workspace_windows(ws.name)) do
      opacity("address:" .. window.address, "0")
      table.insert(veiled, window.address)
    end
  else
    for _, address in ipairs(veiled) do
      if hl.get_window("address:" .. address) then
        opacity("address:" .. address, "1")
      end
    end
    veiled = {}
  end
end

function shelf_veil(on) veil(on) end
function shelf_bring(address, quiet) bring(address, quiet) end
function shelf_show(address)
  opacity("address:" .. address, "1")
  prop("address:" .. address, "no_anim", "0")
end
function shelf_minimize() minimize(hl.get_active_window()) end
function shelf_send(address) minimize(hl.get_window("address:" .. address), true) end
function shelf_hide(address, on)
  if not on then return shelf_show(address) end
  prop("address:" .. address, "no_anim", "1")
  opacity("address:" .. address, "0")
end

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

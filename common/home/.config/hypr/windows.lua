o.window(".*", { suppress_event = "maximize" })
o.window({ class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false }, { no_focus = true })

o.window("com\\.mitchellh\\.ghostty", { tag = "+terminal" })

o.window({ tag = "floating-window" }, { float = true, center = true, size = { 875, 600 } })
o.window("(org.gnome.NautilusPreviewer|imv|mpv)", { tag = "+floating-window" })
o.window("xdg-desktop-portal-gtk", { tag = "+floating-window" })
o.window({
  class = "org.gnome.Nautilus",
  title = "^(Open.*Files?|Open [F|f]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to [open|save].*|[C|c]hoose.*)",
}, { tag = "+floating-window" })

o.window("chromium-browser", { tile = true })
o.window({ title = "(Picture.?in.?[Pp]icture)" }, {
  float = true,
  pin = true,
  size = { 600, 338 },
  keep_aspect_ratio = true,
  move = { "(monitor_w-window_w-40)", "(monitor_h*0.04)" },
})

o.window("steam", { float = true, idle_inhibit = "fullscreen" })
o.window({ class = "steam", title = "Steam" }, { tile = true })
o.window({ class = "steam", title = "Friends List" }, { size = { 460, 800 } })
hl.on("window.close", function(window)
  if window and window.class == "steam" then
    hl.exec_cmd("steam-quit-when-closed")
  end
end)
hl.on("window.open", function()
  hl.exec_cmd("x-focus-heal")
end)

o.window("GeForceNOW", { idle_inhibit = "fullscreen", tag = "+wheel_scroll" })
o.window({ class = "GeForceNOW", fullscreen = true }, { tag = "+touch_mouse" })

o.window({ title = "^Arrange Displays$" }, { float = true, center = true, size = { 820, 560 } })

hl.layer_rule({ match = { namespace = "^shell-.*$" }, no_anim = true, animation = "none" })
hl.layer_rule({ match = { namespace = "^shell-bar$" }, tile_around = true })

local function empty_workspace(from)
  local order = {}
  for id = from + 1, 9 do order[#order + 1] = id end
  for id = 1, math.min(from - 1, 9) do order[#order + 1] = id end
  for _, id in ipairs(order) do
    local ws = hl.get_workspace(tostring(id))
    if not ws or ws.is_empty then return id end
  end
end

local function shares_workspace(window, ws)
  for _, other in ipairs(hl.get_workspace_windows(ws)) do
    if other.address ~= window.address and other.mapped and not other.hidden and not other.pinned then return true end
  end
  return false
end

local came_from = {}

hl.on("window.fullscreen", function(window)
  hl.timer(function()
    if not window or not window.mapped or window.pinned then return end
    local ws = window.workspace
    if not ws or ws.special or ws.id < 1 then return end
    if window.fullscreen < 2 then
      local home = came_from[window.address]
      came_from[window.address] = nil
      if home and home ~= ws.id then hl.dispatch(hl.dsp.window.move({ window = window, workspace = tostring(home) })) end
      return
    end
    if not shares_workspace(window, ws) then return end
    local target = empty_workspace(ws.id)
    if target then
      came_from[window.address] = ws.id
      hl.dispatch(hl.dsp.window.move({ window = window, workspace = tostring(target) }))
    end
  end, { timeout = 1, type = "oneshot" })
end)

hl.on("window.close", function(window)
  if window then came_from[window.address] = nil end
end)

local function comfortable(window)
  local monitor = window.monitor or hl.get_active_monitor()
  if not monitor then return end
  local width = math.floor(math.min(monitor.width / monitor.scale * 0.85, 1400))
  local height = math.floor(math.min(monitor.height / monitor.scale * 0.85, 950))
  hl.dispatch(hl.dsp.window.resize({ x = width, y = height }))
  hl.dispatch(hl.dsp.window.center())
end

local REACH = os.getenv("XDG_RUNTIME_DIR") .. "/bar-reach"
local fitted = {}
local reach = {}
do
  local f = io.open(REACH)
  for line in f and f:lines() or function() end do
    local name, width = line:match("^(%S+) (%d+)$")
    if name then reach[name] = tonumber(width) end
  end
  if f then f:close() end
end

local function fit_screens()
  local ok, monitors = pcall(hl.get_monitors)
  local changed = false
  for _, monitor in ipairs(ok and monitors or {}) do
    local scale = monitor.scale and monitor.scale > 0 and monitor.scale or 1
    local width, height = monitor.width / scale, monitor.height / scale
    if monitor.transform % 2 == 1 then width, height = height, width end
    local clear = math.max(o.lone_right, (reach[monitor.name] or 0) + 10)
    local wide = math.min(width - 10 - clear, math.max(o.lone_width, math.floor(height * o.console_share) * o.console_box))
    local side = math.max(10, math.floor((width - wide) / 2))
    local right = math.max(side, clear)
    local left = math.max(10, width - wide - right)
    local key = left .. " " .. right
    if fitted[monitor.name] ~= key then
      fitted[monitor.name] = key
      changed = true
      hl.workspace_rule({ workspace = "m[" .. monitor.name .. "] s[false]", gaps_out = 10 })
      hl.workspace_rule({ workspace = "m[" .. monitor.name .. "] s[false] w[tv1]", gaps_out = { top = 10, right = right, bottom = 10, left = left } })
    end
  end
  if changed then hl.exec_scheduled_prop_refresh_immediately() end
end

function bar_reach(name, width)
  if width == reach[name] then return end
  reach[name] = width
  local f = io.open(REACH, "w")
  if f then
    for monitor, wide in pairs(reach) do f:write(monitor, " ", wide, "\n") end
    f:close()
  end
  fit_screens()
end

fit_screens()
hl.on("monitor.layout_changed", fit_screens)
hl.on("monitor.added", fit_screens)

local showing = {}
local lent = {}
local settling = 0

local function live_monitors()
  local ok, monitors = pcall(hl.get_monitors)
  local live = {}
  for _, monitor in ipairs(ok and monitors or {}) do live[monitor.name] = monitor end
  return live
end

local function note_showing()
  if settling > 0 then return end
  for name, monitor in pairs(live_monitors()) do
    local ws = monitor.active_workspace
    if ws and not ws.special then showing[name] = ws.id end
  end
end

note_showing()
for _, event in ipairs({ "workspace.active", "workspace.created", "workspace.removed" }) do
  hl.on(event, function() hl.timer(note_showing, { timeout = 700, type = "oneshot" }) end)
end

local function windows_of(id)
  local ws = hl.get_workspace(tostring(id))
  local found = {}
  for _, window in ipairs(ws and hl.get_workspace_windows(ws) or {}) do
    if window.mapped and not window.pinned then found[#found + 1] = window end
  end
  return found
end

local function shown_on(live, id)
  for name, monitor in pairs(live) do
    if monitor.active_workspace and monitor.active_workspace.id == id then return name end
  end
end

local function settle_screens()
  local live = live_monitors()
  local seen = {}
  for name, id in pairs(showing) do
    for _, window in ipairs(windows_of(id)) do seen[#seen + 1] = { address = window.address, from = name } end
    if not live[name] then showing[name] = nil end
  end
  for name, loan in pairs(lent) do
    local onto = live[name] and live[name].active_workspace
    if onto and not onto.special then
      lent[name] = nil
      for _, window in ipairs(hl.get_windows()) do
        if loan[window.address] and window.workspace and not window.workspace.special then
          hl.dispatch(hl.dsp.window.move({ window = "address:" .. window.address, workspace = tostring(onto.id), follow = false }))
        end
      end
    end
  end
  local at = {}
  for _, window in ipairs(hl.get_windows()) do at[window.address] = window end
  for _, was in ipairs(seen) do
    local window = at[was.address]
    local ws = window and window.workspace
    if ws and not ws.special and not shown_on(live, ws.id) then
      local host = window.monitor and live[window.monitor.name]
      for _, monitor in pairs(live) do
        if not host or (monitor.focused and not (window.monitor and live[window.monitor.name])) then host = monitor end
      end
      local onto = host and host.active_workspace
      if onto and not onto.special then
        hl.dispatch(hl.dsp.window.move({ window = "address:" .. was.address, workspace = tostring(onto.id), follow = false }))
        if not live[was.from] then
          lent[was.from] = lent[was.from] or {}
          lent[was.from][was.address] = true
        end
      end
    end
  end
end

local function screens_moved()
  settling = settling + 1
  hl.timer(function()
    settling = settling - 1
    if settling > 0 then return end
    settle_screens()
    hl.timer(note_showing, { timeout = 400, type = "oneshot" })
  end, { timeout = 400, type = "oneshot" })
end

hl.on("monitor.removed", screens_moved)
hl.on("monitor.added", screens_moved)

function cycle_window()
  local window = hl.get_active_window()
  if not window then return end
  if window.fullscreen and window.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
    if not window.floating then
      hl.dispatch(hl.dsp.window.float({ action = "set" }))
      comfortable(window)
    end
    return
  end
  if window.floating then
    if window.pinned then hl.dispatch(hl.dsp.window.pin({ action = "unset" })) end
    hl.dispatch(hl.dsp.window.float({ action = "unset" }))
    return
  end
  hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set" }))
end

function toggle_tiling(pinned)
  local window = hl.get_active_window()
  if not window then return end
  if window.fullscreen and window.fullscreen > 0 then hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" })) end
  if window.floating then
    if window.pinned then hl.dispatch(hl.dsp.window.pin({ action = "unset" })) end
    hl.dispatch(hl.dsp.window.float({ action = "unset" }))
    return
  end
  hl.dispatch(hl.dsp.window.float({ action = "set" }))
  comfortable(window)
  if pinned then hl.dispatch(hl.dsp.window.pin({ action = "set" })) end
end


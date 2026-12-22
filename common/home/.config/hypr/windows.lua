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

local FOCUS_FOLLOWS_MOUSE = 1
local covered = {}
local dropped = nil

local function full(window) return window.fullscreen and window.fullscreen > 0 end

function keeps_full(window) return full(window) or covered[window.address] == true end

function full_again(window)
  if not window or not covered[window.address] then return end
  covered[window.address] = nil
  if not full(window) then
    hl.dispatch(hl.dsp.window.fullscreen({ window = "address:" .. window.address, mode = "fullscreen", action = "set" }))
  end
end

local function hides_the_focus(window)
  local ws, monitor = window.workspace, hl.get_active_monitor()
  local active = hl.get_active_window()
  return ws and not ws.special and monitor and monitor.active_workspace and monitor.active_workspace.id == ws.id
    and not (active and active.address == window.address)
end

hl.on("window.fullscreen", function(window)
  if not window then return end
  covered[window.address] = nil
  if full(window) then
    if hides_the_focus(window) then hl.dispatch(hl.dsp.focus({ window = "address:" .. window.address })) end
    return
  end
  dropped = window.address
  hl.timer(function() dropped = nil end, { timeout = 1, type = "oneshot" })
end)

hl.on("window.active", function(window, reason)
  if not window then return end
  if dropped and dropped ~= window.address then
    covered[dropped] = true
    dropped = nil
  end
  if reason ~= FOCUS_FOLLOWS_MOUSE then full_again(window) end
end)

for _, event in ipairs({ "window.open_early", "window.move_to_workspace", "window.close" }) do
  hl.on(event, function(window)
    if not window then return end
    covered[window.address] = nil
    if dropped == window.address then dropped = nil end
  end)
end

function cover(address) covered[address] = true end

local function tile(window)
  if window.pinned then hl.dispatch(hl.dsp.window.pin({ action = "unset" })) end
  covered[window.address] = nil
  hl.dispatch(hl.dsp.window.float({ action = "unset" }))
  for _, other in ipairs(window.workspace and hl.get_workspace_windows(window.workspace) or {}) do
    if other.address ~= window.address and full(other) then
      hl.dispatch(hl.dsp.window.fullscreen({ window = "address:" .. other.address, action = "unset" }))
      dropped = nil
      cover(other.address)
    end
  end
end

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
  if window.floating then return tile(window) end
  hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set" }))
end

function toggle_tiling(pinned)
  local window = hl.get_active_window()
  if not window then return end
  if window.fullscreen and window.fullscreen > 0 then hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" })) end
  if window.floating then return tile(window) end
  hl.dispatch(hl.dsp.window.float({ action = "set" }))
  comfortable(window)
  if pinned then hl.dispatch(hl.dsp.window.pin({ action = "set" })) end
end


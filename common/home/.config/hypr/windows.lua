o.window(".*", { suppress_event = "maximize" })
o.window({ class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false }, { no_focus = true })

o.window("(foot|console|org\\.codeberg\\.dnkl\\.foot|TUI\\..*)", { tag = "+terminal" })

o.window({ tag = "floating-window" }, { float = true, center = true, size = { 875, 600 } })
o.window("(org.gnome.NautilusPreviewer|org.gnome.Evince|About|TUI.float|imv|mpv)", { tag = "+floating-window" })
o.window("xdg-desktop-portal-gtk", { tag = "+floating-window" })
o.window({
  class = "org.gnome.Nautilus",
  title = "^(Open.*Files?|Open [F|f]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to [open|save].*|[C|c]hoose.*)",
}, { tag = "+floating-window" })
o.window({ tag = "noidle" }, { idle_inhibit = "always" })

o.window("((google-)?[cC]hrom(e|ium))", { tag = "+chromium-based-browser" })
o.window({ tag = "chromium-based-browser" }, { tile = true })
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
local AROUND_BAR = o.patched("tile_around")
if AROUND_BAR then hl.layer_rule({ match = { namespace = "^shell-bar$" }, tile_around = true }) end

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

local STRIPS = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/bar-strips"
local REACH = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/bar-reach"
local fitted = {}
local bare = {}
local reach = {}
do
  local f = io.open(REACH)
  for line in f and f:lines() or function() end do
    local name, width = line:match("^(%S+) (%d+)$")
    if name then reach[name] = tonumber(width) end
  end
  if f then f:close() end
end
do
  local f = io.open(STRIPS)
  for name in f and f:lines() or function() end do bare[name] = true end
  if f then f:close() end
end

local function fit_screens()
  local ok, monitors = pcall(hl.get_monitors)
  local changed = false
  for _, monitor in ipairs(ok and monitors or {}) do
    local scale = monitor.scale and monitor.scale > 0 and monitor.scale or 1
    local width, height = monitor.width / scale, monitor.height / scale
    if monitor.transform % 2 == 1 then width, height = height, width end
    local wide = math.min(width - 20, math.floor(height * o.console_share) * o.console_box)
    local side = math.max(10, math.floor((width - wide) / 2))
    local right = math.max(side, math.min((reach[monitor.name] or 0) + 10, width - wide - 10))
    local left = math.max(10, width - wide - right)
    local top = (AROUND_BAR or bare[monitor.name]) and 10 or 36
    local key = left .. " " .. right .. " " .. top
    if fitted[monitor.name] ~= key then
      fitted[monitor.name] = key
      changed = true
      hl.workspace_rule({ workspace = "m[" .. monitor.name .. "] s[false]", gaps_out = { top = top, right = 10, bottom = 10, left = 10 } })
      hl.workspace_rule({ workspace = "m[" .. monitor.name .. "] s[false] w[tv1]", gaps_out = { top = top, right = right, bottom = 10, left = left } })
    end
  end
  if changed then hl.exec_scheduled_prop_refresh_immediately() end
end

function bar_strip(name, shown)
  bare[name] = not shown or nil
  local f = io.open(STRIPS, "w")
  if f then
    for monitor in pairs(bare) do f:write(monitor, "\n") end
    f:close()
  end
  fit_screens()
end

function bar_reach(name, width)
  if width <= (reach[name] or 0) then return end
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

local function note_showing()
  local ok, monitors = pcall(hl.get_monitors)
  for _, monitor in ipairs(ok and monitors or {}) do
    local ws = monitor.active_workspace
    if ws then showing[monitor.name] = ws.id end
  end
end

note_showing()
hl.on("workspace.active", note_showing)

hl.on("monitor.removed", function(gone)
  local name = gone and gone.name
  local id = name and showing[name]
  showing[name or ""] = nil
  if not id then return end
  hl.timer(function()
    local ws = hl.get_workspace(tostring(id))
    local windows = ws and hl.get_workspace_windows(ws) or {}
    local ok, monitors = pcall(hl.get_monitors)
    local host = ok and monitors and monitors[1]
    local onto = host and host.active_workspace
    if #windows == 0 or not onto or onto.id == id then return end
    if #hl.get_workspace_windows(onto) == 0 then
      hl.dispatch(hl.dsp.focus({ monitor = host.name }))
      hl.dispatch(hl.dsp.focus({ workspace = tostring(id), on_current_monitor = true }))
    else
      local addresses = {}
      for _, window in ipairs(windows) do
        addresses[#addresses + 1] = window.address
        hl.dispatch(hl.dsp.window.move({ window = "address:" .. window.address, workspace = tostring(onto.id), follow = false }))
      end
      lent[name] = { home = id, windows = addresses }
    end
    note_showing()
  end, { timeout = 300, type = "oneshot" })
end)

hl.on("monitor.added", function(back)
  local loan = back and lent[back.name]
  if not loan then
    hl.timer(note_showing, { timeout = 500, type = "oneshot" })
    return
  end
  lent[back.name] = nil
  hl.timer(function()
    local there = {}
    for _, window in ipairs(hl.get_windows()) do there[window.address] = true end
    for _, address in ipairs(loan.windows) do
      if there[address] then
        hl.dispatch(hl.dsp.window.move({ window = "address:" .. address, workspace = tostring(loan.home), follow = false }))
      end
    end
    note_showing()
  end, { timeout = 500, type = "oneshot" })
end)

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

function cycle_window_mode()
  local window = hl.get_active_window()
  if not window then return end
  if window.fullscreen and window.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
    hl.dispatch(hl.dsp.window.float({ action = "unset" }))
  elseif window.floating then
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set" }))
  else
    hl.dispatch(hl.dsp.window.float({ action = "set" }))
  end
end

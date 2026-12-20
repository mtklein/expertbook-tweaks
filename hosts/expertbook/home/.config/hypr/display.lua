local home = os.getenv("HOME") or ""
local state = home .. "/.local/state/"
local SCALES = { 4 / 3, 5 / 3, 2 }

local function read_number(path, fallback)
  local f = io.open(path)
  if not f then return fallback end
  local value = tonumber(f:read("l") or "")
  f:close()
  return value or fallback
end

local function write_number(path, value)
  local f = io.open(path, "w")
  if f then f:write(string.format("%g\n", value)); f:close() end
end

hl.env("GDK_SCALE", "2")
hl.env("QSG_DISTANCEFIELD_ANTIALIASING", "gray")
local function read_screens()
  local f = io.open(state .. "screens")
  local laptop, external = (f and f:read("l") or ""):match("^([01]) ([01])$")
  if f then f:close() end
  return laptop ~= "0", external ~= "0"
end

local function external_attached()
  local pipe = io.popen("for f in /sys/class/drm/card*-*/status; do case $f in *eDP*) ;; *) cat $f ;; esac; done 2>/dev/null")
  local text = pipe and pipe:read("a") or ""
  if pipe then pipe:close() end
  for line in text:gmatch("[^\n]+") do
    if line == "connected" then return true end
  end
  return false
end

local laptop_on, external_on = read_screens()
local externals_off = not external_on
local laptop_off = false
local screen_off = false

local function others_rule()
  if externals_off then
    hl.monitor({ output = "", disabled = true })
  else
    hl.monitor({ output = "", disabled = false, mode = "preferred", position = "auto", scale = 2 })
  end
end
others_rule()

local function nearest_scale(value)
  local best = 1
  for i, scale in ipairs(SCALES) do
    if math.abs(scale - value) < math.abs(SCALES[best] - value) then best = i end
  end
  return best
end

local edp_scale_index = nearest_scale(read_number(state .. "edp-scale", 5 / 3))
local edp_scale = SCALES[edp_scale_index]
local scale_tied = read_number(state .. "scale-tied", 1) ~= 0

local function hdr_frame_average(blocks)
  local i = 1
  while i <= #blocks do
    local header = blocks:byte(i)
    local tag, length = math.floor(header / 32), header % 32
    if tag == 7 and length >= 5 and blocks:byte(i + 1) == 6 and blocks:byte(i + 5) > 0 then
      return 50 * 2 ^ (blocks:byte(i + 5) / 32)
    end
    i = i + 1 + length
  end
end

local function edid_full_screen_nits()
  local edid
  for card = 0, 3 do
    local f = io.open(string.format("/sys/class/drm/card%d-eDP-1/edid", card), "rb")
    if f then
      edid = f:read("a")
      f:close()
      if edid and #edid >= 256 then break end
    end
  end
  for start = 129, #(edid or "") - 127, 128 do
    local block = edid:sub(start, start + 127)
    local nits
    if block:byte(1) == 0x02 then
      nits = hdr_frame_average(block:sub(5, block:byte(3)))
    elseif block:byte(1) == 0x70 then
      local i, last = 6, 5 + block:byte(3)
      while i + 2 <= last and not nits do
        local length = block:byte(i + 2)
        if block:byte(i) == 0x81 then nits = hdr_frame_average(block:sub(i + 3, i + 2 + length)) end
        i = i + 3 + length
      end
    end
    if nits then return nits end
  end
end

edp_sdr_white = edid_full_screen_nits() or 600
edp_brightness_gamma = 2.2

local function saved_level()
  return read_number(state .. "hdr-brightness", 1.0)
end

local places = {}
do
  local f = io.open(state .. "monitor-places")
  for line in f and f:lines() or function() end do
    local side, along, description = line:match("^(%a+) (%-?[%d.]+) (.+)$")
    if side then places[description] = { side = side, along = tonumber(along) } end
  end
  if f then f:close() end
end

local function origin(description, width, height, side, along)
  local place = places[description] or { side = side, along = along }
  local laptop_width, laptop_height = 2880 / edp_scale, 1800 / edp_scale
  if place.side == "left" then return -width, math.floor(place.along * (laptop_height - height)) end
  if place.side == "right" then return math.floor(laptop_width), math.floor(place.along * (laptop_height - height)) end
  if place.side == "above" then return math.floor(place.along * (laptop_width - width)), -height end
  return math.floor(place.along * (laptop_width - width)), math.floor(laptop_height)
end

local function white(nits)
  if nits <= 0 then return 1, 0.0001 end
  local whole = math.max(1, math.ceil(nits - 1e-6))
  return whole, math.max(0.0001, math.min(1, nits / whole))
end

local beside = { name = "Apple Computer Inc Studio XDR", match = "desc:Apple Computer Inc Studio XDR", mode = "5120x2880@120.04", width = 5120, height = 2880, scale = SCALES[scale_tied and edp_scale_index or nearest_scale(read_number(state .. "beside-scale", 2))], limit = 1000, tied = read_number(state .. "beside-tied", 1) ~= 0, nits = read_number(state .. "beside-nits", 200) }

local edp_closed = false

function edp_hdr_level(level, mode)
  local nits = level <= 0 and 0 or edp_sdr_white * level ^ edp_brightness_gamma
  local whole, remainder = white(nits)
  if not edp_closed and not laptop_off then
    hl.monitor({
      output = "eDP-1", mode = mode or "preferred", position = "0x0", scale = edp_scale,
      bitdepth = 10, cm = "hdr",
      sdr_max_luminance = whole,
      sdrbrightness = remainder,
      sdr_min_luminance = 0,
    })
  end
  if externals_off then
    hl.monitor({ output = beside.match, disabled = true })
    return
  end
  whole, remainder = white(math.min(beside.limit, beside.tied and not edp_closed and nits or beside.nits))
  hl.monitor({
    output = beside.match, disabled = false, mode = beside.mode, scale = beside.scale,
    position = string.format("%dx%d", origin(beside.name, beside.width / beside.scale, beside.height / beside.scale, "left", 1)),
    bitdepth = 10, cm = "hdr",
    sdr_max_luminance = whole,
    sdrbrightness = remainder,
    sdr_min_luminance = 0,
  })
end

local function place_others()
  local ok, monitors = pcall(hl.get_monitors)
  for _, monitor in ipairs(ok and monitors or {}) do
    local description = (monitor.description or ""):gsub(" 0x%x+$", "")
    if monitor.name ~= "eDP-1" and description ~= beside.name and places[description] then
      hl.monitor({
        output = "desc:" .. description, mode = "preferred", scale = monitor.scale,
        position = string.format("%dx%d", origin(description, monitor.width / monitor.scale, monitor.height / monitor.scale)),
      })
    end
  end
end

function place_monitor(description, side, along)
  description = description:gsub(" 0x%x+$", "")
  places[description] = { side = side, along = along }
  local f = io.open(state .. "monitor-places", "w")
  if f then
    for name, place in pairs(places) do f:write(string.format("%s %g %s\n", place.side, place.along, name)) end
    f:close()
  end
  edp_hdr_level(saved_level())
  place_others()
end

hl.on("monitor.added", function() place_others() end)

local function beside_focused()
  local ok, monitors = pcall(hl.get_monitors)
  for _, monitor in ipairs(ok and monitors or {}) do
    if monitor.focused then return (monitor.description or ""):find(beside.name, 1, true) ~= nil end
  end
  return false
end

local function laptop_nits()
  local level = saved_level()
  return level <= 0 and 0 or edp_sdr_white * level ^ edp_brightness_gamma
end

function beside_set(nits)
  beside.nits = math.max(2, math.min(beside.limit, nits))
  if not edp_closed then
    beside.tied = false
    write_number(state .. "beside-tied", 0)
  end
  write_number(state .. "beside-nits", beside.nits)
  edp_hdr_level(saved_level())
end

function beside_tie(on)
  beside.tied = on
  if not on then
    beside.nits = math.max(2, math.min(beside.limit, laptop_nits()))
    write_number(state .. "beside-nits", beside.nits)
  end
  write_number(state .. "beside-tied", on and 1 or 0)
  edp_hdr_level(saved_level())
end

local function beside_pop()
  local ok, monitors = pcall(hl.get_monitors)
  for _, monitor in ipairs(ok and monitors or {}) do
    if (monitor.description or ""):find(beside.name, 1, true) then
      local nits = math.min(beside.limit, beside.tied and not edp_closed and laptop_nits() or beside.nits)
      local percent = math.floor((nits / beside.limit) ^ (1 / edp_brightness_gamma) * 100 + 0.5)
      hl.exec_cmd(string.format("qs ipc call osd popOn %s brightness %d '%d%%'", monitor.name, percent, percent))
    end
  end
end

function beside_osd()
  if beside.tied and not edp_closed then beside_pop() end
end

function beside_step(direction, fine, quiet)
  if not beside_focused() then return end
  local silent = quiet == 1 or quiet == true
  if beside.tied and not edp_closed then
    hl.exec_cmd(string.format("hdr-brightness %s--monitor eDP-1 %s", silent and "--no-osd " or "",
      direction > 0 and (fine and "+1%" or "+5%") or (fine and "1%-" or "5%-")))
    return
  end
  beside_set(beside.nits * (fine and 1.03 or 1.15) ^ direction)
  if not silent then beside_pop() end
end

local function report_scale()
  local f = io.open(state .. "display-scale", "w")
  if f then
    f:write(string.format("%d %d %d\n", scale_tied and 1 or 0, nearest_scale(edp_scale), nearest_scale(beside.scale)))
    f:close()
  end
end

local pinned = nil

local function pin_pointer()
  local pos = hl.get_cursor_pos()
  local ok, monitors = pcall(hl.get_monitors)
  if not pos or not ok then return end
  for _, monitor in ipairs(monitors) do
    local scale = monitor.scale and monitor.scale > 0 and monitor.scale or 1
    local x, y = pos.x - monitor.x, pos.y - monitor.y
    if x >= 0 and y >= 0 and x < monitor.width / scale and y < monitor.height / scale then
      pinned = { name = monitor.name, x = x * scale, y = y * scale }
      hl.timer(function() pinned = nil end, { timeout = 1500, type = "oneshot" })
      return
    end
  end
end

local function put_pointer_back()
  if not pinned then return end
  local ok, monitors = pcall(hl.get_monitors)
  for _, monitor in ipairs(ok and monitors or {}) do
    if monitor.name == pinned.name and monitor.scale and monitor.scale > 0 then
      hl.dispatch(hl.dsp.cursor.move({ x = monitor.x + pinned.x / monitor.scale, y = monitor.y + pinned.y / monitor.scale }))
    end
  end
end

hl.on("monitor.layout_changed", put_pointer_back)

function display_scale(which, index)
  pin_pointer()
  local scale = SCALES[math.max(1, math.min(#SCALES, math.floor(index + 0.5)))]
  if which == "all" then
    scale_tied = true
    edp_scale, beside.scale = scale, scale
  else
    scale_tied = false
    if which == "laptop" then edp_scale = scale else beside.scale = scale end
  end
  write_number(state .. "edp-scale", edp_scale)
  write_number(state .. "beside-scale", beside.scale)
  write_number(state .. "scale-tied", scale_tied and 1 or 0)
  edp_hdr_level(saved_level())
  place_others()
  report_scale()
end

function display_scale_tie(on)
  if on then
    display_scale("all", nearest_scale(edp_closed and beside.scale or edp_scale))
  else
    scale_tied = false
    write_number(state .. "scale-tied", 0)
    report_scale()
  end
end

report_scale()

write_number(state .. "hdr-sdr-white", edp_sdr_white)
write_number(state .. "hdr-brightness-gamma", edp_brightness_gamma)
edp_hdr_level(saved_level())

dofile(home .. "/.config/hypr/tv-mode.lua")

local SCREEN_OFF = state .. "screen-off"
os.remove(SCREEN_OFF)

local function save_screens()
  local f = io.open(state .. "screens", "w")
  if f then f:write(laptop_on and "1" or "0", " ", external_on and "1" or "0", "\n"); f:close() end
end

local function power(on)
  screen_off = not on
  hl.config({ misc = { key_press_enables_dpms = on, mouse_move_enables_dpms = on } })
  hl.dispatch(hl.dsp.dpms({ action = on and "on" or "off" }))
  if on then
    os.remove(SCREEN_OFF)
  else
    local f = io.open(SCREEN_OFF, "w")
    if f then f:close() end
  end
end

local function apply_screens()
  externals_off = not external_on
  local shows = external_on and external_attached()
  local off = not laptop_on and shows
  if not laptop_on and not shows then
    if not screen_off then power(false) end
    return
  end
  if screen_off then power(true) end
  if externals_off and edp_closed then
    edp_closed = false
    hl.monitor({ output = "eDP-1", disabled = false })
  end
  if not off and laptop_off then
    laptop_off = false
    if not edp_closed and not tv_panel_off then hl.monitor({ output = "eDP-1", disabled = false }) end
  end
  others_rule()
  edp_hdr_level(saved_level())
  place_others()
  if off and not laptop_off then
    laptop_off = true
    hl.monitor({ output = "eDP-1", disabled = true })
  end
end

function display_screen(which, on)
  if which == "laptop" then laptop_on = on else external_on = on end
  save_screens()
  apply_screens()
end

function display_screen_toggle(which)
  if which == "laptop" then display_screen(which, not laptop_on) else display_screen(which, not external_on) end
end

function edp_screen(on)
  if on == laptop_on and not (on and screen_off) then return end
  display_screen("laptop", on)
end

local external_first = false

local function shown_windows()
  local laptop, external = 0, 0
  for _, window in ipairs(hl.get_windows()) do
    local ws, monitor = window.workspace, window.monitor
    if ws and monitor and not ws.special and monitor.active_workspace and monitor.active_workspace.id == ws.id then
      if monitor.name == "eDP-1" then laptop = laptop + 1 else external = external + 1 end
    end
  end
  return laptop, external
end

function display_screens_cycle()
  if not external_attached() then
    display_screen("laptop", not laptop_on)
    return
  end
  if laptop_on and external_on then
    local laptop, external = shown_windows()
    external_first = external > 0 and laptop == 0
    laptop_on, external_on = not external_first, external_first
  elseif not laptop_on and not external_on then
    laptop_on, external_on = true, true
  elseif laptop_on == external_first then
    laptop_on, external_on = false, false
  else
    laptop_on, external_on = not laptop_on, not external_on
  end
  save_screens()
  apply_screens()
  if not laptop_on and not external_on then return end
  local glyph = laptop_on and not external_on and "󰌢" or "󰍹"
  local said = laptop_on and external_on and "both screens" or (laptop_on and "laptop only" or "external only")
  hl.timer(function()
    hl.exec_cmd(string.format("qs ipc call osd pop %s -1 '%s'", glyph, said))
  end, { timeout = 700, type = "oneshot" })
end

local function screens_changed()
  hl.timer(function()
    local shows = external_on and external_attached()
    if not laptop_on and not shows and laptop_off then
      laptop_on = true
      save_screens()
    end
    if (not laptop_on and shows) ~= laptop_off then apply_screens() end
  end, { timeout = 500, type = "oneshot" })
end

hl.on("monitor.added", screens_changed)
hl.on("monitor.removed", screens_changed)

local function lid_closed()
  local pipe = io.popen("cat /proc/acpi/button/lid/*/state 2>/dev/null")
  local text = pipe and pipe:read("a") or ""
  if pipe then pipe:close() end
  return text:find("closed", 1, true) ~= nil
end

local function stays_awake()
  local f = io.open((os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/lid-stays-awake")
  if f then f:close() end
  return f ~= nil
end

function edp_lid(closed)
  if closed then
    if not stays_awake() then return end
    if not edp_closed and beside.tied then beside.nits = math.max(2, math.min(beside.limit, laptop_nits())) end
    edp_closed = true
    hl.monitor({ output = "eDP-1", disabled = true })
    edp_hdr_level(saved_level())
  elseif not tv_panel_off then
    edp_closed = false
    if not laptop_off then hl.monitor({ output = "eDP-1", disabled = false }) end
    edp_hdr_level(saved_level())
  end
end

if lid_closed() and stays_awake() then edp_lid(true) end
if not laptop_on and not (external_on and external_attached()) then
  laptop_on = true
end
save_screens()
if not laptop_on or not external_on then apply_screens() end

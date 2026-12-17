local function shell(name)
  return hl.dsp.global("shell:" .. name)
end

local function tap(mods, key)
  hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
  hl.timer(function()
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
  end, { timeout = 50, type = "oneshot" })
end

local function in_terminal()
  local window = hl.get_active_window()
  for _, tag in ipairs(window and window.tags or {}) do
    if tag:gsub("%*$", "") == "terminal" then return true end
  end
  return false
end

o.bind("SUPER + SPACE", "Terminal", o.app("ghostty --working-directory=home"))
o.bind("SUPER + RETURN", "Browser", o.app("chromium"))
o.bind("SUPER + B", "Browser", o.app("chromium"))
o.bind("SUPER + SHIFT + code:201", "Menu", shell("menu"))

o.bind("SUPER + W", "Close window", hl.dsp.window.close())
o.bind("SUPER + Q", "Close window", hl.dsp.window.close())
o.bind("SUPER + mouse:272", "Move window", hl.dsp.window.drag(), { mouse = true })
o.bind("SUPER + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
o.bind("SUPER + T", "Float or tile window", function() toggle_tiling(false) end)
o.bind("SUPER + O", "Pop window out, on every workspace", function() toggle_tiling(true) end)

for workspace = 1, 9 do
  local key = "code:" .. (workspace + 9)
  o.bind("SUPER + " .. key, "Workspace " .. workspace, hl.dsp.focus({ workspace = tostring(workspace), on_current_monitor = true }))
  o.bind("SUPER + SHIFT + " .. key, "Send window to workspace " .. workspace, hl.dsp.window.move({ workspace = tostring(workspace) }))
end

local function cut(boxes, low, high)
  for _, edge in ipairs(boxes) do
    local at, before, after = edge[low], {}, {}
    for _, box in ipairs(boxes) do
      if box[high] <= at then before[#before + 1] = box
      elseif box[low] >= at then after[#after + 1] = box end
    end
    if #before > 0 and #before + #after == #boxes then return before, after end
  end
end

local function span(boxes)
  local left, right = math.huge, -math.huge
  for _, box in ipairs(boxes) do
    left, right = math.min(left, box.left), math.max(right, box.right)
  end
  return left, right
end

local function off_centre(windows, window)
  local boxes = {}
  for _, w in ipairs(windows) do
    if not w.floating then
      boxes[#boxes + 1] = { address = w.address, left = w.at.x, right = w.at.x + w.size.x, top = w.at.y, bottom = w.at.y + w.size.y }
    end
  end
  local distance = 0
  while #boxes > 1 do
    local before, after = cut(boxes, "left", "right")
    if before then
      local left, inner = span(before)
      local outer, right = span(after)
      distance = (left + right - inner - outer) / 2
    else
      before, after = cut(boxes, "top", "bottom")
    end
    if not before then break end
    boxes = after
    for _, box in ipairs(before) do
      if box.address == window.address then boxes = before end
    end
  end
  return math.floor(distance + 0.5)
end

local function move_split(direction)
  local monitor = hl.get_active_monitor()
  local here = monitor and monitor.active_workspace
  if not here then return end
  local window = hl.get_active_window()
  if not window or window.floating or not window.workspace or window.workspace.id ~= here.id then
    window = nil
    for _, w in ipairs(hl.get_workspace_windows(here)) do
      if not w.floating then window = w break end
    end
  end
  if not window then return end
  local distance
  if direction == 0 then
    distance = off_centre(hl.get_workspace_windows(here), window)
  else
    distance = direction * math.floor(monitor.width / monitor.scale * 0.025 + 0.5)
  end
  if distance == 0 then return end
  hl.config({ misc = { animate_manual_resizes = true } })
  hl.dispatch(hl.dsp.window.resize({ x = distance, y = 0, relative = true, window = window }))
  hl.config({ misc = { animate_manual_resizes = false } })
end
o.bind("SUPER + bracketleft", "Move the left/right split left", function() move_split(-1) end, { repeating = true })
o.bind("SUPER + bracketright", "Move the left/right split right", function() move_split(1) end, { repeating = true })
for _, mods in ipairs({ "SUPER", "SUPER + SHIFT" }) do
  o.bind(mods .. " + code:51", "Even left/right split", function() move_split(0) end)
end

local function swap_tile(direction)
  local window = hl.get_active_window()
  if not window or window.floating or window.fullscreen > 0 then return end
  hl.dispatch(hl.dsp.window.swap({ direction = direction }))
end
for _, direction in ipairs({ "left", "right", "up", "down" }) do
  o.bind("SUPER + " .. direction, "Move window one tile " .. direction, function() swap_tile(direction) end)
end

o.bind("SUPER + C", "Copy", function() tap(in_terminal() and "CTRL SHIFT" or "CTRL", "C") end)
o.bind("SUPER + V", "Paste", function() tap(in_terminal() and "CTRL SHIFT" or "CTRL", "V") end)

local held = { locked = true, repeating = true }
o.bind("XF86AudioRaiseVolume", "Volume up", shell("volume-up"), held)
o.bind("XF86AudioLowerVolume", "Volume down", shell("volume-down"), held)
o.bind("XF86AudioMute", "Mute", shell("mute"), { locked = true })
o.bind("XF86AudioMicMute", "Mute microphone", shell("microphone-mute"), { locked = true })
o.bind("XF86AudioPlay", "Play or pause", "media-hold toggle", { locked = true })
o.bind("SUPER + M", "Minimize window", shell("minimize"))

o.bind("XF86MonBrightnessUp", "Brightness up", "brightness +5%", held)
o.bind("XF86MonBrightnessDown", "Brightness down", "brightness 5%-", held)
o.bind("ALT + XF86MonBrightnessUp", "Brightness up precise", "brightness +1%", held)
o.bind("ALT + XF86MonBrightnessDown", "Brightness down precise", "brightness 1%-", held)
o.bind("SHIFT + XF86MonBrightnessUp", "White point cooler", "white-point cooler", held)
o.bind("SHIFT + XF86MonBrightnessDown", "White point warmer", "white-point warmer", held)

o.bind("XF86KbdLightOnOff", "Keyboard backlight", "keyboard-backlight cycle", { locked = true })
o.bind("XF86KbdBrightnessUp", "Keyboard backlight up", "keyboard-backlight up", held)
o.bind("XF86KbdBrightnessDown", "Keyboard backlight down", "keyboard-backlight down", held)

o.bind("switch:on:Lid Switch", nil, function() edp_lid(true) end, { locked = true })
o.bind("switch:off:Lid Switch", nil, function() edp_lid(false) end, { locked = true })

if edp_cycle_scale then
  o.bind("SUPER + P", "Cycle display scale", function() edp_cycle_scale() end)
else
  o.bind("SUPER + P", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
end


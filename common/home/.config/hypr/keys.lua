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

function move_split(direction)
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
  local step = math.floor(monitor.width / monitor.scale * 0.025 + 0.5)
  hl.config({ misc = { animate_manual_resizes = true } })
  hl.dispatch(hl.dsp.window.resize({ x = direction * step, y = 0, relative = true, window = window }))
  hl.config({ misc = { animate_manual_resizes = false } })
end
o.bind("SUPER + bracketleft", "Move the left/right split left", function() move_split(-1) end, { repeating = true })
o.bind("SUPER + bracketright", "Move the left/right split right", function() move_split(1) end, { repeating = true })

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


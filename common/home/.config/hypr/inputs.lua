hl.config({
  input = {
    kb_layout = "us",
    kb_options = "ctrl:nocaps,shift:both_capslock_cancel",
    follow_mouse = 1,
    sensitivity = 0,
    repeat_rate = 40,
    repeat_delay = 250,
    numlock_by_default = true,
    touchpad = {
      natural_scroll = true,
      clickfinger_behavior = true,
      scroll_factor = 0.4,
    },
  },
  misc = {
    key_press_enables_dpms = true,
    mouse_move_enables_dpms = true,
  },
})

local function mac_curve(units_per_inch, step, gain)
  local linear = 0.960
  local parabolic = 0.830
  local cubic = 0.120
  local tangent = 7.1
  local root = 18.0
  local frames_per_s = 67
  local points_per_inch = 96
  local function rise(x)
    return linear * x + (parabolic * x) ^ 2 + (cubic * x) ^ 3
  end
  local slope = linear + 2 * parabolic ^ 2 * tangent + 3 * cubic ^ 3 * tangent ^ 2
  local at_root = rise(tangent) + slope * (root - tangent)
  local function points_per_frame(x)
    if x <= tangent then return rise(x) end
    if x <= root then return rise(tangent) + slope * (x - tangent) end
    return math.sqrt(at_root ^ 2 + 2 * at_root * slope * (x - root))
  end
  local points = {}
  for i = 0, 63 do
    local inches_per_s = i * step * 1000 / units_per_inch
    local x = inches_per_s * points_per_inch / frames_per_s
    points[#points + 1] = string.format("%.4f", gain * points_per_frame(x) * frames_per_s / 1000)
  end
  return string.format("custom %g %s", step, table.concat(points, " "))
end

local function touchpad_curve()
  return mac_curve(31 * 25.4, 0.2, 1.0)
end

local function mouse_curve()
  return mac_curve(400, 0.15, 0.9)
end

local function touchpad_scroll_curve()
  local units_per_mm = 31
  local step = 0.2
  local gain = 9.4
  local pivot = 60
  local exponent = 0.75
  local points = {}
  for i = 0, 63 do
    local mm_per_s = i * step * 1000 / units_per_mm
    local per_mm = i == 0 and 0 or gain * (mm_per_s / pivot) ^ (exponent - 1)
    points[#points + 1] = string.format("%.4f", per_mm * i * step / units_per_mm)
  end
  return string.format("%g %s", step, table.concat(points, " "))
end

for _, name in ipairs({ "ascp1d80:00-093a:4f05-touchpad", "ascp1d80:00-093a:4f05-touchpad-filtered" }) do
  hl.device({
    name = name,
    accel_profile = touchpad_curve(),
    scroll_points = touchpad_scroll_curve(),
  })
end

hl.device({
  name = "sony-interactive-entertainment-dualsense-wireless-controller-touchpad",
  enabled = false,
})

hl.device({
  name = "keychron-m3-mini-8k-mouse",
  accel_profile = mouse_curve(),
  scroll_factor = 0.8,
})

o.window("(foot|console)", { scroll_touchpad = 2.0 })
o.window({ class = "TUI\\..*", initial_title = "foot" }, { scroll_touchpad = 2.0 })

local typing_guard = true
local function is_game(window)
  if not window then return false end
  local class = window.class or ""
  return window.fullscreen >= 2 or class:match("^steam_app_") ~= nil or class == "GeForceNOW" or class == "gamescope"
end
local function guard_touchpad()
  local wanted = not is_game(hl.get_active_window())
  if wanted == typing_guard then return end
  typing_guard = wanted
  hl.config({ input = { touchpad = { disable_while_typing = wanted } } })
end
hl.on("window.active", guard_touchpad)
hl.on("window.fullscreen", function() hl.timer(guard_touchpad, { timeout = 1, type = "oneshot" }) end)

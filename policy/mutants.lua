local core = require("core")
local rules = require("rules")
local check = require("check")

local function after(name, change)
  return function(original)
    return function(s, e)
      return change(original[name](s, e), s, e)
    end, name
  end
end
local function set(id, changes) return function(t) return t.win[id] and core.with(t, { win = core.with(t.win, { [id] = core.with(t.win[id], changes) }) }) or t end end
local function released(s, kind) return s.gesture.kind == kind end

local mutants = {
  { "the bar shows over a full-screen window with the desktop open", "bar" },
  { "the pointer never moves", "effects" },
  { "one desktop per screen", after("open", function(t, _, e) return set(e.id, { at = 3 })(t) end) },
  { "one full-screen window showing per screen", after("ask_full", function(t, s, e)
    for id in pairs(s.win) do if t.win[id].at == t.win[e.id].at then t = set(id, { full = "yes" })(t) end end
    return t
  end) },
  { "full screen belongs to its window", after("hover", function(t, _, e) return set(e.id, { full = "no" })(t) end) },
  { "a picked window is in front", after("pick", function(t, s) return core.with(t, { focus = s.focus or core.none }) end) },
  { "picking a window that is not full screen shelves the full-screen ones", after("pick", function(t, s)
    for id, w in pairs(s.win) do if w.at ~= "shelf" then t = set(id, { at = w.at })(t) end end
    return t
  end) },
  { "only those move when a window is picked", after("pick", function(t, _, e)
    for id in pairs(t.win) do if id ~= e.id then t = set(id, { at = "shelf" })(t) end end
    return t
  end) },
  { "swipe up opens the overview, even with everything on the shelf", after("swipe", function(t, s, e)
    return e.dir == "up" and #core.shelved(s) == #s.order and core.with(t, { gesture = core.none }) or t
  end) },
  { "swipe up is never dead when there are windows", "events" },
  { "right swipe in the overview shelves that window", after("release", function(t, s) return released(s, "tuck") and s or t end) },
  { "left swipe in the overview takes a window out of the shelf and stays there", after("release", function(t, s) return released(s, "untuck") and core.with(t, { view = "plain" }) or t end) },
  { "right swipe shelves the focused window", after("release", function(t, s) return released(s, "minimize") and s or t end) },
  { "right swipe with the shelf open hides the shelf", after("swipe", function(t, s, e)
    return s.view == "shelf" and e.dir == "right" and s.focus and core.with(t, { gesture = { kind = "minimize", id = s.focus } }) or t
  end) },
  { "left swipe on the shelf takes that window out", after("release", function(t, s) return released(s, "grab") and core.with(s, { gesture = core.none }) or t end) },
  { "Super+M shelves the focused window", after("shelve_key", function(_, s) return s end) },
  { "a cancelled swipe changes nothing", after("release", function(t, _, e) return e.done and t or core.with(t, { focus = core.none }) end) },
  { "a swipe changes nothing until it is released", after("swipe", function(t) return core.with(t, { focus = core.none }) end) },
  { "showing the desktop moves no window for good", after("release", function(t, s, e) return e.done and released(s, "desktop") and core.with(t, { focus = core.none }) or t end) },
  { "a window opening brings the desktop's windows back", after("open", function(t, s) return core.with(t, { view = s.view }) end) },
  { "a shelved window asking for attention comes back", after("activate", function(t, s, e) return s.win[e.id].at == "shelf" and s or t end) },
  { "a shelved full-screen game stays shelved until picked", after("activate", function(t, _, e) return set(e.id, { at = 1 })(t) end) },
  { "nothing leaves the shelf unasked", after("cycle", function(t)
    for id in pairs(t.win) do t = set(id, { at = 1 })(t) end
    return t
  end) },
  { "switching a screen off or on keeps visible windows visible", after("screen_off", function(t)
    for id in pairs(t.win) do t = set(id, { at = "shelf" })(t) end
    return t
  end), 2 },
  { "windows go back to their screen when it returns", after("screen_on", function(t, _, e)
    for id, w in pairs(t.win) do if w.at == e.screen then t = set(id, { at = 3 - e.screen })(t) end end
    return t
  end), 2 },
  { "a screen is always on", after("screen_off", function(t) return core.with(t, { on = { false, false } }) end), 2 },
  { "Fn+F10 goes tiled, full screen, floating", after("cycle", function(_, s) return s end) },
  { "no window is lost", after("release", function(t, s, e)
    return e.done and released(s, "minimize") and core.on_event.close(t, { id = s.gesture.id }) or t
  end) },
  { "the keyboard goes to a visible window", after("shelve_key", function(t, s) return core.with(t, { focus = s.focus or core.none }) end) },
  { "a full-screen window never hides the focused one", after("cycle", function(t, s)
    return s.focus and s.win[s.focus].float and s.win[s.focus].full ~= "yes" and set(s.focus, { float = false })(s) or t
  end) },
  { "every shelved window can be taken out again", "stuck" },
  { "there is always a way back to the plain desktop", after("escape", function(t, s) return s.view == "desktop" and s or t end), 1, "close" },
}

local function break_core(change, extra)
  local saved = { on_event = core.on_event, bar = core.bar, effects = core.effects, events = core.events }
  local events = core.on_event
  if change == "bar" then
    core.bar = function(s, screen) return core.shown_full(s, screen) == nil end
  elseif change == "effects" then
    core.effects = function(s, t) local list = saved.effects(s, t) if s.focus ~= t.focus then list[#list + 1] = { "pointer" } end return list end
  elseif change == "events" then
    core.events = function(s, limit) return core.filter(saved.events(s, limit), function(e) return not (e.dir == "up" and #core.shelved(s) == #s.order) end) end
  elseif change == "stuck" then
    core.events = function(s, limit)
      return core.filter(saved.events(s, limit), function(e)
        local id = e.id or (s.gesture and e.name == "release" and s.gesture.id)
        return not (id and s.win[id] and s.win[id].at == "shelf")
      end)
    end
  else
    local f, name = change(events)
    core.on_event = core.with(events, { [name] = f })
    if extra == "close" then
      core.events = function(s, limit)
        return core.filter(saved.events(s, limit), function(e) return s.view ~= "desktop" or e.name == "escape" end)
      end
    end
  end
  return function() for k, v in pairs(saved) do core[k] = v end end
end

local by_name, covered, bad = {}, {}, 0
for _, rule in ipairs(rules) do by_name[rule.name] = rule end
for _, mutant in ipairs(mutants) do
  local name, change, screens, extra = table.unpack(mutant, 1, 4)
  covered[name] = true
  local restore = break_core(change, extra)
  local ok, result = pcall(check.explore, { by_name[name] }, 2, screens or 1, true)
  restore()
  local caught = ok and result.broken[name]
  if not caught then bad = bad + 1 end
  print((caught and "caught  " or "MISSED  ") .. name .. (ok and "" or "  " .. tostring(result)))
end
for name in pairs(by_name) do if not covered[name] then bad = bad + 1 print("NO MUTANT " .. name) end end
print(("%d rules, %d not shown to fail"):format(#rules, bad))
os.exit(bad == 0 and 0 or 1)

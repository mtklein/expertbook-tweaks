local core = require("core")
local wants, shown, shelved = core.wants_full, core.shown_full, core.shelved
local STILL = "derived"

local function same(s, t, id, fields)
  local a, b = s.win[id], t.win[id]
  if not a or not b then return false end
  for _, f in ipairs(fields) do if a[f] ~= b[f] then return false end end
  return true
end
local function all(s, test)
  for id, w in pairs(s.win) do if not test(id, w) then return false end end
  return true
end
local function released(kind)
  return function(s, e) return e.name == "release" and e.done and s.gesture.kind == kind end
end
local function by_itself(e, id, names)
  if e.id ~= id then return false end
  for _, name in ipairs(names) do if e.name == name then return true end end
  return false
end

return {
  { name = "one desktop per screen", date = "2026-12-21", said = "i want just one desktop per screen and the shelf",
    always = function(s) return all(s, function(_, w) return w.at == "shelf" or s.on[w.at] == true end) end },

  { name = "the pointer never moves", date = "2026-11-30", said = "The shell must never, ever, ever, ever, ever move the mouse",
    step = function(s, _, t)
      for _, effect in ipairs(core.effects(s, t)) do if effect[1] == "pointer" then return false end end
      return true
    end },

  { name = "one full-screen window showing per screen", date = STILL, said = "follows from what full screen means",
    always = function(s)
      for screen = 1, 2 do
        local n = 0
        for _, id in ipairs(core.on_screen(s, screen)) do if s.win[id].full == "yes" then n = n + 1 end end
        if n > 1 then return false end
      end
      return all(s, function(_, w) return w.at ~= "shelf" or w.full ~= "yes" end)
    end },

  { name = "full screen belongs to its window", date = "2026-12-22",
    said = "switching between fullscreen and non-fullscreen windows seems to transfer the fullscreenness incorrectly",
    step = function(s, e, t)
      return all(t, function(id, w)
        local was = s.win[id]
        if not was or wants(was) == wants(w) then return true end
        if e.name == "cycle" then return id == s.focus end
        return by_itself(e, id, { "ask_full", "leave_full" })
      end)
    end },

  { name = "a picked window is in front", date = "2026-12-22", said = "there's not really a satisfying way to pick a window when one is fullscreen",
    when = function(s, e) return e.name == "pick" or released("grab")(s, e) end,
    step = function(s, e, t)
      local id = e.id or s.gesture.id
      local full = shown(t, t.win[id].at)
      return t.focus == id and t.win[id].at ~= "shelf" and t.view == "plain" and (full == nil or full == id)
    end },

  { name = "picking a window that is not full screen shelves the full-screen ones", date = "2026-12-22",
    said = "if we pick another window that's not fullscreen, shelf the fullscreen ones please",
    when = function(s, e)
      if not (e.name == "pick" or released("grab")(s, e)) then return false end
      local w = s.win[e.id or s.gesture.id]
      return not wants(w) and shown(s, w.at == "shelf" and s.active or w.at) ~= nil
    end,
    step = function(s, e, t)
      local id = e.id or s.gesture.id
      local screen = t.win[id].at
      return all(s, function(other, w) return other == id or w.at ~= screen or not wants(w) or t.win[other].at == "shelf" end)
    end },

  { name = "only those move when a window is picked", date = STILL, said = "a pick changes nothing else",
    when = function(s, e) return e.name == "pick" or released("grab")(s, e) end,
    step = function(s, e, t)
      local id = e.id or s.gesture.id
      return all(s, function(other, w) return other == id or w.at == t.win[other].at or (wants(w) and t.win[other].at == "shelf") end)
    end },

  { name = "swipe up opens the overview, even with everything on the shelf", date = "2026-12-22", said = "overview does nothing if all windows are in shelf",
    when = function(s, e) return e.name == "swipe" and e.dir == "up" and s.view == "plain" and #s.order > 0 end,
    step = function(_, _, t) return t.gesture and t.gesture.kind == "overview" end },

  { name = "swipe up is never dead when there are windows", date = "2026-12-22", said = "overview does nothing if all windows are in shelf",
    always = function(s)
      if s.gesture or s.view ~= "plain" or #s.order == 0 then return true end
      for _, e in ipairs(core.events(s, 3)) do if e.name == "swipe" and e.dir == "up" then return true end end
      return false
    end },

  { name = "right swipe in the overview shelves that window", date = "2026-12-22", said = "let's make us able to right-swipe windows into the shelf from the overview",
    when = released("tuck"),
    step = function(s, _, t) return t.win[s.gesture.id].at == "shelf" and t.view == "overview" end },

  { name = "left swipe in the overview takes a window out of the shelf and stays there", date = "2026-12-22",
    said = "when in overview, three finger left swipe should let us bring a window out of the shelf into the overview without exiting the overview",
    when = function(s, e) return (e.name == "swipe" and e.dir == "left" and s.view == "overview") or released("untuck")(s, e) end,
    step = function(s, e, t)
      if e.name == "swipe" then return t.gesture ~= nil and t.gesture.kind == "untuck" end
      return t.win[s.gesture.id].at ~= "shelf" and t.view == "overview"
    end },

  { name = "right swipe shelves the focused window", date = "2026-12-12", said = "when we minimize with a right swipe",
    when = released("minimize"),
    step = function(s, _, t) return t.win[s.gesture.id].at == "shelf" end },

  { name = "right swipe with the shelf open hides the shelf", date = "2026-12-17", said = "that gesture (correctly) hides the shelf instead",
    when = function(s, e) return e.name == "swipe" and e.dir == "right" and s.view == "shelf" end,
    step = function(_, _, t) return t.gesture and t.gesture.kind == "close" end },

  { name = "left swipe on the shelf takes that window out", date = "2026-12-17", said = "grabs that window and lets me swipe it open",
    when = released("grab"),
    step = function(s, _, t) return t.win[s.gesture.id].at ~= "shelf" end },

  { name = "Super+M shelves the focused window", date = "2026-12-12", said = "let's make super-m minimize",
    when = function(s, e) return e.name == "shelve_key" and s.focus and s.view ~= "desktop" end,
    step = function(s, _, t) return t.win[s.focus].at == "shelf" end },

  { name = "a cancelled swipe changes nothing", date = STILL, said = "a swipe follows the fingers, so letting go early puts it back",
    when = function(_, e) return e.name == "release" and not e.done end,
    step = function(s, _, t) return core.key(core.with(s, { gesture = core.none })) == core.key(t) end },

  { name = "a swipe changes nothing until it is released", date = STILL, said = "a swipe follows the fingers",
    when = function(_, e) return e.name == "swipe" end,
    step = function(s, _, t) return core.key(core.with(s, { gesture = core.none })) == core.key(core.with(t, { gesture = core.none })) end },

  { name = "showing the desktop moves no window for good", date = "2026-12-21", said = "show the desktop by sliding the windows off to the side",
    when = function(s, e) return released("desktop")(s, e) or (s.view == "desktop" and (e.name == "escape" or released("close")(s, e))) end,
    step = function(s, _, t) return all(s, function(id) return same(s, t, id, { "at", "full", "float" }) end) and s.focus == t.focus end },

  { name = "the bar shows over a full-screen window with the desktop open", date = "2026-12-21", said = "fullscreen video, swipe to show desktop and time/battery",
    always = function(s) return s.view ~= "desktop" or (core.bar(s, 1) and core.bar(s, 2)) end },

  { name = "a window opening brings the desktop's windows back", date = "2026-12-22", said = "let's fix that show desktop timing gap",
    when = function(s, e) return e.name == "open" and (s.view == "desktop" or (s.gesture and s.gesture.kind == "desktop")) end,
    step = function(_, _, t) return t.view == "plain" and not t.gesture end },

  { name = "a shelved window asking for attention comes back", date = "2026-12-12", said = "a shelved window asking for focus comes back",
    when = function(s, e) return e.name == "activate" and s.win[e.id].at == "shelf" and not (s.win[e.id].x11 and wants(s.win[e.id])) end,
    step = function(_, e, t) return t.win[e.id].at ~= "shelf" and t.focus == e.id end },

  { name = "a shelved full-screen game stays shelved until picked", date = "2026-12-22", said = "shelf the fullscreen ones please",
    when = function(s, e) return e.name == "activate" and s.win[e.id].x11 and s.win[e.id].at == "shelf" and wants(s.win[e.id]) end,
    step = function(_, e, t) return t.win[e.id].at == "shelf" end },

  { name = "nothing leaves the shelf unasked", date = STILL, said = "follows from the two rules above",
    step = function(s, e, t)
      return all(s, function(id, w)
        return w.at ~= "shelf" or not t.win[id] or t.win[id].at == "shelf" or by_itself(e, id, { "pick", "activate" }) or ((released("grab")(s, e) or released("untuck")(s, e)) and s.gesture.id == id)
      end)
    end },

  { name = "switching a screen off or on keeps visible windows visible", screens = 2, date = "2026-11-30",
    said = "If they were visible before, they should be visible after",
    when = function(_, e) return e.name == "screen_off" or e.name == "screen_on" end,
    step = function(s, _, t) return all(s, function(id, w) return (w.at == "shelf") == (t.win[id].at == "shelf") end) end },

  { name = "windows go back to their screen when it returns", screens = 2, date = "2026-12-20", said = "windows visible on any display and that display goes away, those windows should move to another",
    when = function(_, e) return e.name == "screen_on" end,
    step = function(s, e, t) return all(s, function(id, w) return w.at == "shelf" or w.home ~= e.screen or t.win[id].at == e.screen end) end },

  { name = "a screen is always on", date = "2026-12-20", said = "take out the mode where there's no screen that's on",
    always = function(s) return s.on[1] or s.on[2] end },

  { name = "Fn+F10 goes tiled, full screen, floating", date = "2026-12-20", said = "let's make Fn-F10 cycle normal -> fullscreen -> untiled",
    when = function(s, e) return e.name == "cycle" and s.focus end,
    step = function(s, _, t)
      local function mode(w) return w.full == "yes" and "full" or w.float and "floating" or "tiled" end
      local after = { tiled = "full", full = "floating", floating = "tiled" }
      return mode(t.win[s.focus]) == after[mode(s.win[s.focus])]
    end },

  { name = "no window is lost", date = STILL, said = "windows only appear by opening and go by closing",
    step = function(s, e, t)
      return all(s, function(id) return t.win[id] or by_itself(e, id, { "close" }) end)
        and all(t, function(id) return s.win[id] or by_itself(e, id, { "open" }) end)
    end },

  { name = "the keyboard goes to a visible window", date = STILL, said = "focus is never on a shelved window or a dark screen",
    always = function(s) return not s.focus or (s.win[s.focus] ~= nil and s.win[s.focus].at ~= "shelf") end },

  { name = "a full-screen window never hides the focused one", date = STILL, said = "typing goes where it can be seen",
    always = function(s) return not s.focus or core.reachable_by_hand(s, s.focus) end },

  { name = "every shelved window can be taken out again", date = STILL, said = "it's kind of easy to lose the alt console",
    possible = { from = function(s) return #shelved(s) > 0 end, to = function(s) return #shelved(s) == 0 end } },

  { name = "there is always a way back to the plain desktop", date = STILL, said = "no view is a trap",
    possible = { from = function(s) return s.view ~= "plain" or s.gesture end, to = function(s) return s.view == "plain" and not s.gesture end } },
}

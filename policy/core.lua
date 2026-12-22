local core = {}

local function with(record, changes)
  local copy = {}
  for k, v in pairs(record) do copy[k] = v end
  for k, v in pairs(changes) do
    if v == core.none then copy[k] = nil else copy[k] = v end
  end
  return copy
end
core.none = {}
core.with = with

local function window(s, id, changes) return with(s, { win = with(s.win, { [id] = with(s.win[id], changes) }) }) end

local function fold(list, seed, f)
  for _, item in ipairs(list) do seed = f(seed, item) end
  return seed
end

function core.filter(list, keep)
  return fold(list, {}, function(out, item)
    if keep(item) then out[#out + 1] = item end
    return out
  end)
end
local filter = core.filter

function core.start(screens)
  return { on = { true, screens ~= 1 or nil }, active = 1, win = {}, order = {}, view = "plain" }
end

function core.on_screen(s, screen)
  return filter(s.order, function(id) return s.win[id].at == screen end)
end
function core.shelved(s) return core.on_screen(s, "shelf") end
function core.shown_full(s, screen)
  return filter(core.on_screen(s, screen), function(id) return s.win[id].full == "yes" end)[1]
end
function core.wants_full(w) return w.full ~= "no" end
function core.bar(s, screen) return s.view ~= "plain" or core.shown_full(s, screen) == nil end

local on_screen, shelved, shown_full, wants_full = core.on_screen, core.shelved, core.shown_full, core.wants_full

local function fill(s, id)
  local other = shown_full(s, s.win[id].at)
  if other and other ~= id then s = window(s, other, { full = "kept" }) end
  return window(s, id, { full = "yes" })
end

local function raise(s, id)
  local rest = filter(s.order, function(other) return other ~= id end)
  return with(s, { order = { id, table.unpack(rest) }, focus = id, active = s.win[id].at })
end

local function focus(s, id)
  local w = s.win[id]
  local other = shown_full(s, w.at)
  if wants_full(w) then s = fill(s, id)
  elseif other and other ~= id and not w.float then s = window(s, other, { full = "kept" }) end
  return raise(s, id)
end

local function refocus(s, screen)
  local id = on_screen(s, screen)[1]
  if id then return focus(s, id) end
  return with(s, { focus = core.none })
end

local function shelve(s, id)
  local w = s.win[id]
  local from = w.at
  s = window(s, id, { at = "shelf", full = wants_full(w) and "kept" or "no", home = core.none })
  if s.focus == id then return refocus(s, from) end
  return s
end

local function pick(s, id)
  local w = s.win[id]
  local screen = w.at == "shelf" and s.active or w.at
  if not wants_full(w) and shown_full(s, screen) then
    local full = filter(on_screen(s, screen), function(other) return other ~= id and wants_full(s.win[other]) end)
    s = fold(full, s, shelve)
  end
  if w.at == "shelf" then s = window(s, id, { at = screen }) end
  return with(focus(s, id), { view = "plain" })
end

local function untuck(s, id)
  s = window(s, id, { at = s.active })
  return s.focus and s or focus(s, id)
end

local function tidy(before, s)
  if s.view == "overview" and #s.order == 0 then return with(s, { view = "plain" }) end
  if s.view == "shelf" and #shelved(s) == 0 and #shelved(before) > 0 then return with(s, { view = "plain" }) end
  if s.view == "desktop" and #shelved(s) == #s.order then return with(s, { view = "plain" }) end
  return s
end

local commit = {
  minimize = function(s, id) return shelve(s, id) end,
  tuck = function(s, id) return shelve(s, id) end,
  grab = function(s, id) return pick(s, id) end,
  untuck = function(s, id) return untuck(s, id) end,
  shelf = function(s) return with(s, { view = "shelf" }) end,
  overview = function(s) return with(s, { view = "overview" }) end,
  desktop = function(s) return with(s, { view = "desktop" }) end,
  close = function(s) return with(s, { view = "plain" }) end,
}

local function gesture(s, e)
  local dir, view = e.dir, s.view
  if view == "plain" then
    if dir == "right" then return s.focus and { kind = "minimize", id = s.focus } end
    if dir == "left" then return { kind = "shelf" } end
    if dir == "up" then return #s.order > 0 and { kind = "overview" } end
    return #s.order > #shelved(s) and { kind = "desktop" }
  elseif view == "shelf" then
    if dir == "right" then return { kind = "close" } end
    if dir == "left" then return e.id and { kind = "grab", id = e.id } end
  elseif view == "overview" then
    if dir == "right" then return e.id and { kind = "tuck", id = e.id } end
    if dir == "left" then return e.id and { kind = "untuck", id = e.id } end
    if dir == "down" then return { kind = "close" } end
  elseif view == "desktop" then
    if dir == "up" then return { kind = "close" } end
  end
end

core.on_event = {
  open = function(s, e)
    s = with(s, {
      win = with(s.win, { [e.id] = { at = s.active, full = "no", float = e.float, x11 = e.x11 } }),
      order = { e.id, table.unpack(s.order) },
    })
    local g = s.gesture
    if s.view == "desktop" or (g and g.kind == "desktop") then s = with(s, { view = "plain", gesture = core.none }) end
    if s.focus and s.view ~= "plain" then return s end
    return focus(s, e.id)
  end,
  close = function(s, e)
    local screen = s.win[e.id].at
    s = with(s, {
      win = with(s.win, { [e.id] = core.none }),
      order = filter(s.order, function(id) return id ~= e.id end),
    })
    if s.gesture and s.gesture.id == e.id then s = with(s, { gesture = core.none }) end
    if s.focus == e.id then return refocus(s, screen) end
    return s
  end,
  ask_full = function(s, e)
    if s.win[e.id].at == "shelf" then return window(s, e.id, { full = "kept" }) end
    local focused = s.focus and s.win[s.focus]
    if focused and focused.at ~= s.win[e.id].at then return fill(s, e.id) end
    return raise(fill(s, e.id), e.id)
  end,
  leave_full = function(s, e) return window(s, e.id, { full = "no" }) end,
  activate = function(s, e)
    local w = s.win[e.id]
    if w.at ~= "shelf" then return focus(s, e.id) end
    if w.x11 and wants_full(w) then return s end
    return pick(with(s, { gesture = core.none }), e.id)
  end,
  hover = function(s, e) return raise(s, e.id) end,
  look = function(s, e) return with(s, { active = e.screen, focus = core.none }) end,
  cycle = function(s)
    local id = s.focus
    if not id then return s end
    local w = s.win[id]
    if w.full == "yes" then return window(s, id, { full = "no", float = true }) end
    if w.float then return focus(window(s, id, { float = false, full = "no" }), id) end
    return fill(s, id)
  end,
  shelve_key = function(s)
    if s.view == "desktop" then return with(s, { view = "plain" }) end
    return s.focus and shelve(s, s.focus) or s
  end,
  swipe = function(s, e) return with(s, { gesture = gesture(s, e) or core.none }) end,
  release = function(s, e)
    local g = s.gesture
    s = with(s, { gesture = core.none })
    return e.done and commit[g.kind](s, g.id) or s
  end,
  pick = function(s, e) return pick(s, e.id) end,
  escape = function(s) return with(s, { view = "plain" }) end,
  screen_off = function(s, e)
    local other = 3 - e.screen
    local moving = on_screen(s, e.screen)
    local at = s.focus and s.win[s.focus]
    local keep = shown_full(s, other) or shown_full(s, e.screen)
    if at and at.full == "yes" then keep = s.focus elseif at and not at.float then keep = nil end
    s = fold(moving, s, function(acc, id) return window(acc, id, { at = other, home = e.screen }) end)
    s = fold(on_screen(s, other), s, function(acc, id)
      return acc.win[id].full == "yes" and id ~= keep and window(acc, id, { full = "kept" }) or acc
    end)
    return with(s, { on = with(s.on, { [e.screen] = false }), active = other, view = s.view == "desktop" and "plain" or s.view })
  end,
  screen_on = function(s, e)
    local back = filter(s.order, function(id) return s.win[id].home == e.screen and s.win[id].at ~= "shelf" end)
    s = with(s, { on = with(s.on, { [e.screen] = true }) })
    s = fold(back, s, function(acc, id) return window(acc, id, { at = e.screen, home = core.none }) end)
    s = fold({ 1, 2 }, s, function(acc, screen)
      local top = on_screen(acc, screen)[1]
      local free = not acc.focus or acc.focus == top or acc.win[acc.focus].at ~= screen
      if top and free and acc.win[top].full == "kept" and not shown_full(acc, screen) then return window(acc, top, { full = "yes" }) end
      return acc
    end)
    return s.focus and with(s, { active = s.win[s.focus].at }) or s
  end,
}

function core.step(s, e) return tidy(s, core.on_event[e.name](s, e)) end

function core.reachable_by_hand(s, id)
  local w = s.win[id]
  if w.at == "shelf" then return false end
  local full = shown_full(s, w.at)
  return not full or full == id or w.float
end

function core.events(s, limit)
  local list = {}
  local function add(e) list[#list + 1] = e end
  local free, x11 = nil, false
  for id = limit, 1, -1 do
    if not s.win[id] then free = id elseif s.win[id].x11 then x11 = true end
  end
  for _, float in ipairs(free and { false, true } or {}) do
    add({ name = "open", id = free, float = float, x11 = false })
    if not x11 then add({ name = "open", id = free, float = float, x11 = true }) end
  end
  for id, w in pairs(s.win) do
    add({ name = "close", id = id })
    add({ name = "activate", id = id })
    if w.full == "no" then add({ name = "ask_full", id = id }) else add({ name = "leave_full", id = id }) end
  end
  if s.gesture then
    add({ name = "release", done = true })
    add({ name = "release", done = false })
    return list
  end
  add({ name = "cycle" })
  add({ name = "shelve_key" })
  for screen = 1, 2 do
    if s.on[screen] == false then add({ name = "screen_on", screen = screen })
    elseif s.on[screen] and s.on[3 - screen] then add({ name = "screen_off", screen = screen }) end
    if s.on[screen] and screen ~= s.active and #on_screen(s, screen) == 0 then add({ name = "look", screen = screen }) end
  end
  for _, dir in ipairs({ "left", "right", "up", "down" }) do
    local aims = {}
    if s.view == "overview" and dir == "right" then
      aims = filter(s.order, function(id) return s.win[id].at ~= "shelf" end)
    elseif s.view ~= "plain" and s.view ~= "desktop" and dir == "left" then aims = shelved(s) end
    for _, id in ipairs(aims) do add({ name = "swipe", dir = dir, id = id }) end
    if #aims == 0 and gesture(s, { dir = dir }) then add({ name = "swipe", dir = dir }) end
  end
  if s.view ~= "plain" then add({ name = "escape" }) end
  for id, w in pairs(s.win) do
    if s.view == "overview" or (s.view == "shelf" and w.at == "shelf") then add({ name = "pick", id = id }) end
    if (s.view == "plain" or s.view == "shelf") and id ~= s.focus and core.reachable_by_hand(s, id) then add({ name = "hover", id = id }) end
  end
  return list
end

function core.effects(s, t)
  local list = {}
  local function add(...) list[#list + 1] = { ... } end
  for id, w in pairs(t.win) do
    local was = s.win[id]
    if was then
      if was.at ~= w.at then add("move", id, w.at) end
      if was.float ~= w.float then add("float", id, w.float) end
      if (was.full == "yes") ~= (w.full == "yes") then add("full", id, w.full == "yes") end
    end
  end
  if s.focus ~= t.focus then add("focus", t.focus or "none") end
  if s.view ~= t.view then add("view", t.view) end
  return list
end

local function name_of(s, label, id) return id and label(s, id) or "-" end
local function key(s, label)
  local g, parts = s.gesture, {}
  parts[1] = (s.on[1] and "1" or "0") .. (s.on[2] and "1" or s.on[2] == false and "0" or "-") .. s.active .. s.view
  parts[2] = name_of(s, label, s.focus)
  parts[3] = g and g.kind .. name_of(s, label, g.id) or "-"
  for _, id in ipairs(s.order) do
    local w = s.win[id]
    parts[#parts + 1] = label(s, id) .. w.at .. w.full .. (w.float and "f" or "t") .. (w.x11 and "x" or "") .. (w.home or "")
  end
  return table.concat(parts, "|")
end

function core.key(s) return key(s, function(_, id) return id end) end
function core.class(s)
  return key(s, function(_, id)
    for place, other in ipairs(s.order) do if other == id then return place end end
  end)
end

return core

local core = require("core")
local seed, steps, screens = tonumber(arg[1]), tonumber(arg[2]), tonumber(arg[3])
math.randomseed(seed)
local s = core.start(screens)
local weight = { open = 4, close = 0.4, leave_full = 1, ask_full = 1, activate = 1, cycle = 1.5, shelve_key = 1, swipe = 1, release = 3, pick = 2, escape = 0.7, look = 0.5, screen_on = 1.5, screen_off = 0.5 }
for _ = 1, steps do
  local list, total = {}, 0
  for _, e in ipairs(core.events(s, 3)) do
    local skip = (e.name == "cycle" and s.view == "shelf") or (e.name == "screen_off" and e.screen == 1)
    if not (skip or e.name == "hover" or e.x11 or (s.gesture and e.name ~= "release") or e.name == "escape") then
      list[#list + 1] = e; total = total + weight[e.name]
    end
  end
  local r, pick = math.random() * total, nil
  for _, e in ipairs(list) do pick = e; r = r - weight[e.name]; if r <= 0 then break end end
  s = core.step(s, pick)
  local out = {}
  for id = 1, 3 do local w = s.win[id]; if w then out[#out + 1] = id .. ":" .. w.at .. (w.full == "yes" and "F" or "") .. ((w.float and w.at ~= "shelf" and w.full ~= "yes") and "f" or "") end end
  print(table.concat({ pick.name, pick.id or "-", pick.dir or "-", pick.screen or "-", tostring(pick.done), tostring(pick.float), s.gesture and "mid" or s.view, s.focus or "-", table.concat(out, " ") }, "\t"))
end

local here = arg[0]:match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
local core = require("core")
local check = {}

local function describe(e)
  local parts = { e.name }
  for _, k in ipairs({ "dir", "id", "screen" }) do if e[k] ~= nil then parts[#parts + 1] = tostring(e[k]) end end
  if e.name == "release" then parts[#parts + 1] = e.done and "done" or "cancelled" end
  if e.float then parts[#parts + 1] = "floating" end
  return table.concat(parts, " ")
end
check.describe = describe

function check.explore(rules, limit, screens, stop)
  local first = core.start(screens)
  local seen = { [core.class(first)] = 1 }
  local states, parent, by = { first }, { 0 }, { false }
  local back = {}
  local tried, broken = {}, {}
  local transitions = 0
  local possible = false
  for _, rule in ipairs(rules) do possible = possible or rule.possible ~= nil end

  local function trace(i, e)
    local path = e and { describe(e) } or {}
    while parent[i] ~= 0 do
      table.insert(path, 1, describe(by[i]))
      i = parent[i]
    end
    return path
  end
  local function fail(rule, i, e, t)
    broken[rule.name] = broken[rule.name] or { rule = rule, path = trace(i, e), key = core.key(t) }
  end

  local i = 1
  while states[i] do
    local s = states[i]
    for _, rule in ipairs(rules) do
      if rule.always then
        tried[rule.name] = (tried[rule.name] or 0) + 1
        if not broken[rule.name] and not rule.always(s) then fail(rule, i, nil, s) end
      end
    end
    for _, e in ipairs(core.events(s, limit)) do
      local t = core.step(s, e)
      transitions = transitions + 1
      for _, rule in ipairs(rules) do
        if rule.step and not broken[rule.name] and (not rule.when or rule.when(s, e)) then
          tried[rule.name] = (tried[rule.name] or 0) + 1
          if not rule.step(s, e, t) then fail(rule, i, e, t) end
        end
      end
      local key = core.class(t)
      local j = seen[key]
      if not j then
        j = #states + 1
        seen[key], states[j], parent[j], by[j] = j, t, i, e
      end
      if possible then
        back[j] = back[j] or {}
        back[j][#back[j] + 1] = i
      end
    end
    if stop and next(broken) then break end
    i = i + 1
  end

  if not (stop and next(broken)) then
    for _, rule in ipairs(rules) do
      if rule.possible then
        local good, queue = {}, {}
        for n, s in ipairs(states) do if rule.possible.to(s) then good[n], queue[#queue + 1] = true, n end end
        local q = 1
        while queue[q] do
          for _, p in ipairs(back[queue[q]] or {}) do if not good[p] then good[p], queue[#queue + 1] = true, p end end
          q = q + 1
        end
        for n, s in ipairs(states) do
          if rule.possible.from(s) then
            tried[rule.name] = (tried[rule.name] or 0) + 1
            if not good[n] then fail(rule, n, nil, s) break end
          end
        end
      end
    end
  end
  return { states = #states, transitions = transitions, tried = tried, broken = broken }
end

if arg[0]:match("check%.lua$") then
  local rules = require("rules")
  local limit, screens = tonumber(arg[1] or 2), tonumber(arg[2] or 2)
  local began = os.clock()
  local result = check.explore(rules, limit, screens)
  local bad = 0
  for _, rule in ipairs(rules) do
    local failure, tried = result.broken[rule.name], result.tried[rule.name] or 0
    if failure then
      bad = bad + 1
      print(("BROKEN  %s\n        %s: \"%s\"\n        %s\n        ends at %s"):format(rule.name, rule.date, rule.said, table.concat(failure.path, " > "), failure.key))
    elseif tried == 0 and (rule.screens or 1) > screens then
      print("later   " .. rule.name .. " (needs " .. rule.screens .. " screens)")
    elseif tried == 0 then
      bad = bad + 1
      print("UNTRIED " .. rule.name)
    else
      print(("holds   %-72s %d"):format(rule.name, tried))
    end
  end
  print(("%d windows, %d screens: %d states, %d transitions, %.1f s, %d of %d rules hold"):format(limit, screens, result.states, result.transitions, os.clock() - began, #rules - bad, #rules))
  os.exit(bad == 0 and 0 or 1)
end
return check

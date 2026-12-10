o = {}

function o.launch(command)
  return "uwsm-app -- " .. command
end

function o.app(command)
  return "qs ipc call launching start; " .. o.launch(command)
end

function o.bind(keys, description, action, options)
  local opts = options or {}
  opts.description = description
  if type(action) == "string" then
    action = hl.dsp.exec_cmd(action)
  end
  hl.bind(keys, action, opts)
end

o.console_share = 0.5
o.console_box = 2
o.lone_width = 1040
o.lone_right = 280

local patches = {}
function o.patched(name)
  if patches[name] == nil then
    local pipe = io.popen("grep -qa " .. name .. " /proc/$PPID/exe && echo yes")
    patches[name] = pipe ~= nil and pipe:read("l") == "yes"
    if pipe then pipe:close() end
  end
  return patches[name]
end

function o.window(match, rules)
  rules.match = type(match) == "string" and { class = match } or match
  hl.window_rule(rules)
end

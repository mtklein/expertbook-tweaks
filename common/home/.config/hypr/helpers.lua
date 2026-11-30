o = {}

function o.launch(command)
  return "uwsm-app -- " .. command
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

function o.patched(name)
  local started = tonumber((os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or ""):match("_(%d+)_"))
  local pipe = io.popen("grep -qa " .. name .. " /usr/bin/Hyprland && stat -c %Y /usr/bin/Hyprland")
  local built = pipe and tonumber(pipe:read("l") or "")
  if pipe then pipe:close() end
  return started ~= nil and built ~= nil and started >= built
end

function o.window(match, rules)
  rules.match = type(match) == "string" and { class = match } or match
  hl.window_rule(rules)
end

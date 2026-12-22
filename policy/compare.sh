#!/usr/bin/env bash
policy=$(cd "$(dirname "$0")" && pwd)
config=${CONFIG:-$policy/../common/home/.config}
screens=$1 seconds=$2
shift 2
LUA=$(nix build --no-link --print-out-paths --inputs-from "$policy/../nixos" nixpkgs#lua5_4)/bin/lua
S=$(mktemp -d)
outer=$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY
export LUA S LUA_PATH="$policy/?.lua"
mkdir -m 700 "$S/run" "$S/bin" "$S/qs"
cp -r "$config/hypr" "$S/hypr"
for f in "$config"/quickshell/*; do ln -s "$(realpath "$f")" "$S/qs/"; done
rm "$S/qs/shell.qml" "$S/qs/Shelf.qml"
echo 'import Quickshell
ShellRoot { Shelf {} }' > "$S/qs/shell.qml"
sed 's|^    function overview(): void {|    function state(): string { return root.overviewOpen ? "overview" : root.desktopOpen ? "desktop" : root.shelfOpen ? "shelf" : "plain" }\n    function dump(): string { return [root.mode, root.ready, root.fingers, clients.running, root.outgoing, root.returning, root.p].join(",") }\n    function middle(a: string): string {\n      var w = root.windowOf(a), o = root.here, b = w.shelved ? root.slotOf(root.shelfItems, w, o) : root.gridOf(root.cells[a], w)\n      return Math.round(o.x + b.x + b.width / 2) + " " + Math.round(o.y + b.y + b.height / 2)\n    }\n    function pick(a: string): void { root.bring(root.windowOf(a)) }\n&|' "$config/quickshell/Shelf.qml" > "$S/qs/Shelf.qml"
for f in steam-quit-when-closed uwsm-app x-focus-heal; do printf '#!/bin/sh\nexit 0\n' > "$S/bin/$f"; chmod +x "$S/bin/$f"; done
hyprctl eval "hl.window_rule({ match = { class = '^(aquamarine|Hyprland)$' }, workspace = 'special:rig silent', float = true, no_focus = true })" > /dev/null

export XDG_RUNTIME_DIR=$S/run DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent PATH=$S/bin:$PATH
setsid env -u HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY="$outer" HYPRLAND_NO_SD_VARS=1 Hyprland -c "$policy/rig/rig.lua" > "$S/hyprland.log" 2>&1 &
compositor=$!
shell=
finish() {
  [ -n "$shell" ] && kill "$shell"
  kill -KILL -- "-$compositor"
  wait "$shell" "$compositor" 2> /dev/null
  rm -r "${S:?}"
}
trap finish EXIT
for _ in $(seq 50); do
  sleep 0.2
  HYPRLAND_INSTANCE_SIGNATURE=$(ls "$S/run/hypr" 2> /dev/null | head -1)
  WAYLAND_DISPLAY=$(ls "$S/run" | grep -m1 '^wayland-[0-9]*$')
  [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ] && [ -n "$WAYLAND_DISPLAY" ] && break
done
export HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY
sleep 1
for n in $(seq 2 $((screens + 1))); do hyprctl output create headless "HEADLESS-$n" > /dev/null; done
hyprctl eval "hl.monitor({ output = 'WAYLAND-1', disabled = true })" > /dev/null
hyprctl configerrors | grep .
qs -p "$S/qs" > "$S/qs.log" 2>&1 &
shell=$!
for _ in $(seq 30); do sleep 0.2; grep -q "Configuration Loaded" "$S/qs.log" && break; done
sleep 1
if [ "$seconds" = run ]; then bash "$@"; exit; fi
for seed in "$@"; do python3 "$policy/rig/compare.py" "$seed" 60 "$screens" "$seconds"; done

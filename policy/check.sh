#!/usr/bin/env bash
cd "$(dirname "$0")" || exit 1
lua=$(nix build --no-link --print-out-paths --inputs-from ../nixos nixpkgs#lua5_4)/bin/lua
runs=("check.lua 3 1" "check.lua 2 2" "mutants.lua")
out=$(mktemp -d)
pids=()
for i in "${!runs[@]}"; do
  LUA_PATH="$PWD/?.lua" "$lua" ${runs[$i]} > "$out/$i" 2>&1 &
  pids+=($!)
done
bad=0
for i in "${!runs[@]}"; do
  wait "${pids[$i]}" || bad=1
  if [ "${1:-}" = all ]; then cat "$out/$i"; else grep -vE '^(holds|caught|later) ' "$out/$i"; fi
done
rm -r "${out:?}"
exit $bad

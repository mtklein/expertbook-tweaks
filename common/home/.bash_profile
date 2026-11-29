[[ -f ~/.bashrc ]] && . ~/.bashrc

if uwsm check may-start -q; then
  next=~/.local/state/next-session
  if [[ -f $next ]]; then
    session=$(<"$next")
    rm -f "$next"
    if [[ $session == plasma ]] && command -v startplasma-wayland >/dev/null; then
      exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland
    fi
  fi
  exec uwsm start -e -D Hyprland hyprland.desktop
fi

[[ -f ~/.bashrc ]] && . ~/.bashrc

if uwsm check may-start -q; then
  UWSM_SILENT_START=1 exec uwsm start -e -D Hyprland hyprland.desktop
fi

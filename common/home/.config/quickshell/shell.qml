//@ pragma UseQApplication
import Quickshell

ShellRoot {
  Wallpaper { onMenu: menu.show() }
  Bar {}
  Osd { id: osd }
  Audio { osd: osd }
  Menu { id: menu }
  Displays {}
  Polkit {}
  Lock {}
}

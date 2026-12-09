//@ pragma UseQApplication
import Quickshell

ShellRoot {
  Wallpaper { onMenu: (screen, x, y) => menu.showAt(screen, x, y) }
  Bar {}
  Osd { id: osd }
  Audio { osd: osd }
  Menu { id: menu }
  Displays {}
  Polkit {}
  Lock {}
  Caption {}
}

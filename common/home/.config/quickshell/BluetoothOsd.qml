import QtQuick
import Quickshell
import Quickshell.Bluetooth

Scope {
  id: root
  required property var osd
  property var known: null
  readonly property var now: {
    var out = {}
    var all = Bluetooth.devices ? Bluetooth.devices.values : []
    for (var i = 0; i < all.length; i++)
      if (all[i].connected) out[String(all[i].address)] = String(all[i].name || all[i].deviceName || all[i].address).trim()
    return out
  }
  onNowChanged: {
    var before = known
    known = now
    if (before === null) return
    for (var address in now) if (!(address in before)) osd.show("󰂱", -1, now[address])
    for (address in before) if (!(address in now)) osd.show("󰂲", -1, before[address])
  }
  Component.onCompleted: if (known === null) known = now
}

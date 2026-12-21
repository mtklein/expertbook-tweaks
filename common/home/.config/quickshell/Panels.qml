pragma Singleton
import QtQuick
import Quickshell

Singleton {
  property string open: ""
  property var owner: null
  property int reach: 0
  property real root: 0
  property bool desktopOpen: false
  property var covered: ({})

  function close() { open = "" }

  function toggle(name, item, x) {
    if (open === name && owner === item) {
      open = ""
    } else {
      root = x === undefined ? item.mapToItem(null, item.width / 2, 0).x : x
      owner = item
      open = name
    }
  }
}

import QtQuick
import Quickshell

Item {
  id: root
  property string address: ""
  property real level: 0
  readonly property var panel: QsWindow.window

  function box() {
    if (address === "" || !visible || !panel || !panel.visible || width < 1 || height < 1) return null
    var screen = panel.screen
    if (!screen) return null
    var a = 1
    for (var item = root; item; item = item.parent) a *= item.opacity
    if (a < 0.004) return null
    var anchors = panel.anchors
    var ox = anchors.left ? screen.x : anchors.right ? screen.x + screen.width - panel.width : screen.x + (screen.width - panel.width) / 2
    var oy = anchors.top ? screen.y : anchors.bottom ? screen.y + screen.height - panel.height : screen.y + (screen.height - panel.height) / 2
    var from = mapToItem(null, 0, 0)
    var to = mapToItem(null, width, height)
    return { address: address, level: level, x: ox + from.x, y: oy + from.y, w: to.x - from.x, h: to.y - from.y, a: a }
  }

  onAddressChanged: address === "" ? Claims.remove(root) : Claims.add(root)
  Component.onCompleted: if (address !== "") Claims.add(root)
  Component.onDestruction: Claims.remove(root)
}

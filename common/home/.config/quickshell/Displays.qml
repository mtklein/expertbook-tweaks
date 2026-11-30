import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

Scope {
  id: root
  property bool open: false
  readonly property real factor: 0.1
  readonly property int snap: 60

  function monitors() {
    var out = []
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) {
      var m = all[i].lastIpcObject || {}
      if (!m.width || !m.scale) continue
      var turned = m.transform % 2 === 1
      out.push({
        name: String(m.name), description: String(m.description || m.name), model: String(m.model || m.name),
        x: m.x, y: m.y,
        width: (turned ? m.height : m.width) / m.scale, height: (turned ? m.width : m.height) / m.scale,
        builtIn: /^eDP/.test(String(m.name))
      })
    }
    return out
  }

  function place(description, anchor, moved) {
    var dx = (moved.x + moved.width / 2 - (anchor.x + anchor.width / 2)) / (anchor.width + moved.width)
    var dy = (moved.y + moved.height / 2 - (anchor.y + anchor.height / 2)) / (anchor.height + moved.height)
    var sideways = Math.abs(dx) > Math.abs(dy)
    var side = sideways ? (dx < 0 ? "left" : "right") : (dy < 0 ? "above" : "below")
    var room = sideways ? anchor.height - moved.height : anchor.width - moved.width
    var offset = sideways ? moved.y - anchor.y : moved.x - anchor.x
    var length = sideways ? moved.height : moved.width
    var span = sideways ? anchor.height : anchor.width
    offset = Math.max(-length + 40, Math.min(span - 40, offset))
    var stops = [0, room / 2, room]
    for (var i = 0; i < stops.length; i++) if (Math.abs(offset - stops[i]) < root.snap) offset = stops[i]
    var along = room === 0 ? 0 : offset / room
    Quickshell.execDetached(["hyprctl", "eval", "place_monitor(" + JSON.stringify(description) + ", \"" + side + "\", " + along.toFixed(4) + ")"])
    settle.restart()
  }

  Timer {
    id: settle
    interval: 500
    onTriggered: Hyprland.refreshMonitors()
  }

  IpcHandler {
    target: "displays"
    function open(): void {
      Hyprland.refreshMonitors()
      root.open = true
    }
  }

  LazyLoader {
    active: root.open
    FloatingWindow {
      Swallow {}
      id: window
      title: "Arrange Displays"
      implicitWidth: 820
      implicitHeight: 560
      color: Theme.panelBackground
      onVisibleChanged: if (!visible) root.open = false

      readonly property var list: root.monitors()
      readonly property var anchor: {
        for (var i = 0; i < list.length; i++) if (list[i].builtIn) return list[i]
        return list.length > 0 ? list[0] : null
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: 18
        text: "Drag a display to where it sits next to the laptop screen"
        color: Theme.barText
        font.family: Theme.textFont
        font.pixelSize: Theme.textSize
      }

      Item {
        id: canvas
        anchors.fill: parent
        readonly property real centreX: width / 2
        readonly property real centreY: height / 2 + 10

        Repeater {
          model: window.list
          Rectangle {
            id: box
            required property var modelData
            readonly property var anchor: window.anchor
            x: canvas.centreX + (modelData.x - anchor.x - anchor.width / 2) * root.factor
            y: canvas.centreY + (modelData.y - anchor.y - anchor.height / 2) * root.factor
            width: modelData.width * root.factor
            height: modelData.height * root.factor
            radius: 6
            color: modelData.builtIn ? Qt.rgba(0.35, 0.35, 0.38, 1) : Qt.rgba(0.2, 0.45, 0.85, 1)
            border.width: 2
            border.color: Qt.rgba(1, 1, 1, 0.7)

            Text {
              anchors.centerIn: parent
              width: parent.width - 12
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: box.modelData.builtIn ? "Laptop" : box.modelData.model
              color: "white"
              font.family: Theme.textFont
              font.pixelSize: Theme.textSize
            }

            MouseArea {
              anchors.fill: parent
              enabled: !box.modelData.builtIn
              cursorShape: enabled ? Qt.OpenHandCursor : Qt.ArrowCursor
              drag.target: enabled ? box : null
              onReleased: {
                var a = box.anchor
                root.place(box.modelData.description, { x: 0, y: 0, width: a.width, height: a.height }, {
                  x: (box.x - canvas.centreX) / root.factor + a.width / 2,
                  y: (box.y - canvas.centreY) / root.factor + a.height / 2,
                  width: box.modelData.width, height: box.modelData.height
                })
              }
            }
          }
        }
      }
    }
  }
}

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Variants {
  id: bars
  readonly property var builtIn: Quickshell.screens.filter(function(s) { return /^eDP/.test(s.name) })
  readonly property string main: builtIn.length > 0 ? String(builtIn[0].name) : (Quickshell.screens.length > 0 ? String(Quickshell.screens[0].name) : "")
  model: Quickshell.screens
  property bool superHeld: false

  readonly property Timer superDelay: Timer {
    interval: 200
    onTriggered: bars.superHeld = true
  }

  readonly property Connections superWatch: Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || String(event.name) !== "custom") return
      var data = String(event.data)
      if (data === "super down") bars.superDelay.restart()
      else if (data === "super up") {
        bars.superDelay.stop()
        bars.superHeld = false
      }
    }
  }

  PanelWindow {
    Swallow {}
    id: bar
    required property var modelData
    screen: modelData
    anchors {
      left: true
      right: true
      top: true
    }
    implicitHeight: Theme.barHeight
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "shell-bar"
    WlrLayershell.layer: WlrLayer.Top
    color: "transparent"
    readonly property int corner: 10
    readonly property bool leftShown: bars.superHeld || near.hovered || linger.running
    readonly property bool strip: rightPart.width > 0 || middlePart.width > 0 || (leftShown && leftPart.width > 0)
    onStripChanged: Quickshell.execDetached(["hyprctl", "eval", "bar_strip('" + modelData.name + "', " + (strip ? "true" : "false") + ")"])
    Component.onCompleted: Quickshell.execDetached(["hyprctl", "eval", "bar_strip('" + modelData.name + "', " + (strip ? "true" : "false") + ")"])
    readonly property int reach: Math.ceil(rightPart.width)
    onReachChanged: Quickshell.execDetached(["hyprctl", "eval", "bar_reach('" + modelData.name + "', " + reach + ")"])
    mask: Region {
      item: leftZone
      Region { item: rightPart }
      Region { item: middlePart }
    }

    Item {
      id: leftZone
      anchors.left: parent.left
      height: bar.leftShown ? parent.height : 8
      width: leftPart.width > 0 ? leftPart.width + 48 : 0
      HoverHandler {
        id: near
        onHoveredChanged: if (!hovered) linger.restart()
      }
    }

    Timer {
      id: linger
      interval: 500
    }

    Rectangle {
      id: leftPart
      anchors.left: parent.left
      height: parent.height
      width: spaces.visible ? spaces.x + spaces.width + 6 : 0
      color: Theme.barBackground
      bottomRightRadius: bar.corner
      opacity: bar.leftShown ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 120 } }
    }

    Rectangle {
      id: rightPart
      anchors.right: parent.right
      height: parent.height
      width: status.active && status.item ? status.item.width + 12 + 12 : 0
      color: Theme.barBackground
      bottomLeftRadius: bar.corner
    }

    Rectangle {
      id: middlePart
      anchors.horizontalCenter: parent.horizontalCenter
      height: parent.height
      width: attention.active && attention.item && attention.item.on ? Theme.slot + 16 : 0
      color: Theme.barBackground
      bottomLeftRadius: bar.corner
      bottomRightRadius: bar.corner
    }

    Workspaces {
      id: spaces
      anchors.left: parent.left
      anchors.leftMargin: 8
      screen: bar.modelData
      everyMonitor: true
      maxWidth: bar.width / 2 - Theme.slot - 8
      opacity: leftPart.opacity
      enabled: bar.leftShown
    }

    Loader {
      id: attention
      anchors.horizontalCenter: parent.horizontalCenter
      active: String(bar.modelData.name) === bars.main
      sourceComponent: Attention {}
    }

    Loader {
      id: status
      anchors.right: parent.right
      anchors.rightMargin: 12
      height: Theme.barHeight
      active: String(bar.modelData.name) === bars.main
      sourceComponent: Row {
        height: Theme.barHeight
        spacing: 4
        Grant {}
        Tray {}
        ControlCenter {}
      }
    }
  }
}

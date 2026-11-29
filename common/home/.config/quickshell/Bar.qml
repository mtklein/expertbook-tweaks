import QtQuick
import Quickshell
import Quickshell.Wayland

Variants {
  id: bars
  readonly property var builtIn: Quickshell.screens.filter(function(s) { return /^eDP/.test(s.name) })
  readonly property bool single: builtIn.length > 0 && Quickshell.screens.length > builtIn.length
  model: builtIn.length > 0 ? builtIn : Quickshell.screens

  PanelWindow {
    id: bar
    required property var modelData
    screen: modelData
    anchors {
      left: true
      right: true
      bottom: true
    }
    implicitHeight: Theme.barHeight
    WlrLayershell.namespace: "shell-bar"
    WlrLayershell.layer: WlrLayer.Bottom
    color: Theme.barBackground

    Workspaces {
      anchors.left: parent.left
      anchors.leftMargin: 8
      screen: bar.modelData
      everyMonitor: bars.single
      maxWidth: bar.width / 2 - Theme.slot - 8
    }

    Attention {
      anchors.horizontalCenter: parent.horizontalCenter
    }

    Row {
      anchors.right: parent.right
      anchors.rightMargin: 12
      height: Theme.barHeight
      spacing: 4
      Tray {}
      Weather {}
      Wifi {}
      Battery {}
      Item { width: 6; height: 1 }
      Clock {}
    }
  }
}

import QtQuick
import Quickshell
import Quickshell.Wayland

Variants {
  id: bars
  readonly property var builtIn: Quickshell.screens.filter(function(s) { return /^eDP/.test(s.name) })
  readonly property string main: builtIn.length > 0 ? String(builtIn[0].name) : (Quickshell.screens.length > 0 ? String(Quickshell.screens[0].name) : "")
  model: Quickshell.screens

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
      everyMonitor: true
      maxWidth: bar.width / 2 - Theme.slot - 8
    }

    Loader {
      anchors.horizontalCenter: parent.horizontalCenter
      active: String(bar.modelData.name) === bars.main
      sourceComponent: Attention {}
    }

    Loader {
      anchors.right: parent.right
      anchors.rightMargin: 12
      height: Theme.barHeight
      active: String(bar.modelData.name) === bars.main
      sourceComponent: Row {
        height: Theme.barHeight
        spacing: 4
        Tray {}
        ControlCenter {}
      }
    }
  }
}

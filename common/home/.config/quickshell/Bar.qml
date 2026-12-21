import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

Variants {
  id: bars
  readonly property var builtIn: Quickshell.screens.filter(function(s) { return /^eDP/.test(s.name) })
  readonly property string main: builtIn.length > 0 ? String(builtIn[0].name) : (Quickshell.screens.length > 0 ? String(Quickshell.screens[0].name) : "")
  model: Quickshell.screens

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
    readonly property bool raised: Panels.desktopOpen && Panels.covered[String(modelData.name)] === true
    WlrLayershell.layer: raised ? WlrLayer.Overlay : WlrLayer.Top
    color: "transparent"
    readonly property int corner: 10
    readonly property int rightWidth: status.active && status.item ? Math.ceil(status.item.width + 12 + 12) : 0
    property bool fitPending: false
    function fit() {
      if (fitter.running) {
        fitPending = true
        return
      }
      fitPending = false
      fitter.command = ["hyprctl", "eval", "bar_reach('" + modelData.name + "', " + rightWidth + ")"]
      fitter.running = true
    }
    readonly property bool main: String(modelData.name) === bars.main
    onRightWidthChanged: {
      fit()
      if (main) Panels.reach = rightWidth
    }
    Component.onCompleted: {
      fit()
      if (main) Panels.reach = rightWidth
    }
    Process {
      id: fitter
      onExited: if (bar.fitPending) bar.fit()
    }
    mask: Region {
      item: rightPart
      Region { item: middlePart }
    }

    Rectangle {
      id: rightPart
      anchors.right: parent.right
      height: parent.height
      width: bar.rightWidth
      Behavior on width { Ease {} }
      color: Theme.barBackground
      bottomLeftRadius: bar.corner
    }

    Rectangle {
      id: middlePart
      anchors.horizontalCenter: parent.horizontalCenter
      height: parent.height
      width: attention.active && attention.item && attention.item.on ? Theme.slot + 16 : 0
      Behavior on width { Ease {} }
      color: Theme.barBackground
      bottomLeftRadius: bar.corner
      bottomRightRadius: bar.corner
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
        Spinner {}
        Grant {}
        Tray {}
        ControlCenter {}
      }
    }
  }
}

import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
  Swallow {}
  id: root
  required property Item anchorItem
  required property string name
  default property alias content: body.data
  property int panelWidth: 280
  property bool modal: true
  readonly property int gap: 8
  readonly property bool open: Panels.open === name && Panels.owner === anchorItem
  property real centre: 0

  onOpenChanged: if (open) centre = anchorItem.mapToItem(null, anchorItem.width / 2, 0).x

  screen: anchorItem.QsWindow.window ? anchorItem.QsWindow.window.screen : null
  visible: open
  color: "transparent"
  anchors {
    left: root.modal
    right: true
    top: true
    bottom: root.modal
  }
  margins.right: root.modal ? 0 : root.gap
  margins.top: root.modal ? 0 : Theme.barHeight + root.gap
  implicitWidth: root.modal ? root.panelWidth : 480
  mask: root.modal ? null : cardRegion
  Region {
    id: cardRegion
    item: card
  }
  implicitHeight: root.modal ? card.height : (screen ? screen.height - Theme.barHeight - 2 * root.gap : 800)
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "shell-panel"
  WlrLayershell.keyboardFocus: root.modal ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand

  MouseArea {
    anchors.fill: parent
    enabled: root.modal
    acceptedButtons: Qt.AllButtons
    onClicked: Panels.close()
  }

  Rectangle {
    id: card
    x: root.modal ? Math.max(root.gap, Math.min(root.width - width - root.gap, root.centre - width / 2)) : root.width - width
    y: root.modal ? Theme.barHeight + root.gap : 0
    width: root.panelWidth
    Behavior on width { enabled: !root.modal; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    height: body.implicitHeight + 2 * Theme.pad
    Behavior on height { enabled: !root.modal; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    clip: !root.modal
    color: Theme.panelBackground
    radius: Theme.radius

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
    }

    FocusScope {
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: Panels.close()

      Column {
        id: body
        x: Theme.pad
        y: Theme.pad
        width: parent.width - 2 * Theme.pad
      }
    }
  }
}

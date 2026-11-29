import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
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
    top: root.modal
    bottom: true
  }
  margins.right: root.modal ? 0 : root.gap
  margins.bottom: root.modal ? 0 : Theme.barHeight + root.gap
  implicitWidth: root.panelWidth
  implicitHeight: card.height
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
    x: root.modal ? Math.max(root.gap, Math.min(root.width - width - root.gap, root.centre - width / 2)) : 0
    y: root.modal ? root.height - Theme.barHeight - root.gap - height : 0
    width: root.panelWidth
    height: body.implicitHeight + 2 * Theme.pad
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

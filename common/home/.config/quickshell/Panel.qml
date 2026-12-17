import QtQuick
import QtQuick.Shapes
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

  onOpenChanged: if (open) centre = Panels.root

  screen: anchorItem.QsWindow.window ? anchorItem.QsWindow.window.screen : null
  visible: open
  color: "transparent"
  anchors {
    left: root.modal
    right: true
    top: true
    bottom: root.modal
  }
  margins.top: root.modal ? 0 : Theme.barHeight
  implicitWidth: root.modal ? root.panelWidth : 480
  mask: root.modal ? null : cardRegion
  Region {
    id: cardRegion
    item: card
  }
  implicitHeight: root.modal ? card.height : (screen ? screen.height - Theme.barHeight - root.gap : 800)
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

  Shape {
    id: tail
    readonly property real tip: root.modal || !root.screen ? root.centre : root.centre - root.screen.width + root.width
    readonly property real half: 9
    readonly property real lean: tip < card.x + card.width / 2 ? 7 : -7
    readonly property real base: Math.max(card.x + Theme.radius + half, Math.min(card.x + card.width - Theme.radius - half, tip + lean))
    readonly property real tipY: card.y - root.gap
    readonly property real baseY: card.y + 1
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      fillColor: Theme.panelBackground
      strokeColor: "transparent"
      startX: tail.base - tail.half
      startY: tail.baseY
      PathQuad { x: tail.tip; y: tail.tipY; controlX: tail.base - tail.half / 2; controlY: (tail.tipY + tail.baseY) / 2 }
      PathQuad { x: tail.base + tail.half; y: tail.baseY; controlX: tail.base + tail.half / 2; controlY: (tail.tipY + tail.baseY) / 2 }
      PathLine { x: tail.base - tail.half; y: tail.baseY }
    }
  }

  Rectangle {
    id: card
    x: root.modal ? Math.max(root.gap, Math.min(root.width - width - root.gap, root.centre - width / 2)) : root.width - width - root.gap
    y: (root.modal ? Theme.barHeight : 0) + root.gap
    width: root.panelWidth
    Behavior on width { enabled: !root.modal; Ease {} }
    height: body.implicitHeight + 2 * Theme.pad
    Behavior on height { enabled: !root.modal; Ease {} }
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

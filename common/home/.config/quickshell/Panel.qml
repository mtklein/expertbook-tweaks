import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

PanelWindow {
  Swallow {}
  id: root
  required property Item anchorItem
  required property string name
  default property alias content: body.data
  property int panelWidth: 280
  readonly property int gap: 8
  readonly property bool open: Panels.open === name && Panels.owner === anchorItem
  property real centre: 0

  onOpenChanged: if (open) centre = Panels.root

  HoverHandler {
    id: overOpener
    parent: root.anchorItem
  }

  Connections {
    target: Hyprland
    enabled: root.open
    function onRawEvent(event) {
      if (String(event.name) !== "custom" || String(event.data) !== "panel click") return
      if (!overCard.hovered && !overOpener.hovered) Panels.close()
    }
  }

  screen: anchorItem.QsWindow.window ? anchorItem.QsWindow.window.screen : null
  visible: open
  color: "transparent"
  anchors {
    right: true
    top: true
  }
  margins.top: Theme.barHeight
  implicitWidth: 480
  mask: Region { item: card }
  implicitHeight: screen ? screen.height - Theme.barHeight - root.gap : 800
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "shell-panel"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

  Shape {
    id: tail
    readonly property real tip: root.screen ? root.centre - root.screen.width + root.width : root.centre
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
    x: root.width - width - root.gap
    y: root.gap
    width: root.panelWidth
    Behavior on width { Ease {} }
    height: body.implicitHeight + 2 * Theme.pad
    Behavior on height { Ease {} }
    clip: true
    color: Theme.panelBackground
    radius: Theme.radius

    HoverHandler { id: overCard }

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
